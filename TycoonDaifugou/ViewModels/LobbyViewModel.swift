import Foundation
import Observation

@Observable
@MainActor
final class LobbyViewModel {
    enum Phase: Equatable {
        case idle
        case searching
        case inLobby(lobbyId: String, inviteCode: String?)
        case error(String)

        static func == (lhs: Phase, rhs: Phase) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle), (.searching, .searching): return true
            case (.inLobby(let a, _), .inLobby(let b, _)): return a == b
            case (.error(let a), .error(let b)): return a == b
            default: return false
            }
        }
    }

    var phase: Phase = .idle
    var currentLobby: Lobby?
    var playerCount: Int = 4
    var inviteCodeInput: String = ""
    var isReady: Bool = false

    private let service: MultiplayerService
    private var searchTask: Task<Void, Never>?
    private var autoFillTask: Task<Void, Never>?
    let myUID: String?
    let playerDisplayName: String
    let playerEmoji: String
    let playerTitle: String
    let playerBorderID: String?
    let playerSkinID: String?

    init(service: MultiplayerService, myUID: String?, displayName: String = "Player", emoji: String = "😎", title: String = "Commoner", borderID: String? = nil, skinID: String? = nil) {
        self.service = service
        self.myUID = myUID
        self.playerDisplayName = displayName
        self.playerEmoji = emoji
        self.playerTitle = title
        self.playerBorderID = borderID
        self.playerSkinID = skinID
    }

    var lobbyId: String? {
        if case .inLobby(let id, _) = phase { return id }
        return nil
    }

    var inviteCode: String? {
        if case .inLobby(_, let code) = phase { return code }
        return nil
    }

    var isInLobby: Bool {
        if case .inLobby = phase { return true }
        return false
    }

    // MARK: - Actions

    func joinQuickPlay() {
        startSearch {
            try await self.service.joinQueue(maxPlayers: self.playerCount, displayName: self.playerDisplayName, emoji: self.playerEmoji, title: self.playerTitle, borderID: self.playerBorderID, skinID: self.playerSkinID)
        } onSuccess: { id in
            self.phase = .inLobby(lobbyId: id, inviteCode: nil)
            self.service.listenToLobby(lobbyId: id) { [weak self] lobby in self?.currentLobby = lobby }
            self.startAutoFillTimer(lobbyId: id)
            // Quick play has no shareable invite code — don't advertise presence
        }
    }

    func createPrivateRoom() {
        phase = .searching
        searchTask?.cancel()
        searchTask = Task {
            do {
                let (id, code) = try await service.createLobby(maxPlayers: playerCount, displayName: playerDisplayName, emoji: playerEmoji, title: playerTitle, borderID: playerBorderID, skinID: playerSkinID)
                guard !Task.isCancelled else { return }
                phase = .inLobby(lobbyId: id, inviteCode: code)
                service.listenToLobby(lobbyId: id) { [weak self] lobby in self?.currentLobby = lobby }
                startAutoFillTimer(lobbyId: id)
                if let uid = myUID { service.setActiveLobby(uid: uid, inviteCode: code) }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                phase = .error(error.localizedDescription)
            }
        }
    }

    func joinWithCode() {
        let code = inviteCodeInput.trimmingCharacters(in: .whitespaces)
        guard !code.isEmpty else { return }
        startSearch {
            try await self.service.joinWithCode(code, displayName: self.playerDisplayName, emoji: self.playerEmoji, title: self.playerTitle, borderID: self.playerBorderID, skinID: self.playerSkinID)
        } onSuccess: { id in
            self.phase = .inLobby(lobbyId: id, inviteCode: nil)
            self.service.listenToLobby(lobbyId: id) { [weak self] lobby in self?.currentLobby = lobby }
            self.startAutoFillTimer(lobbyId: id)
            // Share the invite code so friends can also join
            if let uid = self.myUID { self.service.setActiveLobby(uid: uid, inviteCode: code) }
        }
    }

    func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        phase = .idle
    }

    // Shared scaffolding for single-lobby-ID search flows.
    private func startSearch(
        fetch: @escaping () async throws -> String,
        onSuccess: @escaping (String) -> Void
    ) {
        phase = .searching
        searchTask?.cancel()
        searchTask = Task {
            do {
                let id = try await fetch()
                guard !Task.isCancelled else { return }
                onSuccess(id)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                phase = .error(error.localizedDescription)
            }
        }
    }

    func setReady() async {
        guard let id = lobbyId else { return }
        do {
            try await service.setReady(lobbyId: id)
            isReady = true
        } catch {
            phase = .error(error.localizedDescription)
        }
    }

    // Called when the game transitions to in_progress — lobby is no longer joinable.
    func clearLobbyPresence() {
        if let uid = myUID { service.setActiveLobby(uid: uid, inviteCode: nil) }
    }

    // Called when the local user taps Leave — cancels the lobby server-side for everyone.
    func leave() {
        if let id = lobbyId {
            Task { try? await service.leaveLobby(lobbyId: id) }
        }
        if let uid = myUID { service.setActiveLobby(uid: uid, inviteCode: nil) }
        cleanupLocally()
    }

    // Called when the lobby is cancelled externally (someone else left).
    func cleanupLocally() {
        searchTask?.cancel()
        searchTask = nil
        autoFillTask?.cancel()
        autoFillTask = nil
        service.stopListeningToLobby()
        currentLobby = nil
        isReady = false
        phase = .idle
    }

    // MARK: - Autofill timer

    private func startAutoFillTimer(lobbyId: String) {
        autoFillTask?.cancel()
        let delay = Double.random(in: 110...150)
        autoFillTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            try? await self.service.fillWithBots(lobbyId: lobbyId)
        }
    }

    func clearError() {
        if case .error = phase { phase = .idle }
    }
}
