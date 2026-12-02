import Foundation

struct SpokenLine: Decodable, Hashable {
    let start: Double
    let end: Double
    let speaker: String?
    let text: String
    var id: Int? = nil
    var personId: Int? = nil
    var lineIds: [Int]? = nil

    var ids: [Int] { lineIds ?? id.map { [$0] } ?? [] }
}

extension Array where Element == SpokenLine {
    var sentences: [SpokenLine] {
        var joined: [SpokenLine] = []

        for line in self {
            let speaker = line.personId == nil ? nil : line.speaker

            if let last = joined.last, !last.text.endsWithSentence, line.start - last.end < 1.5, last.personId == line.personId {
                joined[joined.count - 1] = SpokenLine(start: last.start, end: line.end, speaker: speaker,
                                                      text: "\(last.text) \(line.text)", personId: line.personId,
                                                      lineIds: last.ids + line.ids)
            } else {
                joined.append(SpokenLine(start: line.start, end: line.end, speaker: speaker, text: line.text,
                                         personId: line.personId, lineIds: line.ids))
            }
        }

        return joined
    }
}

private extension String {
    var endsWithSentence: Bool {
        guard let last = trimmingCharacters(in: .whitespaces).last else { return false }

        return ".?!".contains(last)
    }
}

struct SpeakerChoice: Encodable {
    let lineIds: [Int]
    let personId: Int?
}
