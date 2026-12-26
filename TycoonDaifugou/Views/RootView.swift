import FirebaseAuth
import StoreKit
import SwiftData
import SwiftUI
import TycoonDaifugouKit

struct RootView: View {
    @State private var coordinator = NavigationCoordinator()
    @State private var selectedTab: AppTab = .home
    @State private var showSignInRequiredAlert = false
    @State private var friendsVM = FriendsViewModel()
    @State private var showingFriends = false
    @State private var dismissedBannerIDs: Set<String> = []
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview
    @Environment(SyncManager.self) private var syncManager
    @Environment(AuthService.self) private var authService

    var body: some View {
        @Bindable var coordinator = coordinator

        NavigationStack(path: $coordinator.path) {
            tabRoot
                .navigationDestination(for: AppRoute.self) { route in
                    destination(for: route)
                }
        }
        .preferredColorScheme(.dark)
        .alert(
            "Quit game?",
            isPresented: $coordinator.showingQuitConfirm
        ) {
            Button("Quit", role: .destructive) { coordinator.returnToHome() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Progress will be lost.")
        }
        .alert(
            "Account Required",
            isPresented: $showSignInRequiredAlert
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("You need an account to play online. Sign in or create one in Settings.")
        }
        .onAppear {
            if coordinator.store == nil {
                let store = GameRecordStore(context: modelContext)
                let manager = syncManager
                store.profileDidChange = { manager.pushProfile() }
                manager.attach(store: store)
                coordinator.store = store
                coordinator.syncManager = manager
                if authService.isAuthenticated {
                    Task { await manager.syncOnSignIn() }
                }
            }
        }
        .onChange(of: authService.currentUser?.uid) { _, uid in
            if let uid, let store = coordinator.store {
                let profile = store.profile
                friendsVM.start(
                    uid: uid,
                    username: profile.username,
                    emoji: profile.emoji,
                    level: profile.currentLevel
                )
            } else {
                friendsVM.stop()
            }
        }
        .onAppear {
            if let uid = authService.currentUser?.uid, let store = coordinator.store {
                let profile = store.profile
                friendsVM.start(uid: uid, username: profile.username, emoji: profile.emoji, level: profile.currentLevel)
            }
        }
        .onChange(of: coordinator.store.map { FriendIdentity(profile: $0.profile) }) { _, identity in
            guard let identity else { return }
            friendsVM.updateIdentity(username: identity.username, emoji: identity.emoji, level: identity.level)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                NotificationService.cancelReminders()
                Task { await syncManager.touchLastActive() }
            } else if phase == .background {
                Task { await NotificationService.scheduleReminders() }
            }
        }
        .onChange(of: coordinator.path) { _, path in
            if path.isEmpty { Task { await promptAfterGame() } }
        }
        .sheet(isPresented: Binding(
            get: { shouldAnnounceEmotes },
            set: { if !$0 { coordinator.store?.dismissEmoteAnnouncement() } }
        )) {
            NewEmotesSheet(emotes: coordinator.store?.emotesToAnnounce ?? [])
        }
        .sheet(isPresented: $showingFriends) {
            FriendsView(onJoinLobby: { inviteCode in
                showingFriends = false
                guard authService.isAuthenticated else {
                    showSignInRequiredAlert = true
                    return
                }
                coordinator.startOnlinePlay(myUID: authService.currentUser?.uid)
                coordinator.lobbyViewModel?.inviteCodeInput = inviteCode
                coordinator.lobbyViewModel?.joinWithCode()
            })
            .environment(friendsVM)
        }
    }

    private var shouldAnnounceEmotes: Bool {
        guard let store = coordinator.store else { return false }
        return !store.emotesToAnnounce.isEmpty && !store.showPrestigePrompt
            && !syncManager.needsUsernameSetup && coordinator.path.isEmpty
    }

    /// Back on the home screen after a game: a quiet moment to ask for one thing at most.
    private func promptAfterGame() async {
        guard let store = coordinator.store, let justWon = store.takeLastOutcome() else { return }
        try? await Task.sleep(for: .seconds(1))
        guard coordinator.path.isEmpty, !store.showPrestigePrompt else { return }

        let gamesPlayed = store.profile.gamesPlayedCount
        if gamesPlayed >= NotificationService.gamesBeforeAsking, await NotificationService.canAskPermission() {
            _ = await NotificationService.requestPermission()
        } else if ReviewPrompt.shouldAsk(
            justWon: justWon, gamesPlayed: gamesPlayed, lastAsked: ReviewPrompt.lastAsked
        ) {
            ReviewPrompt.lastAsked = Date()
            requestReview()
        }
    }

