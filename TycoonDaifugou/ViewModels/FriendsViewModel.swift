import FirebaseFirestore
import Foundation
import Observation

@Observable
@MainActor
final class FriendsViewModel {
    var friends: [Friend] = []
    var incomingRequests: [FriendRequest] = []

    // Search state
    var searchQuery: String = ""
    var searchResult: Friend? = nil
    var searchState: SearchState = .idle
    var sendRequestState: SendState = .idle

    enum SearchState: Equatable {
        case idle, searching, found, notFound, error(String)
    }

    enum SendState: Equatable {
        case idle, sending, sent, alreadyFriends, pendingExists, error(String)
    }

    var pendingLobbyInvites: [LobbyInvite] = []

    let service: FriendService
    private var friendsListener: ListenerRegistration?
    private var requestsListener: ListenerRegistration?
    private var lobbyInviteListener: ListenerRegistration?

    private(set) var myUid: String?
    private(set) var myUsername: String = ""
    private(set) var myEmoji: String = ""
    private(set) var myLevel: Int = 1

    init(service: FriendService? = nil) {
        self.service = service ?? FriendService()
    }

    // MARK: - Session lifecycle

    func start(uid: String, username: String, emoji: String, level: Int) {
        guard uid != myUid else { return }
        myUid = uid
        myUsername = username
        myEmoji = emoji
        myLevel = level

        stopListeners()

        friendsListener = service.listenToFriends(uid: uid) { [weak self] friends in
            self?.friends = friends.sorted { $0.username < $1.username }
        }
        requestsListener = service.listenToIncomingRequests(uid: uid) { [weak self] requests in
            self?.incomingRequests = requests
        }
        lobbyInviteListener = service.listenToLobbyInvites(uid: uid) { [weak self] invites in
            self?.pendingLobbyInvites = invites
        }
    }

    /// Keeps outgoing requests and invites signed with the current profile.
    func updateIdentity(username: String, emoji: String, level: Int) {
        guard myUid != nil else { return }
        myUsername = username
        myEmoji = emoji
        myLevel = level
    }

    func stop() {
        stopListeners()
        myUid = nil
        friends = []
        incomingRequests = []
        pendingLobbyInvites = []
    }

    private func stopListeners() {
        friendsListener?.remove()
        requestsListener?.remove()
        lobbyInviteListener?.remove()
        friendsListener = nil
        requestsListener = nil
        lobbyInviteListener = nil
    }

    // MARK: - Search

    func search() {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, let myUid else { return }
        searchState = .searching
        searchResult = nil
        sendRequestState = .idle

        Task {
            do {
                if let found = try await service.searchUser(username: query, myUid: myUid) {
                    searchResult = found
                    searchState = .found
                } else {
                    searchState = .notFound
                }
            } catch {
                searchState = .error(error.localizedDescription)
            }
        }
    }

    func clearSearch() {
        searchQuery = ""
        searchResult = nil
        searchState = .idle
        sendRequestState = .idle
    }

    // MARK: - Send request

    func sendRequest(to friend: Friend) {
        guard let myUid else { return }
        sendRequestState = .sending

        Task {
            do {
                if try await service.areFriends(myUid: myUid, otherUid: friend.id) {
                    sendRequestState = .alreadyFriends
                    return
                }
                if try await service.hasPendingRequest(fromUid: myUid, toUid: friend.id) {
                    sendRequestState = .pendingExists
                    return
                }
                try await service.sendRequest(
                    fromUid: myUid,
                    fromUsername: myUsername,
                    fromEmoji: myEmoji,
                    fromLevel: myLevel,
                    toUid: friend.id
                )
                sendRequestState = .sent
            } catch {
                sendRequestState = .error(error.localizedDescription)
            }
        }
    }

    // MARK: - Accept / decline

    func acceptRequest(_ request: FriendRequest) {
        Task {
            try? await service.acceptRequest(request)
        }
    }

    func declineRequest(_ request: FriendRequest) {
        Task {
            try? await service.declineRequest(request)
        }
    }

    // MARK: - Remove friend

    func removeFriend(_ friend: Friend) {
        guard let myUid else { return }
        Task {
            try? await service.removeFriend(myUid: myUid, friendUid: friend.id)
        }
    }

    // MARK: - Lobby invites

    private static let inviteExpiryInterval: TimeInterval = 5 * 60

    var inboxInvites: [LobbyInvite] {
        let cutoff = Date().addingTimeInterval(-Self.inviteExpiryInterval)
        return pendingLobbyInvites
            .filter { $0.sentAt > cutoff }
            .sorted { $0.sentAt < $1.sentAt }
    }

    func sweepExpiredInvites() {
        guard let myUid else { return }
        let cutoff = Date().addingTimeInterval(-Self.inviteExpiryInterval)
        let expired = pendingLobbyInvites.filter { $0.sentAt <= cutoff }
        for invite in expired {
            Task { await service.dismissLobbyInvite(uid: myUid, inviteId: invite.id) }
        }
    }

    func sendLobbyInvite(to friend: Friend, inviteCode: String) {
        guard let myUid else { return }
        Task {
            try? await service.sendLobbyInvite(
                toUid: friend.id,
                fromUid: myUid,
                fromUsername: myUsername,
                fromEmoji: myEmoji,
                inviteCode: inviteCode
            )
        }
    }

    func dismissLobbyInvite(_ invite: LobbyInvite) {
        guard let myUid else { return }
        Task {
            await service.dismissLobbyInvite(uid: myUid, inviteId: invite.id)
        }
    }

    // MARK: - Active lobby presence

    /// Fetches and merges activeInviteCode + lastActive into the friends list.
    func refreshActiveLobbyIds() {
        let uids = friends.map(\.id)
        guard !uids.isEmpty else { return }
        Task {
            let map = await service.fetchPresence(friendUIDs: uids)
            for i in friends.indices {
                let presence = map[friends[i].id]
                friends[i].activeInviteCode = presence?.activeInviteCode
                friends[i].lastActive = presence?.lastActive
            }
        }
    }

    var friendsInLobby: [Friend] {
        friends.filter { $0.activeInviteCode != nil }
    }
}
