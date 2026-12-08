use std::sync::atomic::{AtomicBool, AtomicU16, AtomicU8, Ordering};
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

use esp32_nimble::utilities::mutex::Mutex;
use esp32_nimble::utilities::BleUuid;
use esp32_nimble::{BLEAdvertisementData, BLECharacteristic, BLEDevice, NimbleProperties};
use esp_idf_svc::sys;
use protocol::{auth, frame, nudge, read_u32_le, update};

use crate::update::run_updates;

fn uuid(text: &str) -> BleUuid {
    BleUuid::from_uuid128_string(text).expect("a valid UUID")
}

pub enum PhoneMessage {
    Settings(Vec<u8>),
    Ack(u32),
    Nudge(Vec<String>),
}

#[derive(Clone)]
pub struct AudioOut {
    characteristic: Arc<Mutex<BLECharacteristic>>,
    connected: Arc<AtomicBool>,
    subscribed: Arc<AtomicBool>,
    trusted: Arc<AtomicBool>,
}

impl AudioOut {
    pub fn ready(&self) -> bool {
        self.connected.load(Ordering::SeqCst) && self.subscribed.load(Ordering::SeqCst) && self.trusted.load(Ordering::SeqCst)
    }

    pub fn send(&self, packet: &[u8]) -> bool {
        let characteristic = self.characteristic.lock();
        let handle = BLEDevice::take().get_server().connections().next().map(|desc| desc.conn_handle());

        handle.map(|handle| characteristic.notify_with(packet, handle).is_ok()).unwrap_or(false)
    }
}

pub struct Link {
    frame_characteristic: Arc<Mutex<BLECharacteristic>>,
    pub audio: AudioOut,
    messages: Receiver<PhoneMessage>,
    connected: Arc<AtomicBool>,
    subscribed: Arc<AtomicBool>,
    trusted: Arc<AtomicBool>,
    mtu: Arc<AtomicU16>,
    update_percent: Arc<AtomicU8>,
    update_in_progress: Arc<AtomicBool>,
}

struct Nonces {
    phone: [u8; auth::NONCE_BYTES],
    glasses: [u8; auth::NONCE_BYTES],
}

fn random_nonce() -> [u8; auth::NONCE_BYTES] {
    let mut nonce = [0u8; auth::NONCE_BYTES];

    for part in nonce.chunks_mut(4) {
        part.copy_from_slice(&unsafe { sys::esp_random() }.to_le_bytes());
    }

    nonce
}

fn fresh_nonces() -> Nonces {
    Nonces { phone: random_nonce(), glasses: random_nonce() }
}

