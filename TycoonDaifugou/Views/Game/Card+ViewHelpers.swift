import SwiftUI
import TycoonDaifugouKit

extension Card {
    var displayValue: String {
        guard let rank else { return "JKR" }
        switch rank {
        case .three: return "3"
        case .four:  return "4"
        case .five:  return "5"
        case .six:   return "6"
        case .seven: return "7"
        case .eight: return "8"
        case .nine:  return "9"
        case .ten:   return "10"
        case .jack:  return "J"
        case .queen: return "Q"
        case .king:  return "K"
        case .ace:   return "A"
        case .two:   return "2"
        }
    }

    var displaySuit: String {
        guard let suit else { return "" }
        switch suit {
        case .clubs:    return "♣"
        case .diamonds: return "♦"
        case .hearts:   return "♥"
        case .spades:   return "♠"
        }
    }

    /// What VoiceOver reads for the card.
    var spokenName: String {
        guard let suit else { return "Joker" }
        let rankName = switch displayValue {
        case "J": "Jack"
        case "Q": "Queen"
        case "K": "King"
        case "A": "Ace"
        default: displayValue
        }
        let suitName = switch suit {
        case .clubs: "Clubs"
        case .diamonds: "Diamonds"
        case .hearts: "Hearts"
        case .spades: "Spades"
        }
        return "\(rankName) of \(suitName)"
    }

    var suitColor: Color {
        guard let suit else { return .cardSuitRed }
        switch suit {
        case .hearts, .diamonds: return .cardSuitRed
        case .clubs, .spades:    return .cardSuitBlack
        }
    }
}

extension Rank {
    /// Symbolic label for UI. Number ranks stay numeric; face cards use their letter.
    var displayLabel: String {
        switch self {
        case .three: return "3"
        case .four:  return "4"
        case .five:  return "5"
        case .six:   return "6"
        case .seven: return "7"
        case .eight: return "8"
        case .nine:  return "9"
        case .ten:   return "10"
        case .jack:  return "J"
        case .queen: return "Q"
        case .king:  return "K"
        case .ace:   return "A"
        case .two:   return "2"
        }
    }
}

extension Title {
    var displayName: String {
        switch self {
        case .millionaire: return "Tycoon"
        case .rich:        return "Rich"
        case .commoner:    return "Commoner"
        case .poor:        return "Poor"
        case .beggar:      return "Beggar"
        }
    }
}

extension HandType {
    var displayName: String {
        switch self {
        case .single: return "Single"
        case .pair:   return "Pair"
        case .triple: return "Triple"
        case .quad:   return "Quad"
        }
    }
}
