import SwiftUI
import TycoonDaifugouKit

struct MultiplayerGameView: View {
    @Bindable var controller: MultiplayerGameController
    let onLeave: () -> Void
    var gameboard: Gameboard? = nil
    var emotes: [Emote] = Emote.free
    var legacyUnlockLevel = 0

    @Environment(FriendsViewModel.self) private var friendsVM
    @State private var selectedPlayerPill: PlayerPillData? = nil
    @State private var motionManager = MotionManager()
    @State private var showLeaveConfirmation = false
    @State private var showAbandonedOverlay = false
    @State private var abandonCountdown = 5
    @State private var showRevolutionBanner = false
    @State private var revolutionBannerIsCounter = false
    @State private var showEightStopBanner = false
    @State private var lastKnownEightStopCount: Int = 0
    @State private var showThreeSpadeBanner = false
    @State private var lastKnownThreeSpadeCount: Int = 0
    @State private var showBankruptcyBanner = false
    @State private var bankruptcyBannerName = ""
    @State private var showTrickWinnerOverlay = false
    @State private var trickWinnerText = ""
    @State private var pileExitCards: [[String]] = []
    @State private var pileExitAnimating = false
    @State private var pileTopSkin: CardSkin = UnlockRegistry.defaultSkin
    @State private var trickSkinHistory: [CardSkin] = []
    @State private var prevTrick: [[String]] = []
    @State private var prevCurrentPlayerUID = ""
    @State private var showEmotePicker = false
    @State private var showLevelUpOverlay = false

