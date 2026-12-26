import Foundation
import Testing
@testable import TycoonDaifugou

@Suite("LobbyViewModel")
@MainActor
struct LobbyViewModelTests {
    private func makeSeated() -> LobbyViewModel {
        let viewModel = LobbyViewModel(service: MultiplayerService(), myUID: "me")
        viewModel.phase = .inLobby(lobbyId: "lobby", inviteCode: nil)
        return viewModel
    }

    private func lobby(_ uids: [String], status: String = "waiting", code: String? = nil) -> Lobby {
        Lobby(
            status: status,
            inviteCode: code,
            players: uids.map { LobbyPlayer(uid: $0, displayName: $0, ready: false) },
            maxPlayers: 4
        )
    }

    private func isError(_ viewModel: LobbyViewModel, mentioning text: String) -> Bool {
        if case .error(let message) = viewModel.phase { return message.contains(text) }
        return false
    }

    @Test("losing the seat leaves the waiting room with an explanation and a way back")
    func losingSeatExplains() {
        let viewModel = makeSeated()
        viewModel.receive(lobby(["me", "a"], code: "ABC234"), for: "lobby")
        viewModel.receive(lobby(["a"], code: "ABC234"), for: "lobby")
        #expect(isError(viewModel, mentioning: "ABC234"))
        #expect(viewModel.currentLobby == nil)
    }

    @Test("a match that starts without me is never opened")
    func matchWithoutMe() {
        let viewModel = makeSeated()
        viewModel.receive(lobby(["me", "a"]), for: "lobby")
        viewModel.receive(lobby(["a", "b"], status: "in_progress"), for: "lobby")
        #expect(isError(viewModel, mentioning: "seat was given up"))
    }

    @Test("an outdated cached lobby from before I joined is ignored")
    func outdatedCopy() {
        let viewModel = makeSeated()
        viewModel.receive(lobby(["a"]), for: "lobby")
        #expect(viewModel.isInLobby)
        #expect(viewModel.currentLobby == nil)
        viewModel.receive(lobby(["a", "me"]), for: "lobby")
        #expect(viewModel.currentLobby?.players.count == 2)
    }

    @Test("other players coming and going, and a match starting, leave my seat alone")
    func othersMove() {
        let viewModel = makeSeated()
        viewModel.receive(lobby(["me", "a"]), for: "lobby")
        viewModel.receive(lobby(["me"]), for: "lobby")
        viewModel.receive(lobby(["me", "b"], status: "in_progress"), for: "lobby")
        #expect(viewModel.isInLobby)
        #expect(viewModel.currentLobby?.status == "in_progress")
    }

    @Test("updates that arrive after leaving are ignored")
    func lateUpdate() {
        let viewModel = makeSeated()
        viewModel.cleanupLocally()
        viewModel.receive(lobby(["a"]), for: "lobby")
        #expect(viewModel.phase == .idle)
        #expect(viewModel.currentLobby == nil)
    }
}
