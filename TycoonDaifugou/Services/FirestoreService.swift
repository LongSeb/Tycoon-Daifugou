import FirebaseAuth
import FirebaseFirestore
import Foundation

// MARK: - Cloud snapshots

/// Plain value types used as the wire format between Firestore and SwiftData.
/// Keeping these out of the Firebase namespace lets the engine package stay clean
/// and makes encoding/decoding trivial through Codable + Firestore's encoder.

struct CloudPlayerSnapshot: Codable, Sendable {
    var username: String
    var emoji: String
    var totalXP: Int
    var currentLevel: Int
    var memberSince: Date

    var equippedTitleID: String
    var equippedSkinID: String
    var equippedBorderID: String?
    var equippedGameboardID: String?
    // Optional for backward compatibility: documents from before 1.2 don't have it.
    var equippedEmoteIDs: [String]?
    var legacyUnlockLevel: Int?
    var hasPrestigeBadge: Bool
    var hardModeWins: Int
    var prestigeLevel: Int
    var prestigeXP: Int

    var jokersPlayed: Int
    var jokersWonTrick: Int
    var roundFinishPositions: [Int]
    var comebackCount: Int
    var comebackOpportunities: Int
    var sweepsAchieved: Int
    var multiRoundGamesPlayed: Int
    var tricksLed: Int
    var tricksWon: Int
    var totalPasses: Int
    var totalTurns: Int
    var revolutionsTriggered: Int
    var eightStopsTotal: Int
    var threeSpadesTotal: Int
    var gamesPlayedCount: Int
    var gamesWonCount: Int
    var totalDuration: Double
    var totalRoundsPlayed: Int

    // Optional for backward compatibility — older documents won't have this field.
    var highestLevelEver: Int?

    // Rank breakdown counts keyed by rank name ("Tycoon", "Rich", "Poor", "Beggar").
    // Optional so older documents without this field decode cleanly.
    var rankCounts: [String: Int]?

    // Social stats — optional for backward compatibility.
    var winStreak: Int?
    var archetypeName: String?

    // Radar chart axes (0.0–1.0) — optional for backward compatibility.
    var aggressionAxis: Double?
    var earlyAxis: Double?
    var riskAxis: Double?
    var consistencyAxis: Double?
    var calculatedAxis: Double?
    var dominantAxis: Double?

    var settings: CloudSettings?
}

struct CloudSettings: Codable, Sendable {
    var ruleSetJSON: String
    var opponentCount: Int
    var roundsPerGame: Int
    var soundEffectsEnabled: Bool
    var hapticsEnabled: Bool
    var foilEffectsEnabled: Bool
    var difficulty: String
}

struct CloudOpponentSnapshot: Codable, Sendable {
    var name: String
    var emoji: String
    var finishRank: String
    var xpEarned: Int
}

struct CloudGameSnapshot: Codable, Sendable {
    var id: UUID
    var date: Date
    var finishRank: String
    var xpEarned: Int
    var difficulty: String
    var roundsPlayed: Int
    var roundsWon: Int
    var cardsPlayed: Int
    var duration: Double
    var highlight: String
    var revolutionCount: Int
    var eightStopCount: Int
    var jokerPlayCount: Int
    var threeSpadeCount: Int
    var roundPointsTotal: Int
    var opponentBestPoints: Int
    var ruleSetUsed: Data
    var opponents: [CloudOpponentSnapshot]
}

// MARK: - Service

@MainActor
final class FirestoreService {
    private let db: Firestore

    init() {
        self.db = Firestore.firestore()
    }

    // MARK: Player document

    private func playerDoc(_ uid: String) -> DocumentReference {
        db.collection("players").document(uid)
    }

    private func gamesCollection(_ uid: String) -> CollectionReference {
        playerDoc(uid).collection("games")
    }

    private func friendsCollection(_ uid: String) -> CollectionReference {
        playerDoc(uid).collection("friends")
    }

    // MARK: Friend profile sync

    /// Propagates the user's current username/emoji/level into every friend's
    /// copy of this user. Called after any profile change so friends always see
    /// up-to-date info without a full re-fetch.
    func syncProfileToFriends(uid: String, username: String, emoji: String, level: Int) async {
        guard let snapshot = try? await friendsCollection(uid).getDocuments(),
              !snapshot.documents.isEmpty else { return }
        let batch = db.batch()
        for doc in snapshot.documents {
            let friendUID = doc.documentID
            let ref = friendsCollection(friendUID).document(uid)
            batch.updateData(["username": username, "emoji": emoji, "level": level], forDocument: ref)
        }
        try? await batch.commit()
    }

    /// Reads the player document. Returns nil when the doc doesn't exist (first sign-in
    /// on a new account / a wiped account).
    func fetchPlayer(uid: String) async throws -> CloudPlayerSnapshot? {
        let doc = try await playerDoc(uid).getDocument()
        // Older versions could leave a document holding only `lastActive` or an invite
        // code. That isn't a profile, so treat it as missing and let sync recreate it.
        guard doc.exists, doc.get("username") != nil else { return nil }
        return try doc.data(as: CloudPlayerSnapshot.self)
    }

