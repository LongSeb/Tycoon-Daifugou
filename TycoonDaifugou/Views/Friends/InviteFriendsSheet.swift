import SwiftUI

struct InviteFriendsSheet: View {
    let inviteCode: String
    @Environment(FriendsViewModel.self) private var friendsVM
    @Environment(\.dismiss) private var dismiss

    // Track which friends have been invited this session
    @State private var invitedUIDs: Set<String> = []

    var body: some View {
        NavigationStack {
            ZStack {
                Color.tycoonBlack.ignoresSafeArea()

                if friendsVM.friends.isEmpty {
                    emptyState
                } else {
                    friendsList
                }
            }
            .navigationTitle("Invite Friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Color.textSecondary)
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    // MARK: - Friends list

    private var friendsList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                ForEach(friendsVM.friends) { friend in
                    friendRow(friend)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 40)
        }
    }

    private func friendRow(_ friend: Friend) -> some View {
        let invited = invitedUIDs.contains(friend.id)
        return HStack(spacing: 14) {
            Text(friend.emoji)
                .font(.system(size: 24))
                .frame(width: 46, height: 46)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 13))

            VStack(alignment: .leading, spacing: 3) {
                Text(friend.username)
                    .font(.cardTitle)
                    .foregroundStyle(Color.textPrimary)
                Text("Level \(friend.level)")
                    .font(.tycoonCaption)
                    .foregroundStyle(Color.textTertiary)
            }

            Spacer()

            Button {
                friendsVM.sendLobbyInvite(to: friend, inviteCode: inviteCode)
                invitedUIDs.insert(friend.id)
            } label: {
                if invited {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Invited")
                            .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
                    }
                    .foregroundStyle(Color.tycoonBlack)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.cardMint)
                    .clipShape(Capsule())
                } else {
                    Text("Invite")
                        .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
                        .foregroundStyle(Color.tycoonBlack)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.cardBlush)
                        .clipShape(Capsule())
                }
            }
            .buttonStyle(.plain)
            .disabled(invited)
        }
        .padding(14)
        .background(Color.white.opacity(0.04))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.tycoonBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("👥")
                .font(.system(size: 40))
            Text("No friends yet")
                .font(.cardTitle)
                .foregroundStyle(Color.textPrimary)
            Text("Add friends from the Friends menu\nto invite them directly.")
                .font(.tycoonCaption)
                .foregroundStyle(Color.textTertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
    }
}
