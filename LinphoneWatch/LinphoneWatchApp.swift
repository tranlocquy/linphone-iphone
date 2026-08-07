// xcode: set sdk=watchOS

import SwiftUI

@main
struct LinphoneWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @StateObject private var store = WatchTelephonyStore()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(store)
                .task {
                    appDelegate.attach(store: store)
                    await store.start()
                }
        }
    }
}
