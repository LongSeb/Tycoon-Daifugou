import SwiftUI

/// Shown once to existing players after updating to 1.2, with the emotes their level already earned.
struct NewEmotesSheet: View {
    let emotes: [Emote]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Text(emotes.count == 1 ? "New emote!" : "\(emotes.count) new emotes!")
                    .font(.brandTitle)
                    .foregroundStyle(Color.tycoonMint)
                Text("Your level already earned these. Pick which ones to use in online matches under Profile, Customize.")
                    .font(.tycoonCaption)
                    .foregroundStyle(Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 16) {
                    ForEach(emotes) { EmoteView(emote: $0, size: 52) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)

            Button { dismiss() } label: {
                Text("Nice!")
                    .font(.custom("InstrumentSans-Regular", size: 15).weight(.semibold))
                    .foregroundStyle(Color.tycoonBlack)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color.tycoonMint)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(24)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tycoonBlack.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad ? [.large] : [.medium, .large])
    }
}

#Preview {
    NewEmotesSheet(emotes: Emote.free)
}
