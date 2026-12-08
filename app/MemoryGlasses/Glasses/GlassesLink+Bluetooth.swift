import CoreBluetooth
import Foundation

extension GlassesLink: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            findGlasses()
        case .poweredOff:
            state = .off
        case .unauthorized:
            state = .notAllowed
        case .unsupported:
            state = .unsupported
        default:
            state = .looking
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first else { return }

        peripheral = restored
        restored.delegate = self

        if restored.state == .connected {
            state = .connected
            restored.discoverServices([Self.service])
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard peripheral == nil || peripheral?.state == .disconnected else { return }

        state = .connecting
        connect(found)
    }

    func centralManager(_ central: CBCentralManager, didConnect connected: CBPeripheral) {
        central.stopScan()
        state = .connected
        connected.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect failed: CBPeripheral, error: Error?) {
        state = .looking
        central.connect(failed)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral gone: CBPeripheral, error: Error?) {
        state = .looking
        settingsCharacteristic = nil
        ackCharacteristic = nil
        updateCharacteristic = nil
        nudgeCharacteristic = nil
        partialFrame = nil
        isAuthenticated = false
        phoneNonce = nil

        if firmwareTransfer != nil {
            firmwareTransfer = nil
            updateProgress = nil
            updateMessage = "The glasses disconnected during the update"
        }
        central.connect(gone)
        central.scanForPeripherals(withServices: [Self.service])

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))

            if self.state != .connected {
                self.finishRecording()
            }
        }
    }
}

extension GlassesLink: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else { return }

        peripheral.discoverCharacteristics([Self.frameCharacteristicID, Self.settingsCharacteristicID, Self.ackCharacteristicID,
                                            Self.updateCharacteristicID, Self.updateStatusCharacteristicID,
                                            Self.versionCharacteristicID, Self.authCharacteristicID,
                                            Self.nudgeCharacteristicID, Self.audioCharacteristicID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case Self.frameCharacteristicID, Self.audioCharacteristicID:
                peripheral.setNotifyValue(true, for: characteristic)
            case Self.settingsCharacteristicID:
                settingsCharacteristic = characteristic
            case Self.ackCharacteristicID:
                ackCharacteristic = characteristic
            case Self.updateCharacteristicID:
                updateCharacteristic = characteristic
            case Self.nudgeCharacteristicID:
                nudgeCharacteristic = characteristic
            case Self.updateStatusCharacteristicID:
                peripheral.setNotifyValue(true, for: characteristic)
            case Self.versionCharacteristicID:
                peripheral.readValue(for: characteristic)
            default:
                break
            }
        }

        beginHandshake(on: peripheral, auth: service.characteristics?.first { $0.uuid == Self.authCharacteristicID })

        Task { @MainActor in
            if let settings = try? await API.current.settings() {
                self.lastSettings = settings
                self.sendSettings(settings, displayText: self.glassesDisplayText.isEmpty ? nil : self.glassesDisplayText)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value else { return }

        switch characteristic.uuid {
        case Self.frameCharacteristicID:
            handleFramePacket(value)
        case Self.audioCharacteristicID where isAuthenticated && firmwareTransfer == nil:
            MainActor.assumeIsolated { GlassesAudio.shared.receive(value, recording: recording) }
        case Self.updateStatusCharacteristicID:
            handleUpdateStatus(String(decoding: value, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        case Self.versionCharacteristicID:
            versionArrived(String(decoding: value, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        case Self.authCharacteristicID:
            completeHandshake(value, on: peripheral, for: characteristic)
        default:
            break
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        sendNextFirmwareChunks()
    }
}
