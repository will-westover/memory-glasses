import SwiftUI

struct PersonView: View {
    let person: Person
    let others: [Person]

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var savedName: String?
    @State private var status: String?
    @State private var detail: PersonDetail?
    @State private var merging = false
    @State private var confirmingForget = false
    @State private var asking = false
    @State private var working = false
    @FocusState private var editingName: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                header

                if let photos = detail?.photos, !photos.isEmpty {
                    PersonPhotoStrip(photos: photos)
                }

                if let recordings = detail?.recordings, !recordings.isEmpty {
                    PersonRecordings(recordings: recordings)
                }

                Button { asking = true } label: {
                    Label(isMe ? "Ask about me" : "Ask about \(shownName)", systemImage: "bubble.left")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .overlay(Capsule().stroke(Color(.separator)))
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !others.isEmpty {
                        Button { merging = true } label: { Label("Merge with…", systemImage: "person.2") }
                    }

                    Button(role: .destructive) { confirmingForget = true } label: {
                        Label("Forget this person", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .disabled(working)
                .accessibilityLabel("More")
            }
        }
        .onAppear { if savedName == nil { name = person.name ?? ""; savedName = name } }
        .task { await load() }
        .onChange(of: editingName) { _, editing in if !editing { Task { await save() } } }
        .sheet(isPresented: $merging) {
            MergePicker(person: person, others: others) { other in Task { await merge(into: other) } }
        }
        .sheet(isPresented: $asking) {
            PersonChat(question: isMe ? "What have I been doing lately?" : "What do I know about \(shownName)?")
        }
        .confirmationDialog("Forget \(shownName)?", isPresented: $confirmingForget, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { Task { await forget() } }
        } message: {
            Text("Their photos stay. This can't be undone.")
        }
    }

    private var isMe: Bool {
        name.trimmingCharacters(in: .whitespaces).lowercased() == "me"
    }

    private var shownName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)

        return trimmed.isEmpty ? "this person" : trimmed
    }

    private var header: some View {
        VStack(spacing: 10) {
            FaceImage(path: person.face, size: 132)

            TextField("Add a name", text: $name)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .focused($editingName)
                .padding(.horizontal)

            Text(status ?? "\(seenCount(person.faces)) · last \(whenLast(person.lastSeen))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func load() async {
        do {
            detail = try await API.current.get("/people/\(person.id)")
        } catch {
            status = error.localizedDescription
        }
    }

    private func save() async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)

        guard trimmed != savedName else { return }

        do {
            let _: EmptyReply = try await API.current.send("/people/\(person.id)", method: "PUT",
                                                   body: NameUpdate(name: trimmed.isEmpty ? nil : trimmed))
            savedName = trimmed
            status = "Saved"
        } catch {
            status = error.localizedDescription
        }
    }

    private func merge(into other: Person) async {
        working = true
        defer { working = false }

        do {
            let _: EmptyReply = try await API.current.send("/people/\(person.id)/merge", method: "POST", body: MergeRequest(into: other.id))
            dismiss()
        } catch {
            status = error.localizedDescription
        }
    }

    private func forget() async {
        working = true
        defer { working = false }

        do {
            try await API.current.delete("/people/\(person.id)")
            dismiss()
        } catch {
            status = error.localizedDescription
        }
    }
}