impl Link {
    pub fn start(version: &str, token: &'static str) -> Link {
        let device = BLEDevice::take();
        let _ = BLEDevice::set_device_name(protocol::DEVICE_NAME);
        let _ = device.set_preferred_mtu(517);

        let server = device.get_server();
        let advertising = device.get_advertising();
        let connected = Arc::new(AtomicBool::new(false));
        let subscribed = Arc::new(AtomicBool::new(false));
        let trusted = Arc::new(AtomicBool::new(token.is_empty()));
        let nonces = Arc::new(Mutex::new(fresh_nonces()));
        let mtu = Arc::new(AtomicU16::new(23));
        let update_percent = Arc::new(AtomicU8::new(0));
        let update_in_progress = Arc::new(AtomicBool::new(false));
        let (message_sender, messages) = channel();
        let (update_sender, update_receiver) = channel::<Vec<u8>>();

        server.advertise_on_disconnect(true);

        let (connect_connected, connect_mtu, connect_trusted, connect_nonces) =
            (connected.clone(), mtu.clone(), trusted.clone(), nonces.clone());
        server.on_connect(move |server, desc| {
            connect_connected.store(true, Ordering::SeqCst);
            connect_mtu.store(desc.mtu(), Ordering::SeqCst);
            connect_trusted.store(token.is_empty(), Ordering::SeqCst);
            *connect_nonces.lock() = fresh_nonces();
            let _ = server.update_conn_params(desc.conn_handle(), 6, 12, 0, 400);
            println!("phone connected, mtu {}", desc.mtu());
        });

        let audio_subscribed = Arc::new(AtomicBool::new(false));
        let (gone_connected, gone_subscribed, gone_audio_subscribed, gone_trusted, gone_update_in_progress, gone_update_sender) =
            (connected.clone(), subscribed.clone(), audio_subscribed.clone(), trusted.clone(), update_in_progress.clone(), update_sender.clone());
        server.on_disconnect(move |_, reason| {
            gone_connected.store(false, Ordering::SeqCst);
            gone_subscribed.store(false, Ordering::SeqCst);
            gone_audio_subscribed.store(false, Ordering::SeqCst);
            gone_trusted.store(token.is_empty(), Ordering::SeqCst);

            if gone_update_in_progress.load(Ordering::SeqCst) {
                let _ = gone_update_sender.send(vec![update::CANCEL]);
            }

            println!("phone disconnected: {reason:?}");
        });

        let service = server.create_service(uuid(protocol::SERVICE_UUID));

        let frame_characteristic = service.lock().create_characteristic(uuid(protocol::FRAME_UUID), NimbleProperties::NOTIFY);
        let (subscribe_subscribed, subscribe_mtu) = (subscribed.clone(), mtu.clone());
        frame_characteristic.lock().on_subscribe(move |characteristic, desc, _| {
            subscribe_subscribed.store(characteristic.subscribed_count() > 0, Ordering::SeqCst);
            subscribe_mtu.store(desc.mtu(), Ordering::SeqCst);
        });

        let audio_characteristic = service.lock().create_characteristic(uuid(protocol::AUDIO_UUID), NimbleProperties::NOTIFY);
        let subscribe_audio = audio_subscribed.clone();
        audio_characteristic.lock().on_subscribe(move |characteristic, _, _| {
            subscribe_audio.store(characteristic.subscribed_count() > 0, Ordering::SeqCst);
        });
        let audio = AudioOut { characteristic: audio_characteristic, connected: connected.clone(), subscribed: audio_subscribed, trusted: trusted.clone() };

        let (settings_sender, settings_trusted) = (message_sender.clone(), trusted.clone());
        service.lock().create_characteristic(uuid(protocol::SETTINGS_UUID), NimbleProperties::WRITE).lock().on_write(move |args| {
            if settings_trusted.load(Ordering::SeqCst) {
                let _ = settings_sender.send(PhoneMessage::Settings(args.recv_data().to_vec()));
            }
        });

        let (nudge_sender, nudge_trusted) = (message_sender.clone(), trusted.clone());
        service.lock().create_characteristic(uuid(protocol::NUDGE_UUID), NimbleProperties::WRITE).lock().on_write(move |args| {
            if nudge_trusted.load(Ordering::SeqCst) {
                let _ = nudge_sender.send(PhoneMessage::Nudge(nudge::parse(args.recv_data())));
            }
        });

        let ack_trusted = trusted.clone();
        service.lock().create_characteristic(uuid(protocol::ACK_UUID), NimbleProperties::WRITE_NO_RSP).lock().on_write(move |args| {
            if let Some(number) = read_u32_le(args.recv_data()).filter(|_| ack_trusted.load(Ordering::SeqCst)) {
                let _ = message_sender.send(PhoneMessage::Ack(number));
            }
        });

        let update_trusted = trusted.clone();
        service.lock().create_characteristic(uuid(protocol::UPDATE_UUID), NimbleProperties::WRITE_NO_RSP).lock().on_write(move |args| {
            if update_trusted.load(Ordering::SeqCst) {
                let _ = update_sender.send(args.recv_data().to_vec());
            }
        });

        if !token.is_empty() {
            let auth_characteristic = service.lock().create_characteristic(uuid(protocol::AUTH_UUID), NimbleProperties::READ | NimbleProperties::WRITE);
            let read_nonces = nonces.clone();
            let (write_nonces, write_trusted) = (nonces.clone(), trusted.clone());

            auth_characteristic.lock().on_read(move |characteristic, _| {
                let nonces = read_nonces.lock();
                characteristic.set_value(&auth::glasses_challenge_answer(token, &nonces.phone, &nonces.glasses));
            });

            auth_characteristic.lock().on_write(move |args| {
                let written = args.recv_data();
                let mut nonces = write_nonces.lock();

                if written.len() == auth::NONCE_BYTES {
                    nonces.phone.copy_from_slice(written);
                    nonces.glasses = random_nonce();
                    write_trusted.store(false, Ordering::SeqCst);
                } else if written.len() == auth::PROOF_BYTES {
                    let proved = auth::verify_phone_proof(token, &nonces.phone, &nonces.glasses, written);
                    write_trusted.store(proved, Ordering::SeqCst);
                    nonces.glasses = random_nonce();
                }
            });
        }

        let status_characteristic = service.lock().create_characteristic(uuid(protocol::UPDATE_STATUS_UUID), NimbleProperties::NOTIFY);

        service.lock().create_characteristic(uuid(protocol::VERSION_UUID), NimbleProperties::READ).lock().set_value(version.as_bytes());

        let mut advertisement = BLEAdvertisementData::new();
        advertisement.name(protocol::DEVICE_NAME).add_service_uuid(uuid(protocol::SERVICE_UUID));
        let _ = advertising.lock().scan_response(true).set_data(&mut advertisement);
        let _ = advertising.lock().start();

        let (thread_percent, thread_in_progress) = (update_percent.clone(), update_in_progress.clone());
        thread::Builder::new()
            .stack_size(8192)
            .spawn(move || run_updates(update_receiver, status_characteristic, thread_percent, thread_in_progress))
            .expect("update thread");

        Link { frame_characteristic, audio, messages, connected, subscribed, trusted, mtu, update_percent, update_in_progress }
    }

