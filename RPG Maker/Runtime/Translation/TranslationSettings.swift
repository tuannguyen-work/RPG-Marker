//
//  TranslationSettings.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation
import Security

/// What translates a game's text while it is played.
nonisolated enum TranslationEngine: String, CaseIterable, Identifiable, Sendable {
    /// Apple's translation on the device (iOS 18 or later, languages downloaded once).
    case onDevice
    /// Claude, with the player's own Anthropic API key; the game's text is sent to Anthropic.
    case claude

    var id: Self { self }
}

/// The Claude models offered for translation. Opus is the default; the others cost less.
nonisolated enum ClaudeModel: String, CaseIterable, Identifiable, Sendable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    var id: Self { self }

    var displayName: String {
        switch self {
        case .opus: "Claude Opus 5.5"
        case .sonnet: "Claude Sonnet 5.5"
        case .haiku: "Claude Haiku 5.5"
        }
    }

    /// A request the model declines is run on another model by the API itself; Haiku has no such fallback.
    var hasServerSideFallback: Bool { self != .haiku }
}

/// The player's choices for translation while playing. The engine, key, model and target language
/// are the same for every game; whether a game is translated, and from which language, is per game.
nonisolated enum TranslationSettings {
    private static let defaults = UserDefaults.standard

    static var engine: TranslationEngine {
        get { TranslationEngine(rawValue: defaults.string(forKey: "translation.engine") ?? "") ?? .onDevice }
        set { defaults.set(newValue.rawValue, forKey: "translation.engine") }
    }

    static var claudeModel: ClaudeModel {
        get { ClaudeModel(rawValue: defaults.string(forKey: "translation.claudeModel") ?? "") ?? .opus }
        set { defaults.set(newValue.rawValue, forKey: "translation.claudeModel") }
    }

    /// A language code such as "vi" or "zh-Hans". The app's own language unless the player picked another.
    static var targetLanguage: String {
        get {
            if let stored = defaults.string(forKey: "translation.target"), !stored.isEmpty { return stored }
            let app = AppLanguage.current
            return app == .system ? (Locale.preferredLanguages.first ?? "en") : app.rawValue
        }
        set { defaults.set(newValue, forKey: "translation.target") }
    }

    static func isEnabled(for gameID: UUID) -> Bool {
        defaults.bool(forKey: "translation.live." + gameID.uuidString)
    }

    static func setEnabled(_ enabled: Bool, for gameID: UUID) {
        defaults.set(enabled, forKey: "translation.live." + gameID.uuidString)
    }

    /// The language the game is written in, or nil to let the engine tell.
    static func sourceLanguage(for gameID: UUID) -> String? {
        defaults.string(forKey: "translation.source." + gameID.uuidString).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func setSourceLanguage(_ code: String?, for gameID: UUID) {
        defaults.set(code ?? "", forKey: "translation.source." + gameID.uuidString)
    }

    /// Languages offered as a game's language and as the language to read in.
    static let languages = ["en", "ja", "zh-Hans", "zh-Hant", "ko", "vi", "es", "pt-BR", "fr", "de", "it", "ru", "uk", "pl", "tr", "id", "th", "ar", "hi", "nl"]

    static func name(of code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    // MARK: - API key (Keychain)

    private static let keychainQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.solid.questplayer.translation",
        kSecAttrAccount as String: "anthropic-api-key",
    ]

    /// The player's Anthropic API key. It is kept in the Keychain and sent only to Anthropic.
    static var claudeAPIKey: String {
        get {
            var query = keychainQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
        set {
            SecItemDelete(keychainQuery as CFDictionary)
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            var attributes = keychainQuery
            attributes[kSecValueData as String] = Data(trimmed.utf8)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(attributes as CFDictionary, nil)
        }
    }
}
