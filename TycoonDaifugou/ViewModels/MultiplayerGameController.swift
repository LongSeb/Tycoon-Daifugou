import Foundation
import Observation
import TycoonDaifugouKit

@Observable
@MainActor
final class MultiplayerGameController {
    private(set) var state: RTDBGameState?
    private(set) var selectedCards: Set<String> = []
    private(set) var isSubmitting: Bool = false
    private(set) var error: String?
    private(set) var activeEmotes: [String: String] = [:]

    // MARK: - Inter-round results

    /// Set when a round ends; nil'd when the user advances past the overlay.
    private(set) var pendingRoundResult: RoundResult? = nil

    // My own share of the table's special plays, for XP and lifetime stats.
    private var myRevolutions = 0
    private var myCounterRevolutions = 0
    private var myEightStops = 0
    private var myThreeSpades = 0
    private var myJokers = 0
    private var wasShutOut = false
    private var uidToPlayerID: [String: PlayerID] = [:]

    func continueToNextRound() {
        pendingRoundResult = nil
    }

    func cumulativePoints(for uid: String) -> Int {
        guard let state else { return 0 }
        return cumulativePoints(for: uid, throughRound: state.round, in: state)
    }

    /// Derived from the server's round results every time, so a missed or repeated
    /// snapshot can never leave the score wrong.
    private func cumulativePoints(for uid: String, throughRound lastRound: Int, in state: RTDBGameState) -> Int {
        guard lastRound >= 1 else { return 0 }
        return (1...lastRound).reduce(0) { total, round in
            guard let rank = state.roundResults?["r\(round)"]?[uid] else { return total }
            let title = Scoring.title(forFinishPosition: rank - 1, playerCount: state.playerOrder.count)
            return total + roundPoints(for: title)
        }
    }

    /// Returns the title a player carries into the current round, derived from the
    /// most recently completed round's finish ranks. Nil during the very first round.
    func carryOverTitle(for uid: String) -> String? {
        guard let state else { return nil }
        let completedRound = state.isFinished ? state.round : state.round - 1
        guard completedRound > 0 else { return nil }
        let key = "r\(completedRound)"
        guard let finishRank = state.roundResults?[key]?[uid] else { return nil }
        let position = finishRank - 1
        let title = Scoring.title(forFinishPosition: position, playerCount: state.playerOrder.count)
        return title.displayName
    }

    // MARK: -

    private var emoteClearTasks: [String: Task<Void, Never>] = [:]

    private(set) var xpAwarded = false
    /// Cached when the game ends; read by the game-over overlay for XP display.
    private(set) var gameEndStats: MultiplayerEndStats?
    /// Player's XP before this game — set by the coordinator at game start.
    private(set) var xpBeforeGame: Int = 0
    private var lastDailyBonusDateAtStart: Date?
    private var gameStartDate: Date?

    let lobbyId: String
    let myUID: String

    private let service: MultiplayerService

    init(lobbyId: String, myUID: String, service: MultiplayerService) {
        self.lobbyId = lobbyId
        self.myUID = myUID
        self.service = service
    }

    /// Called by the coordinator before the game starts so the overlay can show
    /// accurate XP-before / level information without waiting for a save.
    func configure(xpBefore: Int, lastDailyBonusDate: Date?) {
        xpBeforeGame = xpBefore
        lastDailyBonusDateAtStart = lastDailyBonusDate
    }

    // MARK: - Derived state

    var isMyTurn: Bool { state?.currentPlayerUid == myUID }

    var myHand: [String] { state?.myHand ?? [] }

    /// The leader of a trick has to play something.
    var canPass: Bool { isMyTurn && !isSubmitting && !currentTrick.isEmpty }

    var isGameOver: Bool { state?.isFinished ?? false }
    var isAbandoned: Bool { state?.isAbandoned ?? false }
    var abandonedByName: String? { state?.abandonedBy }

    var currentTrick: [[String]] { state?.currentTrickSafe ?? [] }

    var topPlay: [String]? { currentTrick.last }

    var lastPlayedByUID: String? {
        guard let index = state?.lastPlayedByIndex,
              let order = state?.playerOrder,
              index < order.count else { return nil }
        return order[index]
    }

    var mySkin: CardSkin { skin(for: myUID) }

    func skin(for uid: String) -> CardSkin {
        guard let skinID = state?.players[uid]?.equippedSkinID else {
            return UnlockRegistry.defaultSkin
        }
        return UnlockRegistry.skin(withID: skinID) ?? UnlockRegistry.defaultSkin
    }

