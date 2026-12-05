import Foundation

extension GlassesLink {
    @MainActor
    func look(at photo: String) {
        guard !lookingAtPhoto else { return }

        lookingAtPhoto = true

        Task { @MainActor in
            defer { lookingAtPhoto = false }

            guard let lines = try? await API.current.look(at: photo), !lines.isEmpty else { return }

            showNudge(lines)
        }
    }

    func showNudge(_ lines: [String]) {
        guard let peripheral, let nudgeCharacteristic, peripheral.state == .connected, isAuthenticated else { return }

        peripheral.writeValue(GlassesPackets.nudge(lines), for: nudgeCharacteristic, type: .withResponse)
    }
}
