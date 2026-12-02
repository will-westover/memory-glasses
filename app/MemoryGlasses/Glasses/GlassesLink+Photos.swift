import Foundation

struct ReceivedFrame {
    let recording: String
    let number: UInt32
    let jpeg: Data
}

private struct RecordingEnded: Decodable {
    let ended: [String]
}

extension GlassesLink {
    func handleFramePacket(_ value: Data) {
        guard isAuthenticated, firmwareTransfer == nil else { return }

        switch FramePacket(value) {
        case .start(let length, let number, let name):
            partialFrame = (length, number, name, Data(capacity: length))
        case .data(let piece):
            partialFrame?.data.append(piece)
        case .end(let crc):
            completeFrame(expectedCRC: crc)
        case nil:
            break
        }
    }

    func completeFrame(expectedCRC: UInt32) {
        guard let frame = partialFrame else { return }

        partialFrame = nil

        guard frame.data.count == frame.length, CRC32.of(frame.data) == expectedCRC else {
            return
        }

        let previous = recording

        if frame.recording != recording {
            recording = frame.recording
            photosSent = 0
        }

        let received = ReceivedFrame(recording: frame.recording, number: frame.number, jpeg: frame.data)

        Task { @MainActor in
            if previous != received.recording {
                if let previous { LocationTrail.shared.stop(for: previous) }
                LocationTrail.shared.start(for: received.recording)
            }

            guard await self.uploader.enqueue(received) else { return }

            self.acknowledge(received.number)
            await self.uploadQueuedFrames()
        }
    }

    @MainActor
    func uploadQueuedFrames() async {
        let flush = await uploader.flush()

        guard !flush.busy else { return }

        photosWaiting = flush.waiting

        if let settings = flush.settings {
            lastSettings = settings
        }

        photosSent += flush.sent

        if flush.sent > 0 {
            lastUpload = Date()
        }

        glassesDisplayText = flush.waiting == 0 ? "Rec \(photosSent)" : (flush.sent > 0 ? "Sending…" : "Phone offline")

        if let settings = lastSettings {
            sendSettings(settings, displayText: glassesDisplayText)
        }

        await LocationTrail.shared.send()
    }

    func acknowledge(_ number: UInt32) {
        guard let peripheral, let ackCharacteristic, peripheral.state == .connected else { return }

        peripheral.writeValue(GlassesPackets.ack(number), for: ackCharacteristic, type: .withoutResponse)
    }

    func finishRecording() {
        guard let id = recording else { return }

        recordingsToEnd.insert(id)
        recording = nil

        Task { @MainActor in
            await self.uploadQueuedFrames()
            await self.reportEndedRecordings()
            LocationTrail.shared.stop(for: id)
        }
    }

    @MainActor
    func reportEndedRecordings() async {
        for id in recordingsToEnd where await uploader.waiting(for: id) == 0 {
            do {
                let _: RecordingEnded = try await API.current.send("/glasses/recordings/\(id)/end", method: "POST",
                                                                   body: [String: String]())
                recordingsToEnd.remove(id)
            } catch let error as APIError where error.isRefusal {
                recordingsToEnd.remove(id)
            } catch {}
        }
    }
}
