import SwiftUI

/// Choose which six emotes to take into online matches: pick a slot, then an emote for it.
struct EmotePickerSheet: View {
    let equipped: [Emote]
    let unlocked: [Emote]
    let onChange: ([Emote]) -> Void

    @State private var selectedSlot = 0

    private let columns = Array(repeating: GridItem(.flexible()), count: 4)

    private var locked: [(emote: Emote, level: Int)] {
        UnlockRegistry.all
            .compactMap { def in
                guard case .emote(let emote) = def.type, !unlocked.contains(emote) else { return nil }
                return (emote, def.level)
            }
            .sorted { $0.level < $1.level }
    }

    var body: some View {
        ZStack {
            Color.tycoonBlack.ignoresSafeArea()

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.white.opacity(0.15))
                    .frame(width: 36, height: 4)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

                header
                slots

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(unlocked) { emoteCell($0) }
                        ForEach(locked, id: \.emote.id) { lockedCell(level: $0.level) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 20)
                    .padding(.bottom, 32)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("Choose Emotes")
                .font(.brandTitle)
                .foregroundStyle(Color.textPrimary)
                .tracking(-0.2)
            Text("Tap a slot, then the emote to put there")
                .font(.ruleCaption)
                .foregroundStyle(Color.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 20)
    }

    private var slots: some View {
        HStack(spacing: 8) {
            ForEach(Array(equipped.enumerated()), id: \.offset) { index, emote in
                let isSelected = index == selectedSlot
                Button { selectedSlot = index } label: {
                    EmoteView(emote: emote, size: 32)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.tycoonSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(isSelected ? Color.tycoonMint : Color.tycoonBorder, lineWidth: isSelected ? 2 : 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Slot \(index + 1), \(emote.name)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("emote-slot-\(index + 1)")
            }
        }
        .padding(.horizontal, 16)
    }

    private func emoteCell(_ emote: Emote) -> some View {
        let isEquipped = equipped.contains(emote)
        return Button {
            HapticManager.cardTap()
            onChange(Emote.placing(emote, in: selectedSlot, of: equipped))
        } label: {
            VStack(spacing: 6) {
                EmoteView(emote: emote, size: 44)
                    .frame(width: 64, height: 64)
                    .background(Color.tycoonCard)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isEquipped ? Color.tycoonMint : Color.tycoonBorder, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(emote.name)
                    .font(.custom("InstrumentSans-Regular", size: 11).weight(.medium))
                    .foregroundStyle(isEquipped ? Color.tycoonMint : Color.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(emote.name)
        .accessibilityAddTraits(isEquipped ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("emote-\(emote.id)")
    }

    private func lockedCell(level: Int) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.system(size: 14))
                .frame(width: 64, height: 64)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("Lvl \(level)")
                .font(.custom("InstrumentSans-Regular", size: 11).weight(.medium))
        }
        .foregroundStyle(Color.white.opacity(0.18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Locked until level \(level)")
    }
}

#Preview {
    EmotePickerSheet(equipped: Emote.free, unlocked: Emote.free, onChange: { _ in })
}
