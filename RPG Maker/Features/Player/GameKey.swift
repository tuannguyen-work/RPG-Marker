//
//  GameKey.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation

/// A keyboard key the app can press for a game: as an SDL scancode (the USB keyboard usage number)
/// for mkxp-z and EasyRPG Player, as a DOM keyCode for MV and MZ.
nonisolated struct GameKey: Identifiable, Hashable, Sendable {
    /// Stable name, also what is stored for a game's extra buttons.
    let id: String
    /// What the button shows.
    let label: String
    let scancode: Int32
    let keyCode: Int

    init(_ id: String, label: String? = nil, scancode: Int32, keyCode: Int) {
        self.id = id
        self.label = label ?? id
        self.scancode = scancode
        self.keyCode = keyCode
    }

    // MARK: - Catalog

    static let letters: [GameKey] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated().map { index, letter in
        GameKey(String(letter), scancode: Int32(4 + index), keyCode: 65 + index)
    }

    /// 1…9, then 0, as on a keyboard.
    static let digits: [GameKey] = (1...10).map { position in
        let digit = position % 10
        return GameKey(String(digit), scancode: Int32(29 + position), keyCode: 48 + digit)
    }

    static let functionKeys: [GameKey] = (1...12).map { GameKey("F\($0)", scancode: Int32(57 + $0), keyCode: 111 + $0) }

    static let enter = GameKey("Enter", label: "⏎", scancode: 40, keyCode: 13)
    static let escape = GameKey("Esc", scancode: 41, keyCode: 27)
    static let backspace = GameKey("Backspace", label: "⌫", scancode: 42, keyCode: 8)
    static let tab = GameKey("Tab", scancode: 43, keyCode: 9)
    static let space = GameKey("Space", label: "␣", scancode: 44, keyCode: 32)
    static let shift = GameKey("Shift", scancode: 225, keyCode: 16)
    static let control = GameKey("Ctrl", scancode: 224, keyCode: 17)
    static let alt = GameKey("Alt", scancode: 226, keyCode: 18)
    static let pageUp = GameKey("PgUp", scancode: 75, keyCode: 33)
    static let pageDown = GameKey("PgDn", scancode: 78, keyCode: 34)
    static let up = GameKey("Up", label: "↑", scancode: 82, keyCode: 38)
    static let down = GameKey("Down", label: "↓", scancode: 81, keyCode: 40)
    static let left = GameKey("Left", label: "←", scancode: 80, keyCode: 37)
    static let right = GameKey("Right", label: "→", scancode: 79, keyCode: 39)

    static let special: [GameKey] = [space, tab, shift, control, alt, escape, enter, backspace, pageUp, pageDown]

    /// XP/VX/VX Ace games' X, Y and Z buttons are the keyboard's A, S and D.
    static let rgssX = GameKey("RGSS-X", label: "X", scancode: 4, keyCode: 65)
    static let rgssY = GameKey("RGSS-Y", label: "Y", scancode: 22, keyCode: 83)
    static let rgssZ = GameKey("RGSS-Z", label: "Z", scancode: 7, keyCode: 68)

    /// The buttons XP, VX and VX Ace games call X, Y and Z.
    static let rgssButtons: [GameKey] = [rgssX, rgssY, rgssZ]
    /// Every keyboard key a game can be given as an extra button.
    static let keyboard: [GameKey] = letters + digits + functionKeys + special + [up, down, left, right]
    static let all: [GameKey] = rgssButtons + keyboard

    private static let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    private static let byScancode = Dictionary((letters + digits + functionKeys + special + [up, down, left, right]).map { ($0.scancode, $0) },
                                               uniquingKeysWith: { first, _ in first })

    static func named(_ id: String) -> GameKey? { byID[id] }

    /// The key with this USB keyboard usage number (a hardware keyboard's key).
    static func scancode(_ code: Int) -> GameKey? {
        // The right-hand Ctrl, Shift and Alt act as the left-hand ones.
        let folded: Int32 = switch code { case 228: 224; case 229: 225; case 230: 226; default: Int32(code) }
        return byScancode[folded]
    }
}

/// The extra on-screen buttons the player picked for a game, next to the standard ones.
nonisolated enum ExtraKeys {
    /// The most buttons that fit above Menu.
    static let limit = 8

    private static func key(for gameID: UUID) -> String { "controls.extraKeys." + gameID.uuidString }

    /// XP, VX and VX Ace games start with X, Y, Z and F5; other games with none.
    static func defaults(for engine: GameEngine) -> [GameKey] {
        engine.runtime == .rgss ? [.rgssX, .rgssY, .rgssZ, GameKey.functionKeys[4]] : []
    }

    static func keys(for game: GameProject) -> [GameKey] {
        guard let stored = UserDefaults.standard.stringArray(forKey: key(for: game.id)) else { return defaults(for: game.engine) }
        return stored.compactMap(GameKey.named)
    }

    static func set(_ keys: [GameKey], for game: GameProject) {
        UserDefaults.standard.set(keys.prefix(limit).map(\.id), forKey: key(for: game.id))
    }
}
