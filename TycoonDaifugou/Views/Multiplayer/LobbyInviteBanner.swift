import SwiftUI

struct LobbyInviteBanner: View {
    let invite: LobbyInvite
    let onJoin: (String) -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(invite.fromEmoji)
                .font(.system(size: 26))
                .frame(width: 46, height: 46)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 13))

            VStack(alignment: .leading, spacing: 3) {
                Text("\(invite.fromUsername) invited you")
                    .font(.cardTitle)
                    .foregroundStyle(Color.textPrimary)
                Text("Tap Join to enter their lobby")
                    .font(.tycoonCaption)
                    .foregroundStyle(Color.textTertiary)
            }

            Spacer()

            HStack(spacing: 8) {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.textTertiary)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                Button {
                    onJoin(invite.inviteCode)
                } label: {
                    Text("Join")
                        .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
                        .foregroundStyle(Color.tycoonBlack)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.cardBlush)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
        .padding(.horizontal, 16)
        .transition(.move(edge: .top).combined(with: .opacity))
        .gesture(
            DragGesture()
                .onEnded { value in
                    if value.translation.height < -40 {
                        onDismiss()
                    }
                }
        )
    }
}
