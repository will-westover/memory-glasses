import Foundation

struct GlassesSettings: Codable, Equatable {
    static let maxFramesPerMinute = 60.0

    var framesPerMinute = 30.0
    var displayScale = 1.0
    var displayX = 0.0
    var displayY = 0.0
    var displayBrightness = 1.0
    var displayLargeText = false
    var displayMirror = false
    var displayFlip = false
    var displayPattern = false
    var recording = true
}

extension GlassesSettings {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let base = GlassesSettings()

        func read<Value: Decodable>(_ key: CodingKeys, _ fallback: Value) -> Value {
            (try? container.decodeIfPresent(Value.self, forKey: key)) ?? fallback
        }

        framesPerMinute = read(.framesPerMinute, base.framesPerMinute)
        displayScale = read(.displayScale, base.displayScale)
        displayX = read(.displayX, base.displayX)
        displayY = read(.displayY, base.displayY)
        displayBrightness = read(.displayBrightness, base.displayBrightness)
        displayLargeText = read(.displayLargeText, base.displayLargeText)
        displayMirror = read(.displayMirror, base.displayMirror)
        displayFlip = read(.displayFlip, base.displayFlip)
        displayPattern = read(.displayPattern, base.displayPattern)
        recording = read(.recording, base.recording)
    }
}

struct GlassesStatus: Decodable {
    let sending: Bool
    let photos: Int
    let processing: Int
}
