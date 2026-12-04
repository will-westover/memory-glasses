import SwiftUI

@main
struct MemoryGlassesApp: App {
    init() {
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 512 << 20)
        GlassesLink.shared.start()
    }

    @Environment(\.scenePhase) private var scenePhase

    @State private var store = ChatStore()
    @State private var router = Router()
    @State private var people = PeopleStore()
    @State private var pairing: Pairing?

    var body: some Scene {
        WindowGroup {
            TabView(selection: $router.tab) {
                AskView()
                    .tabItem { Label("Ask", systemImage: "bubble.left.and.text.bubble.right") }
                    .tag(AppTab.ask)

                MemoriesView()
                    .tabItem { Label("Memories", systemImage: "clock") }
                    .tag(AppTab.memories)

                WorldView()
                    .tabItem { Label("World", systemImage: "map") }
                    .tag(AppTab.world)

                GlassesView()
                    .tabItem { Label("Glasses", systemImage: "eyeglasses") }
                    .tag(AppTab.glasses)
            }
            .tint(.primary)
            .environment(store)
            .environment(router)
            .environment(people)
            .onOpenURL { pairing = Pairing(url: $0) }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    Task { try? await API.current.wake() }
                    Task { await GlassesLink.shared.uploadQueuedFrames() }
                    Task { await RecordingQueue.shared.sendWaiting() }
                }
            }
            .alert("Connect to this server?", isPresented: Binding(get: { pairing != nil }, set: { if !$0 { pairing = nil } }),
                   presenting: pairing) { found in
                Button("Connect") { found.save() }
                Button("Cancel", role: .cancel) {}
            } message: { found in
                Text(found.server)
            }
        }
    }
}
