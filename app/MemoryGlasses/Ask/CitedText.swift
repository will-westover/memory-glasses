import SwiftUI

struct CitedText: View {
    let text: String
    let sources: [Fact]
    var open: (Fact) -> Void = { _ in }

    var body: some View {
        Text(attributed)
            .lineSpacing(3)
            .tint(.primary)
            .textSelection(.enabled)
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "source", let number = Int(url.host() ?? ""), sources.indices.contains(number - 1) else {
                    return .discarded
                }

                open(sources[number - 1])

                return .handled
            })
    }

    private var attributed: AttributedString {
        var result = AttributedString()
        var rest = Substring(text)

        while let match = rest.firstMatch(of: /\s*\[(\d+)\]/) {
            let before = String(rest[..<match.range.lowerBound])
            let (plain, cited) = CitedText.split(before)

            result += AttributedString(plain)

            if !cited.isEmpty {
                var span = AttributedString(cited)

                if let number = Int(match.1), sources.indices.contains(number - 1) {
                    span.link = URL(string: "source://\(number)")
                    span.underlineStyle = Text.LineStyle(pattern: .dot, color: .secondary)
                }

                result += span
            }

            rest = rest[match.range.upperBound...]
        }

        result += AttributedString(String(rest))

        return result
    }

    static func split(_ text: String) -> (plain: String, cited: String) {
        let ends = [". ", "! ", "? ", "; "]
        var start = ends.compactMap { text.range(of: $0, options: .backwards)?.upperBound }.max() ?? text.startIndex

        while start < text.endIndex, text[start].isWhitespace || text[start].isPunctuation {
            start = text.index(after: start)
        }

        if text[start...].hasPrefix("and ") {
            start = text.index(start, offsetBy: 4)
        }

        return (String(text[..<start]), String(text[start...]))
    }
}
