//! The Bluetooth protocol between the glasses and the phone, defined once.

use hmac::{Hmac, KeyInit, Mac};
use sha2::Sha256;

pub const DEVICE_NAME: &str = "Memory Glasses";
pub const SERVICE_UUID: &str = "6e1f0001-6d65-6d6f-7279-676c61737365";
pub const FRAME_UUID: &str = "6e1f0002-6d65-6d6f-7279-676c61737365";
pub const SETTINGS_UUID: &str = "6e1f0003-6d65-6d6f-7279-676c61737365";
pub const ACK_UUID: &str = "6e1f0004-6d65-6d6f-7279-676c61737365";
pub const UPDATE_UUID: &str = "6e1f0005-6d65-6d6f-7279-676c61737365";
pub const UPDATE_STATUS_UUID: &str = "6e1f0006-6d65-6d6f-7279-676c61737365";
pub const VERSION_UUID: &str = "6e1f0007-6d65-6d6f-7279-676c61737365";
pub const AUTH_UUID: &str = "6e1f0008-6d65-6d6f-7279-676c61737365";
pub const NUDGE_UUID: &str = "6e1f0009-6d65-6d6f-7279-676c61737365";
pub const AUDIO_UUID: &str = "6e1f000a-6d65-6d6f-7279-676c61737365";

pub fn crc32(data: &[u8]) -> u32 {
    crc32_continue(0, data)
}

pub fn crc32_continue(crc: u32, data: &[u8]) -> u32 {
    let mut crc = !crc;

    for &byte in data {
        crc ^= byte as u32;

        for _ in 0..8 {
            crc = if crc & 1 != 0 { (crc >> 1) ^ 0xEDB8_8320 } else { crc >> 1 };
        }
    }

    !crc
}

pub fn read_u32_le(bytes: &[u8]) -> Option<u32> {
    Some(u32::from_le_bytes(bytes.get(..4)?.try_into().ok()?))
}

pub fn ack(number: u32) -> [u8; 4] {
    number.to_le_bytes()
}

pub mod frame {
    use super::read_u32_le;

    pub const START: u8 = 1;
    pub const DATA: u8 = 2;
    pub const END: u8 = 3;
    pub const RECORDING_BYTES: usize = 16;
    pub const SMALLEST_PIECE: usize = 19;

    #[derive(Debug, PartialEq)]
    pub enum Packet<'a> {
        Start { length: u32, number: u32, recording_id: &'a str },
        Data(&'a [u8]),
        End { crc: u32 },
    }

    pub fn start(length: u32, number: u32, recording_id: &str) -> Vec<u8> {
        let mut packet = vec![START];
        packet.extend_from_slice(&length.to_le_bytes());
        packet.extend_from_slice(&number.to_le_bytes());
        packet.extend_from_slice(&recording_id.as_bytes()[..recording_id.len().min(RECORDING_BYTES)]);

        packet
    }

    pub fn data(piece: &[u8]) -> Vec<u8> {
        let mut packet = Vec::with_capacity(piece.len() + 1);
        packet.push(DATA);
        packet.extend_from_slice(piece);

        packet
    }

    pub fn end(crc: u32) -> Vec<u8> {
        let mut packet = vec![END];
        packet.extend_from_slice(&crc.to_le_bytes());

        packet
    }

    pub fn piece_size(mtu: u16) -> usize {
        (mtu as usize).saturating_sub(4).max(SMALLEST_PIECE)
    }

    pub fn parse(packet: &[u8]) -> Option<Packet<'_>> {
        let (&kind, rest) = packet.split_first()?;

        match kind {
            START => Some(Packet::Start {
                length: read_u32_le(rest)?,
                number: read_u32_le(rest.get(4..)?)?,
                recording_id: std::str::from_utf8(rest.get(8..)?).ok()?.trim_end_matches('\0').trim(),
            }),
            DATA => Some(Packet::Data(rest)),
            END => Some(Packet::End { crc: read_u32_le(rest)? }),
            _ => None,
        }
    }
}

