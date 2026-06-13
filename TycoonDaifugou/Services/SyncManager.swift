import FirebaseAuth
import Foundation
import Observation
import SwiftData
import TycoonDaifugouKit

/// Bridges the local SwiftData store and Firestore. Owns the merge policy,
/// post-sign-in import, post-game push, and guest-to-signed-in upload.
///
/// Conflict policy:
///  - Player profile: Firestore wins on first sync of a session (the cloud is the
///    long-lived source of truth across devices). Subsequent local mutations
///    are pushed back via `pushPlayer`.
///  - Game records: union by UUID. Cloud-only records get inserted into SwiftData;
///    local-only records get pushed up. No record is ever overwritten.
@MainActor
@Observable
final class SyncManager {
    enum SyncState: Equatable {
        case idle
        case syncing
        case synced(Date)
        case failed(String)
    }

    private(set) var state: SyncState = .idle
    /// Set to true after sign-in when the profile username is still the default "TycoonPlayer".
    var needsUsernameSetup = false

    private let firestore: FirestoreService
    private weak var store: GameRecordStore?

    init(store: GameRecordStore? = nil) {
        self.firestore = FirestoreService()
        self.store = store
    }

    func attach(store: GameRecordStore) {
        self.store = store
    }

    // MARK: - Entry points

