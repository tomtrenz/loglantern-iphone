import AppIntents
import SwiftData
import SwiftUI

struct SearchView: View {
    @Bindable var model: SearchModel
    let client: SplunkClient

    @Environment(SessionStore.self) private var session
    @Environment(\.modelContext) private var modelContext
    @State private var isSaving = false
    @State private var saveName = ""
    @FocusState private var editorFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("SPL query") {
                    TextEditor(text: $model.spl)
                        .font(.system(.callout, design: .monospaced))
                        .frame(minHeight: 120)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($editorFocused)
                }

                Section {
                    Picker("Time range", selection: $model.timeRange) {
                        ForEach(TimeRange.allCases) { range in
                            Text(range.label).tag(range)
                        }
                    }
                }

                Section {
                    if model.isRunning {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: model.progress) {
                                Text("Searching…")
                            } currentValueLabel: {
                                Text(model.progress, format: .percent.precision(.fractionLength(0)))
                            }
                            Button("Cancel", role: .cancel) { model.cancel() }
                        }
                    } else {
                        Button {
                            editorFocused = false
                            model.run(client: client, history: modelContext, session: session)
                        } label: {
                            Label("Run search", systemImage: "play.fill")
                                .bold()
                        }
                        .disabled(!model.canRun)
                    }
                }

                if let error = model.errorMessage {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }

                if let result = model.result, !model.isRunning {
                    Section("Last result") {
                        Button {
                            model.showResults = true
                        } label: {
                            LabeledContent {
                                if let duration = model.duration {
                                    Text(duration, format: .units(allowed: [.seconds, .milliseconds], width: .narrow, maximumUnitCount: 1))
                                }
                            } label: {
                                Label("\(result.rows.count) results", systemImage: "tablecells")
                            }
                        }
                    }
                }
            }
            .appBackground()
            .navigationTitle("Search")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Save query", systemImage: "star") {
                        saveName = ""
                        isSaving = true
                    }
                    .disabled(model.spl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ToolbarItem(placement: .keyboard) {
                    Button("Done") { editorFocused = false }
                }
            }
            .alert("Save query", isPresented: $isSaving) {
                TextField("Name", text: $saveName)
                Button("Save") {
                    let name = saveName.trimmingCharacters(in: .whitespaces)
                    modelContext.insert(SavedQuery(
                        name: name.isEmpty ? model.spl : name, spl: model.spl, timeRange: model.timeRange))
                    try? modelContext.save()
                    LogLanternShortcuts.updateAppShortcutParameters()
                }
                Button("Cancel", role: .cancel) {}
            }
            .navigationDestination(isPresented: $model.showResults) {
                if let result = model.result {
                    ResultsView(result: result)
                }
            }
        }
    }
}
