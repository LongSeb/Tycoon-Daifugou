import SwiftUI

struct AddFriendView: View {
    @Environment(FriendsViewModel.self) private var vm
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            ZStack {
                Color.tycoonBlack.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 0) {
                    searchField(vm: vm)
                    searchResultSection
                    Spacer()
                }
            }
            .navigationTitle("Add Friend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        vm.clearSearch()
                        dismiss()
                    }
                    .foregroundStyle(Color.textSecondary)
                }
            }
            .preferredColorScheme(.dark)
            .onAppear { isFieldFocused = true }
        }
    }

    // MARK: - Search field

    private func searchField(vm: FriendsViewModel) -> some View {
        @Bindable var vm = vm
        return VStack(alignment: .leading, spacing: 12) {
            Text("SEARCH BY USERNAME")
                .font(.tycoonCaption)
                .foregroundStyle(Color.textTertiary)
                .tracking(2.4)

            HStack(spacing: 10) {
                TextField("e.g. tycoonmaster", text: $vm.searchQuery)
                    .font(.cardTitle)
                    .foregroundStyle(Color.textPrimary)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isFieldFocused)
                    .submitLabel(.search)
                    .onSubmit { vm.search() }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Button {
                    isFieldFocused = false
                    vm.search()
                } label: {
                    Group {
                        if vm.searchState == .searching {
                            ProgressView()
                                .tint(Color.tycoonBlack)
                        } else {
                            Text("Search")
                                .font(.cardTitle)
                                .foregroundStyle(Color.tycoonBlack)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Color.cardBlush)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(vm.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty || vm.searchState == .searching)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 24)
    }

    // MARK: - Result

    @ViewBuilder
    private var searchResultSection: some View {
        switch vm.searchState {
        case .idle:
            EmptyView()

        case .searching:
            EmptyView()

        case .notFound:
            HStack(spacing: 10) {
                Image(systemName: "person.slash")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.textTertiary)
                Text("No player found with that username.")
                    .font(.tycoonCaption)
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 24)

        case .error(let msg):
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.cardRed.opacity(0.8))
                Text(msg)
                    .font(.tycoonCaption)
                    .foregroundStyle(Color.cardRed.opacity(0.8))
            }
            .padding(.horizontal, 24)

        case .found:
            if let friend = vm.searchResult {
                foundCard(friend: friend)
            }
        }
    }

    private func foundCard(friend: Friend) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Text(friend.emoji)
                    .font(.system(size: 28))
                    .frame(width: 52, height: 52)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                VStack(alignment: .leading, spacing: 3) {
                    Text(friend.username)
                        .font(.cardTitle)
                        .foregroundStyle(Color.textPrimary)
                    Text("Level \(friend.level)")
                        .font(.tycoonCaption)
                        .foregroundStyle(Color.textTertiary)
                }

                Spacer()
            }

            sendButton(friend: friend)
        }
        .padding(20)
        .background(Color.white.opacity(0.04))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private func sendButton(friend: Friend) -> some View {
        switch vm.sendRequestState {
        case .idle:
            Button {
                vm.sendRequest(to: friend)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Send Friend Request")
                        .font(.custom("InstrumentSans-Regular", size: 14).weight(.semibold))
                }
                .foregroundStyle(Color.tycoonBlack)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color.cardBlush)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)

        case .sending:
            HStack(spacing: 8) {
                ProgressView()
                    .tint(Color.tycoonBlack)
                    .scaleEffect(0.8)
                Text("Sending…")
                    .font(.custom("InstrumentSans-Regular", size: 14).weight(.semibold))
                    .foregroundStyle(Color.tycoonBlack)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(Color.cardBlush.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 12))

        case .sent:
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                Text("Request sent!")
                    .font(.custom("InstrumentSans-Regular", size: 14).weight(.semibold))
            }
            .foregroundStyle(Color.tycoonBlack)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(Color.cardMint)
            .clipShape(RoundedRectangle(cornerRadius: 12))

        case .alreadyFriends:
            statusPill(icon: "person.2.fill", text: "Already friends", color: .cardLavender)

        case .pendingExists:
            statusPill(icon: "clock", text: "Request already sent", color: .cardGold)

        case .error(let msg):
            statusPill(icon: "exclamationmark.triangle", text: msg, color: .cardRed)
        }
    }

    private func statusPill(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
            Text(text)
                .font(.custom("InstrumentSans-Regular", size: 13).weight(.semibold))
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 13)
        .background(color.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(color.opacity(0.25), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
