import SwiftData
import Testing
import UIKit
@testable import TycoonDaifugou

@Suite("Emotes")
@MainActor
struct EmoteTests {
    private let custom = Emote(id: "custom", name: "Custom", emoji: "😎", imageName: "Custom")

    @Test("a new player gets the six free emotes")
    func defaultLoadout() {
        #expect(PlayerProfile(currentLevel: 1).equippedEmotes == Emote.free)
        #expect(Emote.free.count == Emote.loadoutSize)
    }

    @Test("a loadout always has six different emotes the player owns")
    func loadoutIsAlwaysValid() {
        let ids = ["custom", "fire", "fire", "not_owned", "laugh"]
        let loadout = Emote.loadout(savedIDs: ids, unlocked: Emote.free + [custom])
        #expect(loadout.map(\.id) == ["custom", "fire", "laugh", "love", "neutral", "thumbs_up"])
    }

    @Test("placing an emote replaces that slot, and one already equipped trades places")
    func placing() {
        let replaced = Emote.placing(custom, in: 2, of: Emote.free)
        #expect(replaced.map(\.id) == ["laugh", "love", "custom", "fire", "thumbs_up", "thumbs_down"])
        let swapped = Emote.placing(custom, in: 0, of: replaced)
        #expect(swapped.map(\.id) == ["custom", "love", "laugh", "fire", "thumbs_up", "thumbs_down"])
        #expect(Emote.placing(custom, in: 6, of: Emote.free) == Emote.free)
    }

    @Test("twelve custom emotes unlock between levels 1 and 50, and prestige keeps them")
    func unlocks() {
        let levels = UnlockRegistry.all.compactMap { def -> Int? in
            if case .emote = def.type { return def.level } else { return nil }
        }
        #expect(levels.count == 12)
        #expect(levels.allSatisfy { (1...50).contains($0) })
        #expect(Set(UnlockRegistry.emotes.map(\.id)).count == 18)

        let profile = PlayerProfile(currentLevel: 1)
        #expect(profile.unlockedEmotes.count == 6)
        profile.highestLevelEver = 50
        #expect(profile.unlockedEmotes.count == 18)
    }

    @Test("every custom emote has its artwork")
    func artwork() {
        for emote in UnlockRegistry.emotes {
            guard let imageName = emote.imageName else { continue }
            #expect(UIImage(named: imageName) != nil, "\(imageName) is missing")
        }
    }

    @Test("emotes from other app versions still show something")
    func received() {
        #expect(Emote.received(id: "huh", emoji: "🤨").imageName == "EmoteHuh")
        #expect(Emote.received(id: nil, emoji: "🔥").id == "fire")
        #expect(Emote.received(id: "from_the_future", emoji: "🛸").emoji == "🛸")
    }

    @Test("equipped emotes are saved")
    func saved() throws {
        let container = try ModelContainer(
            for: GameRecord.self, OpponentRecord.self, PlayerProfile.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let store = GameRecordStore(context: container.mainContext)
        let reversed = Array(Emote.free.reversed())
        store.updateEquippedEmotes(reversed)
        #expect(GameRecordStore(context: container.mainContext).profile.equippedEmotes == reversed)
    }
}
