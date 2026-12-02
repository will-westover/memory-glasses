import SwiftUI

struct ActivitySummary: View {
    let activity: Activity

    var body: some View {
        Text(highlighted)
            .font(.body)
            .lineSpacing(3)
            .id(activity.id)
            .transition(.opacity)
    }

    private var highlighted: AttributedString {
        var text = AttributedString(activity.summary)

        if let highlight = activity.highlight, !highlight.isEmpty, let range = text.range(of: highlight) {
            text[range].backgroundColor = Color.blue.opacity(0.22)
        }

        return text
    }
}
