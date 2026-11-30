import CoreBluetooth
import Foundation

extension GlassesLink {
    func beginHandshake(on peripheral: CBPeripheral, auth: CBCharacteristic?) {
        let token = API.current.token

        if let auth, !token.isEmpty {
            let nonce = Data((0..<GlassesProtocol.nonceBytes).map { _ in UInt8.random(in: .min ... .max) })

            phoneNonce = nonce
            peripheral.writeValue(nonce, for: auth, type: .withResponse)
            peripheral.readValue(for: auth)
        } else {
            isAuthenticated = true
        }
    }

    func completeHandshake(_ value: Data, on peripheral: CBPeripheral, for auth: CBCharacteristic) {
        guard let nonce = phoneNonce else { return }

        phoneNonce = nil

        guard let reply = GlassesPackets.reply(to: value, token: API.current.token, phone: nonce) else {
            updateMessage = "These glasses don't know this server's token"
            return
        }

        peripheral.writeValue(reply, for: auth, type: .withResponse)
        isAuthenticated = true

        if let settings = lastSettings {
            sendSettings(settings, displayText: glassesDisplayText.isEmpty ? nil : glassesDisplayText)
        }
    }
}
