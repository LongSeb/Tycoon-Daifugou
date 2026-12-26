import SwiftUI

enum UnlockRegistry {
    static let all: [UnlockDefinition] = cosmetics + customEmotes.map {
        .init(level: $0.level, type: .emote($0.emote), displayName: "Emote: \($0.emote.name)")
    }

    /// Custom emotes, spread out so there's one to earn early on. `emoji` is what players on
    /// versions before 1.2 see, and what shows if the image `imageName` is missing.
    private static let customEmotes: [(level: Int, emote: Emote)] = [
        (4, .init(id: "beat_up", name: "Beat Up", emoji: "👊", imageName: "EmoteBeatUp")),
        (8, .init(id: "let_me_know", name: "Let Me Know", emoji: "😔", imageName: "EmoteLetMeKnow")),
        (12, .init(id: "my_eyes", name: "My Eyes!", emoji: "😵", imageName: "EmoteMyEyes")),
        (16, .init(id: "huh", name: "Huh?", emoji: "🤨", imageName: "EmoteHuh")),
        (21, .init(id: "tongue_out", name: "Tongue Out", emoji: "😛", imageName: "EmoteTongueOut")),
        (26, .init(id: "woah", name: "Woah", emoji: "😳", imageName: "EmoteWoah")),
        (30, .init(id: "finger", name: "The Finger", emoji: "😠", imageName: "EmoteFinger")),
        (34, .init(id: "hehe_haha", name: "Hehe Haha", emoji: "🤪", imageName: "EmoteHeheHaha")),
        (37, .init(id: "jollymaxxing", name: "JollyMaxxing", emoji: "😁", imageName: "EmoteJollyMaxxing")),
        (41, .init(id: "waa_waa_baby", name: "Waa Waa Baby", emoji: "🥺", imageName: "EmoteWaaWaaBaby")),
        (45, .init(id: "black_cat", name: "Black Cat", emoji: "😾", imageName: "EmoteBlackCat")),
        (48, .init(id: "talk_to_the_hand", name: "Talk to the Hand", emoji: "✋", imageName: "EmoteTalkToTheHand")),
    ]

    static let emotes: [Emote] = Emote.free + customEmotes.map(\.emote)

