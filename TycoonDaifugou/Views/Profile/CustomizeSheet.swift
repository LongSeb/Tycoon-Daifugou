import SwiftUI

struct CustomizeSheet: View {
    @Environment(\.dismiss) private var dismiss

    let profile: ProfileData
    let onSkinSelect: (CardSkin) -> Void
    let onTitleSelect: (String) -> Void
    let onGameboardSelect: (String?) -> Void
    let onEmotesChange: ([Emote]) -> Void

    @State private var showingSkinPicker = false
    @State private var showingTitlePicker = false
    @State private var showingGameboardPicker = false
    @State private var showingEmotePicker = false

    private var equippedSkinName: String {
        profile.unlockedSkins.first { $0.id == profile.equippedSkinID }?.name ?? "Classic"
    }

    private var equippedGameboardName: String {
        guard let id = profile.equippedGameboardID else { return "None" }
        return profile.unlockedGameboards.first { $0.id == id }?.name ?? "None"
    }

    var body: some View {
        ZStack {
            Color.tycoonBlack.ignoresSafeArea()

            VStack(spacing: 0) {
                handle
                header

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    categoryCell(
                        icon: "rectangle.portrait.on.rectangle.portrait",
                        title: "Card Skin",
                        subtitle: equippedSkinName
                    ) {
                        showingSkinPicker = true
                    }
                    categoryCell(
                        icon: "sparkles",
                        title: "Title",
                        subtitle: profile.equippedTitle
                    ) {
                        showingTitlePicker = true
                    }
                    categoryCell(
                        icon: "tablecells",
                        title: "Gameboard",
                        subtitle: equippedGameboardName
                    ) {
                        showingGameboardPicker = true
                    }
                    categoryCell(
                        icon: "face.smiling",
                        title: "Emotes",
                        subtitle: "\(profile.unlockedEmotes.count) unlocked"
                    ) {
                        showingEmotePicker = true
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad ? [.large] : [.height(320)])
        .presentationDragIndicator(.hidden)
        .sheet(isPresented: $showingSkinPicker) {
            CardSkinPickerSheet(
                skins: profile.unlockedSkins,
                lockedSkins: profile.lockedSkins,
                currentSkinID: profile.equippedSkinID,
                onSelect: onSkinSelect
            )
            .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad ? [.large] : [.medium, .large])
            .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $showingTitlePicker) {
            TitlePickerSheet(
                titles: profile.unlockedTitles,
                lockedTitles: profile.lockedTitles,
                currentTitle: profile.equippedTitle,
                onSelect: onTitleSelect
            )
            .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad ? [.large] : [.medium, .large])
            .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $showingGameboardPicker) {
            GameboardPickerSheet(
                currentLevel: profile.currentLevel,
                unlockedGameboards: profile.unlockedGameboards,
                currentGameboardID: profile.equippedGameboardID,
                onSelect: onGameboardSelect
            )
            .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad ? [.large] : [.medium, .large])
            .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $showingEmotePicker) {
            EmotePickerSheet(
                equipped: profile.equippedEmotes,
                unlocked: profile.unlockedEmotes,
                onChange: onEmotesChange
            )
            .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad ? [.large] : [.medium, .large])
            .presentationDragIndicator(.hidden)
        }
    }

    // MARK: - Subviews

    private var handle: some View {
        Capsule()
            .fill(Color.white.opacity(0.15))
            .frame(width: 36, height: 4)
            .padding(.top, 12)
            .padding(.bottom, 8)
    }

    private var header: some View {
        Text("Customize")
            .font(.brandTitle)
            .foregroundStyle(Color.textPrimary)
            .tracking(-0.2)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 20)
    }

    private func categoryCell(
        icon: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.textSecondary)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
                        .foregroundStyle(Color.textPrimary)
                    Text(subtitle)
                        .font(.custom("InstrumentSans-Regular", size: 11))
                        .foregroundStyle(Color.tycoonMint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color.tycoonSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(0.08),
                        lineWidth: 1
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
