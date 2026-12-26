import Testing
@testable import TycoonDaifugou

@Suite("LevelCalculator")
struct LevelCalculatorTests {

    // MARK: - level(forTotalXP:)

    @Test("level 1 at 0 XP")
    func levelAtZeroXP() {
        #expect(LevelCalculator.level(forTotalXP: 0) == 1)
    }

    @Test("level 1 just before first threshold (74 XP)")
    func levelJustBelowFirstThreshold() {
        #expect(LevelCalculator.level(forTotalXP: 74) == 1)
    }

    @Test("level 2 at exactly 75 XP")
    func levelAtFirstThreshold() {
        #expect(LevelCalculator.level(forTotalXP: 75) == 2)
    }

    @Test("level 9 at 774 XP (one short of level 10 threshold)")
    func levelJustBelowTier2Cap() {
        // cumXP(10) = 5×75 + 4×100 = 775; 774 is inside level 9.
        #expect(LevelCalculator.level(forTotalXP: 774) == 9)
    }

    @Test("level 10 at exactly 775 XP")
    func levelAtTier2Cap() {
        #expect(LevelCalculator.level(forTotalXP: 775) == 10)
    }

    @Test("level 11 at exactly 875 XP (start of tier 3)")
    func levelAtTier3Start() {
        // cumXP(11) = 5×75 + 5×100 = 875
        #expect(LevelCalculator.level(forTotalXP: 875) == 11)
    }

    @Test("level 20 at 2450 XP")
    func levelAtTier3End() {
        #expect(LevelCalculator.level(forTotalXP: 2_450) == 20)
    }

    @Test("level 30 at 5325 XP")
    func levelAtTier4End() {
        #expect(LevelCalculator.level(forTotalXP: 5_325) == 30)
    }

    @Test("level 40 at 9675 XP")
    func levelAtTier5End() {
        #expect(LevelCalculator.level(forTotalXP: 9_675) == 40)
    }

    @Test("level 50 at 15975 XP")
    func levelAt15975XP() {
        #expect(LevelCalculator.level(forTotalXP: 15_975) == 50)
    }

    @Test("level capped at 50 for arbitrarily high XP")
    func levelCappedAtMax() {
        #expect(LevelCalculator.level(forTotalXP: 999_999) == 50)
    }

    // MARK: - cumulativeXP(forLevel:)

    @Test("cumulative XP to reach level 1 is 0")
    func cumulativeXPForLevel1() {
        #expect(LevelCalculator.cumulativeXP(forLevel: 1) == 0)
    }

    @Test("cumulative XP to reach level 2 is 75")
    func cumulativeXPForLevel2() {
        #expect(LevelCalculator.cumulativeXP(forLevel: 2) == 75)
    }

    @Test("cumulative XP to reach level 11 is 875")
    func cumulativeXPForLevel11() {
        // 5×75 + 5×100 = 375 + 500 = 875
        #expect(LevelCalculator.cumulativeXP(forLevel: 11) == 875)
    }

    @Test("cumulative XP to reach level 50 is 15975")
    func cumulativeXPForLevel50() {
        // 5×75 + 5×100 + 10×175 + 10×300 + 10×450 + 9×650 = 15975
        #expect(LevelCalculator.cumulativeXP(forLevel: 50) == 15_975)
    }

    // MARK: - xpPerLevel(at:)

    @Test("tier 1 cost is 75 at level 5")
    func xpPerLevelTier1() {
        #expect(LevelCalculator.xpPerLevel(at: 5) == 75)
    }

    @Test("tier 2 cost is 100 at level 8")
    func xpPerLevelTier2() {
        #expect(LevelCalculator.xpPerLevel(at: 8) == 100)
    }

    @Test("tier 3 cost is 175 at level 15")
    func xpPerLevelTier3() {
        #expect(LevelCalculator.xpPerLevel(at: 15) == 175)
    }

    @Test("tier 4 cost is 300 at level 25")
    func xpPerLevelTier4() {
        #expect(LevelCalculator.xpPerLevel(at: 25) == 300)
    }

    @Test("tier 5 cost is 450 at level 35")
    func xpPerLevelTier5() {
        #expect(LevelCalculator.xpPerLevel(at: 35) == 450)
    }

    @Test("tier 6 cost is 650 at level 45")
    func xpPerLevelTier6() {
        #expect(LevelCalculator.xpPerLevel(at: 45) == 650)
    }

    // MARK: - progressInCurrentLevel(totalXP:)

    @Test("progress is 0.0 at 0 XP")
    func progressAtZeroXP() {
        #expect(LevelCalculator.progressInCurrentLevel(totalXP: 0) == 0.0)
    }

    @Test("progress is 0.4 at 30 XP (30 of 75 into level 1)")
    func progressPartwayThroughLevel1() {
        #expect(abs(LevelCalculator.progressInCurrentLevel(totalXP: 30) - 0.4) < 0.0001)
    }

    @Test("progress is 1.0 at max level")
    func progressAtMaxLevel() {
        #expect(LevelCalculator.progressInCurrentLevel(totalXP: 15_975) == 1.0)
    }

    // MARK: - xpToNextLevel(totalXP:)

    @Test("75 XP to next level at 0 XP")
    func xpToNextLevelAtZeroXP() {
        #expect(LevelCalculator.xpToNextLevel(totalXP: 0) == 75)
    }

    @Test("0 XP to next level at max level")
    func xpToNextLevelAtMaxLevel() {
        #expect(LevelCalculator.xpToNextLevel(totalXP: 15_975) == 0)
    }
}
