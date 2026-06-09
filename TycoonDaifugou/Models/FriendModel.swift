import Foundation

struct Friend: Identifiable, Codable, Sendable {
    var id: String  // Firebase UID of the friend
    var username: String
    var emoji: String
    var level: Int
    var addedAt: Date

    // Populated on-demand: set when friend is hosting/in a private room with a shareable code
    var activeInviteCode: String?
}

struct LobbyInvite: Identifiable, Codable, Sendable {
    var id: String  // Firestore document ID
    var fromUid: String
    var fromUsername: String
    var fromEmoji: String
    var inviteCode: String
    var sentAt: Date
}

struct FriendRequest: Identifiable, Codable, Sendable {
    var id: String  // Firestore document ID
    var fromUid: String
    var fromUsername: String
    var fromEmoji: String
    var fromLevel: Int
    var toUid: String
    var status: RequestStatus
    var sentAt: Date

    enum RequestStatus: String, Codable {
        case pending, accepted, declined
    }
}
