import SwiftUI

struct GameboardPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let currentLevel: Int
    let unlockedGameboards: [Gameboard]
    let currentGameboardID: String?
    let onSelect: (String?) -> Void

    private let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    private var lockedGameboardsWithLevel: [(Gameboard, Int)] {
        let unlockedIDs = Set(unlockedGameboards.map(\.id))
        return UnlockRegistry.all.compactMap { def in
            guard case .gameboard(let g) = def.type,
                  !unlockedIDs.contains(g.id) else { return nil }
            return (g, def.level)
        }
    }

    private var isIPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        ZStack {
            Color.tycoonBlack.ignoresSafeArea()

            VStack(spacing: 0) {
                handle
                header

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 20) {
                        noneCell
                        ForEach(unlockedGameboards) { board in
                            boardCell(board)
                        }
                        ForEach(lockedGameboardsWithLevel, id: \.0.id) { (board, level) in
                            lockedBoardCell(board, requiredLevel: level)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 32)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents(isIPad ? [.large] : [.medium, .large])
        .presentationDragIndicator(.hidden)
    }

    // MARK: - Header

    private var handle: some View {
        Capsule()
            .fill(Color.white.opacity(0.15))
            .frame(width: 36, height: 4)
            .padding(.top, 12)
            .padding(.bottom, 8)
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("Choose Gameboard")
                .font(.brandTitle)
                .foregroundStyle(Color.textPrimary)
                .tracking(-0.2)
            Text(unlockedGameboards.isEmpty ? "Unlock gameboards by levelling up" : "\(unlockedGameboards.count) unlocked")
                .font(.ruleCaption)
                .foregroundStyle(Color.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 20)
    }

    // MARK: - Cells

    private var noneCell: some View {
        let isSelected = currentGameboardID == nil
        return Button {
            onSelect(nil)
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.tycoonCard)
                        .frame(width: 56, height: 72)

                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            style: StrokeStyle(lineWidth: 2, dash: [5, 4])
                        )
                        .foregroundStyle(isSelected ? Color.tycoonMint : Color.white.opacity(0.2))
                        .frame(width: 62, height: 78)

                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(isSelected ? Color.tycoonMint : Color.textTertiary)
                }
                .shadow(
                    color: isSelected ? Color.tycoonMint.opacity(0.25) : Color.clear,
                    radius: 8
                )

                Text("None")
                    .font(.custom("InstrumentSans-Regular", size: 11).weight(.medium))
                    .foregroundStyle(isSelected ? Color.tycoonMint : Color.textSecondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func boardCell(_ board: Gameboard) -> some View {
        let isSelected = board.id == currentGameboardID
        return Button {
            onSelect(board.id)
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(board.gradient)
                        .frame(width: 56, height: 72)

                    if isSelected {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.tycoonMint, lineWidth: 2)
                            .frame(width: 62, height: 78)
                    }
                }
                .shadow(
                    color: isSelected ? Color.tycoonMint.opacity(0.3) : Color.clear,
                    radius: 8
                )

                Text(board.name)
                    .font(.custom("InstrumentSans-Regular", size: 11).weight(.medium))
                    .foregroundStyle(isSelected ? Color.tycoonMint : Color.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.plain)
    }

    private func lockedBoardCell(_ board: Gameboard, requiredLevel: Int) -> some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.05))
                    .frame(width: 56, height: 72)
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    .frame(width: 56, height: 72)
                Image(systemName: "lock.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.white.opacity(0.18))
            }

            Text("Lvl \(requiredLevel)")
                .font(.custom("InstrumentSans-Regular", size: 11).weight(.medium))
                .foregroundStyle(Color.white.opacity(0.18))
        }
        .allowsHitTesting(false)
    }
}

#Preview {
    GameboardPickerSheet(
        currentLevel: 12,
        unlockedGameboards: [
            Gameboard(id: "violet",  name: "Violet",  startColor: Color(hex: "#0D0B1A"), endColor: Color(hex: "#6F28BB")),
            Gameboard(id: "crimson", name: "Crimson", startColor: Color(hex: "#150A0A"), endColor: Color(hex: "#8C1515")),
        ],
        currentGameboardID: "violet",
        onSelect: { _ in }
    )
}