pub mod update {
    use super::read_u32_le;

    pub const BEGIN: u8 = 1;
    pub const DATA: u8 = 2;
    pub const END: u8 = 3;
    pub const CANCEL: u8 = 4;
    pub const STATUS_EVERY_BYTES: usize = 32 * 1024;

    #[derive(Debug, PartialEq)]
    pub enum Packet<'a> {
        Begin { size: u32, crc: u32 },
        Data(&'a [u8]),
        End,
        Cancel,
    }

    pub fn begin(size: u32, crc: u32) -> Vec<u8> {
        let mut packet = vec![BEGIN];
        packet.extend_from_slice(&size.to_le_bytes());
        packet.extend_from_slice(&crc.to_le_bytes());

        packet
    }

    pub fn data(piece: &[u8]) -> Vec<u8> {
        let mut packet = Vec::with_capacity(piece.len() + 1);
        packet.push(DATA);
        packet.extend_from_slice(piece);

        packet
    }

    pub fn parse(packet: &[u8]) -> Option<Packet<'_>> {
        let (&kind, rest) = packet.split_first()?;

        match kind {
            BEGIN => Some(Packet::Begin { size: read_u32_le(rest)?, crc: read_u32_le(rest.get(4..)?)? }),
            DATA => Some(Packet::Data(rest)),
            END => Some(Packet::End),
            CANCEL => Some(Packet::Cancel),
            _ => None,
        }
    }

    #[derive(Debug, PartialEq)]
    pub enum Status {
        Ready,
        Received(u32),
        Done,
        Error(String),
    }

    pub const READY: &str = "ready";
    pub const RECEIVED: &str = "got ";
    pub const DONE: &str = "done";
    pub const ERROR: &str = "error";

    impl Status {
        pub fn text(&self) -> String {
            match self {
                Status::Ready => READY.to_string(),
                Status::Received(bytes) => format!("{RECEIVED}{bytes}"),
                Status::Done => DONE.to_string(),
                Status::Error(reason) => format!("{ERROR} {reason}"),
            }
        }

        pub fn parse(text: &str) -> Option<Status> {
            let text = text.trim();

            if text == READY {
                Some(Status::Ready)
            } else if text == DONE {
                Some(Status::Done)
            } else if let Some(bytes) = text.strip_prefix(RECEIVED) {
                bytes.parse().ok().map(Status::Received)
            } else {
                text.strip_prefix(ERROR).map(|reason| Status::Error(reason.trim().to_string()))
            }
        }
    }
}

pub mod nudge {
    pub const SHOW_SECONDS: u64 = 10;
    pub const MAX_LINES: usize = 3;
    pub const MAX_BYTES: usize = 180;

    pub fn packet(lines: &[&str]) -> Vec<u8> {
        let mut text = lines.iter().map(|line| line.trim()).filter(|line| !line.is_empty()).take(MAX_LINES)
            .collect::<Vec<_>>().join("\n");

        while text.len() > MAX_BYTES {
            text.pop();
        }

        text.into_bytes()
    }

    pub fn parse(packet: &[u8]) -> Vec<String> {
        String::from_utf8_lossy(packet).lines().map(str::trim).filter(|line| !line.is_empty()).take(MAX_LINES)
            .map(str::to_string).collect()
    }
}

pub mod audio {
    use super::read_u32_le;

    pub const SAMPLE_RATE: u32 = 16_000;
    pub const PACKET_SAMPLES: usize = 320;
    pub const HEADER_BYTES: usize = 7;
    pub const PACKET_BYTES: usize = HEADER_BYTES + PACKET_SAMPLES / 2;

