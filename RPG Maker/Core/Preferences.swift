//
//  Preferences.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation

/// UserDefaults keys for user preferences (read with @AppStorage).
nonisolated enum PreferenceKey {
    static let controlsOpacity = "controls.opacity"
    static let controlsSize = "controls.size"
    static let controlsVisible = "controls.visible"
    static let hapticsEnabled = "haptics.enabled"
    static let librarySort = "library.sort"
    static let iCloudSaves = "saves.iCloud"
    static let hasSeenControlsGuide = "guide.controlsSeen"
}

/// Whether the on-screen controls show in a game. Games played by touching the screen don't need
/// them: "Hide Controls" in a game's pause menu is remembered for that game.
nonisolated enum ControlsVisibility {
    static func isVisible(for gameID: UUID, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key(for: gameID)) as? Bool ?? true
    }

    static func set(_ isVisible: Bool, for gameID: UUID, defaults: UserDefaults = .standard) {
        defaults.set(isVisible, forKey: key(for: gameID))
    }

    private static func key(for gameID: UUID) -> String {
        "\(PreferenceKey.controlsVisible).\(gameID.uuidString)"
    }
}

/// Size of the on-screen controls, as a scale of the default layout.
nonisolated enum ControlsSize: String, CaseIterable, Identifiable {
    case small, medium, large

    var id: Self { self }

    var scale: CGFloat {
        switch self {
        case .small: 0.85
        case .medium: 1
        case .large: 1.15
        }
    }

    var title: String {
        switch self {
        case .small: L("Small")
        case .medium: L("Medium")
        case .large: L("Large")
        }
    }
}
