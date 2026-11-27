import AppIntents
import SwiftData
import SwiftUI

@main
struct LogLanternApp: App {
    @State private var session = SessionStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
        }
        .modelContainer(AppModelContainer.shared)
    }
}

/// One SwiftData container for the whole process, shared by the UI and by App Intents (Siri, Shortcuts).
enum AppModelContainer {
    static let shared: ModelContainer = {
        do {
            return try ModelContainer(for: SavedQuery.self, QueryHistoryEntry.self)
        } catch {
            fatalError("Cannot open the SwiftData store: \(error)")
        }
    }()
}

struct RootView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.modelContext) private var modelContext
    @AppStorage("didInsertStarterQueries") private var didInsertStarterQueries = false

    var body: some View {
        Group {
            #if DEBUG
            if DemoData.isEnabled {
                DemoRootView()
            } else if let client = session.client {
                MainTabView(client: client)
            } else {
                LoginView()
            }
            #else
            if let client = session.client {
                MainTabView(client: client)
            } else {
                LoginView()
            }
            #endif
        }
        .animation(.default, value: session.connection)
        .task {
            if !didInsertStarterQueries {
                StarterQueries.insert(into: modelContext)
                try? modelContext.save()
                didInsertStarterQueries = true
            }
            // Lets Siri and Shortcuts know the current saved query names.
            LogLanternShortcuts.updateAppShortcutParameters()
        }
    }
}

enum AppTab: Hashable {
    case search, library, settings
}

struct MainTabView: View {
    let client: SplunkClient
    @State private var search = SearchModel()
    @State private var selection: AppTab = .search

    var body: some View {
        TabView(selection: $selection) {
            Tab("Search", systemImage: "magnifyingglass", value: .search) {
                SearchView(model: search, client: client)
            }
            Tab("Library", systemImage: "books.vertical", value: .library) {
                LibraryView { spl, timeRange in
                    search.load(spl: spl, timeRange: timeRange)
                    selection = .search
                }
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                SettingsView()
            }
        }
    }
}
