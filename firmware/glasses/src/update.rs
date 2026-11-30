//! Firmware updates over Bluetooth: write the image to the spare slot and boot from it.

use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};
use std::sync::mpsc::Receiver;
use std::sync::Arc;
use std::thread;
use std::time::Duration;

use esp32_nimble::utilities::mutex::Mutex;
use esp32_nimble::BLECharacteristic;
use esp_idf_svc::sys;
use protocol::update;

struct FirmwareUpdate {
    ota_handle: sys::esp_ota_handle_t,
    partition: *const sys::esp_partition_t,
    expected_bytes: u32,
    expected_crc: u32,
    received_bytes: u32,
    received_crc: u32,
    steps_reported: u32,
}

unsafe impl Send for FirmwareUpdate {}

fn report_update_status(status_characteristic: &Arc<Mutex<BLECharacteristic>>, status: update::Status) {
    let text = status.text();

    println!("update: {text}");
    status_characteristic.lock().set_value(text.as_bytes()).notify();
}

fn report_update_error(status_characteristic: &Arc<Mutex<BLECharacteristic>>, reason: impl Into<String>) {
    report_update_status(status_characteristic, update::Status::Error(reason.into()));
}

fn abort_update(update: &mut Option<FirmwareUpdate>) {
    if let Some(in_progress) = update.take() {
        unsafe { sys::esp_ota_abort(in_progress.ota_handle) };
    }
}

fn begin_firmware_write(expected_bytes: u32, expected_crc: u32) -> Result<FirmwareUpdate, String> {
    let partition = unsafe { sys::esp_ota_get_next_update_partition(std::ptr::null()) };
    if partition.is_null() {
        return Err("no update slot".into());
    }

    if expected_bytes > unsafe { (*partition).size } {
        return Err("image too big".into());
    }

    let mut ota_handle: sys::esp_ota_handle_t = 0;
    let result = unsafe { sys::esp_ota_begin(partition, expected_bytes as usize, &mut ota_handle) };
    if result != sys::ESP_OK {
        return Err(format!("begin failed {result}"));
    }

    Ok(FirmwareUpdate { ota_handle, partition, expected_bytes, expected_crc, received_bytes: 0, received_crc: 0,
                        steps_reported: 0 })
}

fn install_update(update: FirmwareUpdate) -> Result<(), String> {
    if update.received_bytes != update.expected_bytes {
        unsafe { sys::esp_ota_abort(update.ota_handle) };
        return Err(format!("got {} of {} bytes", update.received_bytes, update.expected_bytes));
    }

    if update.received_crc != update.expected_crc {
        unsafe { sys::esp_ota_abort(update.ota_handle) };
        return Err("crc mismatch".into());
    }

    let result = unsafe { sys::esp_ota_end(update.ota_handle) };
    if result != sys::ESP_OK {
        return Err(format!("image rejected {result}"));
    }

    let result = unsafe { sys::esp_ota_set_boot_partition(update.partition) };
    if result != sys::ESP_OK {
        return Err(format!("set boot failed {result}"));
    }

    Ok(())
}

pub fn run_updates(update_packets: Receiver<Vec<u8>>, status_characteristic: Arc<Mutex<BLECharacteristic>>,
               update_percent: Arc<AtomicU8>, update_in_progress: Arc<AtomicBool>) {
    let mut update: Option<FirmwareUpdate> = None;

    for packet in update_packets {
        match update::parse(&packet) {
            Some(update::Packet::Begin { size, crc }) => {
                abort_update(&mut update);
                update_in_progress.store(true, Ordering::SeqCst);
                update_percent.store(0, Ordering::SeqCst);

                match begin_firmware_write(size, crc) {
                    Ok(started) => {
                        update = Some(started);
                        report_update_status(&status_characteristic, update::Status::Ready);
                    }
                    Err(reason) => {
                        update_in_progress.store(false, Ordering::SeqCst);
                        report_update_error(&status_characteristic, reason);
                    }
                }
            }
            Some(update::Packet::Data(piece)) => {
                let Some(in_progress) = update.as_mut() else { continue };

                if in_progress.received_bytes + piece.len() as u32 > in_progress.expected_bytes {
                    abort_update(&mut update);
                    update_in_progress.store(false, Ordering::SeqCst);
                    report_update_error(&status_characteristic, "too many bytes");
                    continue;
                }

                let result = unsafe { sys::esp_ota_write(in_progress.ota_handle, piece.as_ptr() as _, piece.len()) };
                if result != sys::ESP_OK {
                    abort_update(&mut update);
                    update_in_progress.store(false, Ordering::SeqCst);
                    report_update_error(&status_characteristic, format!("write failed {result}"));
                    continue;
                }

                in_progress.received_bytes += piece.len() as u32;
                in_progress.received_crc = protocol::crc32_continue(in_progress.received_crc, piece);

                let percent = in_progress.received_bytes as u64 * 100 / in_progress.expected_bytes.max(1) as u64;
                update_percent.store(percent as u8, Ordering::SeqCst);

                let steps = in_progress.received_bytes / update::STATUS_EVERY_BYTES as u32;
                if steps > in_progress.steps_reported {
                    in_progress.steps_reported = steps;
                    report_update_status(&status_characteristic, update::Status::Received(in_progress.received_bytes));
                }
            }
            Some(update::Packet::End) => {
                let Some(received) = update.take() else { continue };

                match install_update(received) {
                    Ok(()) => {
                        report_update_status(&status_characteristic, update::Status::Done);
                        thread::sleep(Duration::from_millis(500));
                        unsafe { sys::esp_restart() };
                    }
                    Err(reason) => {
                        update_in_progress.store(false, Ordering::SeqCst);
                        report_update_error(&status_characteristic, reason);
                    }
                }
            }
            Some(update::Packet::Cancel) => {
                abort_update(&mut update);
                update_in_progress.store(false, Ordering::SeqCst);
                report_update_error(&status_characteristic, "cancelled");
            }
            None => {}
        }
    }
}

pub fn mark_firmware_valid() {
    unsafe { sys::esp_ota_mark_app_valid_cancel_rollback() };
}
