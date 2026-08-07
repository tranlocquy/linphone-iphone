import SwiftUI

struct WatchRootView: View {
    @EnvironmentObject private var store: WatchTelephonyStore

    var body: some View {
        TabView {
            NavigationStack { WatchCallsView() }
            NavigationStack { WatchConversationsView() }
            NavigationStack { WatchAccountView() }
        }
        .tabViewStyle(.verticalPage)
        .sheet(item: errorBinding) { message in
            WatchErrorView(message: message.value)
        }
    }

    private var errorBinding: Binding<IdentifiedMessage?> {
        Binding(
            get: { store.lastError.map(IdentifiedMessage.init) },
            set: { if $0 == nil { store.lastError = nil } }
        )
    }
}

private struct IdentifiedMessage: Identifiable {
    let id = UUID()
    let value: String
}

private struct WatchErrorView: View {
    @Environment(\.dismiss) private var dismiss
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .multilineTextAlignment(.center)
            Button("OK") { dismiss() }
        }
        .padding()
    }
}
