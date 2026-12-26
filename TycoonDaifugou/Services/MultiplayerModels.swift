import FirebaseFirestore
import FirebaseFunctions
import Foundation
import TycoonDaifugouKit

// MARK: - Lobby types (Firestore)

struct LobbySettings: Codable {
    var jokerCount: Int?
    var revolutionEnabled: Bool?
    var eightStopEnabled: Bool?
    var threeSpadeReversalEnabled: Bool?
    var bankruptcyEnabled: Bool?
    var roundsPerGame: Int?
}

struct LobbyPlayer: Codable {
    var uid: String
    var displayName: String
    var ready: Bool
    var emoji: String?
    var title: String?
    var borderID: String?
    var equippedSkinID: String?
}

struct Lobby: Codable {
    var status: String
    var matchType: String?
    var inviteCode: String?
    var hostUid: String?
    var players: [LobbyPlayer]
    var maxPlayers: Int
    var settings: LobbySettings?
    var createdAt: Timestamp?
    /// Set (ms) while the server waits for everyone to confirm before it deals.
    var startingAt: Double?

    var createdDate: Date? { createdAt?.dateValue() }
}

// MARK: - RTDB game types

struct RTDBPlayer: Codable {
    var displayName: String
    var emoji: String?
    var title: String?
    var borderID: String?
    var equippedSkinID: String?
    /// Everyone can see how many cards a player holds, never which ones.
    var handCount: Int?
    var finishRank: Int?
    var connected: Bool?

    var cardCount: Int { handCount ?? 0 }
    var isFinished: Bool { finishRank != nil }
}

struct RTDBGameState: Codable {
    var phase: String
    var round: Int
    var currentPlayerIndex: Int
    var currentPlayerUid: String
    var playerOrder: [String]
    var players: [String: RTDBPlayer]
    var currentTrick: [[String]]?
    var passCountSinceLastPlay: Int
    var isRevolutionActive: Bool
    var lastPlayedByIndex: Int?
    var matchType: String?
    var settings: LobbySettings?
    var status: String
    var updatedAt: Double
    var moveCount: Int?

    var roundResults: [String: [String: Int]]?
    var abandonedBy: String?
    var defendingMillionaireUid: String?
    var bankruptedPlayerUid: String?
    var eightStopEventCount: Int?
    var revolutionEventCount: Int?
    var counterRevolutionEventCount: Int?
    var threeSpadeEventCount: Int?
    var bankruptcyEventCount: Int?
    var jokerPlayedCount: Int?

    /// My own cards. Not part of the shared state: `GameSnapshotPairer` fills this in
    /// from the private hand node.
    var myHand: [String]?

    var currentTrickSafe: [[String]] { currentTrick ?? [] }
    var isFinished: Bool { status == "finished" }
    var isAbandoned: Bool { status == "abandoned" }
}

/// The private node holding one player's cards. The server writes it in the same
/// transaction as the shared state and stamps both with the same `moveCount`.
struct RTDBHand: Codable, Equatable {
    var cards: [String]?
    var moveCount: Int
}

/// Joins the shared state with my private hand. They arrive through separate listeners,
/// so one is briefly ahead of the other; only a matching pair is ever released.
struct GameSnapshotPairer {
    private var shared: RTDBGameState?
    private var hand: RTDBHand?

    /// Returns the combined state once both halves describe the same move.
    mutating func update(shared: RTDBGameState?) -> RTDBGameState? {
        self.shared = shared
        return paired()
    }

    mutating func update(hand: RTDBHand?) -> RTDBGameState? {
        self.hand = hand
        return paired()
    }

    private func paired() -> RTDBGameState? {
        guard var state = shared, let hand, state.moveCount == hand.moveCount else { return nil }
        state.myHand = hand.cards ?? []
        return state
    }
}

// MARK: - Action

enum MultiplayerAction {
    case play(cards: [String])
    case pass

    var asDict: [String: Any] {
        switch self {
        case .play(let cards):
            return ["type": "play", "cards": cards]
        case .pass:
            return ["type": "pass"]
        }
    }
}

// MARK: - Card string parsing

extension Card {
    /// Parses a server-format card string ("3D", "10H", "KS", "JKR0") into a Card.
    init?(serverString: String) {
        if serverString.hasPrefix("JKR") {
            let index = Int(serverString.dropFirst(3)) ?? 0
            self = .joker(index: index)
            return
        }

        guard let suitChar = serverString.last else { return nil }
        let rankStr = String(serverString.dropLast())

        let suit: Suit
        switch suitChar {
        case "C": suit = .clubs
        case "D": suit = .diamonds
        case "H": suit = .hearts
        case "S": suit = .spades
        default: return nil
        }

        let rank: Rank
        switch rankStr {
        case "3":  rank = .three
        case "4":  rank = .four
        case "5":  rank = .five
        case "6":  rank = .six
        case "7":  rank = .seven
        case "8":  rank = .eight
        case "9":  rank = .nine
        case "10": rank = .ten
        case "J":  rank = .jack
        case "Q":  rank = .queen
        case "K":  rank = .king
        case "A":  rank = .ace
        case "2":  rank = .two
        default: return nil
        }

        self = .regular(rank, suit)
    }
}

// MARK: - End-of-game stats (XP award input)

struct MultiplayerEndStats {
    struct OpponentResult {
        let displayName: String
        let emoji: String
        let finishTitle: String
        let finalPoints: Int
    }

    let myFinalTitle: String
    let myFinalPoints: Int
    let opponentBestPoints: Int
    let roundsPlayed: Int
    let roundsWon: Int
    let revolutionCount: Int
    let eightStopCount: Int
    let threeSpadeCount: Int
    let jokerCount: Int
    let roundFinishPositions: [Int]
    let comebackCount: Int
    let comebackOpportunities: Int
    let wasThreeRoundSweep: Bool
    let isFirstGameOfDay: Bool
    let xpResult: XPRewardCalculator.GameXPResult
    let highlight: String
    let opponents: [OpponentResult]
    let duration: TimeInterval
}

// MARK: - Errors

enum MultiplayerError: LocalizedError {
    case unexpectedResponse
    case notAuthenticated

    var errorDescription: String? {
        switch self {
        case .unexpectedResponse: return "Unexpected server response."
        case .notAuthenticated:   return "You must be signed in to play online."
        }
    }

    /// Player-facing text for a failed online request. Returns nil when there is
    /// nothing worth interrupting the player for: `aborted` means the game had
    /// already moved on, and the live listener is about to show the new state.
    static func message(for error: Error) -> String? {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return "No connection. Check your internet and try again."
        }
        guard nsError.domain == FunctionsErrorDomain,
              let code = FunctionsErrorCode(rawValue: nsError.code)
        else { return error.localizedDescription }

        switch code {
        case .aborted:
            return nil
        case .internal, .unavailable, .deadlineExceeded, .unknown:
            return "Online play isn't available right now. Please try again in a few minutes."
        case .unauthenticated:
            return MultiplayerError.notAuthenticated.errorDescription
        default:
            return error.localizedDescription
        }
    }
}
