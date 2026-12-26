import SwiftUI

struct OnlineLobbyView: View {
    let lobbyVM: LobbyViewModel
    let onGameStarted: (String) -> Void
    let onDismiss: () -> Void

    @Environment(FriendsViewModel.self) private var friendsVM
    @Environment(\.scenePhase) private var scenePhase
    @State private var showCodeEntry = false
    @State private var startedLobbyId: String?
    @State private var showManualCodeEntry = false

    var body: some View {
        @Bindable var vm = lobbyVM

        ZStack {
            Color.tycoonBlack.ignoresSafeArea()

            switch vm.phase {
            case .idle:
                modeSelectionContent(vm: vm)
            case .searching:
                loadingContent
            case .inLobby(let lobbyId, let code):
                WaitingRoomView(
                    lobbyVM: vm,
                    lobbyId: lobbyId,
                    inviteCode: code,
                    onLeave: { vm.leave() }
                )
                .environment(friendsVM)
            case .error(let msg):
                errorContent(message: msg, vm: vm)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { lobbyVM.didEnterBackground() }
            if phase == .active { lobbyVM.didBecomeActive() }
        }
        .onChange(of: lobbyVM.currentLobby?.status) { oldStatus, newStatus in
            // Already out of the lobby, perhaps with a message to show.
            guard lobbyVM.isInLobby else { return }
            if newStatus == "in_progress", let id = lobbyVM.lobbyId, id != startedLobbyId {
                startedLobbyId = id
                onGameStarted(id)
            } else if newStatus == "cancelled" || (oldStatus != nil && newStatus == nil) {
                // Another player left, or the lobby document disappeared — reset to mode selection
                lobbyVM.cleanupLocally()
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { lobbyVM.seatedError != nil },
            set: { if !$0 { lobbyVM.seatedError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(lobbyVM.seatedError ?? "")
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Mode selection

    private func modeSelectionContent(vm: LobbyViewModel) -> some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: 0) {
            header
            playerCountPicker(vm: vm)
            actionButtons(vm: vm)
                .padding(.top, 8)
            if !friendsVM.friendsInLobby.isEmpty {
                friendsInLobbySection(vm: vm)
            }
            Spacer()
        }
        .padding(.bottom, 40)
        .onAppear { friendsVM.refreshActiveLobbyIds() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onDismiss) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Back")
                        .font(.tycoonCaption)
                }
                .foregroundStyle(Color.textSecondary)
            }
            .padding(.bottom, 12)

            Text("Play Online")
                .font(.brandTitle)
                .foregroundStyle(Color.textPrimary)
                .tracking(-0.4)

            Text("Match with players worldwide")
                .font(.tycoonCaption)
                .foregroundStyle(Color.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 32)
    }

    private func playerCountPicker(vm: LobbyViewModel) -> some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: 12) {
            Text("PLAYERS")
                .font(.tycoonCaption)
                .foregroundStyle(Color.textTertiary)
                .tracking(2.4)
                .padding(.horizontal, 24)

            HStack(spacing: 12) {
                ForEach([2, 3, 4], id: \.self) { count in
                    Button {
                        vm.playerCount = count
                    } label: {
                        Text("\(count)")
                            .font(.cardTitle)
                            .foregroundStyle(vm.playerCount == count ? Color.tycoonBlack : Color.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(
                                vm.playerCount == count
                                    ? Color.cardBlush
                                    : Color.white.opacity(0.06)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
        }
        .padding(.bottom, 28)
    }

    private func actionButtons(vm: LobbyViewModel) -> some View {
        @Bindable var vm = vm
        return VStack(spacing: 12) {
            // Quick Play
            Button {
                vm.joinQuickPlay()
            } label: {
                HStack(spacing: 14) {
                    Text("🌐")
                        .font(.system(size: 22))
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Quick Play")
                            .font(.cardTitle)
                            .foregroundStyle(Color.textPrimary)
                        Text("Join or create a random lobby")
                            .font(.tycoonCaption)
                            .foregroundStyle(Color.textTertiary)
                    }

                    Spacer()

                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.textTertiary)
                }
                .padding(20)
                .background(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)

            // Private Room
            Button {
                vm.createPrivateRoom()
            } label: {
                HStack(spacing: 14) {
                    Text("🔒")
                        .font(.system(size: 22))
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Create Private Room")
                            .font(.cardTitle)
                            .foregroundStyle(Color.textPrimary)
                        Text("Invite friends with a code")
                            .font(.tycoonCaption)
                            .foregroundStyle(Color.textTertiary)
                    }

                    Spacer()

                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.textTertiary)
                }
                .padding(20)
                .background(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)

            // Manual code fallback
            if showManualCodeEntry {
                HStack(spacing: 10) {
                    TextField("Enter invite code", text: $vm.inviteCodeInput)
                        .font(.cardTitle)
                        .foregroundStyle(Color.textPrimary)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    Button {
                        vm.joinWithCode()
                    } label: {
                        Text("Join")
                            .font(.cardTitle)
                            .foregroundStyle(Color.tycoonBlack)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 14)
                            .background(Color.cardBlush)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.inviteCodeInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showManualCodeEntry = true }
                } label: {
                    Text("Have a code?")
                        .font(.tycoonCaption)
                        .foregroundStyle(Color.textTertiary)
                        .underline()
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Friends in lobby

    private func friendsInLobbySection(vm: LobbyViewModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("FRIENDS IN A LOBBY")
                .font(.tycoonCaption)
                .foregroundStyle(Color.textTertiary)
                .tracking(2.4)
                .padding(.horizontal, 24)
                .padding(.top, 28)

            VStack(spacing: 10) {
                ForEach(friendsVM.friendsInLobby) { friend in
                    friendLobbyRow(friend: friend, vm: vm)
                }
            }
            .padding(.horizontal, 24)
        }
    }

    private func friendLobbyRow(friend: Friend, vm: LobbyViewModel) -> some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                Text(friend.emoji)
                    .font(.system(size: 22))
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Circle()
                    .fill(Color.cardMint)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(Color.tycoonBlack, lineWidth: 1.5))
                    .offset(x: 1, y: 1)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(friend.username)
                    .font(.cardTitle)
                    .foregroundStyle(Color.textPrimary)
                Text("In a lobby")
                    .font(.tycoonCaption)
                    .foregroundStyle(Color.cardMint.opacity(0.8))
            }

            Spacer()

            Button {
                guard let code = friend.activeInviteCode else { return }
                vm.inviteCodeInput = code
                vm.joinWithCode()
            } label: {
                Text("Join")
                    .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
                    .foregroundStyle(Color.tycoonBlack)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.cardMint)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(Color.white.opacity(0.05))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.cardMint.opacity(0.2), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Loading

    private var loadingContent: some View {
        VStack(spacing: 20) {
            ProgressView()
                .tint(Color.cardBlush)
                .scaleEffect(1.4)
            Text("Searching for a lobby…")
                .font(.tycoonCaption)
                .foregroundStyle(Color.textSecondary)
            Button("Cancel") { lobbyVM.cancelSearch() }
                .font(.tycoonCaption)
                .foregroundStyle(Color.textTertiary)
        }
    }

    // MARK: - Error

    private func errorContent(message: String, vm: LobbyViewModel) -> some View {
        VStack(spacing: 20) {
            Text("⚠️")
                .font(.system(size: 40))
            Text(message)
                .font(.tycoonCaption)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Try Again") { vm.clearError() }
                .font(.cardTitle)
                .foregroundStyle(Color.tycoonBlack)
                .padding(.horizontal, 32)
                .padding(.vertical, 14)
                .background(Color.cardBlush)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .buttonStyle(.plain)
        }
    }
}
