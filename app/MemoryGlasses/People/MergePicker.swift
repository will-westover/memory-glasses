import SwiftUI

struct MergePicker: View {
    let person: Person
    let merge: (Person) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(PeopleStore.self) private var people

    @State private var chosen: Person?

    var body: some View {
        NavigationStack {
            Group {
                if let chosen {
                    VStack(spacing: 24) {
                        HStack(spacing: 20) {
                            side(person)
                            Image(systemName: "equal")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            side(chosen)
                        }

                        Text("Same person?")
                            .font(.headline)

                        Button("Merge") {
                            merge(chosen)
                            dismiss()
                        }
                        .buttonStyle(FilledButton())
                    }
                    .padding()
                } else {
                    List(people.others(than: person)) { other in
                        Button { chosen = other } label: {
                            HStack(spacing: 12) {
                                FaceImage(path: other.face, size: 40)
                                Text(other.label)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(chosen == nil ? "Merge with" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if chosen == nil {
                        Button("Cancel") { dismiss() }
                    } else {
                        Button { chosen = nil } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("Back")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func side(_ someone: Person) -> some View {
        VStack(spacing: 8) {
            FaceImage(path: someone.face, size: 96)

            Text(someone.label)
                .font(.subheadline)
                .lineLimit(1)
        }
        .frame(width: 120)
    }
}
