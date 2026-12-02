import SwiftUI

struct PeopleChips: View {
    let people: [PersonTag]

    var body: some View {
        if !people.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(people, id: \.self) { person in
                        NavigationLink {
                            PersonLoader(id: person.id)
                        } label: {
                            HStack(spacing: 8) {
                                FaceImage(path: person.face, size: 28)

                                Text(person.name ?? "Unnamed person")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(person.name == nil ? .secondary : .primary)
                            }
                            .padding(.leading, 4)
                            .padding(.trailing, 12)
                            .padding(.vertical, 4)
                            .background(Color(.secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}
