import SwiftUI

struct WatchConversationsView: View {
    @EnvironmentObject private var store: WatchTelephonyStore

    var body: some View {
        List {
            NavigationLink {
                WatchNewConversationView()
            } label: {
                Label("New Message", systemImage: "square.and.pencil")
                    .foregroundStyle(.orange)
            }

            if store.conversations.isEmpty {
                ContentUnavailableView(
                    "No messages yet",
                    systemImage: "message",
                    description: Text("Choose New Message to start a SIP chat.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section("Recent") {
                    ForEach(store.conversations) { conversation in
                        NavigationLink {
                            WatchConversationView(conversation: conversation)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(conversation.displayName)
                                        .font(.headline)
                                        .lineLimit(1)
                                    Spacer()
                                    if conversation.unreadCount > 0 {
                                        Text("\(conversation.unreadCount)")
                                            .font(.caption2.bold())
                                            .padding(5)
                                            .background(.orange, in: Circle())
                                    }
                                }
                                Text(conversation.preview)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Messages")
    }
}

private struct WatchNewConversationView: View {
    @EnvironmentObject private var store: WatchTelephonyStore
    @State private var customAddress = ""

    private var trimmedAddress: String {
        customAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        List {
            Section("Contacts") {
                ForEach(store.contacts) { contact in
                    NavigationLink {
                        WatchConversationLoaderView(
                            peerAddress: contact.sipAddress,
                            preferredDisplayName: contact.name
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(contact.name)
                                .font(.headline)
                            Text(contact.sipAddress)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }

            Section("SIP address") {
                TextField("name@example.com", text: $customAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                NavigationLink {
                    WatchConversationLoaderView(peerAddress: trimmedAddress)
                } label: {
                    Label("Start Chat", systemImage: "message.fill")
                }
                .disabled(trimmedAddress.isEmpty)
            }
        }
        .navigationTitle("New Message")
    }
}

private struct WatchConversationLoaderView: View {
    @EnvironmentObject private var store: WatchTelephonyStore
    let peerAddress: String
    var preferredDisplayName: String?

    @State private var conversation: WatchConversation?
    @State private var failed = false

    var body: some View {
        Group {
            if let conversation {
                WatchConversationView(conversation: conversation)
            } else if failed {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.bubble.fill")
                        .foregroundStyle(.orange)
                    Text("Could not open this SIP chat.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                    Button("Try Again") {
                        failed = false
                        Task { await openConversation() }
                    }
                }
                .padding()
            } else {
                ProgressView("Opening chat…")
            }
        }
        .task { await openConversation() }
    }

    private func openConversation() async {
        guard conversation == nil, !failed else { return }
        conversation = await store.startConversation(
            with: peerAddress,
            preferredDisplayName: preferredDisplayName
        )
        failed = conversation == nil
    }
}

private struct WatchConversationView: View {
    @EnvironmentObject private var store: WatchTelephonyStore
    let conversation: WatchConversation
    @State private var draft = ""

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(store.messagesByConversation[conversation.id] ?? []) { message in
                    WatchMessageBubble(message: message)
                        .id(message.id)
                        .listRowBackground(Color.clear)
                }
                HStack(spacing: 5) {
                    TextField("Message", text: $draft)
                    Button {
                        let text = draft
                        draft = ""
                        Task { await store.send(text, to: conversation.id) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: store.messagesByConversation[conversation.id]?.count) {
                guard let last = store.messagesByConversation[conversation.id]?.last else { return }
                withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .navigationTitle(conversation.displayName)
        .task { await store.loadMessages(for: conversation.id) }
    }
}

private struct WatchMessageBubble: View {
    let message: WatchMessage

    var body: some View {
        HStack {
            if message.direction == .outgoing { Spacer(minLength: 16) }
            VStack(alignment: message.direction == .outgoing ? .trailing : .leading, spacing: 2) {
                Text(message.text)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(bubbleColor, in: RoundedRectangle(cornerRadius: 13))
                if message.direction == .outgoing {
                    Text(deliveryTitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
            if message.direction == .incoming { Spacer(minLength: 16) }
        }
    }

    private var bubbleColor: Color {
        message.direction == .outgoing ? .orange : .blue
    }

    private var deliveryTitle: String {
        switch message.deliveryState {
        case .sending: return ""
        case .delivered: return "Delivered"
        case .read: return "Read"
        case .failed: return "Not delivered"
        }
    }
}