    pub fn phone_ready(&self) -> bool {
        self.connected.load(Ordering::SeqCst) && self.subscribed.load(Ordering::SeqCst)
            && self.trusted.load(Ordering::SeqCst)
    }

    pub fn update_progress(&self) -> Option<u8> {
        self.update_in_progress.load(Ordering::SeqCst).then(|| self.update_percent.load(Ordering::SeqCst))
    }

    pub fn next_message(&self, wait: Duration) -> Option<PhoneMessage> {
        match self.messages.recv_timeout(wait) {
            Ok(message) => Some(message),
            Err(RecvTimeoutError::Timeout) | Err(RecvTimeoutError::Disconnected) => None,
        }
    }

    fn notify_frame_packet(&self, packet: &[u8]) -> bool {
        let deadline = Instant::now() + Duration::from_secs(5);

        loop {
            if !self.phone_ready() {
                return false;
            }

            let sent = {
                let characteristic = self.frame_characteristic.lock();
                let handle = BLEDevice::take().get_server().connections().next().map(|desc| desc.conn_handle());
                handle.map(|handle| characteristic.notify_with(packet, handle).is_ok()).unwrap_or(false)
            };

            if sent {
                return true;
            }

            if Instant::now() > deadline {
                return false;
            }

            thread::sleep(Duration::from_millis(3));
        }
    }

    pub fn send_frame(&self, jpeg: &[u8], number: u32, recording_id: &str) -> bool {
        if !self.notify_frame_packet(&frame::start(jpeg.len() as u32, number, recording_id)) {
            return false;
        }

        let mtu = BLEDevice::take().get_server().connections().next().map(|desc| desc.mtu())
            .unwrap_or_else(|| self.mtu.load(Ordering::SeqCst));

        for piece in jpeg.chunks(frame::piece_size(mtu)) {
            if !self.notify_frame_packet(&frame::data(piece)) {
                return false;
            }
        }

        self.notify_frame_packet(&frame::end(protocol::crc32(jpeg)))
    }
}
