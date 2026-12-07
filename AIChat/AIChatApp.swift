import SwiftUI

@main
struct AIChatApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var store = ChatStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
                .environmentObject(store)
                .tint(settings.mellstroyMode ? Mellstroy.accent : Color.accentColor)
                .accentColor(settings.mellstroyMode ? Mellstroy.accent : Color.accentColor)
                .onChange(of: scenePhase) { phase in if phase != .active { store.saveNow() } }
        }
    }
}
