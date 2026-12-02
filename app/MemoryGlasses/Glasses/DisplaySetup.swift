import SwiftUI

struct DisplaySetup: View {
    @Binding var settings: GlassesSettings
    let save: () async -> Void

    var body: some View {
        Form {
            Section {
                GlassesDisplayPreview(settings: settings, lines: settings.displayPattern ? ["Aa 0123"] : ["Rec 12"])
                    .frame(maxWidth: 220)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }

            Section {
                Toggle("Show focus pattern", isOn: $settings.displayPattern)
            } header: {
                InfoHeader(title: "Focus", text: "Shows fine lines and sample text on the glasses. With your eye where it sits when you wear them, swap the focus spacers until the lines look sharpest.")
            }

            Section {
                slider("Size", value: $settings.displayScale, in: 0.3...1, step: 0.05,
                       shown: "\(percent(settings.displayScale)) of the screen")
                slider("Left and right", value: $settings.displayX, in: -1...1, step: 0.1,
                       shown: offset(settings.displayX, negative: "left", positive: "right"))
                slider("Up and down", value: $settings.displayY, in: -1...1, step: 0.1,
                       shown: offset(settings.displayY, negative: "up", positive: "down"))
            } header: {
                InfoHeader(title: "Size and position", text: "Shrink the box until you can see all four edges, then move it to where the lens shows it clearest. The glasses outline the box for a few seconds after each change.")
            }

            Section {
                Toggle("Large text", isOn: $settings.displayLargeText)
                slider("Brightness", value: $settings.displayBrightness, in: 0.05...1, step: 0.05,
                       shown: percent(settings.displayBrightness))
            } header: {
                InfoHeader(title: "Text", text: "Large text fits fewer words but is easier to read through the lens.")
            }

            Section {
                Toggle("Mirror left to right", isOn: $settings.displayMirror)
                Toggle("Flip upside down", isOn: $settings.displayFlip)
            } header: {
                InfoHeader(title: "Which way round", text: "Turn on mirroring if the display is seen in a mirror or beam-splitter cube, so text reads the right way round.")
            }
        }
        .navigationTitle("Display")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.displayPattern) { Task { await save() } }
        .onChange(of: settings.displayLargeText) { Task { await save() } }
        .onChange(of: settings.displayMirror) { Task { await save() } }
        .onChange(of: settings.displayFlip) { Task { await save() } }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
                        shown: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(shown)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Slider(value: value, in: range, step: step) { editing in
                if !editing { Task { await save() } }
            }
            .accessibilityLabel(title)
        }
    }

    private func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    private func offset(_ value: Double, negative: String, positive: String) -> String {
        let amount = Int((abs(value) * 100).rounded())

        return amount == 0 ? "Centred" : "\(amount)% \(value < 0 ? negative : positive)"
    }
}

struct GlassesDisplayPreview: View {
    let settings: GlassesSettings
    let lines: [String]

    var body: some View {
        GeometryReader { space in
            let width = space.size.width * settings.displayScale
            let height = space.size.height * settings.displayScale
            let x = (space.size.width - width) / 2 * (1 + settings.displayX)
            let y = (space.size.height - height) / 2 * (1 + settings.displayY)

            VStack(alignment: .leading, spacing: 1) {
                ForEach(lines.filter { !$0.isEmpty }, id: \.self) { line in
                    Text(line)
                        .font(.system(size: settings.displayLargeText ? 15 : 9, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
            .foregroundStyle(.white.opacity(0.35 + 0.65 * settings.displayBrightness))
            .frame(width: width, height: height, alignment: .topLeading)
            .overlay {
                if settings.displayScale < 1 || settings.displayPattern {
                    Rectangle().stroke(.white.opacity(0.4), lineWidth: 0.5)
                }
            }
            .offset(x: x, y: y)
        }
        .aspectRatio(2, contentMode: .fit)
        .padding(4)
        .background(.black, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityLabel("What the glasses show: \(lines.joined(separator: ", "))")
    }
}
