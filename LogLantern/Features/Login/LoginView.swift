import SwiftUI

struct LoginView: View {
    @Environment(SessionStore.self) private var session

    private enum Method: Hashable { case password, token }

    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var token = ""
    @State private var method: Method = .password
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var canSubmit: Bool {
        guard !server.trimmingCharacters(in: .whitespaces).isEmpty, !isWorking else { return false }
        return method == .password ? !username.isEmpty && !password.isEmpty : !token.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "flashlight.on.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.tint)
                            .symbolEffect(.pulse, isActive: isWorking)
                        Text("Splunk in your pocket")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .listRowBackground(Color.clear)

                if let notice = session.notice {
                    Section {
                        Label {
                            Text(notice)
                        } icon: {
                            Image(systemName: "clock.badge.exclamationmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }

                Section {
                    TextField("splunk.example.com:8089", text: $server)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Server")
                } footer: {
                    Text("Splunk management port, usually 8089.")
                }

                Section {
                    Picker("Sign in with", selection: $method) {
                        Text("Password").tag(Method.password)
                        Text("Token").tag(Method.token)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                switch method {
                case .password:
                    Section {
                        TextField("Username", text: $username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                    } footer: {
                        Text("The password is used once to create a Splunk token and is never stored.")
                    }
                case .token:
                    Section {
                        SecureField("Token", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } footer: {
                        Text("Paste an existing Splunk authentication token.")
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        Task { await signIn() }
                    } label: {
                        HStack {
                            Spacer()
                            if isWorking {
                                ProgressView()
                            } else {
                                Text("Sign in").bold()
                            }
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
            .appBackground()
            .navigationTitle("LogLantern")
            .onAppear {
                if server.isEmpty { server = session.lastServer }
                if username.isEmpty { username = session.lastUsername }
            }
        }
    }

    private func signIn() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            switch method {
            case .password:
                try await session.signIn(server: server, username: username, password: password)
            case .token:
                try await session.signIn(server: server, token: token)
            }
            password = ""
            token = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    LoginView().environment(SessionStore())
}
