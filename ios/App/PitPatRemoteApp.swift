import SwiftUI
import AppIntents

@main
struct PitPatRemoteApp: App {
    @StateObject private var treadmill = TreadmillManager.shared

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(treadmill)
        }
    }
}

/// "Hey Siri, start my walk with PitPat", and actions in the Shortcuts app.
struct PitPatShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartWalkIntent(), phrases: ["Start my walk with \(.applicationName)"],
                    shortTitle: "Start Walk", systemImageName: "figure.walk")
        AppShortcut(intent: StopWalkIntent(), phrases: ["Stop my walk with \(.applicationName)"],
                    shortTitle: "Stop Walk", systemImageName: "stop.fill")
    }
}
