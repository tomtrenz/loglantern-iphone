import AppIntents

/// Phrases Siri understands without any setup by the user (App Shortcuts).
/// Every phrase must contain the app name; `\(\.$query)` lets Siri fill in a saved query name.
nonisolated struct LogLanternShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RunSavedQueryIntent(),
            phrases: [
                "Run \(\.$query) in \(.applicationName)",
                "Check \(\.$query) in \(.applicationName)",
                "Run a saved query in \(.applicationName)",
                "Ask \(.applicationName) about \(\.$query)",
            ],
            shortTitle: "Run saved query",
            systemImageName: "magnifyingglass")
    }

    static let shortcutTileColor: ShortcutTileColor = .lime
}