    private var tabRoot: some View {
        ZStack(alignment: .bottom) {
            // Lobby invite banner — shown at top when a friend sends an invite
            if let invite = friendsVM.inboxInvites.first(where: { !dismissedBannerIDs.contains($0.id) }) {
                VStack {
                    LobbyInviteBanner(
                        invite: invite,
                        onJoin: { inviteCode in
                            friendsVM.dismissLobbyInvite(invite)
                            guard authService.isAuthenticated else { return }
                            coordinator.startOnlinePlay(myUID: authService.currentUser?.uid)
                            coordinator.lobbyViewModel?.inviteCodeInput = inviteCode
                            coordinator.lobbyViewModel?.joinWithCode()
                        },
                        onDismiss: { dismissedBannerIDs.insert(invite.id) }
                    )
                    .zIndex(100)
                    .padding(.top, 8)
                    Spacer()
                }
                .ignoresSafeArea(edges: .bottom)
                .zIndex(100)
                .animation(.spring(response: 0.4, dampingFraction: 0.8), value: friendsVM.pendingLobbyInvites.count)
            }

            Group {
                switch selectedTab {
                case .home:
                    HomeView(
                        state: coordinator.store?.homeViewState ?? .empty,
                        onPlayTapped: {
                            coordinator.startNewGame(
                                ruleSet: .allRules,
                                opponentCount: 3,
                                roundsPerGame: 3
                            )
                        },
                        onCustomPlayTapped: { coordinator.startNewGame(isCustomGame: true) },
                        onSettingsTapped: { coordinator.showSettings() },
                        onPlayOnlineTapped: {
                            guard authService.isAuthenticated else {
                                showSignInRequiredAlert = true
                                return
                            }
                            coordinator.startOnlinePlay(myUID: authService.currentUser?.uid)
                        },
                        onFriendsTapped: { showingFriends = true },
                        pendingRequestCount: friendsVM.incomingRequests.count + friendsVM.inboxInvites.count
                    )
                case .profile:
                    if let store = coordinator.store {
                        ProfileView(
                            profile: store.profileData,
                            store: store,
                            onSettingsTapped: { coordinator.showSettings() },
                            onPrestigeActivate: { store.reactivatePrestigePrompt() },
                            onFriendsTapped: { showingFriends = true },
                            pendingRequestCount: friendsVM.incomingRequests.count + friendsVM.inboxInvites.count
                        )
                    } else {
                        ProfileView(
                            profile: .preview,
                            onSettingsTapped: { coordinator.showSettings() },
                            onFriendsTapped: { showingFriends = true },
                            pendingRequestCount: friendsVM.incomingRequests.count + friendsVM.inboxInvites.count
                        )
                    }
                }
            }

            AppTabBar(
                selectedTab: $selectedTab,
                showPrestigeBadge: coordinator.store?.isPrestigeAvailable ?? false
            )
        }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(
            isPresented: Binding(
                get: { syncManager.needsUsernameSetup },
                set: { if !$0 { syncManager.needsUsernameSetup = false } }
            )
        ) {
            NavigationStack {
                ProfileEditorView(
                    title: "Set Your Username",
                    initialEmoji: coordinator.store?.profile.emoji ?? "😎",
                    initialUsername: coordinator.store?.profile.username ?? "TycoonPlayer",
                    currentLevel: coordinator.store?.profile.currentLevel ?? 1,
                    unlockedBorders: coordinator.store?.profile.unlockedBorders ?? [],
                    currentBorderID: coordinator.store?.profile.equippedBorder?.id,
                    onBorderSelect: { coordinator.store?.updateEquippedBorder($0) },
                    checkAvailability: { username in
                        await syncManager.isUsernameAvailable(username)
                    },
                    onSave: { emoji, username in
                        guard let store = coordinator.store else { return true }
                        return try await syncManager.claimAndUpdateProfile(emoji: emoji, newUsername: username, store: store)
                    }
                )
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { (coordinator.store?.showPrestigePrompt ?? false) && coordinator.path.isEmpty },
                set: { if !$0 { coordinator.store?.dismissPrestigePrompt() } }
            )
        ) {
            if let store = coordinator.store {
                PrestigeModal(
                    currentPrestigeLevel: store.profile.prestigeLevel,
                    onPrestige: {
                        store.confirmPrestige()
                        selectedTab = .home
                    },
                    onDismiss: {
                        store.dismissPrestigePrompt()
                    }
                )
            }
        }
    }

    @ViewBuilder
    private func destination(for route: AppRoute) -> some View {
        switch route {
        case .game:
            if let controller = coordinator.gameController {
                GameView(
                    controller: controller,
                    onExitRequest: { coordinator.showingQuitConfirm = true },
                    onGameEnded: { coordinator.showResults(for: $0) },
                    humanEquippedTitle: coordinator.store?.profile.equippedTitleID,
                    humanEquippedBorder: coordinator.store?.profile.equippedBorder,
                    humanEquippedSkin: coordinator.store?.profile.equippedSkin,
                    humanEquippedGameboard: coordinator.store?.profile.equippedGameboard
                )
                .id(ObjectIdentifier(controller))
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
            }
        case .results:
            if let result = coordinator.lastResult {
                ResultsView(
                    result: result,
                    onPlayAgain: { coordinator.startNewGame(ruleSet: coordinator.currentRuleSet) },
                    onMainMenu: { coordinator.returnToHome() }
                )
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
            }
        case .settings:
            SettingsView(
                onBack: { coordinator.popSettings() },
                store: coordinator.store
            )
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)

        case .onlineLobby:
            if let lobbyVM = coordinator.lobbyViewModel {
                OnlineLobbyView(
                    lobbyVM: lobbyVM,
                    onGameStarted: { lobbyId in
                        guard let uid = authService.currentUser?.uid else { return }
                        coordinator.startMultiplayerGame(lobbyId: lobbyId, myUID: uid)
                    },
                    onDismiss: { coordinator.leaveMultiplayer() }
                )
                .environment(friendsVM)
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
            }

        case .multiplayerGame:
            if let mpController = coordinator.multiplayerGameController {
                MultiplayerGameView(
                    controller: mpController,
                    onLeave: { coordinator.returnToOnlineMenu() },
                    gameboard: coordinator.store?.profile.equippedGameboard,
                    emotes: coordinator.store?.profile.equippedEmotes ?? Emote.free,
                    legacyUnlockLevel: coordinator.store?.profile.legacyUnlockLevel ?? 0
                )
                .environment(friendsVM)
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
            }
        }
    }
}

/// The parts of the profile friends get to see.
private struct FriendIdentity: Equatable {
    let username: String
    let emoji: String
    let level: Int

    init(profile: PlayerProfile) {
        username = profile.username
        emoji = profile.emoji
        level = profile.currentLevel
    }
}

#Preview {
    RootView()
        .environment(AuthService())
        .environment(SyncManager())
}
