import SwiftUI

struct TrailPill: View {
    @Environment(Router.self) private var router

    var body: some View {
        if let trail = router.trail {
            HStack(spacing: 10) {
                Button {
                    trail.fromSearch ? router.clearTrail() : router.backToChat()
                } label: {
                    Label(trail.fromSearch ? "Done" : "Back to chat",
                          systemImage: trail.fromSearch ? "xmark" : "chevron.left")
                        .font(.subheadline.weight(.semibold))
                }

                Spacer()

                if trail.sources.count > 1 {
                    Button { router.stepSource(by: -1) } label: { Image(systemName: "chevron.left") }
                        .disabled(trail.index == 0)
                        .accessibilityLabel("Previous source")

                    Text("\(trail.fromSearch ? "Result" : "Source") \(trail.index + 1) of \(trail.sources.count)")
                        .font(.subheadline.monospacedDigit())

                    Button { router.stepSource(by: 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(trail.index == trail.sources.count - 1)
                        .accessibilityLabel("Next source")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
        }
    }
}
