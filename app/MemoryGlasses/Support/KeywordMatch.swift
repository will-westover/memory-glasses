import SwiftUI

enum KeywordMatch {
    static let stopWords: Set<String> = [
        "about", "after", "again", "also", "around", "been", "before", "being", "could", "does", "doing", "down",
        "each", "from", "have", "having", "here", "into", "just", "like", "more", "most", "near", "next", "only",
        "other", "over", "record", "recording", "said", "same", "seen", "shows", "some", "than", "that", "their",
        "them", "then", "there", "these", "they", "this", "those", "through", "very", "visible", "were", "what",
        "when", "where", "which", "while", "with", "would", "your", "yours", "today",
    ]

    static func keywords(in text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count >= 4 && !stopWords.contains($0) })
    }

    static func sharedKeywords(source: String, context: String) -> Set<String> {
        keywords(in: source).intersection(keywords(in: context))
    }

    static func sentencesCiting(_ number: Int, in answer: String) -> String {
        let moved = answer.replacing(/([.!?])((?:\s*\[\d+\])+)/) { "\($0.2)\($0.1)" }
        let sentences = moved.split(whereSeparator: { ".!?\n".contains($0) })
        let cited = sentences.filter { $0.contains("[\(number)]") }

        return (cited.isEmpty ? sentences : cited).joined(separator: " ")
    }

    static func emphasize(_ text: String, _ marked: Set<String>) -> AttributedString {
        var result = AttributedString(text)

        guard !marked.isEmpty else { return result }

        var start = text.startIndex

        while start < text.endIndex {
            guard let wordStart = text[start...].firstIndex(where: { $0.isLetter || $0.isNumber }) else { break }

            let wordEnd = text[wordStart...].firstIndex(where: { !$0.isLetter && !$0.isNumber }) ?? text.endIndex

            if marked.contains(text[wordStart..<wordEnd].lowercased()),
               let low = AttributedString.Index(wordStart, within: result),
               let high = AttributedString.Index(wordEnd, within: result) {
                result[low..<high].inlinePresentationIntent = .stronglyEmphasized
                result[low..<high].backgroundColor = Color.yellow.opacity(0.35)
            }

            start = wordEnd
        }

        return result
    }
}
