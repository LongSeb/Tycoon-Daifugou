import Foundation
import Testing
@testable import TycoonDaifugou

@Suite("Rating prompt and reminders")
struct PromptTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("the rating prompt waits for a win by someone who has played a few games")
    func ratingNeedsAWin() {
        #expect(ReviewPrompt.shouldAsk(justWon: true, gamesPlayed: 5, lastAsked: nil, now: now))
        #expect(!ReviewPrompt.shouldAsk(justWon: false, gamesPlayed: 50, lastAsked: nil, now: now))
        #expect(!ReviewPrompt.shouldAsk(justWon: true, gamesPlayed: 4, lastAsked: nil, now: now))
    }

    @Test("the rating prompt isn't repeated within four months")
    func ratingIsRare() {
        let day: TimeInterval = 24 * 3600
        #expect(!ReviewPrompt.shouldAsk(justWon: true, gamesPlayed: 50, lastAsked: now - 119 * day, now: now))
        #expect(ReviewPrompt.shouldAsk(justWon: true, gamesPlayed: 50, lastAsked: now - 121 * day, now: now))
    }

    @Test("reminders come at 6 pm, 3, 7 and 21 days after the last visit")
    func reminderDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let left = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 23)))
        let dates = NotificationService.reminderDates(after: left, calendar: calendar)
        #expect(dates.map(\.day) == [2, 6, 20])
        #expect(dates.allSatisfy { $0.year == 2027 && $0.month == 1 && $0.hour == 18 && $0.minute == nil })
    }
}
