import Foundation

struct ChatSummary: Decodable, Identifiable {
    let id: UUID
    let updatedAt: Date
    let title: String?
    let preview: String

    var label: String { title ?? preview }
}

struct ChatGroup: Identifiable {
    let title: String
    let chats: [ChatSummary]

    var id: String { title }
}

struct ChatDetail: Decodable {
    let id: UUID
    let turns: [Turn]
}

struct Turn: Decodable, Identifiable {
    let id: UUID
    let question: String
    var answer: Answer?
    var problem: String?
    var steps: [LiveStep] = []
    var streamed = ""

    enum CodingKeys: String, CodingKey {
        case id, question, answer, problem
    }

    init(question: String) {
        id = UUID()
        self.question = question
    }
}

struct LiveStep: Decodable, Identifiable {
    let id = UUID()
    let kind: String
    let text: String
    let images: [String]

    enum CodingKeys: String, CodingKey {
        case kind, text, images
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? ""
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        images = try container.decodeIfPresent([String].self, forKey: .images) ?? []
    }
}

struct ChatQuestion: Encodable {
    let question: String
    var frameId: Int? = nil
}

struct FrameContext: Hashable {
    let id: Int
    let image: String?
    let at: Date
    let summary: String
}

extension FrameContext: Identifiable {
    init(_ frame: Frame) {
        self.init(id: frame.id, image: frame.image, at: frame.at, summary: frame.summary)
    }
}

struct Suggestions: Decodable {
    let questions: [String]
}

struct StreamText: Decodable {
    let text: String
}

struct StreamProblem: Decodable {
    let message: String
}
