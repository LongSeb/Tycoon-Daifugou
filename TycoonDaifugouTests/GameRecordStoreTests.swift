import Foundation
import SwiftData
import Testing
@testable import TycoonDaifugou

@Suite("GameRecordStore account switching")
@MainActor
struct GameRecordStoreTests {
    private let container: ModelContainer
    private let store: GameRecordStore

    init() throws {
        container = try ModelContainer(
            for: GameRecord.self, OpponentRecord.self, PlayerProfile.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        store = GameRecordStore(context: container.mainContext)
    }

    private func addGame(xp: Int) -> UUID {
        let id = UUID()
        store.importCloudGame(CloudGameSnapshot(
            id: id, date: Date(), finishRank: "Tycoon", xpEarned: xp, difficulty: "easy",
            roundsPlayed: 3, roundsWon: 3, cardsPlayed: 0, duration: 60, highlight: "",
            revolutionCount: 1, eightStopCount: 0, jokerPlayCount: 0, threeSpadeCount: 0,
            roundPointsTotal: 90, opponentBestPoints: 50, ruleSetUsed: Data(), opponents: []
        ))
        return id
    }

    @Test("the previous account's games and profile are cleared")
    func previousAccountIsCleared() {
        let synced = addGame(xp: 100)
        store.profile.totalXP = 5_000
        store.updateProfile(emoji: "🎩", username: "previous")

        store.removePreviousAccountData(syncedIDs: [synced])

        #expect(store.records.isEmpty)
        #expect(store.profile.username == "TycoonPlayer")
        #expect(store.profile.totalXP == 0)
        #expect(store.profile.currentLevel == 1)
    }

    @Test("games played as a guest since then are kept, with their progress")
    func guestProgressSurvives() {
        let synced = addGame(xp: 1_000)
        let guest = addGame(xp: 80)

        store.removePreviousAccountData(syncedIDs: [synced])

        #expect(store.records.map(\.id) == [guest])
        #expect(store.profile.totalXP == 80)
        #expect(store.profile.currentLevel == 2)
        #expect(store.profile.gamesPlayedCount == 1)
        #expect(store.profile.gamesWonCount == 1)
    }
}
