import SwiftUI

@main
struct QingYueApp: App {
    @StateObject private var settingsStore = SettingsStore.shared
    @StateObject private var cacheService = OfflineCacheService.shared
    @StateObject private var speechManager = SpeechManager.shared

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(settingsStore)
                .environmentObject(cacheService)
                .environmentObject(speechManager)
        }
    }
}
