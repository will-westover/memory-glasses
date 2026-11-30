import SwiftUI

struct PersonRow: View {
    let person: Person

    var body: some View {
        HStack(spacing: 14) {
            FaceImage(path: person.face)

            VStack(alignment: .leading, spacing: 3) {
                Text(person.label)
                    .font(.body.weight(.medium))
                    .foregroundStyle(person.name == nil ? .secondary : .primary)

                Text("\(seenCount(person.faces)) · last \(whenLast(person.lastSeen))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
