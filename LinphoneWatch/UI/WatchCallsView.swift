import SwiftUI

struct WatchCallsView: View {
    @EnvironmentObject private var store: WatchTelephonyStore
    @State private var address = ""

    var body: some View {
        Group {
            if let call = store.activeCall {
                WatchCallView(call: call)
            } else {
                List {
                    Section {
                        NavigationLink {
                            WatchAccountView()
                        } label: {
                            Label(store.registrationState.title, systemImage: registrationIcon)
                                .foregroundStyle(registrationColor)
                        }
                    }

                    Section("Contacts") {
                        NavigationLink {
                            WatchContactsView()
                        } label: {
                            Label("Contact list", systemImage: "person.2.fill")
                        }
                    }

                    Section("New call") {
                        TextField("SIP address", text: $address)
                            .textContentType(.telephoneNumber)
                        Button {
                            Task { await store.call(address, remoteVideo: true) }
                        } label: {
                            Label("Call", systemImage: "phone.fill")
                        }
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .navigationTitle("Calls")
            }
        }
    }

    private var registrationIcon: String {
        store.registrationState == .registered ? "checkmark.circle.fill" : "network"
    }

    private var registrationColor: Color {
        store.registrationState == .registered ? .green : .secondary
    }
}

private struct WatchContactsView: View {
    @EnvironmentObject private var store: WatchTelephonyStore

    var body: some View {
        List {
            ForEach(store.contacts) { contact in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(contact.name)
                            .font(.headline)
                        Text(contact.sipAddress)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Button {
                        Task { await store.call(contact.sipAddress, remoteVideo: false) }
                    } label: {
                        Image(systemName: "phone.fill")
                            .frame(width: 30, height: 30)
                            .background(.gray.opacity(0.45), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Voice call \(contact.name)")

                    Button {
                        Task { await store.call(contact.sipAddress, remoteVideo: true) }
                    } label: {
                        Image(systemName: "video.fill")
                            .frame(width: 30, height: 30)
                            .background(.orange, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Video call \(contact.name)")
                }
            }
            .onDelete(perform: store.deleteContacts)

            NavigationLink {
                WatchContactEditorView()
            } label: {
                Label("Add contact", systemImage: "person.badge.plus")
            }
        }
        .navigationTitle("Contacts")
    }
}

private struct WatchContactEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: WatchTelephonyStore
    @State private var name = ""
    @State private var sipAddress = ""

    var body: some View {
        Form {
            TextField("Name", text: $name)
            TextField("SIP address", text: $sipAddress)
                .textInputAutocapitalization(.never)

            Button("Save") {
                store.addContact(name: name, sipAddress: sipAddress)
                dismiss()
            }
            .disabled(
                name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || sipAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
        }
        .navigationTitle("New Contact")
    }
}

private struct WatchCallView: View {
    @EnvironmentObject private var store: WatchTelephonyStore
    let call: WatchActiveCall

    var body: some View {
        ZStack(alignment: .bottom) {
            remoteVideo
                .allowsHitTesting(false)

            VStack {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(call.displayName)
                            .font(.headline)
                            .lineLimit(1)
                        Text(call.state == .connected ? duration : stateTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(8)
                .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 10))

                Spacer()

                HStack(spacing: 10) {
                    controlButton(
                        call.isMuted ? "mic.slash.fill" : "mic.fill",
                        label: "Mute",
                        active: call.isMuted
                    ) {
                        Task { await store.setMuted(!call.isMuted) }
                    }
                    controlButton(
                        call.isRemoteVideoEnabled ? "video.fill" : "video.slash.fill",
                        label: "Video",
                        active: call.isRemoteVideoEnabled
                    ) {
                        Task { await store.setRemoteVideoEnabled(!call.isRemoteVideoEnabled) }
                    }
                    controlButton("phone.down.fill", label: "End", color: .red) {
                        Task { await store.endCall() }
                    }
                }
                .padding(.bottom, 4)
            }
            .padding(4)
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private var remoteVideo: some View {
        if call.isRemoteVideoEnabled, let frame = store.remoteVideoFrame {
            Image(decorative: frame.image, scale: 1)
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
        } else {
            Rectangle()
                .fill(LinearGradient(colors: [.blue.opacity(0.7), .black], startPoint: .top, endPoint: .bottom))
                .overlay {
                    Image(systemName: call.isRemoteVideoEnabled ? "person.crop.rectangle" : "video.slash.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.white.opacity(0.72))
                }
                .ignoresSafeArea()
        }
    }

    private var stateTitle: String {
        switch call.state {
        case .outgoing: return "Calling…"
        case .incoming: return "Incoming call"
        case .connected: return "Connected"
        case .ended: return "Call ended"
        case .failed(let reason): return reason
        case .idle: return ""
        }
    }

    private var duration: String {
        let seconds = Int(call.duration)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func controlButton(
        _ icon: String,
        label: String,
        active: Bool = false,
        color: Color = .gray,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(active ? Color.orange : color.opacity(0.85), in: Circle())
                Text(label)
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }
}
