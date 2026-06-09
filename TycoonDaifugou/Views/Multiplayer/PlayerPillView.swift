import SwiftUI

struct PlayerPillData: Equatable {
    let uid: String
    let displayName: String
    let emoji: String
    let title: String?
}

struct PlayerPillView: View {
    let data: PlayerPillData
    var onDismiss: () -> Void

    @Environment(FriendsViewModel.self) private var friendsVM
    @State private var stats: FriendStats?
    @State private var statsLoaded = false
    @State private var addState: AddState = .idle
    @State private var isVisible = false
    @State private var dragOffset: CGFloat = 0

    enum AddState: Equatable { case idle, sending, sent, alreadySent }

    private var isSelf: Bool { data.uid == friendsVM.myUid }
    private var isFriend: Bool { friendsVM.friends.contains { $0.id == data.uid } }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
                .opacity(isVisible ? 0.45 : 0)
                .ignoresSafeArea()
                .onTapGesture { hide() }
                .animation(.easeInOut(duration: 0.25), value: isVisible)

            VStack(spacing: 0) {
                // Drag handle
                Capsule()
                    .fill(Color.white.opacity(0.2))
                    .frame(width: 36, height: 4)
                    .padding(.top, 14)
                    .padding(.bottom, 20)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        heroSection

                        statPillsRow
                            .padding(.horizontal, 20)
                            .padding(.top, 20)
                            .padding(.bottom, 4)
                            .redacted(reason: statsLoaded ? [] : .placeholder)

                        if isFriend {
                            detailCard
                                .padding(.horizontal, 16)
                                .padding(.top, 14)
                        }

                        if !isSelf && !isFriend {
                            addFriendButton
                                .padding(.horizontal, 16)
                                .padding(.top, 12)
                        }

                        Color.clear.frame(height: 32)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: UIScreen.main.bounds.height * 0.82)
            .background(Color.tycoonSurface)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 28, bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0, topTrailingRadius: 28,
                    style: .continuous
                )
            )
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 28, bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0, topTrailingRadius: 28,
                    style: .continuous
                )
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            )
            .offset(y: isVisible ? dragOffset : 500)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: isVisible)
            .simultaneousGesture(
                DragGesture(minimumDistance: 15)
                    .onChanged { value in
                        let translation = value.translation.height
                        if translation > 0 { dragOffset = translation }
                    }
                    .onEnded { value in
                        let translation = value.translation.height
                        let predicted = value.predictedEndTranslation.height
                        if translation > 120 || predicted > 300 {
                            hide()
                        } else {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
        }
        .task { await loadStats() }
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                isVisible = true
            }
        }
    }

    // MARK: - Hero

    private var heroSection: some View {
        VStack(spacing: 0) {
            Text(data.emoji)
                .font(.system(size: 52))
                .frame(width: 84, height: 84)
                .background(Color.tycoonCard)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.tycoonBorder, lineWidth: 1.5))
                .padding(.bottom, 14)

            Text(data.displayName)
                .font(.brandTitle)
                .foregroundStyle(Color.textPrimary)
                .tracking(-0.3)
                .padding(.bottom, 6)

            if let title = data.title, !title.isEmpty {
                Text(title)
                    .font(.custom("InstrumentSans-Regular", size: 12).weight(.semibold))
                    .foregroundStyle(Color.cardBlush.opacity(0.8))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.cardBlush.opacity(0.10))
                    .overlay(Capsule().strokeBorder(Color.cardBlush.opacity(0.25), lineWidth: 1))
                    .clipShape(Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    // MARK: - Stat pills

    private var statPillsRow: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ProfileStatPill(value: "\(stats?.wins ?? 0)", label: "Wins")
                ProfileStatPill(value: "\(stats?.gamesPlayed ?? 0)", label: "Games")
                ProfileStatPill(value: "\(stats?.winRate ?? 0)%", label: "Win rate", valueColor: .cardBlush)
            }
            HStack(spacing: 10) {
                ProfileStatPill(value: "\(stats?.winStreak ?? 0)", label: "Win streak")
                ProfileStatPill(value: stats?.totalTimePlayedString ?? "—", label: "Time played")
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Unified detail card

    @ViewBuilder
    private var detailCard: some View {
        let ranks: [(name: String, color: Color)] = [
            ("Tycoon", .cardBlush),
            ("Rich",   .cardLavender),
            ("Poor",   Color.white.opacity(0.3)),
            ("Beggar", Color.white.opacity(0.18)),
        ]
        let total = ranks.reduce(0) { $0 + (stats?.count(for: $1.name) ?? 0) }

        if statsLoaded && (total > 0 || stats?.radarChartData != nil) {
            VStack(alignment: .leading, spacing: 0) {
                // Finish ranks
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

                // Radar chart + archetype
                if let chartData = stats?.radarChartData {
                    sectionHeader("PLAYING STYLE")

                    PlayStyleRadarChart(stats: chartData)
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                        .padding(.bottom, 2)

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
                }
            }
            .background(Color.tycoonCard)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.tycoonBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: - Add friend button

    private var addFriendButton: some View {
        Button {
            Task { await sendFriendRequest() }
        } label: {
            HStack(spacing: 6) {
                if addState == .sending {
                    ProgressView().tint(Color.tycoonBlack).scaleEffect(0.75)
                } else {
                    Image(systemName: addState == .idle ? "person.badge.plus" : "checkmark")
                        .font(.system(size: 13, weight: .medium))
                }
                Text(addLabel).font(.cardTitle)
            }
            .foregroundStyle(addState == .idle || addState == .sending ? Color.tycoonBlack : Color.cardMint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(addState == .idle || addState == .sending ? Color.cardBlush : Color.cardMint.opacity(0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(addState == .idle || addState == .sending ? Color.clear : Color.cardMint.opacity(0.4), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(addState != .idle)
        .animation(.easeInOut(duration: 0.2), value: addState)
    }

    private var addLabel: String {
        switch addState {
        case .idle: return "Add Friend"
        case .sending: return "Sending…"
        case .sent: return "Request Sent"
        case .alreadySent: return "Already Sent"
        }
    }

    // MARK: - Shared helpers

    private var cardDivider: some View {
        Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1)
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

    // MARK: - Animation

    private func hide() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) {
            isVisible = false
            dragOffset = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            onDismiss()
        }
    }

    // MARK: - Data

    private func loadStats() async {
        stats = try? await friendsVM.service.fetchStats(uid: data.uid)
        statsLoaded = true
    }

    private func sendFriendRequest() async {
        guard addState == .idle, let myUid = friendsVM.myUid else { return }
        addState = .sending
        do {
            let hasPending = try await friendsVM.service.hasPendingRequest(fromUid: myUid, toUid: data.uid)
            if hasPending { addState = .alreadySent; return }
            try await friendsVM.service.sendRequest(
                fromUid: myUid,
                fromUsername: friendsVM.myUsername,
                fromEmoji: friendsVM.myEmoji,
                fromLevel: friendsVM.myLevel,
                toUid: data.uid
            )
            addState = .sent
        } catch {
            addState = .idle
        }
    }
}
