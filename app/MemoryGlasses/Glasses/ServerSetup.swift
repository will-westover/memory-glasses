import SwiftUI

struct ServerSetup: View {
    @Binding var address: String
    @Binding var token: String
    let message: String
    let reachable: Bool
    let check: () async -> Void

    var body: some View {
        Form {
            Section {
                TextField("Address", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("Token", text: $token)
            } header: {
                InfoHeader(title: "Server", text: "The address and token of your Memory Glasses server. The app comes with these built in; change them only if the server moves.")
            }

            Section {
                Label(message, systemImage: reachable ? "checkmark.circle.fill" : "xmark.circle")
                    .foregroundStyle(reachable ? .green : .secondary)

                Button("Check connection") { Task { await check() } }
            }
        }
        .navigationTitle("Server")
        .navigationBarTitleDisplayMode(.inline)
    }
}