    const STEPS: [i32; 89] = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97,
        107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796,
        876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871,
        5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623,
        27086, 29794, 32767,
    ];
    const INDEX_CHANGE: [i32; 8] = [-1, -1, -1, -1, 2, 4, 6, 8];

    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    pub struct Adpcm {
        pub predictor: i16,
        pub index: u8,
    }

    impl Adpcm {
        fn step(&mut self, code: u8) -> i16 {
            let step = STEPS[self.index as usize];
            let mut change = step >> 3;

            if code & 4 != 0 { change += step; }
            if code & 2 != 0 { change += step >> 1; }
            if code & 1 != 0 { change += step >> 2; }

            let predicted = if code & 8 != 0 { self.predictor as i32 - change } else { self.predictor as i32 + change };
            self.predictor = predicted.clamp(i16::MIN as i32, i16::MAX as i32) as i16;
            self.index = (self.index as i32 + INDEX_CHANGE[(code & 7) as usize]).clamp(0, 88) as u8;

            self.predictor
        }

        fn encode_one(&mut self, sample: i16) -> u8 {
            let step = STEPS[self.index as usize];
            let mut difference = sample as i32 - self.predictor as i32;
            let mut code = 0u8;

            if difference < 0 {
                code = 8;
                difference = -difference;
            }

            if difference >= step { code |= 4; difference -= step; }
            if difference >= step >> 1 { code |= 2; difference -= step >> 1; }
            if difference >= step >> 2 { code |= 1; }

            self.step(code);

            code
        }
    }

    pub fn packet(sequence: u32, state: &mut Adpcm, samples: &[i16]) -> Vec<u8> {
        let mut packet = Vec::with_capacity(HEADER_BYTES + samples.len().div_ceil(2));
        packet.extend_from_slice(&sequence.to_le_bytes());
        packet.extend_from_slice(&state.predictor.to_le_bytes());
        packet.push(state.index);

        for pair in samples.chunks(2) {
            let low = state.encode_one(pair[0]);
            let high = pair.get(1).map(|&sample| state.encode_one(sample)).unwrap_or(0);
            packet.push(low | (high << 4));
        }

        packet
    }

    pub fn parse(packet: &[u8]) -> Option<(u32, Vec<i16>)> {
        let sequence = read_u32_le(packet)?;
        let mut state = Adpcm {
            predictor: i16::from_le_bytes(packet.get(4..6)?.try_into().ok()?),
            index: (*packet.get(6)?).min(88),
        };
        let samples = packet[HEADER_BYTES..].iter()
            .flat_map(|&byte| [byte & 0x0F, byte >> 4])
            .map(|code| state.step(code))
            .collect();

        Some((sequence, samples))
    }
}

pub mod auth {
    use super::{Hmac, KeyInit, Mac, Sha256};

    pub const NONCE_BYTES: usize = 16;
    pub const SHORT_PROOF_BYTES: usize = 16;
    pub const PROOF_BYTES: usize = 32;
    pub const GLASSES_LABEL: u8 = b'g';
    pub const PHONE_LABEL: u8 = b'p';

    pub fn proof(token: &str, label: u8, phone_nonce: &[u8], glasses_nonce: &[u8]) -> [u8; PROOF_BYTES] {
        let mut mac = Hmac::<Sha256>::new_from_slice(token.as_bytes()).expect("any key length works");
        mac.update(&[label]);
        mac.update(phone_nonce);
        mac.update(glasses_nonce);

        mac.finalize().into_bytes().into()
    }

    pub fn glasses_challenge_answer(token: &str, phone_nonce: &[u8], glasses_nonce: &[u8]) -> Vec<u8> {
        [glasses_nonce, &proof(token, GLASSES_LABEL, phone_nonce, glasses_nonce)[..SHORT_PROOF_BYTES]].concat()
    }

