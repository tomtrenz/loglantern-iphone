import SwiftData
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @State private var confirmSignOut = false
    @State private var confirmClearHistory = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                if let connection = session.connection {
                    Section("Connection") {
                        LabeledContent("Server", value: connection.baseURL.absoluteString)
                        LabeledContent("User", value: connection.username)
                        LabeledContent("Token expires") {
                            if let expiry = connection.tokenExpiry {
                                Text(expiry, format: .dateTime.day().month().year().hour().minute())
                            } else {
                                Text("Never")
                            }
                        }
                    }
                }

                Section("App") {
                    LabeledContent("Version", value: version)
                    Button("Language") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    Button("Clear search history", role: .destructive) {
                        confirmClearHistory = true
                    }
                }

                Section {
                    Button("Sign out", role: .destructive) {
                        confirmSignOut = true
                    }
                } footer: {
                    Text("Signing out deletes the token from this device.")
                }
            }
            .appBackground()
            .navigationTitle("Settings")
            .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { session.signOut() }
            }
            .confirmationDialog("Clear search history?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
                Button("Clear search history", role: .destructive) {
                    try? modelContext.delete(model: QueryHistoryEntry.self)
                }
            }
        }
    }
}
