import FirebaseFunctions
import Foundation
import Testing
@testable import TycoonDaifugou

@Suite("MultiplayerGameController")
@MainActor
struct MultiplayerGameControllerTests {

    // MARK: - Helpers

    private func makeController() -> MultiplayerGameController {
        MultiplayerGameController(lobbyId: "lobby", myUID: "me", service: MultiplayerService())
    }

    /// A 4-player state. `hands` maps uid to cards; anyone missing holds nothing.
    private func makeState(
        round: Int = 1,
        turn: String,
        hands: [String: [String]],
        finishRanks: [String: Int] = [:],
        trick: [[String]]? = nil,
        status: String = "in_progress",
        results: [String: [String: Int]]? = nil,
        configure: (inout RTDBGameState) -> Void = { _ in }
    ) -> RTDBGameState {
        let order = ["me", "a", "b", "c"]
        var state = RTDBGameState(
            phase: "playing",
            round: round,
            currentPlayerIndex: order.firstIndex(of: turn) ?? 0,
            currentPlayerUid: turn,
            playerOrder: order,
            players: Dictionary(uniqueKeysWithValues: order.map {
                ($0, RTDBPlayer(displayName: $0, hand: hands[$0], finishRank: finishRanks[$0]))
            }),
            currentTrick: trick,
            passCountSinceLastPlay: 0,
            isRevolutionActive: false,
            status: status,
            updatedAt: 0,
            roundResults: results
        )
        configure(&state)
        return state
    }

    private let fullHands = [
        "me": ["3D", "4D", "5D"], "a": ["6D", "7D"], "b": ["8D", "9D"], "c": ["10D", "JD"],
    ]
    private let meFirst = ["me": 1, "a": 2, "b": 3, "c": 4]
    private let meLast = ["me": 4, "a": 1, "b": 2, "c": 3]

    // MARK: - Scoring

    @Test("the final round still counts when an earlier round's results are on screen")
    func finalRoundCountsBehindOverlay() throws {
        let controller = makeController()
        controller.receive(makeState(round: 2, turn: "a", hands: fullHands, results: ["r1": meFirst]))
        controller.receive(makeState(round: 3, turn: "a", hands: fullHands, results: ["r1": meFirst, "r2": meFirst]))
        #expect(controller.pendingRoundResult?.roundNumber == 2)

        controller.receive(makeState(
            round: 3, turn: "a", hands: [:], status: "finished",
            results: ["r1": meFirst, "r2": meFirst, "r3": meFirst]
        ))

        #expect(controller.cumulativePoints(for: "me") == 90)
        #expect(controller.pendingRoundResult?.roundNumber == 3)
        #expect(controller.gameEndStats?.myFinalPoints == 90)
        #expect(controller.gameEndStats?.wasThreeRoundSweep == true)
    }

    @Test("receiving the same snapshot twice doesn't double the score")
    func repeatedSnapshotIsHarmless() {
        let controller = makeController()
        let state = makeState(round: 2, turn: "a", hands: fullHands, results: ["r1": meFirst])
        controller.receive(makeState(round: 1, turn: "a", hands: fullHands))
        controller.receive(state)
        controller.receive(state)
        #expect(controller.cumulativePoints(for: "me") == 30)
    }

    @Test("results stay on screen after the server deletes the finished game")
    func finishedGameSurvivesDeletion() {
        let controller = makeController()
        controller.receive(makeState(turn: "a", hands: [:], status: "finished", results: ["r1": meFirst]))
        controller.receive(nil)
        #expect(controller.isGameOver)
        #expect(controller.gameEndStats != nil)
    }

    // MARK: - Credit for special plays

    @Test("opponents' special plays earn me nothing")
    func opponentPlaysAreNotCredited() {
        let controller = makeController()
        controller.receive(makeState(turn: "a", hands: fullHands))
        controller.receive(makeState(turn: "me", hands: fullHands) {
            $0.revolutionEventCount = 1
            $0.jokerPlayedCount = 2
            $0.eightStopEventCount = 1
        })
        controller.receive(makeState(turn: "a", hands: [:], status: "finished", results: ["r1": meLast]) {
            $0.revolutionEventCount = 1
            $0.jokerPlayedCount = 2
            $0.eightStopEventCount = 1
        })
        #expect(controller.gameEndStats?.revolutionCount == 0)
        #expect(controller.gameEndStats?.jokerCount == 0)
        #expect(controller.gameEndStats?.eightStopCount == 0)
    }

    @Test("my own special plays are credited")
    func myPlaysAreCredited() {
        let controller = makeController()
        controller.receive(makeState(turn: "me", hands: fullHands))
        controller.receive(makeState(turn: "a", hands: fullHands) {
            $0.revolutionEventCount = 1
            $0.jokerPlayedCount = 1
        })
        controller.receive(makeState(turn: "a", hands: [:], status: "finished", results: ["r1": meFirst]) {
            $0.revolutionEventCount = 1
            $0.jokerPlayedCount = 1
        })
        #expect(controller.gameEndStats?.revolutionCount == 1)
        #expect(controller.gameEndStats?.jokerCount == 1)
    }

    @Test("finishing last with zero points is not a shut-out")
    func losingIsNotAShutOut() {
        let controller = makeController()
        controller.receive(makeState(turn: "a", hands: fullHands))
        controller.receive(makeState(turn: "a", hands: [:], status: "finished", results: ["r1": meLast]))
        let labels = controller.gameEndStats?.xpResult.bonuses.map(\.label) ?? []
        #expect(!labels.contains("Shut-out finish"))
    }

    @Test("emptying my hand while everyone else holds four or more cards is a shut-out")
    func shutOutIsRewarded() {
        let four = ["6D", "7D", "8D", "9D"]
        let controller = makeController()
        controller.receive(makeState(turn: "me", hands: ["me": ["3D"], "a": four, "b": four, "c": four]))
        controller.receive(makeState(
            turn: "a", hands: ["a": four, "b": four, "c": four], finishRanks: ["me": 1]
        ))
        controller.receive(makeState(turn: "a", hands: [:], status: "finished", results: ["r1": meFirst]))
        let labels = controller.gameEndStats?.xpResult.bonuses.map(\.label) ?? []
        #expect(labels.contains("Shut-out finish"))
    }

    // MARK: - Turn handling

    @Test("the leader of a trick can't pass")
    func leaderCannotPass() {
        let controller = makeController()
        controller.receive(makeState(turn: "me", hands: fullHands))
        #expect(!controller.canPass)
        controller.receive(makeState(turn: "me", hands: fullHands, trick: [["6S"]]))
        #expect(controller.canPass)
    }

    @Test("cards that left my hand are dropped from the selection")
    func staleSelectionIsPruned() {
        let controller = makeController()
        controller.receive(makeState(turn: "me", hands: fullHands))
        controller.toggleCard("3D")
        controller.toggleCard("4D")
        var hands = fullHands
        hands["me"] = ["4D", "5D"]
        controller.receive(makeState(turn: "me", hands: hands))
        #expect(controller.selectedCards == ["4D"])
    }

    // MARK: - Errors

    @Test("server outages are explained in plain words and stale moves stay silent")
    func errorMessages() {
        func message(_ code: FunctionsErrorCode) -> String? {
            MultiplayerError.message(for: NSError(domain: FunctionsErrorDomain, code: code.rawValue))
        }
        #expect(message(.internal)?.contains("isn't available right now") == true)
        #expect(message(.unavailable)?.contains("isn't available right now") == true)
        #expect(message(.aborted) == nil)
    }
}
