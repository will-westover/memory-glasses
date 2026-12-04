import Foundation
import Observation

@MainActor
@Observable
final class ChatStore {
    private(set) var summaries: [ChatSummary] = []
    private(set) var turns: [UUID: [Turn]] = [:]
    private(set) var frameContexts: [UUID: FrameContext] = [:]
    private(set) var problem: String?
    private(set) var loaded = false
    private var more = false
    private var loadingMore = false
    private var query = ""

    func refresh() async {
        await search(query)
    }

    func search(_ text: String) async {
        query = text.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            summaries = try await API.current.chats(matching: query)
            more = !summaries.isEmpty
            problem = nil
        } catch {
            problem = error.localizedDescription
        }

        loaded = true
    }

    func loadMore() async {
        guard more, !loadingMore, let oldest = summaries.last?.updatedAt else { return }

        loadingMore = true
        defer { loadingMore = false }

        guard let next = try? await API.current.chats(matching: query, before: oldest.addingTimeInterval(1)) else { return }

        let fresh = next.filter { found in !summaries.contains { $0.id == found.id } }
        summaries += fresh
        more = !fresh.isEmpty
    }

    func load(_ id: UUID) async {
        do {
            let detail = try await API.current.chat(id)
            let local = (turns[id] ?? []).filter { turn in !detail.turns.contains { $0.id == turn.id } }
            turns[id] = detail.turns + local
        } catch {
            problem = error.localizedDescription
        }
    }

    func start(about frame: FrameContext? = nil) async -> UUID? {
        do {
            let detail = try await API.current.startChat()
            turns[detail.id] = []
            frameContexts[detail.id] = frame

            return detail.id
        } catch {
            problem = error.localizedDescription

            return nil
        }
    }

    func title(of id: UUID) -> String? {
        summaries.first { $0.id == id }?.title ?? turns[id]?.first?.question
    }

    func ask(_ question: String, in id: UUID) async {
        let pending = Turn(question: question)
        turns[id, default: []].append(pending)

        let body = ChatQuestion(question: question, frameId: frameContexts[id]?.id)

        do {
            let answered = try await stream(body, in: id, turn: pending.id)
            updateTurn(pending.id, in: id) { $0 = answered }
        } catch {
            let dropped = !(error is APIError) && (error as? StreamFailure)?.dropped != false
            let saved = dropped ? await savedTurn(in: id) : nil

            updateTurn(pending.id, in: id) { turn in
                if let saved { turn = saved } else { turn.problem = error.localizedDescription }
            }
        }

        await refresh()
    }

    private func savedTurn(in id: UUID) async -> Turn? {
        for wait in [0, 3, 10] {
            try? await Task.sleep(for: .seconds(wait))

            let known = Set((turns[id] ?? []).map(\.id))

            if let detail = try? await API.current.chat(id),
               let found = detail.turns.last(where: { !known.contains($0.id) }) {
                return found
            }
        }

        return nil
    }

    private func stream(_ body: ChatQuestion, in id: UUID, turn: UUID) async throws -> Turn {
        for try await event in try await API.current.askStream(body, in: id) {
            switch event.name {
            case "step":
                if let step = try? API.decoder.decode(LiveStep.self, from: event.data) {
                    updateTurn(turn, in: id) { $0.steps.append(step) }
                }
            case "delta":
                if let delta = try? API.decoder.decode(StreamText.self, from: event.data) {
                    updateTurn(turn, in: id) { $0.streamed += delta.text }
                }
            case "done":
                return try API.decoder.decode(Turn.self, from: event.data)
            case "error":
                let problem = (try? API.decoder.decode(StreamProblem.self, from: event.data))?.message
                throw StreamFailure(message: problem ?? "The answer stopped partway.", dropped: false)
            default:
                break
            }
        }

        throw StreamFailure(message: "The answer stopped partway.", dropped: true)
    }

    func delete(_ ids: [UUID]) async {
        for id in ids {
            try? await API.current.deleteChat(id)
            turns[id] = nil
            frameContexts[id] = nil
        }

        await refresh()
    }

    func groups() -> [ChatGroup] {
        let calendar = Calendar.current
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: .now) ?? .now

        let buckets: [(String, (ChatSummary) -> Bool)] = [
            ("Today", { calendar.isDateInToday($0.updatedAt) }),
            ("Yesterday", { calendar.isDateInYesterday($0.updatedAt) }),
            ("Previous 7 days", { $0.updatedAt > weekAgo }),
            ("Older", { _ in true }),
        ]

        var remaining = summaries
        var groups: [ChatGroup] = []

        for (title, belongs) in buckets {
            let members = remaining.filter(belongs)
            remaining.removeAll(where: belongs)

            if !members.isEmpty {
                groups.append(ChatGroup(title: title, chats: members))
            }
        }

        return groups
    }

    private func updateTurn(_ turnID: UUID, in id: UUID, change: (inout Turn) -> Void) {
        guard let index = turns[id]?.firstIndex(where: { $0.id == turnID }) else { return }

        change(&turns[id]![index])
    }
}

struct StreamFailure: LocalizedError {
    let message: String
    let dropped: Bool

    var errorDescription: String? { message }
}
