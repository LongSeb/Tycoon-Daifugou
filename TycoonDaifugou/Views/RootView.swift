import FirebaseAuth
import SwiftUI
import TycoonDaifugouKit

struct RootView: View {
    @State private var coordinator = NavigationCoordinator()
    @State private var selectedTab: AppTab = .home
    @State private var showSignInRequiredAlert = false
    @State private var friendsVM = FriendsViewModel()
    @State private var showingFriends = false
    @Environment(\.modelContext) private var modelContext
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
        .onReceive(NotificationCenter.default.publisher(for: .didTapFriendRequestNotification)) { _ in
            showingFriends = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .didTapLobbyInviteNotification)) { note in
            guard authService.isAuthenticated, let code = note.object as? String else { return }
            coordinator.startOnlinePlay(myUID: authService.currentUser?.uid)
            coordinator.lobbyViewModel?.inviteCodeInput = code
            coordinator.lobbyViewModel?.joinWithCode()
        }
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

    private var tabRoot: some View {
        ZStack(alignment: .bottom) {
            // Lobby invite banner — shown at top when a friend sends an invite
            if let invite = friendsVM.pendingLobbyInvites.first {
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
                        onDismiss: { friendsVM.dismissLobbyInvite(invite) }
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
                        pendingRequestCount: friendsVM.incomingRequests.count
                    )
                case .profile:
                    if let store = coordinator.store {
                        ProfileView(
                            profile: store.profileData,
                            store: store,
                            onSettingsTapped: { coordinator.showSettings() },
                            onPrestigeActivate: { store.reactivatePrestigePrompt() },
                            onFriendsTapped: { showingFriends = true },
                            pendingRequestCount: friendsVM.incomingRequests.count
                        )
                    } else {
                        ProfileView(
                            profile: .preview,
                            onSettingsTapped: { coordinator.showSettings() },
                            onFriendsTapped: { showingFriends = true },
                            pendingRequestCount: friendsVM.incomingRequests.count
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
                .navigationTitle("Set Your Username")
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
                    onLeave: { coordinator.returnToOnlineMenu() }
                )
                .environment(friendsVM)
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
            }
        }
    }
}

#Preview {
    RootView()
        .environment(AuthService())
        .environment(SyncManager())
}
