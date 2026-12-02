import SwiftUI

struct PlaceholderRows: View {
    var count = 6
    var image = true

    var body: some View {
        List(0..<count, id: \.self) { _ in
            HStack(spacing: 14) {
                if image {
                    RoundedRectangle(cornerRadius: Theme.mediumRadius, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                        .frame(width: 56, height: 56)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("A recording from earlier today")
                        .font(.body.weight(.medium))

                    Text("Home · 2 min")
                        .font(.subheadline)
                }
            }
            .padding(.vertical, 4)
            .redacted(reason: .placeholder)
            .overlay { Shimmer() }
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollDisabled(true)
        .accessibilityLabel("Loading")
    }
}
