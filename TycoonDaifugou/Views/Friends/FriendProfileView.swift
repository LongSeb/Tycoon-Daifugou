import SwiftUI

struct FriendProfileView: View {
    let friend: Friend
    var onRemove: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(FriendsViewModel.self) private var friendsVM
    @State private var stats: FriendStats?
    @State private var showingRemoveConfirm = false

    var body: some View {
        ZStack {
            Color.tycoonBlack.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    topBar
                    heroSection
                    statPillsRow
                        .padding(.horizontal, 24)
                        .padding(.top, 28)
                        .padding(.bottom, 8)
                    detailCard
                        .padding(.horizontal, 16)
                        .padding(.top, 16)
                }
                .padding(.bottom, 48)
            }
        }
        .preferredColorScheme(.dark)
        .task { await loadStats() }
        .confirmationDialog(
            "Remove \(friend.username)?",
            isPresented: $showingRemoveConfirm,
            titleVisibility: .visible
        ) {
            Button("Remove Friend", role: .destructive) {
                onRemove()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They won't be notified.")
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(Color.tycoonCard)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                    .clipShape(Circle())
            }

            Spacer()

            Button(action: { showingRemoveConfirm = true }) {
                Image(systemName: "person.badge.minus")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.cardRed.opacity(0.7))
                    .frame(width: 32, height: 32)
                    .background(Color.tycoonCard)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
    }

    // MARK: - Hero

    private var heroSection: some View {
        VStack(spacing: 0) {
            Text(friend.emoji)
                .font(.system(size: 60))
                .frame(width: 96, height: 96)
                .background(Color.tycoonCard)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.tycoonBorder, lineWidth: 1.5))
                .padding(.bottom, 16)

            Text(friend.username)
                .font(.brandTitle)
                .foregroundStyle(Color.textPrimary)
                .tracking(-0.3)
                .padding(.bottom, 6)

            if let stats, stats.equippedTitle != "Commoner", !stats.equippedTitle.isEmpty {
                Text(stats.equippedTitle)
                    .font(.custom("InstrumentSans-Regular", size: 12).weight(.semibold))
                    .foregroundStyle(Color.cardBlush.opacity(0.8))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.cardBlush.opacity(0.10))
                    .overlay(Capsule().strokeBorder(Color.cardBlush.opacity(0.25), lineWidth: 1))
                    .clipShape(Capsule())
                    .padding(.bottom, 6)
            }

            levelBadge

            if let code = friend.activeInviteCode {
                onlinePill(code: code)
                    .padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    private var levelBadge: some View {
        HStack(spacing: 6) {
            if let stats, stats.prestigeLevel > 0 {
                Text("Prestige \(stats.prestigeLevel)")
                    .font(.ruleCaption)
                    .foregroundStyle(Color.cardLavender.opacity(0.7))
                Text("·")
                    .foregroundStyle(Color.white.opacity(0.2))
            }
            Text("Level \(friend.level)")
                .font(.ruleCaption)
                .foregroundStyle(Color.textTertiary)
        }
    }

    private func onlinePill(code: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Color.cardMint).frame(width: 7, height: 7)
            Text("In a lobby")
                .font(.custom("InstrumentSans-Regular", size: 12).weight(.semibold))
                .foregroundStyle(Color.cardMint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.cardMint.opacity(0.10))
        .overlay(Capsule().strokeBorder(Color.cardMint.opacity(0.3), lineWidth: 1))
        .clipShape(Capsule())
    }

    // MARK: - Stat pills

    @ViewBuilder
    private var statPillsRow: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ProfileStatPill(
                    value: "\(stats?.wins ?? 0)",
                    label: "Wins"
                )
                ProfileStatPill(
                    value: "\(stats?.gamesPlayed ?? 0)",
                    label: "Games"
                )
                ProfileStatPill(
                    value: "\(stats?.winRate ?? 0)%",
                    label: "Win rate",
                    valueColor: .cardBlush
                )
            }
            HStack(spacing: 10) {
                ProfileStatPill(
                    value: "\(stats?.winStreak ?? 0)",
                    label: "Win streak"
                )
                ProfileStatPill(
                    value: stats?.totalTimePlayedString ?? "—",
                    label: "Time played"
                )
            }
        }
        .frame(maxWidth: .infinity)
        .redacted(reason: stats == nil ? .placeholder : [])
    }

    // MARK: - Unified detail card

    @ViewBuilder
    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Finish ranks
            let ranks: [(name: String, color: Color)] = [
                ("Tycoon", .cardBlush),
                ("Rich",   .cardLavender),
                ("Poor",   Color.white.opacity(0.3)),
                ("Beggar", Color.white.opacity(0.18)),
            ]
            let total = ranks.reduce(0) { $0 + (stats?.count(for: $1.name) ?? 0) }

            if total > 0, let stats {
                let maxCount = ranks.map { stats.count(for: $0.name) }.max() ?? 1

                sectionHeader("FINISH RANKS")

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(ranks, id: \.name) { entry in
                        let count = stats.count(for: entry.name)
                        HStack(spacing: 10) {
                            Text(entry.name)
                                .font(.ruleCaption)
                                .foregroundStyle(entry.color)
                                .frame(width: 68, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.07))
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(entry.color)
                                        .frame(width: maxCount > 0
                                            ? geo.size.width * CGFloat(count) / CGFloat(maxCount)
                                            : 0)
                                }
                            }
                            .frame(height: 3)
                            Text("\(count)")
                                .font(.ruleCaption)
                                .foregroundStyle(Color.textTertiary)
                                .frame(width: 24, alignment: .trailing)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)

                cardDivider
            }

            // Radar chart + archetype label below
            if let chartData = stats?.radarChartData {
                sectionHeader("PLAYING STYLE")

                PlayStyleRadarChart(stats: chartData)
                    .padding(.horizontal, 8)
                    .padding(.top, 4)
                    .padding(.bottom, 2)

                // Archetype title + description below graph
                if let style = stats?.archetypeStyle {
                    HStack(spacing: 12) {
                        Text(style.emoji)
                            .font(.system(size: 22))
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(style.rawValue)
                                .font(.cardTitle)
                                .foregroundStyle(Color.textPrimary)
                            Text(style.description)
                                .font(.ruleCaption)
                                .foregroundStyle(Color.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }

                cardDivider
            }

            // Info rows
            infoSmallRow(
                label: "Friends since",
                value: friend.addedAt.formatted(.dateTime.day().month(.wide).year())
            )

            if let stats, stats.prestigeLevel > 0 {
                cardDivider
                infoRow(label: "Prestige level", value: "★ \(stats.prestigeLevel)")
            }
        }
        .background(Color.tycoonSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.tycoonBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var cardDivider: some View {
        Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1)
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.settingsRowTitle)
                .foregroundStyle(Color.textTertiary)
            Spacer()
            Text(value)
                .font(.tycoonCaption)
                .foregroundStyle(Color.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }

    private func infoSmallRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.textTertiary)
            Spacer()
            Text(value)
                .font(.system(size: 11))
                .foregroundStyle(Color.textTertiary.opacity(0.7))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func sectionHeader(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(.sectionLabel)
                .foregroundStyle(Color.white.opacity(0.25))
                .tracking(2)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .overlay(Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1), alignment: .bottom)
    }

    // MARK: - Data

    private func loadStats() async {
        stats = try? await friendsVM.service.fetchStats(uid: friend.id)
    }
}
