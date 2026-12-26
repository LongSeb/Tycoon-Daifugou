import FirebaseDatabase
import FirebaseFirestore
import FirebaseFunctions
import Foundation

private let playersCollection = Firestore.firestore().collection("players")

@MainActor
final class MultiplayerService {
    private let functions: Functions
    private let rtdb: Database
    private let firestore: Firestore

    private var gameObserverHandle: UInt?
    private var gameRef: DatabaseReference?
    private var lobbyListener: ListenerRegistration?

    private var emoteRef: DatabaseReference?
    private var emoteAddedHandle: UInt?
    private var emoteChangedHandle: UInt?
    private var emoteSessionStart = Date()

    init() {
        self.functions = Functions.functions()
        self.rtdb = Database.database()
        self.firestore = Firestore.firestore()
        // Emulator configuration is applied globally in TycoonDaifugouApp.init().
    }

    // MARK: - Callable functions

    func createLobby(maxPlayers: Int, displayName: String, emoji: String, title: String, borderID: String?, skinID: String?) async throws -> (lobbyId: String, inviteCode: String) {
        var params: [String: Any] = ["maxPlayers": maxPlayers, "displayName": displayName, "emoji": emoji, "title": title]
        if let borderID { params["borderID"] = borderID }
        if let skinID { params["equippedSkinID"] = skinID }
        let result = try await functions.httpsCallable("createLobby").call(params)
        guard let data = result.data as? [String: Any],
              let lobbyId = data["lobbyId"] as? String,
              let inviteCode = data["inviteCode"] as? String
        else { throw MultiplayerError.unexpectedResponse }
        return (lobbyId, inviteCode)
    }

    func joinWithCode(_ code: String, displayName: String, emoji: String, title: String, borderID: String?, skinID: String?) async throws -> String {
        var params: [String: Any] = ["inviteCode": code, "displayName": displayName, "emoji": emoji, "title": title]
        if let borderID { params["borderID"] = borderID }
        if let skinID { params["equippedSkinID"] = skinID }
        let result = try await functions.httpsCallable("joinWithCode").call(params)
        guard let data = result.data as? [String: Any],
              let lobbyId = data["lobbyId"] as? String
        else { throw MultiplayerError.unexpectedResponse }
        return lobbyId
    }

    func joinQueue(maxPlayers: Int, displayName: String, emoji: String, title: String, borderID: String?, skinID: String?) async throws -> String {
        var params: [String: Any] = ["maxPlayers": maxPlayers, "displayName": displayName, "emoji": emoji, "title": title]
        if let borderID { params["borderID"] = borderID }
        if let skinID { params["equippedSkinID"] = skinID }
        let result = try await functions.httpsCallable("joinQueue").call(params)
        guard let data = result.data as? [String: Any],
              let lobbyId = data["lobbyId"] as? String
        else { throw MultiplayerError.unexpectedResponse }
        return lobbyId
    }

    func setReady(lobbyId: String) async throws {
        _ = try await functions.httpsCallable("setReady").call(["lobbyId": lobbyId])
    }

    func submitAction(lobbyId: String, action: MultiplayerAction) async throws {
        _ = try await functions.httpsCallable("submitAction").call([
            "lobbyId": lobbyId,
            "action":  action.asDict,
        ])
    }

    func fillWithBots(lobbyId: String) async throws {
        _ = try await functions.httpsCallable("fillWithBots").call(["lobbyId": lobbyId])
    }

    func leaveLobby(lobbyId: String) async throws {
        _ = try await functions.httpsCallable("leaveLobby").call(["lobbyId": lobbyId])
    }

    func abandonGame(lobbyId: String) async throws {
        _ = try await functions.httpsCallable("abandonGame").call(["lobbyId": lobbyId])
    }

    // MARK: - Firestore lobby listener

