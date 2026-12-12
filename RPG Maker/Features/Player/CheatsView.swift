//
//  CheatsView.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI

/// The pause menu's Cheats page: money, healing, levels, and the game's items, variables and
/// switches, changed in the game as it runs.
struct CheatsView: View {
    let cheats: GameCheats
    let onDone: () -> Void

    private enum Page: Hashable {
        case main
        case list(GameCheats.List)
    }

    @State private var page: Page = .main
    @State private var entries: [GameCheats.Entry] = []
    @State private var isLoadingList = false
    @State private var search = ""
    @State private var noEncounters = false
    @State private var walkThroughWalls = false
    @State private var notice: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Theme.Spacing.sm) {
                PixelCursor()
                Text("CHEATS")
                    .font(Theme.Fonts.pixelLabel)
                    .foregroundStyle(Theme.Colors.gold)
                Spacer()
                if let notice {
                    Text(notice)
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.gold)
                        .transition(.opacity)
                }
            }

            switch page {
            case .main: mainPage
            case .list(let list): listPage(list)
            }

            HStack(spacing: 10) {
                if page != .main {
                    Button {
                        page = .main
                    } label: {
                        Text("Back").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.pixelSecondary)
                }
                Button(action: onDone) {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixel)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .frame(width: 460)
        .pixelFrame(.window)
        .animation(.snappy, value: notice != nil)
        #if DEBUG
        // `-cheatList switches`: open one of the lists right away (for screenshots).
        .task {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-cheatList"), arguments.indices.contains(index + 1),
                  let list = GameCheats.List(rawValue: arguments[index + 1]) else { return }
            page = .list(list)
            entries = await cheats.list(list)
        }
        #endif
    }

    // MARK: - Main page

    private var mainPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Take a snapshot first if you want a way back.")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textSecondary)

            HStack(spacing: 8) {
                Text("Gold")
                    .font(Theme.Fonts.headline)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .frame(width: 64, alignment: .leading)
                ForEach([1_000, 10_000, 100_000], id: \.self) { amount in
                    Button {
                        act { await cheats.addGold(amount) }
                    } label: {
                        Text(verbatim: "+" + amount.formatted()).frame(maxWidth: .infinity)
                    }
                }
            }
            .buttonStyle(.pixelCompact)

            HStack(spacing: 8) {
                Button {
                    act { await cheats.healParty() }
                } label: {
                    Text("Heal Party").frame(maxWidth: .infinity)
                }
                Button {
                    act { await cheats.levelUp() }
                } label: {
                    Text("Level Up").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.pixelCompact)

            HStack(spacing: 8) {
                if let setNoEncounters = cheats.setNoEncounters {
                    toggle("No Battles", isOn: noEncounters) {
                        noEncounters.toggle()
                        let off = noEncounters
                        act { await setNoEncounters(off) }
                    }
                }
                toggle("Walk Through Walls", isOn: walkThroughWalls) {
                    walkThroughWalls.toggle()
                    let on = walkThroughWalls
                    act { await cheats.setWalkThroughWalls(on) }
                }
            }

            HStack(spacing: 8) {
                listButton("Items", .items)
                listButton("Variables", .variables)
                listButton("Switches", .switches)
            }
            .buttonStyle(.pixelCompact)
        }
    }

    private func toggle(_ title: LocalizedStringKey, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn ? Theme.Colors.gold : Theme.Colors.textSecondary)
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.pixelCompact)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func listButton(_ title: LocalizedStringKey, _ list: GameCheats.List) -> some View {
        Button {
            search = ""
            entries = []
            page = .list(list)
            isLoadingList = true
            Task {
                entries = await cheats.list(list)
                isLoadingList = false
            }
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }
    }

    // MARK: - Items, variables, switches

    private func listPage(_ list: GameCheats.List) -> some View {
        let shown = search.isEmpty ? entries : entries.filter { $0.name.localizedCaseInsensitiveContains(search) || String($0.id) == search }
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Search", text: $search)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            ScrollView {
                LazyVStack(spacing: 4) {
                    if isLoadingList {
                        ProgressView().tint(Theme.Colors.gold).padding(.vertical, 20)
                    } else if shown.isEmpty {
                        Text("Nothing here.")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .padding(.vertical, 20)
                    }
                    ForEach(shown) { entry in
                        row(entry, in: list)
                    }
                }
            }
            .frame(height: 150)
        }
    }

    private func row(_ entry: GameCheats.Entry, in list: GameCheats.List) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: String(format: "%03d", entry.id))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.Colors.textSecondary)
            Text(verbatim: entry.name)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textPrimary)
                .lineLimit(1)
            Spacer()
            if list == .switches {
                Button {
                    change(entry, in: list, to: entry.value == 0 ? 1 : 0)
                } label: {
                    Text(entry.value == 0 ? "OFF" : "ON")
                        .font(Theme.Fonts.pixelLabel)
                        .foregroundStyle(entry.value == 0 ? Theme.Colors.textSecondary : Theme.Colors.background)
                        .frame(width: 52, height: 28)
                        .background(entry.value == 0 ? Theme.Colors.background.opacity(0.7) : Theme.Colors.gold, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            } else {
                stepButton("minus", entry, in: list, by: list == .items ? -1 : -1)
                Text(verbatim: String(entry.value))
                    .font(Theme.Fonts.pixelLabel)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .monospacedDigit()
                    .frame(minWidth: 44)
                stepButton("plus", entry, in: list, by: 1)
                if list == .items {
                    Button {
                        change(entry, in: list, to: entry.value + 10)
                    } label: {
                        Text(verbatim: "+10")
                            .font(Theme.Fonts.pixelLabel)
                            .foregroundStyle(Theme.Colors.textPrimary)
                            .frame(width: 40, height: 28)
                            .background(Theme.Colors.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 32)
    }

    private func stepButton(_ symbol: String, _ entry: GameCheats.Entry, in list: GameCheats.List, by step: Int) -> some View {
        Button {
            change(entry, in: list, to: list == .items ? max(entry.value + step, 0) : entry.value + step)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.Colors.textPrimary)
                .frame(width: 30, height: 28)
                .background(Theme.Colors.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func change(_ entry: GameCheats.Entry, in list: GameCheats.List, to value: Int) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].value = value
        Task { await cheats.set(list, entry, value) }
    }

    /// Runs a cheat and says so for a moment.
    private func act(_ action: @escaping () async -> Void) {
        Task {
            await action()
            notice = "Done"
            try? await Task.sleep(for: .seconds(1.2))
            notice = nil
        }
    }
}
