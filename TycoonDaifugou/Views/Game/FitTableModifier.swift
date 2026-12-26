import SwiftUI

extension View {
    /// Shrinks the card table evenly on screens too short for it (iPhone SE, iPhone Duo)
    /// so the top bar and the hand both stay on screen. Taller screens are unaffected.
    func fitTableToScreen() -> some View {
        modifier(FitTableModifier())
    }
}

private struct FitTableModifier: ViewModifier {
    /// Below this usable height the table no longer fits at full size.
    private static let minimumHeight: CGFloat = 760
    /// The height the table takes up at full size.
    private static let tableHeight: CGFloat = 840

    func body(content: Content) -> some View {
        GeometryReader { geo in
            let isShort = geo.size.height > 0 && geo.size.height < Self.minimumHeight
            let scale = isShort ? geo.size.height / Self.tableHeight : 1
            content
                .frame(width: geo.size.width / scale, height: geo.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
    }
}
