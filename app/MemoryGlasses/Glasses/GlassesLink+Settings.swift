import Foundation

extension GlassesLink {
    func applySettings(_ settings: GlassesSettings) {
        lastSettings = settings
        sendSettings(settings, displayText: glassesDisplayText.isEmpty ? nil : glassesDisplayText)

        if !settings.recording {
            finishRecording()
        }
    }

    func sendSettings(_ settings: GlassesSettings, displayText: String?) {
        guard let peripheral, let settingsCharacteristic, peripheral.state == .connected,
              let encoded = try? API.encoder.encode(settings),
              var values = (try? JSONSerialization.jsonObject(with: encoded)) as? [String: Any] else { return }

        if let displayText {
            values["status"] = displayText
        }

        guard let data = try? JSONSerialization.data(withJSONObject: values) else { return }

        peripheral.writeValue(data, for: settingsCharacteristic, type: .withResponse)
    }
}
