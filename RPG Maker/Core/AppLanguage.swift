//
//  AppLanguage.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation

/// The app's interface language: the system's, or one chosen in Settings.
///
/// The choice is stored where iOS keeps the per-app language (the app's `AppleLanguages`), so it
/// matches Settings › RPG Deck › Language and system screens follow it from the next launch.
/// SwiftUI text switches right away through the `locale` environment (see RootView), and text
/// made outside views goes through `L(_:)`.
nonisolated enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case japanese = "ja"
    case german = "de"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case canadianFrench = "fr-CA"

    var id: Self { self }

    /// Languages the app is translated into, in their own language.
    var nativeName: String {
        switch self {
        case .system: ""
        case .english: "English"
        case .japanese: "日本語"
        case .german: "Deutsch"
        case .simplifiedChinese: "简体中文"
        case .traditionalChinese: "繁體中文"
        case .canadianFrench: "Français (Canada)"
        }
    }

    /// Flag of the main market for each translation; a globe for the system language.
    var flag: String {
        switch self {
        case .system: "🌐"
        case .english: "🇺🇸"
        case .japanese: "🇯🇵"
        case .german: "🇩🇪"
        case .simplifiedChinese: "🇨🇳"
        case .traditionalChinese: "🇹🇼"
        case .canadianFrench: "🇨🇦"
        }
    }

    /// Change notification for views that keep state across a language change.
    static let didChange = Notification.Name("AppLanguage.didChange")

    private static let appleLanguagesKey = "AppleLanguages"

    /// The language chosen for this app, or `.system`.
    static var current: AppLanguage {
        let appDomain = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
        guard let code = (appDomain?[appleLanguagesKey] as? [String])?.first else { return .system }
        return match(code) ?? .system
    }

    static func select(_ language: AppLanguage) {
        if language == .system {
            UserDefaults.standard.removeObject(forKey: appleLanguagesKey)
        } else {
            UserDefaults.standard.set([language.rawValue], forKey: appleLanguagesKey)
        }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// The translation shown: the chosen one, or the best one for the device's languages.
    var resolved: AppLanguage {
        guard self == .system else { return self }
        // The device's languages (Settings › General › Language & Region), without this app's choice,
        // which Locale.preferredLanguages includes.
        let device = CFPreferencesCopyAppValue(Self.appleLanguagesKey as CFString, ".GlobalPreferences" as CFString) as? [String]
        let preferences = device ?? Locale.preferredLanguages
        let available = Self.allCases.filter { $0 != .system }.map(\.rawValue)
        let best = Bundle.preferredLocalizations(from: available, forPreferences: preferences).first
        return best.flatMap(Self.match) ?? .english
    }

    /// Locale for text and formatting: the translation's language with the device's region.
    var locale: Locale {
        var components = Locale.Components(locale: .current)
        components.languageComponents = Locale.Language.Components(identifier: resolved.rawValue)
        return Locale(components: components)
    }

    /// Maps "ja-JP", "zh-Hant-TW", "fr-CA", "de-AT" … to a translation.
    private static func match(_ code: String) -> AppLanguage? {
        let language = Locale.Language(identifier: code)
        switch language.languageCode?.identifier {
        case "en": return .english
        case "ja": return .japanese
        case "de": return .german
        case "fr": return .canadianFrench
        case "zh":
            let script = language.script?.identifier
            let region = language.region?.identifier
            return script == "Hant" || (script == nil && ["TW", "HK", "MO"].contains(region ?? "")) ? .traditionalChinese : .simplifiedChinese
        default: return nil
        }
    }
}

/// Localized text made outside views (toasts, errors, menu titles), in the app's language.
/// Literals passed here are extracted into Localizable.xcstrings like `Text("…")`.
nonisolated func L(_ resource: LocalizedStringResource) -> String {
    var resource = resource
    resource.locale = AppLanguage.current.locale
    return String(localized: resource)
}
