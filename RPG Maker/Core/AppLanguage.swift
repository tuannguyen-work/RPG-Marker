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
/// matches Settings › RPG Marker › Language and system screens follow it from the next launch.
/// SwiftUI text switches right away through the `locale` environment (see RootView), and text
/// made outside views goes through `L(_:)`.
nonisolated enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case japanese = "ja"
    case german = "de"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case french = "fr"
    case canadianFrench = "fr-CA"
    case spanish = "es"
    case latinAmericanSpanish = "es-419"
    case brazilianPortuguese = "pt-BR"
    case portuguese = "pt-PT"
    case italian = "it"
    case dutch = "nl"
    case korean = "ko"
    case russian = "ru"
    case ukrainian = "uk"
    case polish = "pl"
    case turkish = "tr"
    case arabic = "ar"
    case hebrew = "he"
    case swedish = "sv"
    case danish = "da"
    case norwegian = "nb"
    case finnish = "fi"
    case czech = "cs"
    case slovak = "sk"
    case hungarian = "hu"
    case romanian = "ro"
    case croatian = "hr"
    case slovenian = "sl"
    case greek = "el"
    case catalan = "ca"
    case vietnamese = "vi"
    case thai = "th"
    case indonesian = "id"
    case malay = "ms"
    case hindi = "hi"
    case bangla = "bn"
    case urdu = "ur"
    case marathi = "mr"
    case gujarati = "gu"
    case punjabi = "pa"
    case tamil = "ta"
    case telugu = "te"
    case kannada = "kn"
    case malayalam = "ml"
    case odia = "or"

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
        case .french: "Français"
        case .canadianFrench: "Français (Canada)"
        case .spanish: "Español (España)"
        case .latinAmericanSpanish: "Español (Latinoamérica)"
        case .brazilianPortuguese: "Português (Brasil)"
        case .portuguese: "Português (Portugal)"
        case .italian: "Italiano"
        case .dutch: "Nederlands"
        case .korean: "한국어"
        case .russian: "Русский"
        case .ukrainian: "Українська"
        case .polish: "Polski"
        case .turkish: "Türkçe"
        case .arabic: "العربية"
        case .hebrew: "עברית"
        case .swedish: "Svenska"
        case .danish: "Dansk"
        case .norwegian: "Norsk bokmål"
        case .finnish: "Suomi"
        case .czech: "Čeština"
        case .slovak: "Slovenčina"
        case .hungarian: "Magyar"
        case .romanian: "Română"
        case .croatian: "Hrvatski"
        case .slovenian: "Slovenščina"
        case .greek: "Ελληνικά"
        case .catalan: "Català"
        case .vietnamese: "Tiếng Việt"
        case .thai: "ไทย"
        case .indonesian: "Bahasa Indonesia"
        case .malay: "Bahasa Melayu"
        case .hindi: "हिन्दी"
        case .bangla: "বাংলা"
        case .urdu: "اردو"
        case .marathi: "मराठी"
        case .gujarati: "ગુજરાતી"
        case .punjabi: "ਪੰਜਾਬੀ"
        case .tamil: "தமிழ்"
        case .telugu: "తెలుగు"
        case .kannada: "ಕನ್ನಡ"
        case .malayalam: "മലയാളം"
        case .odia: "ଓଡ଼ିଆ"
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
        case .french: "🇫🇷"
        case .canadianFrench: "🇨🇦"
        case .spanish: "🇪🇸"
        case .latinAmericanSpanish: "🇲🇽"
        case .brazilianPortuguese: "🇧🇷"
        case .portuguese: "🇵🇹"
        case .italian: "🇮🇹"
        case .dutch: "🇳🇱"
        case .korean: "🇰🇷"
        case .russian: "🇷🇺"
        case .ukrainian: "🇺🇦"
        case .polish: "🇵🇱"
        case .turkish: "🇹🇷"
        case .arabic: "🇸🇦"
        case .hebrew: "🇮🇱"
        case .swedish: "🇸🇪"
        case .danish: "🇩🇰"
        case .norwegian: "🇳🇴"
        case .finnish: "🇫🇮"
        case .czech: "🇨🇿"
        case .slovak: "🇸🇰"
        case .hungarian: "🇭🇺"
        case .romanian: "🇷🇴"
        case .croatian: "🇭🇷"
        case .slovenian: "🇸🇮"
        case .greek: "🇬🇷"
        case .catalan: "🇦🇩"
        case .vietnamese: "🇻🇳"
        case .thai: "🇹🇭"
        case .indonesian: "🇮🇩"
        case .malay: "🇲🇾"
        case .hindi: "🇮🇳"
        case .bangla: "🇧🇩"
        case .urdu: "🇵🇰"
        case .marathi: "🇮🇳"
        case .gujarati: "🇮🇳"
        case .punjabi: "🇮🇳"
        case .tamil: "🇮🇳"
        case .telugu: "🇮🇳"
        case .kannada: "🇮🇳"
        case .malayalam: "🇮🇳"
        case .odia: "🇮🇳"
        }
    }

    /// Arabic, Hebrew and Urdu lay out from the right.
    var isRightToLeft: Bool {
        Locale.Language(identifier: resolved.rawValue).characterDirection == .rightToLeft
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
        return best.flatMap(AppLanguage.init(rawValue:)) ?? .english
    }

    /// Locale for text and formatting: the translation's language with the device's region.
    var locale: Locale {
        var components = Locale.Components(locale: .current)
        components.languageComponents = Locale.Language.Components(identifier: resolved.rawValue)
        return Locale(components: components)
    }

    /// Maps "ja-JP", "zh-Hant-TW", "fr-BE", "es-MX", "de-AT" … to a translation.
    private static func match(_ code: String) -> AppLanguage? {
        if let exact = AppLanguage(rawValue: code), exact != .system { return exact }
        let language = Locale.Language(identifier: code)
        guard let base = language.languageCode?.identifier else { return nil }
        if base == "zh" {
            let script = language.script?.identifier
            let region = language.region?.identifier
            return script == "Hant" || (script == nil && ["TW", "HK", "MO"].contains(region ?? "")) ? .traditionalChinese : .simplifiedChinese
        }
        if ["no", "nb", "nn"].contains(base) { return .norwegian }
        // Bundle knows the regional fallbacks (es-MX → es-419, pt-AO → pt-PT, fr-BE → fr), but answers
        // with the first candidate when nothing fits, so only candidates of the same language are offered.
        let candidates = allCases.filter { $0 != .system && Locale.Language(identifier: $0.rawValue).languageCode?.identifier == base }
        guard !candidates.isEmpty else { return nil }
        let best = Bundle.preferredLocalizations(from: candidates.map(\.rawValue), forPreferences: [code]).first
        return best.flatMap(AppLanguage.init(rawValue:)) ?? candidates.first
    }
}

/// Localized text made outside views (toasts, errors, menu titles), in the app's language.
/// Literals passed here are extracted into Localizable.xcstrings like `Text("…")`.
nonisolated func L(_ resource: LocalizedStringResource) -> String {
    var resource = resource
    resource.locale = AppLanguage.current.locale
    return String(localized: resource)
}