    pub fn verify_phone_proof(token: &str, phone_nonce: &[u8], glasses_nonce: &[u8], phone_proof: &[u8]) -> bool {
        let expected = proof(token, PHONE_LABEL, phone_nonce, glasses_nonce);

        phone_proof.len() == PROOF_BYTES && expected.iter().zip(phone_proof).fold(0u8, |sum, (ours, theirs)| sum | (ours ^ theirs)) == 0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crc_matches_the_standard_check_value() {
        assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
        assert_eq!(crc32_continue(crc32(b"1234"), b"56789"), 0xCBF4_3926);
    }

    #[test]
    fn frame_packets_survive_a_round_trip() {
        let start = frame::start(70_000, 12, "0123456789abcdef");

        assert_eq!(start.len(), 25);
        assert_eq!(frame::parse(&start), Some(frame::Packet::Start { length: 70_000, number: 12, recording_id: "0123456789abcdef" }));
        assert_eq!(frame::parse(&frame::data(&[9, 8, 7])), Some(frame::Packet::Data(&[9, 8, 7])));
        assert_eq!(frame::parse(&frame::end(0xDEAD_BEEF)), Some(frame::Packet::End { crc: 0xDEAD_BEEF }));
        assert_eq!(frame::parse(&[1, 2, 3]), None);
    }

    #[test]
    fn pieces_fit_the_link() {
        assert_eq!(frame::piece_size(23), 19);
        assert_eq!(frame::piece_size(517), 513);
    }

    #[test]
    fn update_packets_and_statuses_survive_a_round_trip() {
        assert_eq!(update::parse(&update::begin(1_500_000, 7)), Some(update::Packet::Begin { size: 1_500_000, crc: 7 }));
        assert_eq!(update::parse(&[update::CANCEL]), Some(update::Packet::Cancel));

        for status in [update::Status::Ready, update::Status::Received(65_536), update::Status::Done,
                       update::Status::Error("crc mismatch".to_string())] {
            assert_eq!(update::Status::parse(&status.text()), Some(status));
        }
    }

    #[test]
    fn nudges_keep_at_most_three_lines_and_fit_one_write() {
        let packet = nudge::packet(&["You're in the kitchen", " ", "Do the dishes", "a", "b"]);

        assert_eq!(nudge::parse(&packet), vec!["You're in the kitchen", "Do the dishes", "a"]);
        assert!(nudge::packet(&["é".repeat(200).as_str()]).len() <= nudge::MAX_BYTES);
        assert_eq!(nudge::parse(&nudge::packet(&["é".repeat(200).as_str()]))[0].chars().count(), 90);
    }

    #[test]
    fn only_the_right_token_passes_the_handshake() {
        let (phone, glasses) = ([1u8; 16], [2u8; 16]);
        let reply = auth::proof("secret", auth::PHONE_LABEL, &phone, &glasses);

        assert!(auth::verify_phone_proof("secret", &phone, &glasses, &reply));
        assert!(!auth::verify_phone_proof("other", &phone, &glasses, &reply));
        assert!(!auth::verify_phone_proof("secret", &phone, &glasses, &reply[..16]));
        assert_eq!(auth::glasses_challenge_answer("secret", &phone, &glasses).len(), 32);
    }

    #[test]
    fn audio_survives_compression_closely() {
        let wave: Vec<i16> = (0..2 * audio::PACKET_SAMPLES).map(|i| ((i as f64 * 0.07).sin() * 8000.0) as i16).collect();
        let (earlier, samples) = wave.split_at(audio::PACKET_SAMPLES);
        let mut state = audio::Adpcm::default();
        let first = audio::packet(41, &mut state, earlier);
        let second = audio::packet(42, &mut state, samples);

        assert_eq!(first.len(), audio::PACKET_BYTES);

        let (sequence, decoded) = audio::parse(&second).unwrap();
        let worst = samples.iter().zip(&decoded).map(|(a, b)| (*a as i32 - *b as i32).abs()).max().unwrap();

        assert_eq!(sequence, 42);
        assert_eq!(decoded.len(), audio::PACKET_SAMPLES);
        assert!(worst < 800, "worst error {worst}");
    }
}
