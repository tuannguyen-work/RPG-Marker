//
//  ExtraKeyViews.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI

/// The pause menu's Buttons page: picks the keys a game gets as extra on-screen buttons.
struct KeysEditorView: View {
    @Binding var selection: [GameKey]
    let defaults: [GameKey]
    let onDone: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 40), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Theme.Spacing.sm) {
                PixelCursor()
                Text("BUTTONS")
                    .font(Theme.Fonts.pixelLabel)
                    .foregroundStyle(Theme.Colors.gold)
                Spacer()
                Text("\(selection.count) / \(ExtraKeys.limit)")
                    .font(Theme.Fonts.pixelLabel)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .monospacedDigit()
            }
            Text("Tap the keys this game needs. They appear as buttons above Menu.")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textSecondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    // XP, VX and VX Ace games name three buttons X, Y and Z (the A, S and D keys).
                    if defaults.contains(where: GameKey.rgssButtons.contains) {
                        Text("Game buttons")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.Colors.textSecondary)
                        grid(of: GameKey.rgssButtons)
                        Text("Keyboard")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.Colors.textSecondary)
                    }
                    grid(of: GameKey.keyboard)
                }
            }
            .frame(maxHeight: 170)

            HStack(spacing: 10) {
                Button {
                    selection = defaults
                } label: {
                    Text("Reset").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixelSecondary)
                Button(action: onDone) {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixel)
            }
        }
        .padding(22)
        .frame(width: 440)
        .pixelFrame(.window)
        // Key names and their order are the keyboard's, in every language.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func grid(of keys: [GameKey]) -> some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(keys) { key in
                let isSelected = selection.contains(key)
                Button {
                    toggle(key)
                } label: {
                    Text(key.label)
                        .font(Theme.Fonts.pixelLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(isSelected ? Theme.Colors.background : Theme.Colors.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(isSelected ? Theme.Colors.gold : Theme.Colors.background.opacity(0.7),
                                    in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(key.label) key"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func toggle(_ key: GameKey) {
        if let index = selection.firstIndex(of: key) {
            selection.remove(at: index)
        } else if selection.count < ExtraKeys.limit {
            selection.append(key)
        }
    }
}

/// A keyboard over the lower half of the game, for games that read typed keys (name entry, codes,
/// debug menus). Each key is held for as long as the finger stays on it.
struct OnScreenKeyboardView: View {
    let onKey: (GameKey, Bool) -> Void
    let onClose: () -> Void

    private static let rows: [[GameKey]] = [
        GameKey.digits,
        "QWERTYUIOP".compactMap { GameKey.named(String($0)) },
        "ASDFGHJKL".compactMap { GameKey.named(String($0)) },
        "ZXCVBNM".compactMap { GameKey.named(String($0)) } + [.backspace],
    ]

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Self.rows.indices, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(Self.rows[row]) { key in
                        KeyboardKey(key: key, width: 34, onKey: onKey)
                    }
                }
            }
            HStack(spacing: 4) {
                KeyboardKey(key: .escape, width: 46, onKey: onKey)
                KeyboardKey(key: .tab, width: 46, onKey: onKey)
                KeyboardKey(key: .shift, width: 52, onKey: onKey)
                KeyboardKey(key: .space, title: "Space", width: 120, onKey: onKey)
                KeyboardKey(key: .enter, width: 52, onKey: onKey)
                Button(action: onClose) {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.Colors.textPrimary)
                        .frame(width: 46, height: 32)
                        .background(Theme.Colors.ember.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide Keyboard")
            }
        }
        .padding(8)
        .background(Theme.Colors.background.opacity(0.82), in: RoundedRectangle(cornerRadius: 12))
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct KeyboardKey: View {
    let key: GameKey
    var title: String?
    let width: CGFloat
    let onKey: (GameKey, Bool) -> Void

    @State private var isPressed = false
    @AppStorage(PreferenceKey.hapticsEnabled) private var hapticsEnabled = true

    var body: some View {
        Text(title ?? key.label)
            .font(Theme.Fonts.pixelLabel)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(isPressed ? Theme.Colors.background : Theme.Colors.textPrimary)
            .frame(width: width, height: 32)
            .background(isPressed ? Theme.Colors.gold : Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isPressed else { return }
                        isPressed = true
                        onKey(key, true)
                    }
                    .onEnded { _ in
                        isPressed = false
                        onKey(key, false)
                    }
            )
            .sensoryFeedback(.impact(weight: .light), trigger: isPressed) { _, new in new && hapticsEnabled }
            .accessibilityLabel(Text("\(key.label) key"))
            .accessibilityAddTraits(.isButton)
    }
}
