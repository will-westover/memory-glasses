import CoreBluetooth
import Foundation
import Observation

enum GlassesLinkState {
    case unsupported
    case off
    case notAllowed
    case looking
    case connecting
    case connected

    var label: String {
        switch self {
        case .unsupported: "Bluetooth isn't available on this device"
        case .off: "Bluetooth is off"
        case .notAllowed: "Bluetooth isn't allowed for this app"
        case .looking: "Looking for the glasses"
        case .connecting: "Connecting to the glasses"
        case .connected: "Connected over Bluetooth"
        }
    }
}

@Observable
final class GlassesLink: NSObject {
    static let shared = GlassesLink()

    static let service = CBUUID(string: GlassesProtocol.serviceUUID)
    static let frameCharacteristicID = CBUUID(string: GlassesProtocol.frameUUID)
    static let settingsCharacteristicID = CBUUID(string: GlassesProtocol.settingsUUID)
    static let ackCharacteristicID = CBUUID(string: GlassesProtocol.ackUUID)
    static let updateCharacteristicID = CBUUID(string: GlassesProtocol.updateUUID)
    static let updateStatusCharacteristicID = CBUUID(string: GlassesProtocol.updateStatusUUID)
    static let versionCharacteristicID = CBUUID(string: GlassesProtocol.versionUUID)
    static let authCharacteristicID = CBUUID(string: GlassesProtocol.authUUID)
    static let nudgeCharacteristicID = CBUUID(string: GlassesProtocol.nudgeUUID)
    static let audioCharacteristicID = CBUUID(string: GlassesProtocol.audioUUID)
    static let maxUnconfirmedBytes = GlassesProtocol.updateStep
    static let updateStallTimeout = 45.0

    static let savedPeripheralDefaultsKey = "glassesPeripheral"
    static let restoreIdentifier = "memory-glasses-link"
    static let recordingsToEndKey = "glassesRecordingsToEnd"

    var state = GlassesLinkState.looking
    var recording: String?
    var photosSent = 0
    var photosWaiting = 0
    var lastUpload: Date?
    var glassesDisplayText = ""
    var glassesVersion: String?
    var availableUpdate: FirmwareRelease?
    var updateProgress: Double?
    var updateMessage: String?

    var canUpdate: Bool {
        state == .connected && isAuthenticated && availableUpdate != nil && firmwareTransfer == nil
    }

    var central: CBCentralManager?
    var peripheral: CBPeripheral?
    var settingsCharacteristic: CBCharacteristic?
    var ackCharacteristic: CBCharacteristic?
    var updateCharacteristic: CBCharacteristic?
    var nudgeCharacteristic: CBCharacteristic?
    var lookingAtPhoto = false
    var firmwareTransfer: (image: Data, bytesSent: Int, bytesConfirmed: Int, version: String, endSent: Bool)?
    var lastUpdateReplyAt = Date()
    var isAuthenticated = false
    var phoneNonce: Data?
    var versionAfterRestart: String?
    var partialFrame: (length: Int, number: UInt32, recording: String, data: Data)?
    var lastSettings: GlassesSettings?
    let uploader = FrameUploader()
    var isCheckingForUpdate = false
    var versionNotToRetry: String?

    var recordingsToEnd: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.recordingsToEndKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: Self.recordingsToEndKey) }
    }

    override private init() {
        super.init()
    }

    func start() {
        guard central == nil else { return }

        central = CBCentralManager(delegate: self, queue: nil,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier])

        Task { @MainActor in
            while true {
                try? await Task.sleep(for: .seconds(600))
                await self.checkForUpdate()
            }
        }

        Task { @MainActor in
            while true {
                if await self.uploader.waiting() > 0 || self.recording != nil || GlassesAudio.shared.waiting() > 0 {
                    await self.uploadQueuedFrames()
                }

                await self.reportEndedRecordings()

                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func findGlasses() {
        guard let central, central.state == .poweredOn else { return }

        if let peripheral, peripheral.state == .connected {
            state = .connected
            return
        }

        if let saved = UserDefaults.standard.string(forKey: Self.savedPeripheralDefaultsKey), let id = UUID(uuidString: saved),
           let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(known)
        } else if let attached = central.retrieveConnectedPeripherals(withServices: [Self.service]).first {
            connect(attached)
        }

        state = peripheral == nil ? .looking : .connecting
        central.scanForPeripherals(withServices: [Self.service])
    }

    func connect(_ found: CBPeripheral) {
        peripheral = found
        found.delegate = self
        central?.connect(found)
        UserDefaults.standard.set(found.identifier.uuidString, forKey: Self.savedPeripheralDefaultsKey)
    }
}
