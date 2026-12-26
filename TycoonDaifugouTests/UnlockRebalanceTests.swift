import Foundation
import SwiftData
import Testing
@testable import TycoonDaifugou

@Suite("1.2 unlock rebalance")
@MainActor
struct UnlockRebalanceTests {
    /// Every reward and its level exactly as version 1.1.2 shipped it.
    private static let before: [(level: Int, name: String)] = [
        (1, "Title: Commoner"), (2, "Title: The Joker"), (3, "Card Skin: Royal Red"),
        (4, "Title: Flower Queen"), (5, "Extended Stats Unlocked"), (5, "Title: Card Shark"),
        (6, "Card Skin: Luck of The Irish"), (7, "Border: Bronze"), (8, "Card Skin: Monkey Business"),
        (9, "Border: Royal Red"), (10, "Gameboard: Violet"), (11, "Title: All The Primes"),
        (12, "Card Skin: Cherry Blossom"), (13, "Title: Lady Amagi"), (13, "Border: Silver"),
        (14, "Card Skin: Repeat Blue"), (15, "Title: Kissing Kings"), (16, "Border: Repeat Blue"),
        (17, "Border: Purple"), (18, "Gameboard: Crimson"), (19, "Card Skin: Orange"),
        (20, "Expert Difficulty Unlocked"), (21, "Title: Truth Seeker"), (22, "Title: Kingpin of Steel"),
        (23, "Title: The High Roller"), (24, "Card Skin: Plum Purple"), (25, "Gameboard: Ocean"),
        (26, "Border: Orange"), (27, "Title: Ace of Spades"), (28, "Card Skin: Subway"),
        (29, "Border: Yellow"), (30, "Title: Chad"), (33, "Gameboard: Forest"), (36, "Title: Tycoon"),
        (38, "Title: End-Time Survivor"), (40, "Border: Gold Foil"), (42, "Gameboard: Rose"),
        (50, "Prestige Badge"), (50, "Card Skin: Shiny Black"),
    ]

    private let container: ModelContainer
    private let defaults: UserDefaults

    init() throws {
        container = try ModelContainer(
            for: GameRecord.self, OpponentRecord.self, PlayerProfile.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        defaults = try #require(UserDefaults(suiteName: "rebalance-\(UUID().uuidString)"))
    }

    private func makeStore() -> GameRecordStore {
        GameRecordStore(context: container.mainContext, defaults: defaults)
    }

    /// Everything a profile owns, by the names used in the registry.
    private func owned(_ profile: PlayerProfile) -> Set<String> {
        var names = Set(profile.unlockedTitles.map { "Title: \($0)" })
        names.formUnion(profile.unlockedSkins.map { "Card Skin: \($0.name)" })
        names.formUnion(profile.unlockedBorders.map { "Border: \($0.name)" })
        names.formUnion(profile.unlockedGameboards.map { "Gameboard: \($0.name)" })
        if profile.isExtendedStatsUnlocked { names.insert("Extended Stats Unlocked") }
        return names
    }

    @Test("each level from 1 to 50 gives something new")
    func noEmptyLevels() {
        #expect(UnlockRegistry.all.count == 51)
        #expect(Set(UnlockRegistry.all.map(\.level)) == Set(1...50))
        #expect(Set(UnlockRegistry.all.map(\.displayName)).isSuperset(of: Self.before.map(\.name)))
    }

    @Test("updating takes nothing away, whatever level the player had", arguments: 1...50)
    func nobodyLosesAnything(level: Int) {
        container.mainContext.insert(PlayerProfile(currentLevel: level))
        let profile = makeStore().profile
        let checked = Self.before.filter { $0.name != "Expert Difficulty Unlocked" && $0.name != "Prestige Badge" }
        for reward in checked where reward.level <= level {
            #expect(owned(profile).contains(reward.name), "level \(level) lost \(reward.name)")
        }
    }

    @Test("rewards survive prestige, more levels and another launch")
    func keptForGood() {
        let old = PlayerProfile(currentLevel: 1)
        old.highestLevelEver = 28
        container.mainContext.insert(old)
        _ = makeStore()

        let profile = makeStore().profile
        #expect(profile.unlockedSkins.contains { $0.id == "subway" })
        profile.currentLevel = 29
        profile.highestLevelEver = 29
        // Yellow used to be level 29. Reached after updating, so the new list applies.
        #expect(!makeStore().profile.unlockedBorders.contains { $0.id == "yellow" })
        #expect(profile.unlockedSkins.contains { $0.id == "subway" })
    }

    @Test("new players follow the new list")
    func newPlayer() {
        let store = makeStore()
        #expect(store.emotesToAnnounce.isEmpty)
        store.profile.currentLevel = 4
        #expect(store.profile.unlockedEmotes.map(\.id).last == "beat_up")
        #expect(!store.profile.unlockedTitles.contains("Flower Queen"))
        store.profile.currentLevel = 9
        #expect(store.profile.unlockedTitles.contains("Flower Queen"))
    }

    @Test("existing players are told about their emotes once")
    func announcement() {
        container.mainContext.insert(PlayerProfile(currentLevel: 30))
        let store = makeStore()
        #expect(store.emotesToAnnounce.count == 7)
        store.dismissEmoteAnnouncement()
        store.profile.legacyUnlockLevel = nil
        #expect(makeStore().emotesToAnnounce.isEmpty)
    }

    @Test("a level-up marks what the player already had")
    func alreadyOwned() {
        let kept = UnlockRegistry.unlocks(forLevel: 15, legacyLevel: 12)
        #expect(kept.map(\.isAlreadyOwned) == [true])
        #expect(UnlockRegistry.unlocks(forLevel: 15, legacyLevel: 11).map(\.isAlreadyOwned) == [false])
    }

    @Test("a cloud profile from an older version keeps its rewards on a new phone")
    func cloudProfile() throws {
        var json = """
        {"username":"old","emoji":"x","totalXP":0,"currentLevel":12,"memberSince":0,"equippedTitleID":"Commoner",
        "equippedSkinID":"pretty_pink","hasPrestigeBadge":false,"hardModeWins":0,"prestigeLevel":0,"prestigeXP":0,
        "jokersPlayed":0,"jokersWonTrick":0,"roundFinishPositions":[],"comebackCount":0,"comebackOpportunities":0,
        "sweepsAchieved":0,"multiRoundGamesPlayed":0,"tricksLed":0,"tricksWon":0,"totalPasses":0,"totalTurns":0,
        "revolutionsTriggered":0,"eightStopsTotal":0,"threeSpadesTotal":0,"gamesPlayedCount":0,"gamesWonCount":0,
        "totalDuration":0,"totalRoundsPlayed":0,"highestLevelEver":12}
        """
        let store = makeStore()
        store.applyCloudProfile(try JSONDecoder().decode(CloudPlayerSnapshot.self, from: Data(json.utf8)))
        #expect(store.profile.equippedSkin.id == "pretty_pink")
        #expect(store.profile.legacyUnlockLevel == 12)

        // Saved by 1.2: the level it remembers counts, not the level reached since.
        json = json.replacingOccurrences(of: "\"highestLevelEver\":12", with: "\"highestLevelEver\":14,\"legacyUnlockLevel\":12")
        store.applyCloudProfile(try JSONDecoder().decode(CloudPlayerSnapshot.self, from: Data(json.utf8)))
        #expect(store.profile.equippedSkin.id == "pretty_pink")
        #expect(!store.profile.unlockedSkins.contains { $0.id == "repeat_blue" })
    }
}
