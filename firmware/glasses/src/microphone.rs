//! The microphone: while recording, read it, squeeze it and send it to the phone.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use esp_idf_svc::hal::delay::BLOCK;
use esp_idf_svc::hal::gpio::{InputPin, OutputPin};
use esp_idf_svc::hal::i2s::config::{Config, DataBitWidth, PdmRxClkConfig, PdmRxConfig, PdmRxGpioConfig, PdmRxSlotConfig, SlotMode};
use esp_idf_svc::hal::i2s::{I2s, I2sDriver, I2sRx};
use protocol::audio;

use crate::link::AudioOut;

const GAIN: i32 = 8;

pub fn start_microphone<'d>(i2s: impl I2s + 'd, clock: impl OutputPin + 'd, data: impl InputPin + 'd) -> Option<I2sDriver<'d, I2sRx>> {
    let config = PdmRxConfig::new(
        Config::default(),
        PdmRxClkConfig::from_sample_rate_hz(audio::SAMPLE_RATE),
        PdmRxSlotConfig::from_bits_per_sample_and_slot_mode(DataBitWidth::Bits16, SlotMode::Mono),
        PdmRxGpioConfig::new(false),
    );

    let mut microphone = I2sDriver::new_pdm_rx(i2s, &config, clock, data).map_err(|error| println!("microphone failed: {error}")).ok()?;
    microphone.rx_enable().ok()?;

    Some(microphone)
}

fn read_packet(microphone: &mut I2sDriver<'_, I2sRx>, bytes: &mut [u8]) -> bool {
    let mut filled = 0;

    while filled < bytes.len() {
        match microphone.read(&mut bytes[filled..], BLOCK) {
            Ok(count) => filled += count,
            Err(_) => return false,
        }
    }

    true
}

pub fn send_sound(mut microphone: I2sDriver<'_, I2sRx>, out: AudioOut, recording: Arc<AtomicBool>) {
    let mut bytes = vec![0u8; audio::PACKET_SAMPLES * 2];
    let mut state = audio::Adpcm::default();
    let mut sequence = 0u32;

    loop {
        if !read_packet(&mut microphone, &mut bytes) {
            continue;
        }

        if !recording.load(Ordering::SeqCst) || !out.ready() {
            continue;
        }

        let samples: Vec<i16> = bytes.chunks_exact(2)
            .map(|pair| (i16::from_le_bytes([pair[0], pair[1]]) as i32 * GAIN).clamp(i16::MIN as i32, i16::MAX as i32) as i16)
            .collect();

        out.send(&audio::packet(sequence, &mut state, &samples));
        sequence = sequence.wrapping_add(1);
    }
}
