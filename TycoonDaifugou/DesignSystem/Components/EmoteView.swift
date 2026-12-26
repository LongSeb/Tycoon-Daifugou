import SwiftUI

/// Draws an emote's artwork, or its emoji if it has none.
struct EmoteView: View {
    let emote: Emote
    let size: CGFloat

    var body: some View {
        Group {
            if let imageName = emote.imageName, UIImage(named: imageName) != nil {
                Image(imageName)
                    .resizable()
                    .scaledToFit()
            } else {
                Text(emote.emoji)
                    .font(.system(size: size * 0.8))
                    .fixedSize()
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(emote.name)
    }
}
