import SwiftUI

struct RecentGameRowData: Identifiable {
    let id = UUID()
    let rank: String
    let xp: String
    let points: Int
    let ago: String
    let medal: String?
    let avatarEmoji: String
    let duration: String?
    let isOnline: Bool
}

struct RecentGameRow: View {
    let game: RecentGameRowData

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.04))
                    .frame(width: 28, height: 28)

                if let medal = game.medal {
                    Text(medal)
                        .font(.system(size: 14))
                } else {
                    Circle()
                        .fill(Color.white.opacity(0.15))
                        .frame(width: 6, height: 6)
                }
            }

            PlayerAvatar(game.avatarEmoji)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(game.rank)
                        .font(.tycoonBody.weight(.semibold))
                        .foregroundStyle(Color.textPrimary)
                        .tracking(-0.15)

                    if game.isOnline {
                        Image(systemName: "wifi")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.cardLavender)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.cardLavender.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 4) {
                    Text(game.ago)
                        .font(.tycoonCaption)
                        .foregroundStyle(Color.textTertiary)

                    if let dur = game.duration {
                        Text("·")
                            .font(.tycoonCaption)
                            .foregroundStyle(Color.textTertiary)
                        Text(dur)
                            .font(.tycoonCaption)
                            .foregroundStyle(Color.textTertiary)
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                Text("\(game.points) pts")
                    .font(.tycoonBody.weight(.semibold))
                    .foregroundStyle(Color.textPrimary)
                Text("\(game.xp) XP")
                    .font(.tycoonCaption)
                    .foregroundStyle(Color.textTertiary)
            }
        }
    }
}

#Preview {
    VStack(spacing: 12) {
        RecentGameRow(game: .init(rank: "Rich", xp: "+200", points: 72, ago: "Yesterday", medal: "🥈", avatarEmoji: "😎", duration: "14m 22s", isOnline: true))
        RecentGameRow(game: .init(rank: "Tycoon", xp: "+300", points: 90, ago: "2d ago", medal: "🥇", avatarEmoji: "🦊", duration: "8m 5s", isOnline: false))
        RecentGameRow(game: .init(rank: "Poor", xp: "+50", points: 31, ago: "3d ago", medal: nil, avatarEmoji: "🐱", duration: nil, isOnline: false))
    }
    .padding()
    .background(Color.tycoonBlack)
}