    func touchLastActive() async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        await firestore.touchLastActive(uid: uid)
    }

    /// Called on app launch (or whenever auth flips to authenticated).
    /// Pulls the cloud profile + games, inserts cloud-only games locally,
    /// and pushes any local-only games up.
    func syncOnSignIn() async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        guard let store else { return }
        state = .syncing

        do {
            // 1. Pull cloud player + games.
            let cloudPlayer = try await firestore.fetchPlayer(uid: uid)
            let cloudGames = try await firestore.fetchGames(uid: uid)

            // 2. Apply cloud player to local profile if cloud has data;
            //    otherwise treat the local profile as the source of truth.
            if let cloudPlayer {
                store.applyCloudProfile(cloudPlayer)
            } else {
                // First sign-in on this account — create the cloud doc from local state.
                try await firestore.createPlayerIfMissing(
                    uid: uid,
                    snapshot: makePlayerSnapshot(from: store.profile)
                )
            }

            // 3. Merge games by UUID.
            let localIDs = store.localRecordIDs
            let cloudIDs = Set(cloudGames.map(\.id))
            let cloudOnly = cloudGames.filter { !localIDs.contains($0.id) }
            for snap in cloudOnly {
                store.importCloudGame(snap)
            }

            let localOnly = store.records.filter { !cloudIDs.contains($0.id) }
            if !localOnly.isEmpty {
                let snapshots = localOnly.map(Self.makeGameSnapshot(from:))
                try await firestore.writeGames(uid: uid, snapshots: snapshots)
            }

            // 4. If we just imported cloud games and the cloud profile was missing,
            //    push the merged profile so future devices see the union.
            if cloudPlayer == nil {
                try await firestore.writePlayer(
                    uid: uid,
                    snapshot: makePlayerSnapshot(from: store.profile)
                )
            }

            needsUsernameSetup = store.profile.username == "TycoonPlayer"

            // Backfill: register the current username in the usernames collection so
            // uniqueness checks work for accounts that existed before this system was added.
            let currentUsername = store.profile.username
            if !currentUsername.isEmpty && currentUsername.lowercased() != "tycoonplayer" {
                try? await firestore.claimUsername(currentUsername, uid: uid)
            }

            state = .synced(Date())
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Called after every game completes. Always succeeds locally (caller already
    /// wrote to SwiftData). The Firestore write is fire-and-forget — Firestore's
    /// offline persistence queues it if there's no network.
    func didSaveGameLocally(_ record: GameRecord) {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        guard let store else { return }
        let gameSnap = Self.makeGameSnapshot(from: record)
        let playerSnap = makePlayerSnapshot(from: store.profile)
        Task { [firestore] in
            do {
                try await firestore.writeGame(uid: uid, snapshot: gameSnap)
                try await firestore.writePlayer(uid: uid, snapshot: playerSnap)
            } catch {
                // Persistence layer queues the write; nothing useful to do here.
            }
        }
    }

    /// Wipes the signed-in user's Firestore footprint. Call BEFORE
    /// `AuthService.deleteAccount()` so the writes still pass security rules
    /// (rules require `request.auth.uid == uid`). Throws on partial failure so
    /// callers can decide whether to proceed with the auth deletion.
    func deleteCloudData() async throws {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        try await firestore.deletePlayerData(uid: uid)
    }

    /// Called when the user mutates profile-shaped state outside of game completion
    /// (equipping a new title, changing their emoji, etc.). Same fire-and-forget
    /// semantics as `didSaveGameLocally`.
    func pushProfile() {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        guard let store else { return }
        let playerSnap = makePlayerSnapshot(from: store.profile)
        let username = store.profile.username
        let emoji = store.profile.emoji
        let level = store.profile.currentLevel
        Task { [firestore] in
            try? await firestore.writePlayer(uid: uid, snapshot: playerSnap)
            await firestore.syncProfileToFriends(uid: uid, username: username, emoji: emoji, level: level)
        }
    }

    // MARK: - Username

    /// Returns true if `username` is unclaimed or already owned by the current user.
    func isUsernameAvailable(_ username: String) async -> Bool {
        guard let uid = Auth.auth().currentUser?.uid else { return true }
        let trimmed = username.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.lowercased() != "tycoonplayer" else { return true }
        return (try? await firestore.isUsernameAvailable(trimmed, uid: uid)) ?? true
    }

    /// Claims `newUsername` in Firestore, releases the old one, and persists the profile.
    /// Returns false if the username is already taken. Throws on Firestore/network errors.
    func claimAndUpdateProfile(emoji: String, newUsername: String, store: GameRecordStore) async throws -> Bool {
        let trimmed = newUsername.trimmingCharacters(in: .whitespaces)
        let old = store.profile.username
        let isDefault = trimmed.lowercased() == "tycoonplayer"
        let unchanged = trimmed.lowercased() == old.lowercased()

        guard let uid = Auth.auth().currentUser?.uid else {
            store.updateProfile(emoji: emoji, username: trimmed.isEmpty ? old : trimmed)
            return true
        }

        guard UsernameValidator.isAppropriate(trimmed) else { return false }

        if isDefault || unchanged {
            store.updateProfile(emoji: emoji, username: trimmed.isEmpty ? old : trimmed)
            return true
        }

        let claimed = try await firestore.claimUsername(trimmed, uid: uid)
        guard claimed else { return false }

        if !old.isEmpty && old.lowercased() != "tycoonplayer" {
            try? await firestore.releaseUsername(old)
        }

        store.updateProfile(emoji: emoji, username: trimmed)
        needsUsernameSetup = false
        let level = store.profile.currentLevel
        Task { await firestore.syncProfileToFriends(uid: uid, username: trimmed, emoji: emoji, level: level) }
        return true
    }

    // MARK: - Snapshot mapping

    private func makePlayerSnapshot(from p: PlayerProfile) -> CloudPlayerSnapshot {
        let records = store?.records ?? []
        let sortedRecords = records.sorted { $0.date > $1.date }
        let rankNames = ["Tycoon", "Rich", "Poor", "Beggar"]
        let rankCounts = Dictionary(uniqueKeysWithValues: rankNames.map { rank in
            (rank, records.filter { $0.finishRank == rank }.count)
        })
        var winStreak = 0
        for record in sortedRecords {
            if record.finishRank == "Tycoon" { winStreak += 1 } else { break }
        }
        return CloudPlayerSnapshot(
            username: p.username,
            emoji: p.emoji,
            totalXP: p.totalXP,
            currentLevel: p.currentLevel,
            memberSince: p.memberSince,
            equippedTitleID: p.equippedTitleID,
            equippedSkinID: p.equippedSkinID,
            equippedBorderID: p.equippedBorderID,
            equippedGameboardID: p.equippedGameboardID,
            hasPrestigeBadge: p.hasPrestigeBadge,
            hardModeWins: p.hardModeWins,
            prestigeLevel: p.prestigeLevel,
            prestigeXP: p.prestigeXP,
            jokersPlayed: p.jokersPlayed,
            jokersWonTrick: p.jokersWonTrick,
            roundFinishPositions: p.roundFinishPositions,
            comebackCount: p.comebackCount,
            comebackOpportunities: p.comebackOpportunities,
            sweepsAchieved: p.sweepsAchieved,
            multiRoundGamesPlayed: p.multiRoundGamesPlayed,
            tricksLed: p.tricksLed,
            tricksWon: p.tricksWon,
            totalPasses: p.totalPasses,
            totalTurns: p.totalTurns,
            revolutionsTriggered: p.revolutionsTriggered,
            eightStopsTotal: p.eightStopsTotal,
            threeSpadesTotal: p.threeSpadesTotal,
            gamesPlayedCount: p.gamesPlayedCount,
            gamesWonCount: p.gamesWonCount,
            totalDuration: p.totalDuration,
            totalRoundsPlayed: p.totalRoundsPlayed,
            highestLevelEver: p.highestLevelEver,
            rankCounts: rankCounts,
            winStreak: winStreak,
            archetypeName: p.archetype.rawValue,
            aggressionAxis: p.aggressionAxis,
            earlyAxis: p.earlyAxis,
            riskAxis: p.riskAxis,
            consistencyAxis: p.consistencyAxis,
            calculatedAxis: p.calculatedAxis,
            dominantAxis: p.dominantAxis,
            settings: Self.currentSettingsSnapshot()
        )
    }

    private static func makeGameSnapshot(from r: GameRecord) -> CloudGameSnapshot {
        CloudGameSnapshot(
            id: r.id,
            date: r.date,
            finishRank: r.finishRank,
            xpEarned: r.xpEarned,
            difficulty: r.difficulty,
            roundsPlayed: r.roundsPlayed,
            roundsWon: r.roundsWon,
            cardsPlayed: r.cardsPlayed,
            duration: r.duration,
            highlight: r.highlight,
            revolutionCount: r.revolutionCount,
            eightStopCount: r.eightStopCount,
            jokerPlayCount: r.jokerPlayCount,
            threeSpadeCount: r.threeSpadeCount,
            roundPointsTotal: r.roundPointsTotal,
            opponentBestPoints: r.opponentBestPoints,
            ruleSetUsed: r.ruleSetUsed,
            opponents: r.opponents.map {
                CloudOpponentSnapshot(name: $0.name, emoji: $0.emoji,
                                      finishRank: $0.finishRank, xpEarned: $0.xpEarned)
            }
        )
    }

    private static func currentSettingsSnapshot() -> CloudSettings {
        let defaults = UserDefaults.standard
        return CloudSettings(
            ruleSetJSON: defaults.string(forKey: AppSettings.Key.ruleSetJSON) ?? "",
            opponentCount: AppSettings.loadOpponentCount(),
            roundsPerGame: AppSettings.loadRoundsPerGame(),
            soundEffectsEnabled: defaults.object(forKey: AppSettings.Key.soundEffectsEnabled) as? Bool ?? true,
            hapticsEnabled: defaults.object(forKey: AppSettings.Key.hapticsEnabled) as? Bool ?? true,
            foilEffectsEnabled: defaults.object(forKey: AppSettings.Key.foilEffectsEnabled) as? Bool ?? true,
            difficulty: AppSettings.loadDifficulty().rawValue
        )
    }
}