    func displayName(for uid: String) -> String {
        state?.players[uid]?.displayName ?? uid
    }

    func cardCount(for uid: String) -> Int {
        state?.players[uid]?.cardCount ?? 0
    }

    func finishRank(for uid: String) -> Int? {
        state?.players[uid]?.finishRank
    }

    var bankruptedPlayerUID: String? { state?.bankruptedPlayerUid }

    func isBankrupt(_ uid: String) -> Bool { state?.bankruptedPlayerUid == uid }

    // MARK: - Listening

    func startListening() {
        service.listenToGame(
            lobbyId: lobbyId,
            uid: myUID,
            onChange: { [weak self] in self?.receive($0) },
            onFailure: { [weak self] in self?.listeningFailed($0) }
        )
        service.listenToEmotes(lobbyId: lobbyId) { [weak self] uid, emoji in
            self?.showEmote(uid: uid, emoji: emoji)
        }
    }

    /// Finished games are deleted server-side, which also ends access to them. The results
    /// on screen must survive that without an alert.
    func listeningFailed(_ message: String) {
        guard !isGameOver, !isAbandoned else { return }
        error = message
    }

    /// Folds one server snapshot into local state. Internal so tests can replay games.
    func receive(_ newState: RTDBGameState) {
        let previous = state
        state = newState

        if let previous {
            creditMyPlay(from: previous, to: newState)

            if newState.isFinished && !previous.isFinished {
                buildRoundResult(for: newState.round, from: newState)
            } else if newState.round > previous.round {
                buildRoundResult(for: newState.round - 1, from: newState)
            }
        } else {
            gameStartDate = Date()
        }

        // Cache end stats once the game is finished so the overlay can show XP.
        if newState.isFinished && gameEndStats == nil {
            gameEndStats = computeEndStats()
        }

        if newState.currentPlayerUid == myUID {
            selectedCards.formIntersection(myHand)
        } else {
            selectedCards = []
        }
    }

    /// The server's event counters cover the whole table. Only the player whose turn
    /// it was can have moved them, so that's how events are credited to me.
    private func creditMyPlay(from previous: RTDBGameState, to newState: RTDBGameState) {
        guard previous.currentPlayerUid == myUID, !previous.isFinished else { return }
        // After a dropped connection one snapshot can hold several players' moves.
        if let before = previous.moveCount, let after = newState.moveCount, after != before + 1 { return }

        func gained(_ counter: KeyPath<RTDBGameState, Int?>) -> Int {
            max(0, (newState[keyPath: counter] ?? 0) - (previous[keyPath: counter] ?? 0))
        }
        myRevolutions += gained(\.revolutionEventCount)
        myCounterRevolutions += gained(\.counterRevolutionEventCount)
        myEightStops += gained(\.eightStopEventCount)
        myThreeSpades += gained(\.threeSpadeEventCount)
        myJokers += gained(\.jokerPlayedCount)

        if emptiedMyHand(from: previous, to: newState) {
            let bankrupted = [
                previous.bankruptedPlayerUid, newState.bankruptedPlayerUid,
                playerBankruptedByMyFinish(in: previous),
            ]
            let fewestCardsLeft = previous.players
                .filter { uid, player in
                    uid != myUID && !player.isFinished && !bankrupted.contains(uid)
                }
                .map(\.value.cardCount)
                .min() ?? 0
            if fewestCardsLeft >= 4 { wasShutOut = true }
        }
    }

    /// Finishing first bankrupts a defending Tycoon. Worked out here because the server
    /// clears `bankruptedPlayerUid` when the same play also deals the next round.
    private func playerBankruptedByMyFinish(in previous: RTDBGameState) -> String? {
        guard previous.settings?.bankruptcyEnabled ?? true,
              previous.playerOrder.count >= 3,
              !previous.players.values.contains(where: \.isFinished),
              previous.defendingMillionaireUid != myUID
        else { return nil }
        return previous.defendingMillionaireUid
    }

    private func emptiedMyHand(from previous: RTDBGameState, to newState: RTDBGameState) -> Bool {
        guard let before = previous.players[myUID], !before.isFinished, before.cardCount > 0 else {
            return false
        }
        // When my play ends the round, the new state may already hold the next deal.
        // Only the last player standing still had cards at that point.
        if newState.round > previous.round || newState.isFinished {
            guard let rank = newState.roundResults?["r\(previous.round)"]?[myUID] else { return false }
            return rank < newState.playerOrder.count
        }
        return newState.players[myUID]?.cardCount == 0
    }

