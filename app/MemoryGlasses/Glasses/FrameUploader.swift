import Foundation

struct FlushResult {
    let sent: Int
    let waiting: Int
    let settings: GlassesSettings?
    var freshPhoto: String? = nil
    var busy = false
}

private struct PresignedFrameUpload: Decodable {
    let uploadUrl: String?
    let uploadName: String?
}

private struct FrameReply: Decodable {
    let photo: String?
}

actor FrameUploader {
    private static let spaceToLeaveFree: Int64 = 500 << 20
    private static let longestWait = 60.0
    private static let parkedSeconds = 7.0 * 24 * 3600
    private static let freshSeconds = 30.0

    private let folder: URL
    private let parked: URL
    private var failures = 0
    private var retryAfter = Date.distantPast
    private var presignedUploads: [String: (url: URL, name: String)] = [:]
    private var fileSequence = 0
    private var flushing = false
    private var known: [URL]?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("glasses-queue", isDirectory: true)
        parked = folder.appendingPathComponent("parked", isDirectory: true)
        try? FileManager.default.createDirectory(at: parked, withIntermediateDirectories: true)
    }

    func enqueue(_ frame: ReceivedFrame) -> Bool {
        guard freeSpace() >= Self.spaceToLeaveFree else { return false }

        fileSequence += 1
        let name = String(format: "%.3f-%06d-%@-%u.jpg", Date().timeIntervalSince1970, fileSequence, frame.recording, frame.number)

        let file = folder.appendingPathComponent(name)

        do {
            try frame.jpeg.write(to: file)
        } catch {
            return false
        }

        if known != nil { known?.append(file) }

        return true
    }

    private func freeSpace() -> Int64 {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])

        return values?.volumeAvailableCapacityForImportantUsage ?? .max
    }

    func waiting() -> Int {
        queued().count
    }

    func waiting(for recording: String) -> Int {
        queued().filter { Self.recording(of: $0) == recording }.count
    }

    func flush() async -> FlushResult {
        guard !flushing, Date() >= retryAfter else { return FlushResult(sent: 0, waiting: queued().count, settings: nil, busy: true) }

        flushing = true
        defer { flushing = false }

        removeOldParked()

        var sent = 0
        var settings: GlassesSettings?
        var freshPhoto: String?

        while let file = queued().first {
            guard let recording = Self.recording(of: file), let jpeg = try? Data(contentsOf: file) else {
                try? FileManager.default.removeItem(at: file)
                dropFirst(file)
                continue
            }

            do {
                let taken = Self.taken(of: file)
                let reply = try await upload(jpeg, recording: recording, taken: taken)

                if let fresh = self.settings(from: reply, for: recording) {
                    settings = fresh
                }

                if let taken, Date().timeIntervalSince1970 - taken < Self.freshSeconds {
                    freshPhoto = (try? API.decoder.decode(FrameReply.self, from: reply))?.photo ?? freshPhoto
                }

                sent += 1
                failures = 0
            } catch let error as APIError where error.isRefusal {
                try? FileManager.default.moveItem(at: file, to: parked.appendingPathComponent(file.lastPathComponent))
                dropFirst(file)
                continue
            } catch {
                failures += 1
                retryAfter = Date().addingTimeInterval(min(Self.longestWait, pow(2, Double(failures))))
                break
            }

            try? FileManager.default.removeItem(at: file)
            dropFirst(file)
        }

        return FlushResult(sent: sent, waiting: queued().count, settings: settings, freshPhoto: freshPhoto)
    }

    private func dropFirst(_ file: URL) {
        if known?.first == file { known?.removeFirst() }
    }

    private func removeOldParked() {
        let files = (try? FileManager.default.contentsOfDirectory(at: parked, includingPropertiesForKeys: nil)) ?? []
        let cutoff = Date().timeIntervalSince1970 - Self.parkedSeconds

        for file in files where (Self.taken(of: file) ?? 0) < cutoff {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func queued() -> [URL] {
        if let known { return known }

        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let sorted = files.filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        known = sorted

        return sorted
    }

    private static func recording(of file: URL) -> String? {
        let parts = file.deletingPathExtension().lastPathComponent.split(separator: "-")

        return parts.count >= 4 ? parts[2..<(parts.count - 1)].joined(separator: "-") : nil
    }

    private static func taken(of file: URL) -> Double? {
        file.lastPathComponent.split(separator: "-").first.flatMap { Double($0) }
    }

    private func upload(_ jpeg: Data, recording: String, taken: Double?) async throws -> Data {
        let api = API.current

        if presignedUploads[recording] == nil {
            storePresignedUpload(from: try await api.data(for: withRecordingHeader(api.request("/settings"), recording)), for: recording)
        }

        if let slot = presignedUploads[recording] {
            if try await !put(jpeg, to: slot.url) {
                presignedUploads[recording] = nil
                storePresignedUpload(from: try await api.data(for: withRecordingHeader(api.request("/settings"), recording)), for: recording)

                guard let fresh = presignedUploads[recording], try await put(jpeg, to: fresh.url) else { throw APIError.status(0) }
            }

            var notify = withRecordingHeader(try api.request("/glasses/frames", method: "POST"), recording)
            notify.setValue(presignedUploads[recording]?.name, forHTTPHeaderField: "X-Uploaded")
            notify.setValue(taken.map { String($0) }, forHTTPHeaderField: "X-Taken")
            presignedUploads[recording] = nil

            return try await api.data(for: notify)
        }

        var direct = withRecordingHeader(try api.request("/glasses/frames", method: "POST"), recording)
        direct.httpBody = jpeg
        direct.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        direct.setValue(taken.map { String($0) }, forHTTPHeaderField: "X-Taken")

        return try await api.data(for: direct)
    }

    private func withRecordingHeader(_ request: URLRequest, _ recording: String) -> URLRequest {
        var request = request
        request.setValue(recording, forHTTPHeaderField: "X-Recording")

        return request
    }

    private func put(_ jpeg: Data, to url: URL) async throws -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.httpBody = jpeg
        request.timeoutInterval = 30

        let (_, response) = try await URLSession.shared.data(for: request)

        return (try? API.check(response)) != nil
    }

    private func storePresignedUpload(from reply: Data, for recording: String) {
        guard let slot = try? API.decoder.decode(PresignedFrameUpload.self, from: reply),
              let link = slot.uploadUrl, let url = URL(string: link), let name = slot.uploadName else { return }

        presignedUploads[recording] = (url, name)
    }

    private func settings(from reply: Data, for recording: String) -> GlassesSettings? {
        storePresignedUpload(from: reply, for: recording)

        return try? API.decoder.decode(GlassesSettings.self, from: reply)
    }
}
