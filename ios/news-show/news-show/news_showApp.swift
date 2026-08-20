import SwiftUI
import FirebaseCore

@main
struct NewsShowApp: App {
    @StateObject private var authManager = AuthManager.shared
    private let coordinator = MorningBriefCoordinator.shared

    init() {
        FirebaseApp.configure()
    }

    var body: some Scene {
        WindowGroup {
            if authManager.isSignedIn {
                ContentView()
                    .environmentObject(authManager)
                    .environmentObject(coordinator)
                    .onAppear {
                        coordinator.startMorningFlow()
                    }
            } else {
                LoginView(authManager: authManager)
            }
        }
    }
}