    func stopListening() {
        service.stopListeningToGame()
        service.stopListeningToEmotes()
    }

    func sendEmote(_ emoji: String) {
        service.sendEmote(lobbyId: lobbyId, uid: myUID, emoji: emoji)
    }

    private func showEmote(uid: String, emoji: String) {
        activeEmotes[uid] = emoji
        emoteClearTasks[uid]?.cancel()
        emoteClearTasks[uid] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.activeEmotes.removeValue(forKey: uid)
            self?.emoteClearTasks.removeValue(forKey: uid)
        }
    }

    // MARK: - Card selection

    func toggleCard(_ cardString: String) {
        guard isMyTurn else { return }
        if selectedCards.contains(cardString) {
            selectedCards.remove(cardString)
        } else {
            selectedCards.insert(cardString)
        }
    }

    func clearSelection() {
        selectedCards = []
    }

    // MARK: - Actions

    func submitPlay() async {
        guard isMyTurn, !selectedCards.isEmpty, !isSubmitting else { return }
        let cards = Array(selectedCards).sorted()
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await service.submitAction(lobbyId: lobbyId, action: .play(cards: cards))
            selectedCards = []
        } catch {
            self.error = MultiplayerError.message(for: error)
        }
    }

    func submitPass() async {
        guard canPass else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await service.submitAction(lobbyId: lobbyId, action: .pass)
        } catch {
            self.error = MultiplayerError.message(for: error)
        }
    }

    func clearError() { error = nil }

    func abandon() async {
        do {
            try await service.abandonGame(lobbyId: lobbyId)
        } catch {
            // Ignore — we're leaving regardless
        }
    }

    // MARK: - Round result helpers

    private func stablePlayerID(for uid: String) -> PlayerID {
        if let existing = uidToPlayerID[uid] { return existing }
        let new = PlayerID()
        uidToPlayerID[uid] = new
        return new
    }

    private func roundPoints(for title: Title) -> Int {
        switch title {
        case .millionaire: return 30
        case .rich:        return 20
        case .commoner, .poor: return 10
        case .beggar:      return 0
        }
    }

    // MARK: - XP / end stats

    /// Returns the cached end stats and marks XP as awarded so `saveMultiplayerGame`
    /// is only called once. Returns nil if already awarded or game not finished.
    func buildEndStats() -> MultiplayerEndStats? {
        guard !xpAwarded else { return nil }
        let stats = gameEndStats ?? computeEndStats()
        gameEndStats = stats
        xpAwarded = true
        return stats
    }

    /// Pure computation — no side effects. Called both to pre-cache stats for the
    /// overlay and as a fallback inside `buildEndStats()`.
    private func computeEndStats() -> MultiplayerEndStats? {
        guard let state, state.isFinished else { return nil }
        let lastDailyBonusDate = lastDailyBonusDateAtStart

        let playerCount = state.playerOrder.count
        let totalRounds = state.round
        let myPoints = cumulativePoints(for: myUID)

        var myFinalTitle = "Commoner"
        var roundsWon = 0
        var roundsAsTycoon = 0
        var comebackCount = 0
        var comebackOpportunities = 0
        var roundFinishPositions: [Int] = []

        for round in 1...max(1, totalRounds) {
            let key = "r\(round)"
            guard let ranks = state.roundResults?[key],
                  let myRank = ranks[myUID] else { continue }
            let myTitle = Scoring.title(forFinishPosition: myRank - 1, playerCount: playerCount)

            let position: Int
            switch myTitle {
            case .millionaire:     position = 1
            case .rich:            position = 2
            case .commoner, .poor: position = 3
            case .beggar:          position = 4
            }
            roundFinishPositions.append(position)

            if myTitle == .millionaire || myTitle == .rich { roundsWon += 1 }
            if myTitle == .millionaire { roundsAsTycoon += 1 }
            if round == totalRounds { myFinalTitle = myTitle.displayName }

            guard round > 1 else { continue }
            let prevKey = "r\(round - 1)"
            if let prevRanks = state.roundResults?[prevKey],
               let prevMyRank = prevRanks[myUID] {
                let prevTitle = Scoring.title(forFinishPosition: prevMyRank - 1, playerCount: playerCount)
                if prevTitle == .poor || prevTitle == .beggar {
                    comebackOpportunities += 1
                    if myTitle == .millionaire || myTitle == .rich {
                        comebackCount += 1
                    }
                }
            }
        }

        let wasThreeRoundSweep = roundsAsTycoon == totalRounds && totalRounds == 3

        let isFirstGameOfDay: Bool = {
            guard let last = lastDailyBonusDate else { return true }
            return Date().timeIntervalSince(last) >= 25 * 3600
        }()

        let revCount = myRevolutions
        let counterRevCount = myCounterRevolutions
        let eightCount = myEightStops
        let threeCount = myThreeSpades
        let jokerCount = myJokers

        let xpResult = XPRewardCalculator.compute(
            cumulativePoints: myPoints,
            revolutionsTriggered: revCount - counterRevCount,
            counterRevolutionsTriggered: counterRevCount,
            jokersPlayed: jokerCount,
            wasThreeRoundSweep: wasThreeRoundSweep,
            wasShutOut: wasShutOut,
            comebackRounds: comebackCount,
            isFirstGameOfDay: isFirstGameOfDay
        )

        let opponents: [MultiplayerEndStats.OpponentResult] = state.playerOrder
            .filter { $0 != myUID }
            .map { uid in
                let p = state.players[uid]
                let lastKey = "r\(totalRounds)"
                let finishTitle: String
                if let ranks = state.roundResults?[lastKey], let opRank = ranks[uid] {
                    finishTitle = Scoring.title(
                        forFinishPosition: opRank - 1, playerCount: playerCount
                    ).displayName
                } else {
                    finishTitle = "Commoner"
                }
                return MultiplayerEndStats.OpponentResult(
                    displayName: p?.displayName ?? uid,
                    emoji: p?.emoji ?? "🎴",
                    finishTitle: finishTitle,
                    finalPoints: cumulativePoints(for: uid)
                )
            }

        let opponentBestPoints = opponents.map(\.finalPoints).max() ?? 0

        let highlight: String
        if threeCount > 0 {
            highlight = threeCount == 1 ? "3♠ Reversal · Online" : "\(threeCount)× 3♠ Reversal · Online"
        } else if revCount > 0 {
            highlight = revCount == 1 ? "Revolution · Online" : "\(revCount)× Revolution · Online"
        } else if eightCount > 0 {
            highlight = eightCount == 1 ? "8-Stop · Online" : "\(eightCount)× 8-Stop · Online"
        } else {
            highlight = "\(totalRounds)-round online match · \(myFinalTitle) finish"
        }

        let duration = gameStartDate.map { Date().timeIntervalSince($0) } ?? 0

        return MultiplayerEndStats(
            myFinalTitle: myFinalTitle,
            myFinalPoints: myPoints,
            opponentBestPoints: opponentBestPoints,
            roundsPlayed: totalRounds,
            roundsWon: roundsWon,
            revolutionCount: revCount,
            eightStopCount: eightCount,
            threeSpadeCount: threeCount,
            jokerCount: jokerCount,
            roundFinishPositions: roundFinishPositions,
            comebackCount: comebackCount,
            comebackOpportunities: comebackOpportunities,
            wasThreeRoundSweep: wasThreeRoundSweep,
            isFirstGameOfDay: isFirstGameOfDay,
            xpResult: xpResult,
            highlight: highlight,
            opponents: opponents,
            duration: duration
        )
    }

    /// Builds a `RoundResult` for the given round using data already written to
    /// `roundResults` in the state snapshot and sets it as `pendingRoundResult`.
    private func buildRoundResult(for roundNumber: Int, from state: RTDBGameState) {
        let key = "r\(roundNumber)"
        guard let ranks = state.roundResults?[key] else { return }
        let playerCount = state.playerOrder.count

        var results: [PlayerRoundResult] = []
        for uid in state.playerOrder {
            guard let finishRank = ranks[uid] else { continue }
            let position = finishRank - 1
            let title = Scoring.title(forFinishPosition: position, playerCount: playerCount)
            let points = roundPoints(for: title)
            let player = state.players[uid]
            results.append(PlayerRoundResult(
                playerID: stablePlayerID(for: uid),
                name: uid == myUID ? "You" : (player?.displayName ?? uid),
                emoji: player?.emoji ?? "🎴",
                isHuman: uid == myUID,
                title: title,
                pointsEarned: points,
                cumulativePoints: cumulativePoints(for: uid, throughRound: roundNumber, in: state)
            ))
        }
        results.sort { $0.cumulativePoints > $1.cumulativePoints }
        pendingRoundResult = RoundResult(roundNumber: roundNumber, playerResults: results)
    }
}
