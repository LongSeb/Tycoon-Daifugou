import FirebaseFirestore
import Foundation

@MainActor
final class FriendService {
    private let db: Firestore

    init() {
        self.db = Firestore.firestore()
    }

    // MARK: - Firestore paths

    private func playerDoc(_ uid: String) -> DocumentReference {
        db.collection("players").document(uid)
    }

    private func friendsCollection(_ uid: String) -> CollectionReference {
        playerDoc(uid).collection("friends")
    }

    private func requestsCollection() -> CollectionReference {
        db.collection("friendRequests")
    }

    // MARK: - User search

    /// Finds a player by username. Returns nil when not found.
    func searchUser(username: String, myUid: String) async throws -> Friend? {
        let normalised = username.lowercased().trimmingCharacters(in: .whitespaces)
        let usernameDoc = try await db.collection("usernames").document(normalised).getDocument()
        guard usernameDoc.exists, let targetUid = usernameDoc.data()?["uid"] as? String else {
            return nil
        }
        guard targetUid != myUid else { return nil }

        let playerDoc = try await playerDoc(targetUid).getDocument()
        guard playerDoc.exists,
              let data = playerDoc.data(),
              let uname = data["username"] as? String,
              let emoji = data["emoji"] as? String,
              let level = data["currentLevel"] as? Int
        else { return nil }

        return Friend(
            id: targetUid,
            username: uname,
            emoji: emoji,
            level: level,
            addedAt: Date(),
            activeInviteCode: data["activeInviteCode"] as? String
        )
    }

    // MARK: - Friend requests

    /// Sends a friend request. Throws if one already exists between these two users.
    func sendRequest(fromUid: String, fromUsername: String, fromEmoji: String, fromLevel: Int, toUid: String) async throws {
        // Idempotency check — don't duplicate pending requests
        let existing = try await requestsCollection()
            .whereField("fromUid", isEqualTo: fromUid)
            .whereField("toUid", isEqualTo: toUid)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        guard existing.documents.isEmpty else { return }

        let ref = requestsCollection().document()
        let data: [String: Any] = [
            "fromUid": fromUid,
            "fromUsername": fromUsername,
            "fromEmoji": fromEmoji,
            "fromLevel": fromLevel,
            "toUid": toUid,
            "status": "pending",
            "sentAt": FieldValue.serverTimestamp()
        ]
        try await ref.setData(data)
    }

    /// Accepts a pending request and writes both sides of the friendship atomically.
    /// Fetches the acceptor's profile from Firestore so we always use the current username.
    func acceptRequest(_ request: FriendRequest) async throws {
        let myDoc = try await playerDoc(request.toUid).getDocument()
        guard let myData = myDoc.data(),
              let myUsername = myData["username"] as? String,
              let myEmoji = myData["emoji"] as? String,
              let myLevel = myData["currentLevel"] as? Int
        else { throw FriendServiceError.profileNotFound }

        let batch = db.batch()

        let myFriendRef = friendsCollection(request.toUid).document(request.fromUid)
        let theirFriendRef = friendsCollection(request.fromUid).document(request.toUid)

        // `requestId` is required: the security rules only let me into their list on the
        // strength of this request being accepted in the same batch.
        let now = Timestamp(date: Date())
        batch.setData([
            "username": request.fromUsername,
            "emoji": request.fromEmoji,
            "level": request.fromLevel,
            "addedAt": now,
            "requestId": request.id
        ], forDocument: myFriendRef)
        batch.setData([
            "username": myUsername,
            "emoji": myEmoji,
            "level": myLevel,
            "addedAt": now,
            "requestId": request.id
        ], forDocument: theirFriendRef)

        let requestRef = requestsCollection().document(request.id)
        batch.updateData(["status": "accepted"], forDocument: requestRef)

        try await batch.commit()
    }

    /// Declines a pending request (marks it declined rather than deleting, for UX clarity).
    func declineRequest(_ request: FriendRequest) async throws {
        try await requestsCollection().document(request.id).updateData(["status": "declined"])
    }

    /// Removes a friend from both sides.
    func removeFriend(myUid: String, friendUid: String) async throws {
        let batch = db.batch()
        batch.deleteDocument(friendsCollection(myUid).document(friendUid))
        batch.deleteDocument(friendsCollection(friendUid).document(myUid))
        try await batch.commit()
    }

    // MARK: - Listeners

    /// Real-time listener for the accepted friends list.
    func listenToFriends(uid: String, onChange: @escaping ([Friend]) -> Void) -> ListenerRegistration {
        friendsCollection(uid).addSnapshotListener { snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let friends: [Friend] = docs.compactMap { doc in
                let d = doc.data()
                guard let username = d["username"] as? String,
                      let emoji = d["emoji"] as? String,
                      let level = d["level"] as? Int,
                      let ts = d["addedAt"] as? Timestamp
                else { return nil }
                return Friend(
                    id: doc.documentID,
                    username: username,
                    emoji: emoji,
                    level: level,
                    addedAt: ts.dateValue()
                )
            }
            Task { @MainActor in onChange(friends) }
        }
    }

