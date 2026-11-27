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
        .modelContainer(for: [SavedQuery.self, QueryHistoryEntry.self])
    }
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
            guard !didInsertStarterQueries else { return }
            StarterQueries.insert(into: modelContext)
            didInsertStarterQueries = true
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