    private static let cosmetics: [UnlockDefinition] = [
        .init(level: 1,  type: .title("Commoner"),         displayName: "Title: Commoner"),
        .init(level: 2,  type: .title("The Joker"),        displayName: "Title: The Joker"),
        .init(level: 3,  type: .cardSkin(.init(
            id: "royal_red", name: "Royal Red",
            color: Color(hex: "#AC2317"), isFoil: true, isDark: true,
            jokerImageName: "RoyalRedCrown",
            jokerImagePadding: 12,
            numberFontName: "FranklinGothicITALIC",
            overlayImageName: "RoyalRedSparkles",
            jokerImageUseTemplate: true,
            cornerPaddingOverride: 7,
            cornerLabelSpacing: 0)),                                        displayName: "Card Skin: Royal Red"),
        .init(level: 5,  type: .featureGate("extendedStats"), displayName: "Extended Stats Unlocked"),
        .init(level: 6,  type: .cardSkin(.init(
            id: "luck_of_the_irish", name: "Luck of The Irish",
            color: Color(hex: "#039442"), isFoil: false,
            jokerImageName: "PotOfGold",
            jokerImagePadding: 8,
            numberFontName: "URWAgendaW01-Light",
            selectionColor: Color(hex: "#09CF6D"),
            inkColorOverride: Color(hex: "#F7D21E"),
            showTextShadow: true,
            strongTextShadow: true)),                       displayName: "Card Skin: Luck of The Irish"),
        .init(level: 7,  type: .profileBorder(.init(
            id: "bronze", name: "Bronze",
            color: Color(hex: "#CD7F32"), isAnimated: false)), displayName: "Border: Bronze"),
        .init(level: 9, previousLevel: 4, type: .title("Flower Queen"),     displayName: "Title: Flower Queen"),
        .init(level: 10, type: .gameboard(.init(
            id: "violet",    name: "Violet",
            startColor: Color(hex: "#0D0B1A"), endColor: Color(hex: "#6F28BB"))),
                                                            displayName: "Gameboard: Violet"),
        .init(level: 11, previousLevel: 8, type: .cardSkin(.init(
            id: "monkey_business", name: "Monkey Business",
            color: Color(hex: "#f9fad9"), isFoil: true,
            jokerImageName: "Banana2",
            jokerImagePadding: 12,
            numberFontName: "ScriptMTBold",
            selectionColor: Color(hex: "#fff9a3"),
            overlayImageName: "VinesOverlay",
            inkColorOverride: Color(hex: "#7f4f24"),
            showBorder: false,
            showTextShadow: true,
            foilColor: Color(hex: "#fff0b9"))),             displayName: "Card Skin: Monkey Business"),
        .init(level: 13, type: .profileBorder(.init(
            id: "silver", name: "Silver",
            color: Color(hex: "#C0C0C0"), isAnimated: false)), displayName: "Border: Silver"),
        .init(level: 14, previousLevel: 5, type: .title("Card Shark"),       displayName: "Title: Card Shark"),
        .init(level: 15, previousLevel: 12, type: .cardSkin(.init(
            id: "pretty_pink", name: "Cherry Blossom",
            color: Color(hex: "#f0e4e6"), isFoil: false,
            numberFontName: "KeinannPOP",
            selectionColor: Color(hex: "#fff0f3"),
            overlayImageName: "CherryBlossomOverlay",
            inkColorOverride: .white,
            showTextShadow: true,
            showKanjiCorners: true,
            textShadowOpacity: 0.5,
            showFallingPetals: true)),  displayName: "Card Skin: Cherry Blossom"),
        .init(level: 17, previousLevel: 9, type: .profileBorder(.init(
            id: "royal_red_border", name: "Royal Red",
            color: Color(hex: "#AC2317"), isAnimated: false)), displayName: "Border: Royal Red"),
        .init(level: 18, type: .gameboard(.init(
            id: "crimson",   name: "Crimson",
            startColor: Color(hex: "#150A0A"), endColor: Color(hex: "#8C1515"))),
                                                            displayName: "Gameboard: Crimson"),
        .init(level: 19, previousLevel: 11, type: .title("All The Primes"),   displayName: "Title: All The Primes"),
        .init(level: 20, type: .featureGate("expertDifficulty"), displayName: "Expert Difficulty Unlocked"),
        .init(level: 22, previousLevel: 14, type: .cardSkin(.init(
            id: "repeat_blue", name: "Repeat Blue",
            color: Color(hex: "#99DAFF"), isFoil: false)),  displayName: "Card Skin: Repeat Blue"),
        .init(level: 23, previousLevel: 13, type: .title("Lady Amagi"),       displayName: "Title: Lady Amagi"),
        .init(level: 24, previousLevel: 16, type: .profileBorder(.init(
            id: "repeat_blue", name: "Repeat Blue",
            color: Color(hex: "#99DAFF"), isAnimated: false)), displayName: "Border: Repeat Blue"),
        .init(level: 25, type: .gameboard(.init(
            id: "ocean",     name: "Ocean",
            startColor: Color(hex: "#080F1A"), endColor: Color(hex: "#0D4F7C"))),
                                                            displayName: "Gameboard: Ocean"),
        .init(level: 27, previousLevel: 19, type: .cardSkin(.init(
            id: "orange", name: "Orange",
            color: Color(hex: "#FFDCA9"), isFoil: false)),  displayName: "Card Skin: Orange"),
        .init(level: 28, previousLevel: 15, type: .title("Kissing Kings"),    displayName: "Title: Kissing Kings"),
        .init(level: 29, previousLevel: 17, type: .profileBorder(.init(
            id: "purple", name: "Purple",
            color: Color(hex: "#766ED9"), isAnimated: false)), displayName: "Border: Purple"),
        .init(level: 31, previousLevel: 21, type: .title("Truth Seeker"),     displayName: "Title: Truth Seeker"),
        .init(level: 32, previousLevel: 24, type: .cardSkin(.init(
            id: "plum_purple", name: "Plum Purple",
            color: Color(hex: "#545B77"), isFoil: false, isDark: true)),  displayName: "Card Skin: Plum Purple"),
        .init(level: 33, type: .gameboard(.init(
            id: "forest",    name: "Forest",
            startColor: Color(hex: "#07130A"), endColor: Color(hex: "#115C28"))),
                                                            displayName: "Gameboard: Forest"),
        .init(level: 35, previousLevel: 22, type: .title("Kingpin of Steel"), displayName: "Title: Kingpin of Steel"),
        .init(level: 36, previousLevel: 26, type: .profileBorder(.init(
            id: "orange", name: "Orange",
            color: Color(hex: "#E8720A"), isAnimated: false)), displayName: "Border: Orange"),
        .init(level: 38, previousLevel: 23, type: .title("The High Roller"),  displayName: "Title: The High Roller"),
        .init(level: 39, previousLevel: 28, type: .cardSkin(.init(
            id: "subway", name: "Subway",
            color: Color(hex: "#DEDEDE"), isFoil: false,
            jokerImageName: "SubwayJoker",
            jokerImagePadding: 8,
            numberFontName: "Helvetica-Bold",
            inkColorOverride: Color(hex: "#1A1A1A"),
            showBorder: true,
            showTextShadow: true,
            strongTextShadow: true,
            textShadowColor: .white,
            customAnimation: .subway)),                     displayName: "Card Skin: Subway"),
        .init(level: 40, type: .profileBorder(.init(
            id: "gold_foil", name: "Gold Foil",
            color: Color(hex: "#C9A84C"), isAnimated: true)), displayName: "Border: Gold Foil"),
        .init(level: 42, type: .gameboard(.init(
            id: "aurora",    name: "Rose",
            startColor: Color(hex: "#1A080F"), endColor: Color(hex: "#B52262"))),
                                                            displayName: "Gameboard: Rose"),
        .init(level: 43, previousLevel: 27, type: .title("Ace of Spades"),     displayName: "Title: Ace of Spades"),
        .init(level: 44, previousLevel: 29, type: .profileBorder(.init(
            id: "yellow", name: "Yellow",
            color: Color(hex: "#FFE000"), isAnimated: false)), displayName: "Border: Yellow"),
        .init(level: 46, previousLevel: 30, type: .title("Chad"),             displayName: "Title: Chad"),
        .init(level: 47, previousLevel: 38, type: .title("End-Time Survivor"),  displayName: "Title: End-Time Survivor"),
        .init(level: 49, previousLevel: 36, type: .title("Tycoon"),           displayName: "Title: Tycoon"),
        .init(level: 50, type: .prestigeBadge,             displayName: "Prestige Badge"),
        .init(level: 50, type: .cardSkin(.init(
            id: "shiny_black", name: "Shiny Black",
            color: Color(hex: "#171616"), isFoil: true, isDark: true)),   displayName: "Card Skin: Shiny Black"),
    ]

    static let defaultSkin = CardSkin(id: "default", name: "Cream", color: .cardCream, isFoil: false)

    static func gameboard(withID id: String) -> Gameboard? {
        all.compactMap {
            if case .gameboard(let g) = $0.type { return g } else { return nil }
        }.first { $0.id == id }
    }

    static func skin(withID id: String) -> CardSkin? {
        all.compactMap {
            if case .cardSkin(let s) = $0.type { return s } else { return nil }
        }.first { $0.id == id }
    }

    /// What reaching `level` gives, marking anything the player kept from before 1.2.
    static func unlocks(forLevel level: Int, legacyLevel: Int) -> [UnlockDefinition] {
        all.filter { $0.level == level }.map { def in
            var def = def
            def.isAlreadyOwned = def.wasEarned(byLegacyLevel: legacyLevel)
            return def
        }
    }
}
