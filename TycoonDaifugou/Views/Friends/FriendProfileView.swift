import SwiftUI

struct FriendProfileView: View {
    let friend: Friend
    var onRemove: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var showingRemoveConfirm = false

    var body: some View {
        ZStack {
            Color.tycoonBlack.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    topBar
                    heroSection
                    statsSection
                }
                .padding(.bottom, 40)
            }
        }
        .preferredColorScheme(.dark)
        .confirmationDialog("Remove \(friend.username)?", isPresented: $showingRemoveConfirm, titleVisibility: .visible) {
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
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(Color.tycoonCard)
                    .clipShape(Circle())
            }

            Spacer()

            Button(action: { showingRemoveConfirm = true }) {
                Image(systemName: "person.badge.minus")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.cardRed.opacity(0.7))
                    .frame(width: 36, height: 36)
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
                .font(.system(size: 56))
                .frame(width: 88, height: 88)
                .background(Color.tycoonCard)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.tycoonBorder, lineWidth: 1.5))
                .padding(.bottom, 14)

            Text(friend.username)
                .font(.cardTitle)
                .foregroundStyle(Color.textPrimary)
                .tracking(-0.5)
                .padding(.bottom, 4)

            Text("Level \(friend.level)")
                .font(.tycoonCaption)
                .foregroundStyle(Color.cardBlush.opacity(0.8))
                .padding(.bottom, 6)

            Text("Friends since \(friend.addedAt.formatted(.dateTime.month().year()))")
                .font(.ruleCaption)
                .foregroundStyle(Color.white.opacity(0.28))

            if let lobbyId = friend.activeInviteCode {
                onlinePill(lobbyId: lobbyId)
                    .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 28)
    }

    private func onlinePill(lobbyId: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.cardMint)
                .frame(width: 7, height: 7)
            Text("In a lobby")
                .font(.custom("InstrumentSans-Regular", size: 12).weight(.semibold))
                .foregroundStyle(Color.cardMint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.cardMint.opacity(0.10))
        .overlay(
            Capsule().strokeBorder(Color.cardMint.opacity(0.3), lineWidth: 1)
        )
        .clipShape(Capsule())
    }

    // MARK: - Stats

    private var statsSection: some View {
        VStack(spacing: 0) {
            sectionHeader("PROFILE")

            HStack(spacing: 1) {
                statCell(value: "\(friend.level)", label: "Level", sub: "Current")
                statCell(value: friend.emoji, label: "Avatar", sub: "Equipped")
            }
            .background(Color.white.opacity(0.06))

            addedDateRow
        }
        .background(Color.tycoonSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.tycoonBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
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
        .overlay(
            Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1),
            alignment: .bottom
        )
    }

    private func statCell(value: String, label: String, sub: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.statFigure)
                .foregroundStyle(Color.textPrimary)
            Text(label)
                .font(.sectionLabel)
                .foregroundStyle(Color.textTertiary)
                .tracking(1)
            Text(sub)
                .font(.ruleCaption)
                .foregroundStyle(Color.white.opacity(0.22))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color.white.opacity(0.04))
    }

    private var addedDateRow: some View {
        HStack {
            Text("Friends since")
                .font(.tycoonCaption)
                .foregroundStyle(Color.textTertiary)
            Spacer()
            Text(friend.addedAt.formatted(.dateTime.day().month(.wide).year()))
                .font(.tycoonCaption)
                .foregroundStyle(Color.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .overlay(
            Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1),
            alignment: .top
        )
    }
}