    func listenToLobby(lobbyId: String, onChange: @escaping (Lobby?) -> Void) {
        lobbyListener?.remove()
        lobbyListener = firestore
            .collection("lobbies")
            .document(lobbyId)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard self != nil else { return }
                let lobby = snapshot.flatMap { snap in
                    snap.exists ? try? snap.data(as: Lobby.self) : nil
                }
                Task { @MainActor in onChange(lobby) }
            }
    }

    func stopListeningToLobby() {
        lobbyListener?.remove()
        lobbyListener = nil
    }

    // MARK: - RTDB game listener

    /// `onFailure` receives a user-facing message when the server refuses the
    /// subscription or sends a game this version of the app can't read.
    func listenToGame(
        lobbyId: String,
        onChange: @escaping (RTDBGameState?) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        stopListeningToGame()

        let ref = rtdb.reference(withPath: "games/\(lobbyId)")
        gameRef = ref
        gameObserverHandle = ref.observe(.value, with: { snapshot in
            guard let value = snapshot.value, !(value is NSNull) else {
                Task { @MainActor in onChange(nil) }
                return
            }
            // RTDB coerces objects whose keys are all consecutive integers into
            // NSArrays. Guard against this for `roundResults` (keyed "r1", "r2"
            // now, but defensive in case of any leftover data in old format).
            var root = value
            if var dict = value as? [String: Any],
               let arr = dict["roundResults"] as? [Any] {
                var fixed: [String: Any] = [:]
                for (i, item) in arr.enumerated() {
                    if let item = item as? [String: Any], !item.isEmpty {
                        fixed["r\(i)"] = item
                    }
                }
                dict["roundResults"] = fixed.isEmpty ? nil : fixed
                root = dict
            }
            if let data = try? JSONSerialization.data(withJSONObject: root),
               let state = try? JSONDecoder().decode(RTDBGameState.self, from: data) {
                Task { @MainActor in onChange(state) }
            } else {
                Task { @MainActor in
                    onFailure("This game couldn't be loaded. Check the App Store for an update.")
                }
            }
        }, withCancel: { _ in
            Task { @MainActor in
                onFailure("Lost access to this game. Leave and try again.")
            }
        })
    }

    func stopListeningToGame() {
        if let ref = gameRef, let handle = gameObserverHandle {
            ref.removeObserver(withHandle: handle)
        }
        gameRef = nil
        gameObserverHandle = nil
    }

    func stopAll() {
        stopListeningToLobby()
        stopListeningToGame()
        stopListeningToEmotes()
    }

    // MARK: - Emote RTDB

    func sendEmote(lobbyId: String, uid: String, emoji: String) {
        let data: [String: Any] = ["emoji": emoji, "ts": Date().timeIntervalSince1970 * 1000]
        rtdb.reference(withPath: "emotes/\(lobbyId)/\(uid)").setValue(data)
    }

    func listenToEmotes(lobbyId: String, onChange: @escaping (String, String) -> Void) {
        stopListeningToEmotes()
        emoteSessionStart = Date()
        let ref = rtdb.reference(withPath: "emotes/\(lobbyId)")
        emoteRef = ref

        let handler: (DataSnapshot) -> Void = { [weak self] snapshot in
            guard let self,
                  let value = snapshot.value as? [String: Any],
                  let emoji = value["emoji"] as? String else { return }
            if let ts = value["ts"] as? Double {
                let emoteDate = Date(timeIntervalSince1970: ts / 1000)
                let cutoff = self.emoteSessionStart.addingTimeInterval(-5)
                guard emoteDate > cutoff else { return }
            }
            let uid = snapshot.key
            Task { @MainActor in onChange(uid, emoji) }
        }

        emoteAddedHandle = ref.observe(.childAdded, with: handler)
        emoteChangedHandle = ref.observe(.childChanged, with: handler)
    }

    // MARK: - Lobby presence (for friends list)

    /// Writes the player's current invite code so friends can see and join.
    /// Pass nil to clear presence (on leave / game starts).
    func setActiveLobby(uid: String, inviteCode: String?) {
        let value: Any = inviteCode.map { $0 as Any } ?? FieldValue.delete()
        // updateData, not setData: this must never create a player document on its own,
        // because a document without a profile can't be synced.
        playersCollection.document(uid).updateData(["activeInviteCode": value])
    }

    func stopListeningToEmotes() {
        if let ref = emoteRef {
            if let h = emoteAddedHandle { ref.removeObserver(withHandle: h) }
            if let h = emoteChangedHandle { ref.removeObserver(withHandle: h) }
        }
        emoteRef = nil
        emoteAddedHandle = nil
        emoteChangedHandle = nil
    }
}