    /// Real-time listener for incoming pending friend requests.
    func listenToIncomingRequests(uid: String, onChange: @escaping ([FriendRequest]) -> Void) -> ListenerRegistration {
        requestsCollection()
            .whereField("toUid", isEqualTo: uid)
            .whereField("status", isEqualTo: "pending")
            .addSnapshotListener { snapshot, _ in
                guard let docs = snapshot?.documents else { return }
                let requests: [FriendRequest] = docs.compactMap { doc in
                    let d = doc.data()
                    guard let fromUid = d["fromUid"] as? String,
                          let fromUsername = d["fromUsername"] as? String,
                          let fromEmoji = d["fromEmoji"] as? String,
                          let fromLevel = d["fromLevel"] as? Int,
                          let toUid = d["toUid"] as? String,
                          let statusStr = d["status"] as? String,
                          let status = FriendRequest.RequestStatus(rawValue: statusStr),
                          let ts = d["sentAt"] as? Timestamp
                    else { return nil }
                    return FriendRequest(
                        id: doc.documentID,
                        fromUid: fromUid,
                        fromUsername: fromUsername,
                        fromEmoji: fromEmoji,
                        fromLevel: fromLevel,
                        toUid: toUid,
                        status: status,
                        sentAt: ts.dateValue()
                    )
                }
                Task { @MainActor in onChange(requests) }
            }
    }

    // MARK: - Active lobby presence

    struct FriendPresenceData: Sendable {
        var activeInviteCode: String?
        var lastActive: Date?
    }

    /// Fetches activeInviteCode and lastActive for a batch of friend UIDs (up to 30 per batch).
    func fetchPresence(friendUIDs: [String]) async -> [String: FriendPresenceData] {
        guard !friendUIDs.isEmpty else { return [:] }
        let chunks = friendUIDs.chunked(into: 30)
        var result: [String: FriendPresenceData] = [:]
        for chunk in chunks {
            let docs = try? await db.collection("players")
                .whereField(FieldPath.documentID(), in: chunk)
                .getDocuments()
            for doc in docs?.documents ?? [] {
                let d = doc.data()
                let code = d["activeInviteCode"] as? String
                let lastActive = (d["lastActive"] as? Timestamp)?.dateValue()
                result[doc.documentID] = FriendPresenceData(activeInviteCode: code, lastActive: lastActive)
            }
        }
        return result
    }

    // MARK: - Lobby invites

    private func lobbyInvitesCollection(_ uid: String) -> CollectionReference {
        playerDoc(uid).collection("lobbyInvites")
    }

    func sendLobbyInvite(toUid: String, fromUid: String, fromUsername: String, fromEmoji: String, inviteCode: String) async throws {
        let ref = lobbyInvitesCollection(toUid).document()
        let data: [String: Any] = [
            "fromUid": fromUid,
            "fromUsername": fromUsername,
            "fromEmoji": fromEmoji,
            "inviteCode": inviteCode,
            "sentAt": FieldValue.serverTimestamp()
        ]
        try await ref.setData(data)
    }

    func listenToLobbyInvites(uid: String, onChange: @escaping ([LobbyInvite]) -> Void) -> ListenerRegistration {
        lobbyInvitesCollection(uid).addSnapshotListener { snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let invites: [LobbyInvite] = docs.compactMap { doc in
                let d = doc.data()
                guard let fromUid = d["fromUid"] as? String,
                      let fromUsername = d["fromUsername"] as? String,
                      let fromEmoji = d["fromEmoji"] as? String,
                      let inviteCode = d["inviteCode"] as? String,
                      let ts = d["sentAt"] as? Timestamp
                else { return nil }
                return LobbyInvite(
                    id: doc.documentID,
                    fromUid: fromUid,
                    fromUsername: fromUsername,
                    fromEmoji: fromEmoji,
                    inviteCode: inviteCode,
                    sentAt: ts.dateValue()
                )
            }
            Task { @MainActor in onChange(invites) }
        }
    }

    func dismissLobbyInvite(uid: String, inviteId: String) async {
        try? await lobbyInvitesCollection(uid).document(inviteId).delete()
    }

    // MARK: - Friend stats

    func fetchStats(uid: String) async throws -> FriendStats {
        let doc = try await playerDoc(uid).getDocument()
        let d = doc.data() ?? [:]
        let rankCounts = d["rankCounts"] as? [String: Int] ?? [:]
        let memberSince: String = {
            if let ts = d["memberSince"] as? Timestamp {
                let fmt = DateFormatter()
                fmt.dateFormat = "MMMM d, yyyy"
                return fmt.string(from: ts.dateValue())
            }
            return d["memberSince"] as? String ?? ""
        }()
        return FriendStats(
            wins: d["gamesWonCount"] as? Int ?? 0,
            gamesPlayed: d["gamesPlayedCount"] as? Int ?? 0,
            equippedTitle: d["equippedTitleID"] as? String ?? "Commoner",
            memberSince: memberSince,
            prestigeLevel: d["prestigeLevel"] as? Int ?? 0,
            rankCounts: rankCounts,
            winStreak: d["winStreak"] as? Int ?? 0,
            archetypeName: d["archetypeName"] as? String,
            totalDuration: d["totalDuration"] as? Double ?? 0,
            aggressionAxis: d["aggressionAxis"] as? Double,
            earlyAxis: d["earlyAxis"] as? Double,
            riskAxis: d["riskAxis"] as? Double,
            consistencyAxis: d["consistencyAxis"] as? Double,
            calculatedAxis: d["calculatedAxis"] as? Double,
            dominantAxis: d["dominantAxis"] as? Double
        )
    }

    // MARK: - Check if already friends

    func areFriends(myUid: String, otherUid: String) async throws -> Bool {
        let doc = try await friendsCollection(myUid).document(otherUid).getDocument()
        return doc.exists
    }

    /// Returns true if a pending outgoing request already exists.
    func hasPendingRequest(fromUid: String, toUid: String) async throws -> Bool {
        let snap = try await requestsCollection()
            .whereField("fromUid", isEqualTo: fromUid)
            .whereField("toUid", isEqualTo: toUid)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        return !snap.documents.isEmpty
    }
}

enum FriendServiceError: Error {
    case profileNotFound
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0 ..< Swift.min($0 + size, count)])
        }
    }
}
