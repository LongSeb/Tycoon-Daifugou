import Foundation
import Observation
import UIKit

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
    private(set) var isSubmittingReady = false
    /// A failure while seated in a lobby. Shown as an alert so the player keeps their seat.
    var seatedError: String?

    /// True while my invite code is published to friends.
    private var isAdvertisingLobby = false
    private let service: MultiplayerService
    private var searchTask: Task<Void, Never>?
    private var autoFillTask: Task<Void, Never>?
    private var leaveTask: Task<Void, Never>?
    private var keepSeatTask: Task<Void, Never>?
    /// True once the lobby has listed me, so that missing from it means I lost the seat.
    private var hasSeenMySeat = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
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
            self.observeLobby(id)
            self.startAutoFillTimer(lobbyId: id)
            // Quick play has no shareable invite code — don't advertise presence
        }
    }

    func createPrivateRoom() {
        phase = .searching
        let earlier = settleEarlierRequests()
        searchTask = Task {
            await earlier.value
            guard !Task.isCancelled else { return }
            do {
                let (id, code) = try await service.createLobby(maxPlayers: playerCount, displayName: playerDisplayName, emoji: playerEmoji, title: playerTitle, borderID: playerBorderID, skinID: playerSkinID)
                guard !Task.isCancelled else {
                    try? await service.leaveLobby(lobbyId: id)
                    return
                }
                phase = .inLobby(lobbyId: id, inviteCode: code)
                observeLobby(id)
                advertiseLobby(inviteCode: code)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                phase = MultiplayerError.message(for: error).map(Phase.error) ?? .idle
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
            self.observeLobby(id)
            // Share the invite code so friends can also join
            self.advertiseLobby(inviteCode: code)
        }
    }

    func cancelSearch() {
        searchTask?.cancel()
        phase = .idle
    }

    /// The server hands a player back the lobby they are already in, so a search must not
    /// start until an earlier cancel or leave has gone through. Otherwise that late
    /// request would give up the new seat.
    private func settleEarlierRequests() -> Task<Void, Never> {
        let search = searchTask
        let leave = leaveTask
        search?.cancel()
        return Task {
            await search?.value
            await leave?.value
        }
    }

    // Shared scaffolding for single-lobby-ID search flows.
    private func startSearch(
        fetch: @escaping () async throws -> String,
        onSuccess: @escaping (String) -> Void
    ) {
        phase = .searching
        let earlier = settleEarlierRequests()
        searchTask = Task {
            await earlier.value
            guard !Task.isCancelled else { return }
            do {
                let id = try await fetch()
                guard !Task.isCancelled else {
                    // Cancelled after the server had already seated us: give the seat back.
                    try? await service.leaveLobby(lobbyId: id)
                    return
                }
                onSuccess(id)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                phase = MultiplayerError.message(for: error).map(Phase.error) ?? .idle
            }
        }
    }

    func setReady() async {
        guard let id = lobbyId, !isSubmittingReady else { return }
        isSubmittingReady = true
        defer { isSubmittingReady = false }
        do {
            try await service.setReady(lobbyId: id)
            guard lobbyId == id else { return }
            isReady = true
        } catch {
            guard lobbyId == id else { return }
            seatedError = MultiplayerError.message(for: error)
        }
    }

    // Called when the game transitions to in_progress — lobby is no longer joinable.
    func clearLobbyPresence() {
        guard isAdvertisingLobby, let uid = myUID else { return }
        isAdvertisingLobby = false
        service.setActiveLobby(uid: uid, inviteCode: nil)
    }

    private func observeLobby(_ id: String) {
        hasSeenMySeat = false
        service.listenToLobby(lobbyId: id) { [weak self] lobby in self?.receive(lobby, for: id) }
        startKeepingSeat(id)
    }

    func receive(_ lobby: Lobby?, for id: String) {
        guard lobbyId == id else { return }
        if let lobby, let myUID {
            guard lobby.players.contains(where: { $0.uid == myUID }) else {
                // Without having been listed yet, this is an outdated copy from the cache.
                if hasSeenMySeat { loseSeat() }
                return
            }
            hasSeenMySeat = true
        }
        let isStarting = lobby?.startingAt != nil && lobby?.startingAt != currentLobby?.startingAt
        currentLobby = lobby
        // The server deals once it has heard from everyone, so don't make them wait.
        if isStarting, lobby?.status != "in_progress" { startKeepingSeat(id) }
    }

    // MARK: - Keeping the seat

    /// The server gives away the seat of a player it hasn't heard from for 30 seconds.
    private func startKeepingSeat(_ id: String) {
        keepSeatTask?.cancel()
        keepSeatTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.lobbyId == id, self.currentLobby?.status != "in_progress" else { return }
                var pause = Duration.seconds(10)
                do {
                    let seated = try await self.service.keepSeat(lobbyId: id)
                    guard !Task.isCancelled, self.lobbyId == id else { return }
                    if !seated {
                        self.loseSeat()
                        return
                    }
                } catch {
                    pause = .seconds(3)
                }
                try? await Task.sleep(for: pause)
            }
        }
    }

    /// iOS suspends an app within seconds of leaving it. Asking for more time (about 30
    /// seconds) keeps the seat through a quick trip to another app, say to send the code.
    func didEnterBackground() {
        guard isInLobby, currentLobby?.status != "in_progress", backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Keep lobby seat") { [weak self] in
            self?.endBackgroundTask()
        }
    }

    func didBecomeActive() {
        endBackgroundTask()
        if let id = lobbyId, currentLobby?.status != "in_progress" { startKeepingSeat(id) }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// The server gave my seat away while I was out of reach.
    private func loseSeat() {
        // An invite code still works, so offer the way back.
        let rejoin = currentLobby?.inviteCode.map { "Join again with code \($0)." } ?? "Join again to find a new match."
        cleanupLocally()
        phase = .error("You were away for a while, so your seat was given up. \(rejoin)")
    }

    private func advertiseLobby(inviteCode: String) {
        guard let uid = myUID else { return }
        isAdvertisingLobby = true
        service.setActiveLobby(uid: uid, inviteCode: inviteCode)
    }

    // Called when the local user taps Leave — cancels the lobby server-side for everyone.
    func leave() {
        if let id = lobbyId {
            leaveTask = Task { [service] in try? await service.leaveLobby(lobbyId: id) }
        }
        cleanupLocally()
    }

    // Called when the lobby is cancelled externally (someone else left).
    func cleanupLocally() {
        searchTask?.cancel()
        autoFillTask?.cancel()
        autoFillTask = nil
        keepSeatTask?.cancel()
        keepSeatTask = nil
        endBackgroundTask()
        service.stopListeningToLobby()
        clearLobbyPresence()
        currentLobby = nil
        seatedError = nil
        isReady = false
        phase = .idle
    }

    // MARK: - Autofill timer

    private func startAutoFillTimer(lobbyId: String) {
        autoFillTask?.cancel()
        var delay = Double.random(in: 110...150)
        #if DEBUG
        if FirebaseEmulators.isRequested { delay = 3 }
        #endif
        autoFillTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            for _ in 0..<5 {
                guard let self, !Task.isCancelled,
                      self.lobbyId == lobbyId, self.currentLobby?.status != "in_progress"
                else { return }
                do {
                    try await self.service.fillWithBots(lobbyId: lobbyId)
                    return
                } catch {
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                }
            }
        }
    }

    func clearError() {
        if case .error = phase { phase = .idle }
    }
}
