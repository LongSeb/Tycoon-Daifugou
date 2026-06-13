import Combine
import SwiftUI

struct FriendsView: View {
    @Environment(FriendsViewModel.self) private var vm
    var onJoinLobby: ((String) -> Void)?  // called with lobbyId when player taps Join

    @State private var showingAddFriend = false
    @State private var selectedFriend: Friend? = nil
    @State private var now = Date()
    private let refreshTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ZStack {
                Color.tycoonBlack.ignoresSafeArea()

                if vm.friends.isEmpty && vm.incomingRequests.isEmpty && vm.inboxInvites.isEmpty {
                    emptyState
                } else {
                    scrollContent
                }
            }
            .navigationTitle("Friends")
            .navigationBarTitleDisplayMode(.large)
            .preferredColorScheme(.dark)
            .onAppear { vm.refreshActiveLobbyIds() }
            .onReceive(refreshTimer) { _ in
                now = Date()
                vm.sweepExpiredInvites()
                vm.refreshActiveLobbyIds()
            }
            .sheet(isPresented: $showingAddFriend) {
                AddFriendView()
                    .environment(vm)
            }
            .sheet(item: $selectedFriend) { friend in
                FriendProfileView(
                    friend: friend,
                    onRemove: { vm.removeFriend(friend) }
                )
                .interactiveDismissDisabled(true)
            }
        }
    }

    // MARK: - Content

    private var scrollContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if !vm.inboxInvites.isEmpty {
                    inboxSection
                }
                if !vm.incomingRequests.isEmpty {
                    requestsSection
                }
                if !vm.friends.isEmpty {
                    friendsSection
                }
            }
            .padding(.bottom, 40)
        }
    }

    // MARK: - Inbox (game invites)

    private var inboxSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("INBOX (\(vm.inboxInvites.count))")
                .padding(.horizontal, 20)

            VStack(spacing: 10) {
                ForEach(vm.inboxInvites) { invite in
                    inboxRow(invite)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 20)
        .padding(.bottom, 28)
    }

    private func inboxRow(_ invite: LobbyInvite) -> some View {
        HStack(spacing: 14) {
            Text(invite.fromEmoji)
                .font(.system(size: 26))
                .frame(width: 48, height: 48)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 3) {
                Text(invite.fromUsername)
                    .font(.cardTitle)
                    .foregroundStyle(Color.textPrimary)
                Text(expiryLabel(for: invite))
                    .font(.tycoonCaption)
                    .foregroundStyle(Color.cardMint.opacity(0.8))
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    vm.dismissLobbyInvite(invite)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.textTertiary)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.07))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                Button {
                    vm.dismissLobbyInvite(invite)
                    onJoinLobby?(invite.inviteCode)
                } label: {
                    Text("Join")
                        .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
                        .foregroundStyle(Color.tycoonBlack)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.cardMint)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.04))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.cardMint.opacity(0.2), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func expiryLabel(for invite: LobbyInvite) -> String {
        let remaining = (5 * 60) - now.timeIntervalSince(invite.sentAt)
        if remaining <= 60 { return "Expires in < 1 min" }
        return "Expires in \(Int(remaining / 60)) min"
    }

    // MARK: - Incoming requests

    private var requestsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("REQUESTS (\(vm.incomingRequests.count))")
                .padding(.horizontal, 20)

            VStack(spacing: 10) {
                ForEach(vm.incomingRequests) { request in
                    requestRow(request)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 20)
        .padding(.bottom, 28)
    }

    private func requestRow(_ request: FriendRequest) -> some View {
        HStack(spacing: 14) {
            Text(request.fromEmoji)
                .font(.system(size: 26))
                .frame(width: 48, height: 48)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 3) {
                Text(request.fromUsername)
                    .font(.cardTitle)
                    .foregroundStyle(Color.textPrimary)
                Text("Level \(request.fromLevel)")
                    .font(.tycoonCaption)
                    .foregroundStyle(Color.textTertiary)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    vm.declineRequest(request)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.textTertiary)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.07))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                Button {
                    vm.acceptRequest(request)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.tycoonBlack)
                        .frame(width: 36, height: 36)
                        .background(Color.cardBlush)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.04))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.cardBlush.opacity(0.15), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Friends list

    private var friendsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("FRIENDS (\(vm.friends.count))")
                .padding(.horizontal, 20)

            VStack(spacing: 10) {
                ForEach(vm.friends) { friend in
                    friendRow(friend)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, vm.incomingRequests.isEmpty ? 20 : 0)
    }

    private func friendRow(_ friend: Friend) -> some View {
        Button {
            selectedFriend = friend
        } label: {
            HStack(spacing: 14) {
                ZStack(alignment: .bottomTrailing) {
                    Text(friend.emoji)
                        .font(.system(size: 26))
                        .frame(width: 48, height: 48)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                    if friend.activeInviteCode != nil {
                        Circle()
                            .fill(Color.cardMint)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().strokeBorder(Color.tycoonBlack, lineWidth: 1.5))
                            .offset(x: 2, y: 2)
                    } else if friend.isRecentlyOnline {
                        Circle()
                            .fill(Color.white.opacity(0.55))
                            .frame(width: 10, height: 10)
                            .overlay(Circle().strokeBorder(Color.tycoonBlack, lineWidth: 1.5))
                            .offset(x: 2, y: 2)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(friend.username)
                        .font(.cardTitle)
                        .foregroundStyle(Color.textPrimary)
                    Group {
                        if friend.activeInviteCode != nil {
                            Text("In a lobby")
                                .foregroundStyle(Color.cardMint.opacity(0.8))
                        } else if friend.isRecentlyOnline {
                            Text("Online")
                                .foregroundStyle(Color.white.opacity(0.55))
                        } else {
                            Text("Level \(friend.level)")
                                .foregroundStyle(Color.textTertiary)
                        }
                    }
                    .font(.tycoonCaption)
                }

                Spacer()

                if let lobbyId = friend.activeInviteCode, let onJoinLobby {
                    Button {
                        onJoinLobby(lobbyId)
                    } label: {
                        Text("Join")
                            .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
                            .foregroundStyle(Color.tycoonBlack)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.cardMint)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.textTertiary)
                }
            }
            .padding(16)
            .background(Color.white.opacity(0.04))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.tycoonBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 16) {
            Text("👥")
                .font(.system(size: 48))

            Text("No friends yet")
                .font(.cardTitle)
                .foregroundStyle(Color.textPrimary)
                .tracking(-0.4)

            Text("Add friends by username to see their\nstats and join their lobbies.")
                .font(.tycoonCaption)
                .foregroundStyle(Color.textTertiary)
                .multilineTextAlignment(.center)

            Button {
                vm.clearSearch()
                showingAddFriend = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Add a Friend")
                        .font(.custom("InstrumentSans-Regular", size: 14).weight(.semibold))
                }
                .foregroundStyle(Color.tycoonBlack)
                .padding(.horizontal, 24)
                .padding(.vertical, 13)
                .background(Color.cardBlush)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .padding(.horizontal, 32)
    }

    // MARK: - Helpers

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.tycoonCaption)
            .foregroundStyle(Color.textTertiary)
            .tracking(2.4)
    }
}
