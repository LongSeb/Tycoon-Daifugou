import Foundation

struct Friend: Identifiable, Codable, Sendable {
    var id: String  // Firebase UID of the friend
    var username: String
    var emoji: String
    var level: Int
    var addedAt: Date

    // Populated on-demand: set when friend is hosting/in a private room with a shareable code
    var activeInviteCode: String?
    // Populated on-demand: last time the friend's device touched Firestore (app foreground / game sync)
    var lastActive: Date?

    var isRecentlyOnline: Bool {
        guard let lastActive else { return false }
        return Date().timeIntervalSince(lastActive) < 10 * 60
    }
}

struct LobbyInvite: Identifiable, Codable, Sendable {
    var id: String  // Firestore document ID
    var fromUid: String
    var fromUsername: String
    var fromEmoji: String
    var inviteCode: String
    var sentAt: Date
}

struct FriendStats {
    let wins: Int
    let gamesPlayed: Int
    let equippedTitle: String
    let memberSince: String
    let prestigeLevel: Int
    let rankCounts: [String: Int]
    let winStreak: Int
    let archetypeName: String?
    let totalDuration: Double
    // Radar axes — nil when the friend hasn't synced with the new build yet
    let aggressionAxis: Double?
    let earlyAxis: Double?
    let riskAxis: Double?
    let consistencyAxis: Double?
    let calculatedAxis: Double?
    let dominantAxis: Double?

    var winRate: Int {
        guard gamesPlayed > 0 else { return 0 }
        return Int(Double(wins) / Double(gamesPlayed) * 100)
    }

    func count(for rank: String) -> Int { rankCounts[rank] ?? 0 }

    var archetypeStyle: PlayingStyleArchetype? {
        guard let name = archetypeName else { return nil }
        return PlayingStyleArchetype(rawValue: name)
    }

    /// Returns an `ExtendedStatsData` for the radar chart only when all 6 axes are available.
    var radarChartData: ExtendedStatsData? {
        guard let agg = aggressionAxis,
              let early = earlyAxis,
              let risk = riskAxis,
              let cons = consistencyAxis,
              let calc = calculatedAxis,
              let dom = dominantAxis,
              let style = archetypeStyle
        else { return nil }
        return ExtendedStatsData(
            totalGamesPlayed: gamesPlayed,
            passRate: 0, earlyFinisherRate: 0, comebackRate: 0,
            sweepRate: 0, cardHoardingIndex: 0, trickWinRate: 0,
            jokerEfficiency: 0, avgRevolutionsPerGame: 0,
            aggressionAxis: agg,
            earlyAxis: early,
            riskAxis: risk,
            consistencyAxis: cons,
            calculatedAxis: calc,
            dominantAxis: dom,
            archetype: style,
            archetypeEmoji: style.emoji,
            archetypeDescription: style.description
        )
    }

    var totalTimePlayedString: String {
        let total = Int(totalDuration)
        guard total > 0 else { return "—" }
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        let s = total % 60
        return m > 0 ? "\(m)m \(s)s" : "\(s)s"
    }
}

struct FriendRequest: Identifiable, Codable, Sendable {
    var id: String  // Firestore document ID
    var fromUid: String
    var fromUsername: String
    var fromEmoji: String
    var fromLevel: Int
    var toUid: String
    var status: RequestStatus
    var sentAt: Date

    enum RequestStatus: String, Codable {
        case pending, accepted, declined
    }
}
