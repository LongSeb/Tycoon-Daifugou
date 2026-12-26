import Foundation

/// Decides when to ask for an App Store rating. Apple shows its dialog at most three times
/// a year, so save it for someone who knows the game and has just won.
enum ReviewPrompt {
    static let minimumGames = 5
    static let minimumInterval: TimeInterval = 120 * 24 * 3600
    private static let lastAskedKey = "review.lastAsked"

    static func shouldAsk(justWon: Bool, gamesPlayed: Int, lastAsked: Date?, now: Date = Date()) -> Bool {
        guard justWon, gamesPlayed >= minimumGames else { return false }
        guard let lastAsked else { return true }
        return now.timeIntervalSince(lastAsked) >= minimumInterval
    }

    static var lastAsked: Date? {
        get { UserDefaults.standard.object(forKey: lastAskedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: lastAskedKey) }
    }
}
