import CoreGraphics
import Foundation

enum WatchRegistrationState: Equatable {
    case notConfigured
    case ready
    case registering
    case registered
    case failed(String)

    var title: String {
        switch self {
        case .notConfigured: return "Set up account"
        case .ready: return "Ready"
        case .registering: return "Connecting…"
        case .registered: return "Connected"
        case .failed: return "Connection failed"
        }
    }
}

enum WatchCallState: Equatable {
    case idle
    case outgoing
    case incoming
    case connected
    case ended
    case failed(String)
}

struct WatchSIPAccount: Codable, Equatable {
    var username = ""
    var password = ""
    var domain = "sip.linphone.org"
    var transport = "TLS"

    var address: String {
        guard !username.isEmpty, !domain.isEmpty else { return "" }
        return "sip:\(username)@\(domain)"
    }
}

struct WatchContact: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var sipAddress: String

    static let lauraBot = WatchContact(
        id: UUID(uuidString: "6B143A4F-0BCA-4D28-9D02-BFBBE2199862")!,
        name: "Laura Bot",
        sipAddress: "laurabot@sip.linphone.org"
    )

    static let sophia = WatchContact(
        id: UUID(uuidString: "CB3E75B0-45BD-4F38-AEC4-648B9368E71B")!,
        name: "Sophia",
        sipAddress: "sophia67051226@sip.linphone.org"
    )

    static let builtInContacts: [WatchContact] = [.lauraBot, .sophia]
}

struct WatchConversation: Identifiable, Hashable {
    let id: UUID
    let peerAddress: String
    let displayName: String
    var preview: String
    var unreadCount: Int
}

struct WatchMessage: Identifiable, Equatable, Codable {
    enum Direction: String, Codable {
        case incoming
        case outgoing
    }

    enum DeliveryState: String, Codable {
        case sending
        case delivered
        case read
        case failed
    }

    let id: UUID
    let direction: Direction
    let text: String
    let timestamp: Date
    var deliveryState: DeliveryState
}

struct WatchActiveCall: Equatable {
    var peerAddress: String
    var displayName: String
    var state: WatchCallState
    var isMuted: Bool
    var isSpeakerEnabled: Bool
    var isRemoteVideoEnabled: Bool
    var duration: TimeInterval
}

struct WatchRemoteVideoFrame {
    let image: CGImage
    let timestamp: TimeInterval
}