    /// Writes (or overwrites) the player document. Adds a server timestamp under
    /// `updatedAt` so we can debug staleness later without touching the snapshot type.
    func writePlayer(uid: String, snapshot: CloudPlayerSnapshot) async throws {
        var data = try Firestore.Encoder().encode(snapshot)
        data["updatedAt"] = FieldValue.serverTimestamp()
        data["lastActive"] = FieldValue.serverTimestamp()
        try await playerDoc(uid).setData(data)
    }

    func touchLastActive(uid: String) async {
        // updateData fails on a missing document, which is what we want for new accounts.
        try? await playerDoc(uid).updateData(["lastActive": FieldValue.serverTimestamp()])
    }

    /// Creates the player document only if it doesn't already exist (new device,
    /// re-install, etc.). Returns true if a new document was created.
    @discardableResult
    func createPlayerIfMissing(uid: String, snapshot: CloudPlayerSnapshot) async throws -> Bool {
        if try await fetchPlayer(uid: uid) != nil { return false }
        try await writePlayer(uid: uid, snapshot: snapshot)
        return true
    }

    // MARK: Games subcollection

    /// Pulls the full set of cloud games. Limit is intentionally generous —
    /// players will rarely cross it, and the SDK's offline cache makes the
    /// repeated reads cheap.
    func fetchGames(uid: String, limit: Int = 500) async throws -> [CloudGameSnapshot] {
        let snapshot = try await gamesCollection(uid)
            .order(by: "date", descending: true)
            .limit(to: limit)
            .getDocuments()
        // One unreadable record shouldn't block the whole sync.
        return snapshot.documents.compactMap { try? $0.data(as: CloudGameSnapshot.self) }
    }

    /// Writes a single game document keyed by its UUID — idempotent on retries.
    func writeGame(uid: String, snapshot: CloudGameSnapshot) async throws {
        try gamesCollection(uid)
            .document(snapshot.id.uuidString)
            .setData(from: snapshot, merge: false) { _ in }
    }

    /// Batch-writes a group of games. Used when a guest signs in and we push
    /// their backlog all at once. Firestore batches cap at 500 ops; we chunk
    /// to stay well under that.
    func writeGames(uid: String, snapshots: [CloudGameSnapshot]) async throws {
        for chunk in snapshots.chunked(into: 400) {
            let batch = db.batch()
            for snap in chunk {
                let ref = gamesCollection(uid).document(snap.id.uuidString)
                try batch.setData(from: snap, forDocument: ref, merge: false)
            }
            try await batch.commit()
        }
    }

    // MARK: Username reservation

    private func usernameDoc(_ username: String) -> DocumentReference {
        db.collection("usernames").document(username.lowercased())
    }

    /// Returns true if `username` is free or already owned by `uid`.
    func isUsernameAvailable(_ username: String, uid: String) async throws -> Bool {
        let doc = try await usernameDoc(username).getDocument()
        guard doc.exists, let ownerUID = doc.data()?["uid"] as? String else { return true }
        return ownerUID == uid
    }

    /// Reserves a username for `uid`. Returns false (without throwing) if already taken by someone else.
    func claimUsername(_ username: String, uid: String) async throws -> Bool {
        let ref = usernameDoc(username)
        let doc = try await ref.getDocument()
        if doc.exists, let owner = doc.data()?["uid"] as? String, owner != uid {
            return false
        }
        try await ref.setData(["uid": uid])
        return true
    }

    /// Deletes a username reservation. Safe to call even if the document doesn't exist.
    func releaseUsername(_ username: String) async throws {
        try await usernameDoc(username).delete()
    }

    // MARK: Account deletion

    /// Deletes everything stored about the player: games, friendships on both sides,
    /// friend requests, invites, the username reservation and the player document.
    /// Must be called while the user is still authenticated — security rules
    /// require `request.auth.uid == uid` for all writes.
    func deletePlayerData(uid: String) async throws {
        let player = try await playerDoc(uid).getDocument()
        let friends = try await friendsCollection(uid).getDocuments().documents
        let requests = db.collection("friendRequests")

        var references = try await gamesCollection(uid).getDocuments().documents.map(\.reference)
        references += try await playerDoc(uid).collection("lobbyInvites").getDocuments().documents.map(\.reference)
        references += try await requests.whereField("fromUid", isEqualTo: uid).getDocuments().documents.map(\.reference)
        references += try await requests.whereField("toUid", isEqualTo: uid).getDocuments().documents.map(\.reference)
        references += friends.map(\.reference)
        references += friends.map { friendsCollection($0.documentID).document(uid) }

        for chunk in references.chunked(into: 400) {
            let batch = db.batch()
            chunk.forEach { batch.deleteDocument($0) }
            try await batch.commit()
        }

        if let username = player.get("username") as? String, !username.isEmpty,
           try await usernameDoc(username).getDocument().get("uid") as? String == uid {
            try await releaseUsername(username)
        }
        // Last, so a failure part-way through can be retried.
        try await playerDoc(uid).delete()
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0 ..< Swift.min($0 + size, count)])
        }
    }
}
