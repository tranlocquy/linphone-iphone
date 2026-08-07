import SwiftUI

struct WatchAccountView: View {
    @EnvironmentObject private var store: WatchTelephonyStore
    @State private var account = WatchSIPAccount()
    @State private var saving = false

    var body: some View {
        Form {
            Section {
                Label(store.registrationState.title, systemImage: statusIcon)
                    .foregroundStyle(statusColor)
            }

            Section("SIP account") {
                TextField("Username", text: $account.username)
                    .textInputAutocapitalization(.never)
                SecureField("Password", text: $account.password)
                TextField("Domain", text: $account.domain)
                    .textInputAutocapitalization(.never)
                Picker("Transport", selection: $account.transport) {
                    Text("TLS").tag("TLS")
                    Text("TCP").tag("TCP")
                    Text("UDP").tag("UDP")
                }
            }

            Button(saving ? "Saving…" : "Save and connect") {
                saving = true
                Task {
                    _ = await store.save(account: account)
                    saving = false
                }
            }
            .disabled(saving || account.username.isEmpty || account.password.isEmpty || account.domain.isEmpty)
        }
        .navigationTitle("Account")
        .onAppear {
            if let saved = store.savedAccount { account = saved }
        }
    }

    private var statusIcon: String {
        store.registrationState == .registered ? "checkmark.circle.fill" : "network"
    }

    private var statusColor: Color {
        store.registrationState == .registered ? .green : .secondary
    }
}
