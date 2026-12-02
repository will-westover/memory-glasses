import SwiftUI

struct PhotoContents: View {
    let frame: Frame

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(frame.summary)
                }

                if !frame.objects.isEmpty {
                    Section("Things") {
                        ForEach(frame.objects, id: \.self) { object in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(object.name)
                                Text(object.location)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if !frame.texts.isEmpty {
                    Section("Text") {
                        ForEach(frame.texts, id: \.self) { seen in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("“\(seen.text)”")
                                Text(seen.surface)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("In this photo")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}