    var body: some View {
        ZStack(alignment: .bottom) {
            if let gameboard {
                gameboard.gradient.ignoresSafeArea()
            } else {
                Color.tycoonBlack.ignoresSafeArea()
            }

            if let state = controller.state {
                VStack(alignment: .leading, spacing: 0) {
                    topBar(state: state)
                    opponentZone(state: state)
                    playPile(state: state)
                    Spacer(minLength: 0)
                    actionArea(state: state)
                    fanHand
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fitTableToScreen()
                .allowsHitTesting(!state.isFinished)

                revolutionOverlay
                eventPills
            } else {
                connectingView
            }

            if let result = controller.pendingRoundResult {
                let maxRounds = controller.state?.settings?.roundsPerGame ?? 3
                InterRoundResultsView(
                    result: result,
                    isLastRound: result.roundNumber >= maxRounds
                ) {
                    controller.continueToNextRound()
                }
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: controller.pendingRoundResult != nil)
                .zIndex(25)
            }

            if controller.state?.isFinished == true && controller.pendingRoundResult == nil {
                gameOverOverlay
            }

            if showAbandonedOverlay {
                abandonedOverlay
            }

            if let pill = selectedPlayerPill {
                PlayerPillView(data: pill) {
                    selectedPlayerPill = nil
                }
                .environment(friendsVM)
                .zIndex(200)
            }
        }
        .environment(\.motionManager, motionManager)
        .onAppear {
            motionManager.start()
            controller.startListening()
        }
        .onDisappear {
            motionManager.stop()
            controller.stopListening()
        }
        .onChange(of: controller.state?.currentTrick) { old, new in
            onTrickChange(old: old ?? [], new: new ?? [])
        }
        .onChange(of: controller.state?.lastPlayedByIndex) { _, newIndex in
            if let uid = controller.lastPlayedByUID {
                let skin = controller.skin(for: uid)
                pileTopSkin = skin
                trickSkinHistory.append(skin)
            } else if newIndex == nil {
                trickSkinHistory = []
            }
        }
        .onChange(of: controller.state?.revolutionEventCount) { old, new in
            guard let old, let new, new > old else { return }
            // isRevolutionActive already reflects the new value in the same atomic update
            revolutionBannerIsCounter = !(controller.state?.isRevolutionActive ?? true)
            showRevolutionBanner = true
            HapticManager.revolution()
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                showRevolutionBanner = false
            }
        }
        .onChange(of: controller.state?.eightStopEventCount) { old, new in
            guard let old, let new, new > old else { return }
            lastKnownEightStopCount = new
            showEightStopBanner = true
            HapticManager.eightStop()
            Task {
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                showEightStopBanner = false
            }
        }
        .onChange(of: controller.state?.threeSpadeEventCount) { old, new in
            guard let old, let new, new > old else { return }
            lastKnownThreeSpadeCount = new
            showThreeSpadeBanner = true
            Task {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                showThreeSpadeBanner = false
            }
        }
        .onChange(of: controller.state?.bankruptcyEventCount) { old, new in
            guard let old, let new, new > old else { return }
            if let uid = controller.bankruptedPlayerUID {
                bankruptcyBannerName = controller.displayName(for: uid)
            }
            showBankruptcyBanner = true
            HapticManager.cardTap()
            Task {
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                showBankruptcyBanner = false
            }
        }
        .onChange(of: controller.isMyTurn) { _, isMyTurn in
            guard isMyTurn else { return }
            HapticManager.cardTap()
        }
        .onChange(of: controller.isAbandoned) { _, abandoned in
            guard abandoned else { return }
            showAbandonedOverlay = true
            abandonCountdown = 3
            Task {
                for i in stride(from: 2, through: 0, by: -1) {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    abandonCountdown = i
                }
                onLeave()
            }
        }
        .alert("Leave Game?", isPresented: $showLeaveConfirmation) {
            Button("Leave", role: .destructive) {
                Task { await controller.abandon() }
                onLeave()
            }
            Button("Stay", role: .cancel) {}
        } message: {
            Text("Leaving will end the game for all players.")
        }
        .alert("Error", isPresented: Binding(
            get: { controller.error != nil },
            set: { if !$0 { controller.clearError() } }
        )) {
            Button("OK", role: .cancel) { controller.clearError() }
        } message: {
            Text(controller.error ?? "")
        }
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
    }

    // MARK: - Top bar

    private func topBar(state: RTDBGameState) -> some View {
        HStack {
            Button { showLeaveConfirmation = true } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Leave game")
            Text("Tycoon Daifugō")
                .font(.custom("Fraunces-9ptBlackItalic", size: 17))
                .foregroundStyle(Color.white.opacity(0.6))
                .tracking(-0.2)
            Spacer()
            Text("ONLINE · ROUND \(state.round)")
                .font(.custom("InstrumentSans-Regular", size: 11).weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.35))
                .tracking(2)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    // MARK: - Opponent zone

    private func opponentZone(state: RTDBGameState) -> some View {
        let opponents = state.playerOrder.filter { $0 != controller.myUID }
        let tints: [Color] = [
            Color(red: 0.078, green: 0.078, blue: 0.125),
            Color(red: 0.102, green: 0.063, blue: 0.094),
            Color(red: 0.055, green: 0.094, blue: 0.078),
        ]
        return HStack(spacing: 0) {
            ForEach(Array(opponents.enumerated()), id: \.element) { index, uid in
                mpOpponentPanel(uid: uid, state: state, tint: tints[index % tints.count],
                                isFirst: index == 0, isLast: index == opponents.count - 1)
                if index < opponents.count - 1 {
                    Divider().background(Color.black.opacity(0.5))
                }
            }
        }
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.04), lineWidth: 1)
        )
        .padding(.horizontal, 12)
    }

    private func mpOpponentPanel(uid: String, state: RTDBGameState, tint: Color, isFirst: Bool, isLast: Bool) -> some View {
        let player = state.players[uid]
        let isActive = state.currentPlayerUid == uid
        let isBankrupt = controller.isBankrupt(uid)
        let cardCount = isBankrupt ? 0 : (player?.cardCount ?? 0)
        let total = state.playerOrder.count
        let rankLabel: String = {
            if isBankrupt { return "BANKRUPT" }
            if let rank = player?.finishRank { return finishRankLabel(rank, total: total).uppercased() }
            return controller.carryOverTitle(for: uid)?.uppercased() ?? "COMMONER"
        }()

        return ZStack(alignment: .top) {
            tint

            // Tag
            VStack(alignment: .leading, spacing: 1) {
                Text("CARDS LEFT")
                    .font(.custom("InstrumentSans-Regular", size: 7).weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.28))
                    .tracking(0.8)
                Text("\(cardCount)")
                    .font(.custom("Fraunces-9ptBlackItalic", size: 20))
                    .foregroundStyle(isBankrupt ? Color.white.opacity(0.35) : Color.textPrimary)
                    .contentTransition(.numericText())
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: cardCount)
                Text(rankLabel)
                    .font(.custom("InstrumentSans-Regular", size: 7).weight(.semibold))
                    .foregroundStyle(isBankrupt ? Color.cardBlush.opacity(0.6) : (isActive ? Color.cardBlush : Color.white.opacity(0.3)))
                    .tracking(0.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isActive ? Color(red: 0.098, green: 0.055, blue: 0.071) : Color.tycoonBlack)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isActive ? Color.cardBlush.opacity(0.4) : Color.white.opacity(0.1), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.top, 8)
            .padding(.horizontal, 5)

            // Avatar + card backs + name
            VStack(spacing: 3) {
                if let titleStr = player?.title, !titleStr.isEmpty, !isBankrupt {
                    titleBracketBadge(titleStr)
                }

                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 2)
                        )
                        .frame(width: 42, height: 42)
                        .overlay(Text(player?.emoji ?? "🎴").font(.system(size: 18)))
                        .saturation(isBankrupt ? 0 : 1)
                        .opacity(isBankrupt ? 0.4 : 1)

                    if let color = mpBorderColor(for: player?.borderID), !isBankrupt {
                        HoloBorderRing(diameter: 42, lineWidth: 3.3, color: color)
                    }
                }

                HStack(spacing: 2) {
                    let opponentSkin = controller.skin(for: uid)
                    ForEach(0..<min(cardCount, 5), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(opponentSkin.color.opacity(0.75))
                            .overlay(
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                            )
                            .frame(width: 10, height: 14)
                    }
                }

                Text((player?.displayName ?? uid).uppercased())
                    .font(.custom("InstrumentSans-Regular", size: 8).weight(.semibold))
                    .foregroundStyle(isBankrupt ? Color.white.opacity(0.15) : (isActive ? Color.cardBlush.opacity(0.45) : Color.white.opacity(0.25)))
                    .tracking(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 10)
            .saturation(isBankrupt ? 0 : 1)
        }
        .overlay(
            UnevenRoundedRectangle(
                topLeadingRadius: isFirst ? 16 : 0,
                bottomLeadingRadius: isFirst ? 16 : 0,
                bottomTrailingRadius: isLast ? 16 : 0,
                topTrailingRadius: isLast ? 16 : 0,
                style: .continuous
            )
            .strokeBorder(isActive ? Color.cardBlush.opacity(0.25) : Color.clear, lineWidth: 1.5)
        )
        .overlay(alignment: .bottomLeading) {
            if let emote = controller.activeEmotes[uid] {
                emoteBubble(emote)
                    .padding(.leading, 8)
                    .padding(.bottom, 38)
                    .transition(.scale(scale: 0.5, anchor: .bottomLeading).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: controller.activeEmotes[uid])
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                selectedPlayerPill = PlayerPillData(
                    uid: uid,
                    displayName: player?.displayName ?? uid,
                    emoji: player?.emoji ?? "🎴",
                    title: player?.title
                )
            }
        }
    }

    // MARK: - Play pile

    private func playPile(state: RTDBGameState) -> some View {
        let trick = state.currentTrickSafe
        let topPlay: [String]? = trick.last
        let priors = trick.count > 1 ? Array(trick.dropLast().suffix(2)) : []

        return VStack(spacing: 8) {
            Text("CURRENT PLAY")
                .font(.custom("InstrumentSans-Regular", size: 10).weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.25))
                .tracking(2.5)

            ZStack {
                Color.clear.frame(width: 140, height: 165)

                // Prior peek cards
                ForEach(Array(priors.enumerated()), id: \.offset) { idx, play in
                    if let cardStr = play.first, let card = Card(serverString: cardStr) {
                        let stepsBack = priors.count - idx
                        let s = CGFloat(stepsBack)
                        let trickIndex = trick.count - 1 - priors.count + idx
                        let priorSkin = trickIndex >= 0 && trickIndex < trickSkinHistory.count
                            ? trickSkinHistory[trickIndex]
                            : UnlockRegistry.defaultSkin
                        PlayingCardView(card: card, style: .pile, skin: priorSkin)
                            .opacity(1.0)
                            .offset(x: -s * 14, y: -s * 5)
                            .rotationEffect(.degrees(-Double(stepsBack) * 6))
                            .zIndex(Double(-stepsBack))
                            .allowsHitTesting(false)
                    }
                }

                // Top play
                if let top = topPlay {
                    ForEach(Array(top.enumerated()), id: \.element) { index, cardStr in
                        if let card = Card(serverString: cardStr) {
                            let slot = pileSlot(index: index, cards: top)
                            PlayingCardView(card: card, style: .pile, skin: pileTopSkin)
                                .offset(x: slot.x, y: slot.y)
                                .rotationEffect(.degrees(slot.rotation))
                                .zIndex(slot.z)
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }
                }

                // Exit animation snapshot
                if !pileExitCards.isEmpty && trick.isEmpty {
                    pileExitSnapshot
                        .scaleEffect(pileExitAnimating ? 0.8 : 1.0)
                        .opacity(pileExitAnimating ? 0 : 1.0)
                        .animation(.easeOut(duration: 0.25), value: pileExitAnimating)
                        .allowsHitTesting(false)
                        .zIndex(100)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: trick.count)

            // Hint text
            Group {
                if let top = topPlay {
                    let jokerCount = top.filter { $0.hasPrefix("JKR") }.count
                    if jokerCount == top.count {
                        let threeSpadeRuleOn = state.settings?.threeSpadeReversalEnabled ?? true
                        if top.count == 1 && threeSpadeRuleOn {
                            Text("Joker · Only 3♠ beats this")
                        } else {
                            Text("\(top.count == 2 ? "Double Joker" : "Joker") · Unbeatable")
                        }
                    } else {
                        let isRevolution = state.isRevolutionActive
                        let suffix = isRevolution ? "-" : "+"
                        if let topCard = top.first(where: { !$0.hasPrefix("JKR") }),
                           let next = nextRankLabel(for: topCard, isRevolution: isRevolution) {
                            Text("\(handTypeName(count: top.count)) · Beat with \(next)\(suffix)")
                        } else {
                            Text("\(handTypeName(count: top.count)) · Unbeatable")
                        }
                    }
                } else {
                    Text(state.currentPlayerUid == controller.myUID ? "Lead any hand" : "Waiting for \(state.players[state.currentPlayerUid]?.displayName ?? "opponent")…")
                }
            }
            .font(.custom("InstrumentSans-Regular", size: 15).weight(.medium))
            .foregroundStyle(Color.white.opacity(0.45))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var pileExitSnapshot: some View {
        if let top = pileExitCards.last {
            ForEach(Array(top.enumerated()), id: \.element) { index, cardStr in
                if let card = Card(serverString: cardStr) {
                    let slot = pileSlot(index: index, cards: top)
                    PlayingCardView(card: card, style: .pile, skin: pileTopSkin)
                        .offset(x: slot.x, y: slot.y)
                        .rotationEffect(.degrees(slot.rotation))
                        .zIndex(slot.z)
                }
            }
        }
    }

    // MARK: - Action area

    private func actionArea(state: RTDBGameState) -> some View {
        let myPlayer = state.players[controller.myUID]
        let myCardCount = myPlayer?.cardCount ?? 0
        let myRankLabel = myPlayer?.finishRank.map { finishRankLabel($0, total: state.playerOrder.count) }
            ?? controller.carryOverTitle(for: controller.myUID)
            ?? "Commoner"
        let isMyTurn = controller.isMyTurn

        return HStack(alignment: .top, spacing: 16) {
            // LEFT: YOUR TURN + status + PASS
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isMyTurn ? Color.cardBlush : Color.white.opacity(0.2))
                        .frame(width: 8, height: 8)
                    Text(isMyTurn ? "YOUR TURN" : "WAITING…")
                        .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
                        .foregroundStyle(isMyTurn ? Color.cardBlush : Color.white.opacity(0.35))
                        .tracking(1.5)
                }

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("RANK")
                            .font(.custom("InstrumentSans-Regular", size: 9).weight(.semibold))
                            .foregroundStyle(Color.cardBlush.opacity(0.6))
                            .tracking(1)
                        Text(myRankLabel)
                            .font(.custom("InstrumentSans-Regular", size: 15).weight(.semibold))
                            .foregroundStyle(Color.textPrimary)
                    }
                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 1, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("CARDS LEFT")
                            .font(.custom("InstrumentSans-Regular", size: 9).weight(.semibold))
                            .foregroundStyle(Color.white.opacity(0.35))
                            .tracking(1)
                        Text("\(myCardCount)")
                            .font(.custom("Fraunces-9ptBlackItalic", size: 19))
                            .foregroundStyle(Color.textPrimary)
                            .contentTransition(.numericText())
                            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: myCardCount)
                    }
                }
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.tycoonSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.cardBlush.opacity(0.2), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                if state.isRevolutionActive {
                    HStack(spacing: 6) {
                        Circle().fill(Color.cardLavender).frame(width: 6, height: 6)
                        Text("REVOLUTION")
                            .font(.custom("InstrumentSans-Regular", size: 10).weight(.semibold))
                            .foregroundStyle(Color.cardLavender)
                            .tracking(1.5)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.tycoonSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 999, style: .continuous)
                            .strokeBorder(Color.cardLavender.opacity(0.35), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 999, style: .continuous))
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }

                Button("PASS") { Task { await controller.submitPass() } }
                    .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
                    .foregroundStyle(controller.canPass ? Color.textPrimary : Color.textTertiary)
                    .tracking(1)
                    .frame(height: 46)
                    .padding(.horizontal, 22)
                    .background(Color.white.opacity(0.05))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
                    .clipShape(Capsule())
                    .disabled(!controller.canPass)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: state.isRevolutionActive)

            // RIGHT: card count + emote picker + play button
            VStack(spacing: 8) {
                // Zero-height anchor: emote floats above without pushing content down.
                Color.clear
                    .frame(height: 0)
                    .overlay(alignment: .bottomTrailing) {
                        if let myEmote = controller.activeEmotes[controller.myUID] {
                            emoteBubble(myEmote)
                                .transition(.scale(scale: 0.5, anchor: .bottomTrailing).combined(with: .opacity))
                                .allowsHitTesting(false)
                        }
                    }
                    .animation(.spring(response: 0.3, dampingFraction: 0.65), value: controller.activeEmotes[controller.myUID])

                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Text("\(myCardCount) cards")
                        .font(.custom("InstrumentSans-Regular", size: 13).weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.35))
                }

                // Emote toggle button
                HStack {
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            showEmotePicker.toggle()
                        }
                    } label: {
                        Image(systemName: "face.smiling")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(showEmotePicker ? Color.cardBlush : Color.textTertiary)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(
                                        showEmotePicker ? Color.cardBlush.opacity(0.5) : Color.white.opacity(0.08),
                                        lineWidth: 1
                                    )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Emotes")
                    .overlay(alignment: .topTrailing) {
                        if showEmotePicker {
                            HStack(spacing: 6) {
                                ForEach(emotes) { emote in
                                    Button {
                                        controller.sendEmote(emote)
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                            showEmotePicker = false
                                        }
                                    } label: {
                                        EmoteView(emote: emote, size: 26)
                                            .frame(width: 32, height: 32)
                                            .background(Color.white.opacity(0.07))
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .fixedSize()
                            .offset(y: 40)
                            .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .topTrailing)))
                        }
                    }
                }

                HStack {
                    Spacer(minLength: 0)
                    if controller.isSubmitting {
                        ProgressView()
                            .tint(Color.tycoonBlack)
                            .frame(width: 54, height: 54)
                            .background(Color.cardBlush.opacity(0.25))
                            .clipShape(Circle())
                    } else {
                        Button(action: { Task { await controller.submitPlay() } }) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Color.tycoonBlack)
                        }
                        .accessibilityLabel("Play selected cards")
                        .frame(width: 54, height: 54)
                        .background(playButtonEnabled ? Color.cardBlush : Color.cardBlush.opacity(0.25))
                        .clipShape(Circle())
                        .disabled(!playButtonEnabled)
                        .opacity(controller.selectedCards.isEmpty ? 0 : 1)
                        .animation(.easeInOut(duration: 0.15), value: controller.selectedCards.isEmpty)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: showEmotePicker)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private var playButtonEnabled: Bool {
        controller.isMyTurn && !controller.selectedCards.isEmpty && !controller.isSubmitting
    }

    // MARK: - Fan hand

    private var fanHand: some View {
        let hand = sortedHand
        let n = hand.count

        return GeometryReader { geo in
            let cardW: CGFloat = 68
            let cardH: CGFloat = 100
            let lift: CGFloat = 115
            let marginH: CGFloat = 12
            let maxHand: CGFloat = 14
            let stackH: CGFloat = cardH + lift + 16

            if n > Int(maxHand) {
                // Scrollable flat row for large hands (e.g. 2-player games).
                // LazyHStack with negative spacing naturally sizes the scroll content.
                let overlap: CGFloat = cardW - 32  // 32pt visible per card
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .bottom, spacing: -overlap) {
                        ForEach(Array(hand.enumerated()), id: \.element) { i, cardStr in
                            let pct = n > 1 ? Double(i) / Double(n - 1) : 0.5
                            let tilt = (pct - 0.5) * 6.0
                            let isSelected = controller.selectedCards.contains(cardStr)

                            if let card = Card(serverString: cardStr) {
                                PlayingCardView(card: card, style: .hand, isSelected: isSelected, skin: controller.mySkin)
                                    .rotationEffect(.degrees(tilt))
                                    .offset(y: isSelected ? -lift : 0)
                                    .zIndex(isSelected ? 20 : Double(i))
                                    .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isSelected)
                                    .onTapGesture {
                                        guard controller.isMyTurn else { return }
                                        HapticManager.cardTap()
                                        controller.toggleCard(cardStr)
                                    }
                            }
                        }
                    }
                    .padding(.horizontal, marginH)
                    .frame(height: stackH, alignment: .bottom)
                    .animation(.spring(response: 0.3, dampingFraction: 0.75), value: n)
                }
                .scrollClipDisabled()
            } else {
                // Original fan layout for normal hand sizes
                let fullFanAngleDeg: CGFloat = 5
                let angleStepDeg: CGFloat = fullFanAngleDeg * 2 / (maxHand - 1)
                let maxAngleDeg: CGFloat = n > 1 ? angleStepDeg * CGFloat(n - 1) / 2 : 0
                let angleStepRad = angleStepDeg * .pi / 180

                let availableWidth = max(geo.size.width - 2 * marginH - cardW, 0)
                let spacing = availableWidth / (maxHand - 1)
                let pivotDistance = angleStepRad > 0 ? spacing / sin(angleStepRad) : 0

                let centerX = geo.size.width / 2
                let pivotY = cardH + pivotDistance + lift

                ZStack {
                    ForEach(Array(hand.enumerated()), id: \.element) { i, cardStr in
                        let pct = n > 1 ? Double(i) / Double(n - 1) : 0.5
                        let angle = -maxAngleDeg + CGFloat(pct) * maxAngleDeg * 2
                        let rad = angle * .pi / 180
                        let x = centerX + pivotDistance * sin(rad) - cardW / 2
                        let y = pivotY - pivotDistance * cos(rad) - cardH
                        let isSelected = controller.selectedCards.contains(cardStr)
                        let liftOffset: CGFloat = isSelected ? -lift : 0

                        if let card = Card(serverString: cardStr) {
                            PlayingCardView(card: card, style: .hand, isSelected: isSelected, skin: controller.mySkin)
                                .position(x: x + cardW / 2, y: y + liftOffset + cardH / 2)
                                .rotationEffect(.degrees(Double(angle)))
                                .zIndex(isSelected ? 20 : Double(i))
                                .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isSelected)
                                .onTapGesture {
                                    guard controller.isMyTurn else { return }
                                    HapticManager.cardTap()
                                    controller.toggleCard(cardStr)
                                }
                                .gesture(
                                    DragGesture(minimumDistance: 12).onEnded { value in
                                        guard controller.isMyTurn else { return }
                                        let dy = value.translation.height
                                        if dy < -30 && !isSelected { controller.toggleCard(cardStr) }
                                        else if dy > 30 && isSelected { controller.toggleCard(cardStr) }
                                    }
                                )
                        }
                    }
                }
                .frame(width: geo.size.width, height: stackH)
                .animation(.spring(response: 0.3, dampingFraction: 0.75), value: n)
            }
        }
        .frame(height: 235)
        .padding(.top, 6)
        .padding(.horizontal, 4)
    }

    // MARK: - Revolution overlay

    private var revolutionOverlay: some View {
        ZStack {
            Color.black.opacity(showRevolutionBanner ? 0.88 : 0).ignoresSafeArea()
            Color.cardRed.opacity(showRevolutionBanner ? 0.10 : 0).ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer()
                Rectangle().fill(Color.cardRed).frame(height: 1.5)
                    .scaleEffect(x: showRevolutionBanner ? 1 : 0, anchor: .center)
                    .animation(.easeOut(duration: 0.4), value: showRevolutionBanner)
                VStack(spacing: 10) {
                    Text(revolutionBannerIsCounter ? "COUNTER" : "REVOLUTION")
                        .font(.custom("Fraunces-9ptBlackItalic", size: 68))
                        .foregroundStyle(Color.white)
                        .shadow(color: Color.cardRed, radius: 40)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if revolutionBannerIsCounter {
                        Text("REVOLUTION")
                            .font(.custom("Fraunces-9ptBlackItalic", size: 42))
                            .foregroundStyle(Color.white)
                            .shadow(color: Color.cardRed, radius: 24)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Text(revolutionBannerIsCounter ? "RANK ORDER RESTORED" : "RANK ORDER INVERTED")
                        .font(.custom("InstrumentSans-Regular", size: 11).weight(.semibold))
                        .foregroundStyle(Color.cardRed.opacity(0.85))
                        .tracking(4)
                }
                .padding(.vertical, 22)
                .scaleEffect(showRevolutionBanner ? 1 : 0.75)
                .opacity(showRevolutionBanner ? 1 : 0)
                .animation(.spring(response: 0.45, dampingFraction: 0.7), value: showRevolutionBanner)
                Rectangle().fill(Color.cardRed).frame(height: 1.5)
                    .scaleEffect(x: showRevolutionBanner ? 1 : 0, anchor: .center)
                    .animation(.easeOut(duration: 0.4), value: showRevolutionBanner)
                Spacer()
            }
            .frame(maxWidth: .infinity).padding(.horizontal, 24)
        }
        .allowsHitTesting(false).zIndex(22)
    }

    // MARK: - Event pills

    private var eventPills: some View {
        ZStack {
            // 8-Stop
            ZStack {
                VStack(spacing: 5) {
                    Text("8-Stop")
                        .font(.custom("Fraunces-9ptBlackItalic", size: 38))
                        .foregroundStyle(Color.white)
                    Text("TURN OVER")
                        .font(.custom("InstrumentSans-Regular", size: 12).weight(.semibold))
                        .foregroundStyle(Color.cardMint.opacity(0.7))
                        .tracking(2.5)
                }
                .padding(.horizontal, 34).padding(.vertical, 17)
                .background(Color.tycoonSurface)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.cardMint.opacity(0.25), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Color.black.opacity(0.85), radius: 22, x: 0, y: 12)
                .opacity(showEightStopBanner ? 1 : 0)
                .scaleEffect(showEightStopBanner ? 1 : 0.88)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showEightStopBanner)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).zIndex(20)

            // 3-Spade Reversal
            ZStack {
                VStack(spacing: 5) {
                    Text("3♠ Reversal")
                        .font(.custom("Fraunces-9ptBlackItalic", size: 44))
                        .foregroundStyle(Color.white)
                    Text("BEATS THE JOKER")
                        .font(.custom("InstrumentSans-Regular", size: 12).weight(.semibold))
                        .foregroundStyle(Color.cardBlush.opacity(0.7))
                        .tracking(2.5)
                }
                .padding(.horizontal, 34).padding(.vertical, 17)
                .background(Color.tycoonSurface)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.cardBlush.opacity(0.25), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Color.black.opacity(0.85), radius: 22, x: 0, y: 12)
                .opacity(showThreeSpadeBanner ? 1 : 0)
                .scaleEffect(showThreeSpadeBanner ? 1 : 0.88)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showThreeSpadeBanner)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).zIndex(21)

            // Bankruptcy
            ZStack {
                VStack(spacing: 5) {
                    Text("Bankrupt!")
                        .font(.custom("Fraunces-9ptBlackItalic", size: 38))
                        .foregroundStyle(Color.white)
                    Text("\(bankruptcyBannerName.uppercased()) ELIMINATED")
                        .font(.custom("InstrumentSans-Regular", size: 12).weight(.semibold))
                        .foregroundStyle(Color.cardBlush.opacity(0.7))
                        .tracking(2.5)
                }
                .padding(.horizontal, 34).padding(.vertical, 17)
                .background(Color.tycoonSurface)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.cardBlush.opacity(0.25), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Color.black.opacity(0.85), radius: 22, x: 0, y: 12)
                .opacity(showBankruptcyBanner ? 1 : 0)
                .scaleEffect(showBankruptcyBanner ? 1 : 0.88)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showBankruptcyBanner)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).zIndex(22)

            // Trick winner
            ZStack {
                VStack(spacing: 5) {
                    Text("TRICK COMPLETE")
                        .font(.custom("InstrumentSans-Regular", size: 12).weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.4))
                        .tracking(2.5)
                    Text(trickWinnerText)
                        .font(.custom("Fraunces-9ptBlackItalic", size: 38))
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 34).padding(.vertical, 17)
                .background(Color.tycoonSurface)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Color.black.opacity(0.85), radius: 22, x: 0, y: 12)
                .opacity(showTrickWinnerOverlay ? 1 : 0)
                .scaleEffect(showTrickWinnerOverlay ? 1 : 0.88)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showTrickWinnerOverlay)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).zIndex(19)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Game over

    private var gameOverOverlay: some View {
        ZStack {
            Color.tycoonBlack.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 16) {
                ScrollView {
                VStack(spacing: 24) {
                    Text("Game Over")
                        .font(.custom("Fraunces-9ptBlackItalic", size: 52))
                        .foregroundStyle(Color.textPrimary)
                        .padding(.top, 24)

                    if let state = controller.state {
                        let total = state.playerOrder.count
                        let sortedPlayers = state.playerOrder.sorted {
                            controller.cumulativePoints(for: $0) > controller.cumulativePoints(for: $1)
                        }
                        let myPoints = controller.cumulativePoints(for: controller.myUID)
                        let myRankLabel = sortedPlayers.firstIndex(of: controller.myUID).map {
                            finishRankLabel($0 + 1, total: total)
                        } ?? "—"

                        VStack(spacing: 6) {
                            Text(myRankLabel)
                                .font(.custom("Fraunces-9ptBlackItalic", size: 58))
                                .foregroundStyle(Color.cardBlush)
                            Text("YOUR FINAL RANK · \(myPoints) PTS")
                                .font(.custom("InstrumentSans-Regular", size: 11).weight(.semibold))
                                .foregroundStyle(Color.textTertiary)
                                .tracking(3)
                        }

                        // Standings card
                        VStack(spacing: 0) {
                            HStack {
                                Text("FINAL STANDINGS")
                                    .font(.sectionLabel)
                                    .foregroundStyle(Color.white.opacity(0.25))
                                    .tracking(2)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .overlay(Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1), alignment: .bottom)

                            ForEach(Array(sortedPlayers.enumerated()), id: \.element) { idx, uid in
                                let p = state.players[uid]
                                let isMe = uid == controller.myUID
                                let gameRank = controller.carryOverTitle(for: uid) ?? "—"
                                let pts = controller.cumulativePoints(for: uid)
                                HStack(spacing: 10) {
                                    Text("\(idx + 1)")
                                        .font(.resultPosition)
                                        .foregroundStyle(isMe ? Color.cardBlush.opacity(0.5) : Color.white.opacity(0.2))
                                        .frame(width: 20, alignment: .center)

                                    Circle()
                                        .fill(isMe ? Color.cardBlush.opacity(0.08) : Color.white.opacity(0.05))
                                        .overlay(Circle().strokeBorder(
                                            isMe ? Color.cardBlush.opacity(0.3) : Color.white.opacity(0.12),
                                            lineWidth: 1.5
                                        ))
                                        .frame(width: 34, height: 34)
                                        .overlay(Text(p?.emoji ?? "🎴").font(.system(size: 16)))

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(isMe ? "You" : (p?.displayName ?? uid))
                                            .font(.ruleTitle)
                                            .foregroundStyle(isMe ? Color.cardBlush : Color.textPrimary)
                                        if let cosTitle = p?.title, !cosTitle.isEmpty {
                                            Text(cosTitle)
                                                .font(.tycoonCaption)
                                                .foregroundStyle(Color.textTertiary)
                                                .tracking(0.5)
                                        }
                                    }

                                    Spacer()

                                    VStack(alignment: .trailing, spacing: 1) {
                                        Text(gameRank)
                                            .font(.resultMeta)
                                            .foregroundStyle(gameRank == "Tycoon" ? Color.cardBlush.opacity(0.8) : Color.textSecondary)
                                        HStack(alignment: .lastTextBaseline, spacing: 2) {
                                            Text("\(pts)")
                                                .font(.badgeLabel)
                                                .foregroundStyle(isMe ? Color.cardBlush : Color.white.opacity(0.55))
                                            Text("PTS")
                                                .font(.sectionLabel)
                                                .foregroundStyle(isMe ? Color.cardBlush.opacity(0.4) : Color.white.opacity(0.2))
                                                .tracking(1)
                                        }
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(isMe ? Color.cardBlush.opacity(0.06) : Color.clear)
                                if idx < sortedPlayers.count - 1 {
                                    Rectangle().fill(Color.white.opacity(0.04)).frame(height: 1).padding(.leading, 14)
                                }
                            }
                        }
                        .background(Color.tycoonSurface)
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.tycoonBorder, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal, 16)
                    }

                    // XP card
                    if let stats = controller.gameEndStats {
                        xpResultCard(stats: stats)
                    }

                }
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.top)

                    Button(action: onLeave) {
                        Text("Return Home")
                            .font(.custom("InstrumentSans-Regular", size: 15).weight(.semibold))
                            .foregroundStyle(Color.tycoonBlack)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color.cardBlush)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
            }
            .padding(.top, 8)

            if showLevelUpOverlay, let stats = controller.gameEndStats {
                let xpAfter = controller.xpBeforeGame + stats.xpResult.totalXP
                let level = LevelCalculator.level(forTotalXP: xpAfter)
                let unlocks = UnlockRegistry.unlocks(forLevel: level, legacyLevel: legacyUnlockLevel)
                if !unlocks.isEmpty {
                    LevelUpOverlay(level: level, unlocks: unlocks, onDismiss: {
                        withAnimation(.easeInOut(duration: 0.3)) { showLevelUpOverlay = false }
                    })
                    .transition(.opacity)
                    .zIndex(50)
                }
            }
        }
        .zIndex(30)
        .onAppear {
            if let stats = controller.gameEndStats {
                let xpAfter = controller.xpBeforeGame + stats.xpResult.totalXP
                let level = LevelCalculator.level(forTotalXP: xpAfter)
                let levelBefore = LevelCalculator.level(forTotalXP: controller.xpBeforeGame)
                if level > levelBefore && !UnlockRegistry.unlocks(forLevel: level, legacyLevel: legacyUnlockLevel).isEmpty {
                    Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        withAnimation(.easeIn(duration: 0.3)) { showLevelUpOverlay = true }
                    }
                }
            }
        }
    }

    private func xpResultCard(stats: MultiplayerEndStats) -> some View {
        let xpGained = stats.xpResult.totalXP
        let xpBefore = controller.xpBeforeGame
        let xpAfter = xpBefore + xpGained
        let level = LevelCalculator.level(forTotalXP: xpAfter)
        let levelStart = LevelCalculator.cumulativeXP(forLevel: level)
        let xpForNext = level < LevelCalculator.maxLevel
            ? LevelCalculator.cumulativeXP(forLevel: level + 1)
            : xpAfter

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("XP EARNED")
                        .font(.sectionLabel)
                        .foregroundStyle(Color.white.opacity(0.25))
                        .tracking(2)
                    HStack(alignment: .lastTextBaseline, spacing: 5) {
                        Text("+\(xpGained)")
                            .font(.profileLevel)
                            .foregroundStyle(Color.cardBlush)
                            .tracking(-1)
                        Text("XP")
                            .font(.ruleTitle)
                            .foregroundStyle(Color.cardBlush.opacity(0.45))
                            .tracking(1)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("LEVEL")
                        .font(.sectionLabel)
                        .foregroundStyle(Color.white.opacity(0.25))
                        .tracking(2)
                    Text("\(level)")
                        .font(.cardTitle)
                        .foregroundStyle(Color.textPrimary)
                }
            }
            .padding(.bottom, 14)

            HStack {
                Text("Level \(level)")
                    .font(.resultMeta)
                    .foregroundStyle(Color.white.opacity(0.3))
                Spacer()
                Text("Level \(level + 1)")
                    .font(.resultMeta)
                    .foregroundStyle(Color.white.opacity(0.3))
            }
            .padding(.bottom, 6)

            XPProgressBar(xpBefore: xpBefore, xpAfter: xpAfter, levelStartXP: levelStart, xpForNextLevel: xpForNext)
                .frame(height: 6)
                .padding(.bottom, 8)

            HStack {
                Text("\(xpBefore.formatted()) XP before")
                    .font(.resultMeta)
                    .foregroundStyle(Color.white.opacity(0.3))
                Spacer()
                Text("\(xpAfter.formatted()) XP now")
                    .font(.resultMetaStrong)
                    .foregroundStyle(Color.cardBlush.opacity(0.7))
            }
            .padding(.bottom, 12)

            FlowLayout(spacing: 6) {
                let baseLabel = "\(stats.myFinalPoints) pts"
                XPChip(label: baseLabel, amount: stats.xpResult.baseXP)
                ForEach(stats.xpResult.bonuses, id: \.label) { bonus in
                    XPChip(label: bonus.label, amount: bonus.amount)
                }
            }
        }
        .padding(14)
        .background(Color.tycoonSurface)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.tycoonBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
    }

    // MARK: - Abandoned overlay

    private var abandonedOverlay: some View {
        ZStack {
            Color.tycoonBlack.opacity(0.95).ignoresSafeArea()
            VStack(spacing: 24) {
                Text("Game Ended")
                    .font(.custom("Fraunces-9ptBlackItalic", size: 52))
                    .foregroundStyle(Color.textPrimary)

                VStack(spacing: 8) {
                    Text("A player has left the game.")
                        .font(.custom("InstrumentSans-Regular", size: 17).weight(.medium))
                        .foregroundStyle(Color.textSecondary)
                    Text("Returning in \(abandonCountdown)…")
                        .font(.custom("InstrumentSans-Regular", size: 15))
                        .foregroundStyle(Color.textTertiary)
                        .contentTransition(.numericText())
                        .animation(.spring(response: 0.3), value: abandonCountdown)
                }
            }
        }
        .zIndex(35)
    }

    // MARK: - Connecting

    private var connectingView: some View {
        VStack(spacing: 16) {
            ProgressView().tint(Color.cardBlush).scaleEffect(1.4)
            Text("Connecting to game…")
                .font(.tycoonCaption)
                .foregroundStyle(Color.textSecondary)
            Button("Leave") {
                Task { await controller.abandon() }
                onLeave()
            }
            .font(.tycoonCaption)
            .foregroundStyle(Color.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Trick change handler

    private func onTrickChange(old: [[String]], new: [[String]]) {
        // Trick cleared — show winner banner and exit animation
        guard !old.isEmpty && new.isEmpty else { return }

        pileExitCards = old
        pileExitAnimating = false

        // When 8-Stop fires, eightStopEventCount is already incremented in the same
        // atomic RTDB update that clears the trick. Skip the winner banner in that case —
        // the eightStop onChange will show its own banner instead.
        let isEightStop = (controller.state?.eightStopEventCount ?? 0) > lastKnownEightStopCount
        let isThreeSpadeReversal = (controller.state?.threeSpadeEventCount ?? 0) > lastKnownThreeSpadeCount

        if !isEightStop && !isThreeSpadeReversal, let state = controller.state {
            let winnerUID = state.currentPlayerUid
            trickWinnerText = winnerUID == controller.myUID
                ? "Your lead"
                : "\(state.players[winnerUID]?.displayName ?? "Opponent") leads"
        }

        Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            withAnimation(.easeOut(duration: 0.25)) { pileExitAnimating = true }
            if !isEightStop && !isThreeSpadeReversal {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { showTrickWinnerOverlay = true }
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                withAnimation(.easeOut(duration: 0.3)) { showTrickWinnerOverlay = false }
            } else {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
            pileExitCards = []
            pileExitAnimating = false
        }
    }

    // MARK: - Pile slot layout

    private struct CardSlot { var x: CGFloat; var y: CGFloat; var rotation: Double; var z: Double }

    private func pileSlot(index: Int, cards: [String]) -> CardSlot {
        let count = cards.count
        guard count > 1 else { return CardSlot(x: 0, y: 0, rotation: 0, z: 0) }

        let jokerIndices = cards.indices.filter { cards[$0].hasPrefix("JKR") }
        let regularIndices = cards.indices.filter { !cards[$0].hasPrefix("JKR") }
        let isMixed = !jokerIndices.isEmpty && !regularIndices.isEmpty

        if !isMixed {
            let center = CGFloat(index) - CGFloat(count - 1) / 2
            return CardSlot(x: center * 7, y: center * 3, rotation: Double(center) * 2.5, z: Double(index))
        }

        // Mixed: regulars centered, jokers poke right behind
        if regularIndices.contains(index) {
            let orderIndex = regularIndices.firstIndex(of: index) ?? 0
            let center = CGFloat(orderIndex) - CGFloat(regularIndices.count - 1) / 2
            return CardSlot(x: center * 5, y: center * 2, rotation: Double(center) * 2, z: 10 + Double(orderIndex))
        } else {
            let orderIndex = jokerIndices.firstIndex(of: index) ?? 0
            return CardSlot(x: 22 + CGFloat(orderIndex) * 8, y: -3 - CGFloat(orderIndex), rotation: 9 + Double(orderIndex) * 3, z: -1 - Double(orderIndex))
        }
    }

    // MARK: - Emote bubble

    private func emoteBubble(_ emote: Emote) -> some View {
        EmoteView(emote: emote, size: 40)
            .padding(8)
            .background(Color.tycoonSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: Color.black.opacity(0.5), radius: 8, x: 0, y: 4)
    }

    // MARK: - Hand sorting

    private let rankOrder: [String: Int] = {
        let ranks = ["3","4","5","6","7","8","9","10","J","Q","K","A","2"]
        return Dictionary(uniqueKeysWithValues: ranks.enumerated().map { ($1, $0) })
    }()

    private var sortedHand: [String] {
        controller.myHand.sorted { a, b in
            let aJoker = a.hasPrefix("JKR"), bJoker = b.hasPrefix("JKR")
            if aJoker != bJoker { return bJoker }
            let aRank = rankOrder[rankString(a)] ?? 99
            let bRank = rankOrder[rankString(b)] ?? 99
            if aRank != bRank { return aRank < bRank }
            return suitOrder(a) < suitOrder(b)
        }
    }

    private func rankString(_ card: String) -> String {
        card.hasPrefix("JKR") ? "JKR" : String(card.dropLast())
    }

    private func suitOrder(_ card: String) -> Int {
        guard !card.hasPrefix("JKR") else { return 99 }
        switch card.last {
        case "S": return 0
        case "H": return 1
        case "D": return 2
        case "C": return 3
        default:  return 99
        }
    }

    // MARK: - Display helpers

    private let rankList = ["3","4","5","6","7","8","9","10","J","Q","K","A","2"]

    private func nextRankLabel(for cardStr: String, isRevolution: Bool) -> String? {
        let r = rankString(cardStr)
        guard let idx = rankOrder[r] else { return nil }
        let nextIdx = isRevolution ? idx - 1 : idx + 1
        guard nextIdx >= 0 && nextIdx < rankList.count else { return nil }
        return rankList[nextIdx]
    }

    private func handTypeName(count: Int) -> String {
        switch count {
        case 1: return "Single"
        case 2: return "Pair"
        case 3: return "Triple"
        case 4: return "Quad"
        default: return "\(count)-card"
        }
    }

    private func finishRankLabel(_ rank: Int, total: Int) -> String {
        switch rank {
        case 1: return "Tycoon"
        case 2 where total >= 4: return "Rich"
        case total - 1 where total >= 4: return "Poor"
        case total: return "Beggar"
        default: return "Commoner"
        }
    }

    private func mpBorderColor(for borderID: String?) -> Color? {
        guard let id = borderID else { return nil }
        for unlock in UnlockRegistry.all {
            if case .profileBorder(let b) = unlock.type, b.id == id { return b.color }
        }
        return nil
    }

    // Semicircle-bracket title badge: ⌒ TITLE ⌒
    @ViewBuilder
    private func titleBracketBadge(_ title: String) -> some View {
        HStack(spacing: 3) {
            BracketArc(isLeft: true)
                .stroke(Color.cardBlush.opacity(0.7), lineWidth: 1.5)
                .frame(width: 5, height: 13)
            Text(title.uppercased())
                .font(.custom("InstrumentSans-Regular", size: 7.5).weight(.semibold))
                .foregroundStyle(Color.cardBlush.opacity(0.7))
                .tracking(0.5)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            BracketArc(isLeft: false)
                .stroke(Color.cardBlush.opacity(0.7), lineWidth: 1.5)
                .frame(width: 5, height: 13)
        }
    }
}

// Quadratic-bezier arc used as the ( and ) bracket endcaps in the title badge.
private struct BracketArc: Shape {
    let isLeft: Bool
    func path(in rect: CGRect) -> Path {
        Path { p in
            let anchor = CGPoint(x: isLeft ? rect.maxX : rect.minX, y: rect.midY)
            let top    = CGPoint(x: anchor.x, y: rect.minY)
            let bottom = CGPoint(x: anchor.x, y: rect.maxY)
            let ctrl   = CGPoint(x: isLeft ? rect.minX : rect.maxX, y: rect.midY)
            p.move(to: top)
            p.addQuadCurve(to: bottom, control: ctrl)
        }
    }
}
