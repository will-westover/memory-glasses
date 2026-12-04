import Foundation

struct ServerEvent {
    let name: String
    let data: Data
}

struct ServerEvents: AsyncSequence {
    typealias Element = ServerEvent

    let lines: AsyncLineSequence<URLSession.AsyncBytes>

    func makeAsyncIterator() -> Iterator {
        Iterator(lines: lines.makeAsyncIterator())
    }

    struct Iterator: AsyncIteratorProtocol {
        var lines: AsyncLineSequence<URLSession.AsyncBytes>.AsyncIterator
        var name = "message"

        mutating func next() async throws -> ServerEvent? {
            while let line = try await lines.next() {
                if line.hasPrefix("event:") {
                    name = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                    continue
                }

                guard line.hasPrefix("data:") else { continue }

                let event = ServerEvent(name: name, data: Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8))
                name = "message"

                return event
            }

            return nil
        }
    }
}
