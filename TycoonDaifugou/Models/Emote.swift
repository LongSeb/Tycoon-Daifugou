import Foundation

/// A reaction players can send in online matches.
struct Emote: Identifiable, Hashable {
    let id: String
    let name: String
    /// What the free emotes look like, and what app versions without custom emotes show instead.
    let emoji: String
    /// Artwork in the asset catalog. Nil for the free emoji.
    var imageName: String?

    static let loadoutSize = 6

    static let free: [Emote] = [
        .init(id: "laugh", name: "Laugh", emoji: "🤣"),
        .init(id: "love", name: "Love", emoji: "🥰"),
        .init(id: "neutral", name: "Neutral", emoji: "😐"),
        .init(id: "fire", name: "Fire", emoji: "🔥"),
        .init(id: "thumbs_up", name: "Thumbs Up", emoji: "👍"),
        .init(id: "thumbs_down", name: "Thumbs Down", emoji: "👎"),
    ]

    /// The emotes a player takes into a match: their saved choices, minus anything they
    /// can't use, topped up with free ones so there are always six.
    static func loadout(savedIDs: [String], unlocked: [Emote]) -> [Emote] {
        var loadout: [Emote] = []
        let saved = savedIDs.compactMap { id in unlocked.first { $0.id == id } }
        for emote in saved + free where !loadout.contains(emote) {
            loadout.append(emote)
        }
        return Array(loadout.prefix(loadoutSize))
    }

    /// Puts `emote` in `slot`. If it was already in another slot, the two trade places.
    static func placing(_ emote: Emote, in slot: Int, of loadout: [Emote]) -> [Emote] {
        guard loadout.indices.contains(slot) else { return loadout }
        var result = loadout
        if let current = result.firstIndex(of: emote) {
            result.swapAt(current, slot)
        } else {
            result[slot] = emote
        }
        return result
    }

    /// Rebuilds an emote sent by another player. Older app versions send only the emoji,
    /// and newer ones may send an emote this version doesn't have.
    static func received(id: String?, emoji: String) -> Emote {
        UnlockRegistry.emotes.first { $0.id == id }
            ?? free.first { $0.emoji == emoji }
            ?? Emote(id: emoji, name: emoji, emoji: emoji)
    }
}
