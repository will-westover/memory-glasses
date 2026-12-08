import CryptoKit
import Foundation

enum FramePacket: Equatable {
    case start(length: Int, number: UInt32, recording: String)
    case data(Data)
    case end(crc: UInt32)

    init?(_ packet: Data) {
        guard let kind = packet.first else { return nil }

        let rest = packet.dropFirst()

        switch kind {
        case GlassesProtocol.frameStart where rest.count >= 8:
            let name = String(decoding: rest.dropFirst(8).prefix(GlassesProtocol.recordingBytes), as: UTF8.self)
                .trimmingCharacters(in: .controlCharacters.union(.whitespaces))
            self = .start(length: Int(rest.uint32(at: 0)), number: rest.uint32(at: 4), recording: name)
        case GlassesProtocol.frameData:
            self = .data(Data(rest))
        case GlassesProtocol.frameEnd where rest.count >= 4:
            self = .end(crc: rest.uint32(at: 0))
        default:
            return nil
        }
    }
}

struct AudioPacket {
    private static let steps: [Int32] = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97,
        107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796,
        876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871,
        5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623,
        27086, 29794, 32767,
    ]
    private static let indexChange: [Int32] = [-1, -1, -1, -1, 2, 4, 6, 8]

    let sequence: UInt32
    let samples: [Int16]

    init?(_ packet: Data) {
        let bytes = [UInt8](packet)

        guard bytes.count >= GlassesProtocol.audioHeaderBytes else { return nil }

        sequence = Data(bytes).uint32(at: 0)
        var predictor = Int32(Int16(bitPattern: UInt16(bytes[4]) | UInt16(bytes[5]) << 8))
        var index = Int32(min(bytes[6], 88))
        var samples: [Int16] = []
        samples.reserveCapacity((bytes.count - GlassesProtocol.audioHeaderBytes) * 2)

        for byte in bytes[GlassesProtocol.audioHeaderBytes...] {
            for code in [Int32(byte & 0x0F), Int32(byte >> 4)] {
                let step = Self.steps[Int(index)]
                var change = step >> 3

                if code & 4 != 0 { change += step }
                if code & 2 != 0 { change += step >> 1 }
                if code & 1 != 0 { change += step >> 2 }

                predictor = min(Int32(Int16.max), max(Int32(Int16.min), code & 8 != 0 ? predictor - change : predictor + change))
                index = min(88, max(0, index + Self.indexChange[Int(code & 7)]))
                samples.append(Int16(predictor))
            }
        }

        self.samples = samples
    }
}

enum UpdateStatus: Equatable {
    case ready
    case got(Int)
    case done
    case error(String)

    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if text == GlassesProtocol.statusReady {
            self = .ready
        } else if text == GlassesProtocol.statusDone {
            self = .done
        } else if text.hasPrefix(GlassesProtocol.statusGot), let bytes = Int(text.dropFirst(GlassesProtocol.statusGot.count)) {
            self = .got(bytes)
        } else if text.hasPrefix(GlassesProtocol.statusError) {
            self = .error(text.dropFirst(GlassesProtocol.statusError.count).trimmingCharacters(in: .whitespaces))
        } else {
            return nil
        }
    }
}

enum GlassesPackets {
    static func ack(_ number: UInt32) -> Data {
        number.littleBytes
    }

    static func updateBegin(size: Int, crc: UInt32) -> Data {
        Data([GlassesProtocol.updateBegin]) + UInt32(size).littleBytes + crc.littleBytes
    }

    static func updateData(_ piece: Data) -> Data {
        Data([GlassesProtocol.updateData]) + piece
    }

    static func nudge(_ lines: [String]) -> Data {
        var text = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .prefix(GlassesProtocol.nudgeLines).joined(separator: "\n")

        while text.utf8.count > GlassesProtocol.nudgeBytes {
            text.removeLast()
        }

        return Data(text.utf8)
    }

    static let updateEnd = Data([GlassesProtocol.updateEnd])
    static let updateCancel = Data([GlassesProtocol.updateCancel])

    static func proof(token: String, label: UInt8, phone: Data, glasses: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data([label]) + phone + glasses,
                                             using: SymmetricKey(data: Data(token.utf8))))
    }

    static func reply(to answer: Data, token: String, phone: Data) -> Data? {
        guard answer.count == GlassesProtocol.nonceBytes + GlassesProtocol.shortProofBytes else { return nil }

        let glasses = Data(answer.prefix(GlassesProtocol.nonceBytes))
        let expected = proof(token: token, label: GlassesProtocol.glassesLabel, phone: phone, glasses: glasses)

        guard Data(answer.suffix(GlassesProtocol.shortProofBytes)) == expected.prefix(GlassesProtocol.shortProofBytes) else {
            return nil
        }

        return proof(token: token, label: GlassesProtocol.phoneLabel, phone: phone, glasses: glasses)
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    static func of(_ data: Data) -> UInt32 {
        ~data.reduce(UInt32.max) { crc, byte in table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
    }
}

extension UInt32 {
    var littleBytes: Data {
        var value = littleEndian

        return Data(bytes: &value, count: 4)
    }
}

extension Data {
    func uint32(at offset: Int) -> UInt32 {
        let start = index(startIndex, offsetBy: offset)

        return self[start..<index(start, offsetBy: 4)].enumerated().reduce(UInt32(0)) { value, pair in
            value | UInt32(pair.element) << (8 * UInt32(pair.offset))
        }
    }
}
