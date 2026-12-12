//
//  SettingsView.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import StoreKit
import SwiftUI

/// Controls, storage, about, legal notice, source code offer and third-party acknowledgements.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppDependencies.self) private var dependencies
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = true
    @AppStorage(PreferenceKey.controlsOpacity) private var controlsOpacity = 0.9
    @AppStorage(PreferenceKey.controlsSize) private var controlsSize = ControlsSize.medium
    @AppStorage(PreferenceKey.hapticsEnabled) private var hapticsEnabled = true
    @AppStorage(PreferenceKey.iCloudSaves) private var iCloudSaves = true
    @AppStorage(PreferenceKey.hasSeenControlsGuide) private var hasSeenControlsGuide = false
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openURL) private var openURL

    @State private var usage: StorageUsage?
    @State private var isClearingCache = false
    @State private var showsSupportAddress = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        LanguagePickerView()
                    } label: {
                        LabeledContent {
                            Text(AppLanguage.current == .system ? L("System") : AppLanguage.current.nativeName)
                        } label: {
                            Label("Language", systemImage: "globe")
                        }
                    }
                }

                Section {
                    NavigationLink {
                        HelpCenterView()
                    } label: {
                        Label("Guide", systemImage: "book.fill")
                    }
                    Button {
                        hasSeenControlsGuide = false
                    } label: {
                        Label("Show Controls Tips Again", systemImage: "hand.tap")
                    }
                    .disabled(!hasSeenControlsGuide)
                    Button {
                        reportProblem()
                    } label: {
                        Label("Report a Problem", systemImage: "exclamationmark.bubble")
                    }
                    .alert("Report a Problem", isPresented: $showsSupportAddress) {
                        Button("Copy") { UIPasteboard.general.string = AppInfo.supportEmail }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(verbatim: AppInfo.supportEmail)
                    }
                    Button {
                        requestReview()
                    } label: {
                        Label("Rate the App", systemImage: "star")
                    }
                } header: {
                    Text("Help")
                } footer: {
                    if !hasSeenControlsGuide {
                        Text("Tips appear the next time you play a game.")
                    }
                }

                Section {
                    ControlsPreview(opacity: controlsOpacity, scale: controlsSize.scale)
                        .environment(\.layoutDirection, .leftToRight) // as in the game: never mirrored
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } header: {
                    Text("On-Screen Controls")
                }

                Section {
                    VStack(alignment: .leading) {
                        LabeledContent("Button Opacity", value: controlsOpacity.formatted(.percent.precision(.fractionLength(0))))
                        Slider(value: $controlsOpacity, in: 0.3...1, step: 0.05)
                    }
                    Picker("Button Size", selection: $controlsSize.animation(.spring(response: 0.3, dampingFraction: 0.7))) {
                        ForEach(ControlsSize.allCases) { size in
                            Text(size.title).tag(size)
                        }
                    }
                    Toggle("Vibration", isOn: $hapticsEnabled)
                } footer: {
                    Text("Buttons fade further while they cover the game.")
                }

                Section {
                    Toggle(isOn: $iCloudSaves) {
                        Label("iCloud Saves", systemImage: "icloud")
                    }
                    .disabled(!CloudSaves.isAccountAvailable)
                } header: {
                    Text("Saves")
                } footer: {
                    if CloudSaves.isAccountAvailable {
                        Text("Saves sync through iCloud Drive, so you can continue on your other devices. They stay in iCloud if you delete a game and come back when you import it again.")
                    } else {
                        Text("Sign in to iCloud in the Settings app to sync saves between your devices.")
                    }
                }

                TranslationSettingsSection()

                Section {
                    LabeledContent("Games", value: usage.map { DirectorySize.formatted($0.games) } ?? "…")
                    LabeledContent("Saves", value: usage.map { DirectorySize.formatted($0.saves) } ?? "…")
                    LabeledContent("Audio Cache", value: usage.map { DirectorySize.formatted($0.cache) } ?? "…")
                    Button("Clear Audio Cache", role: .destructive) {
                        Task { await clearCache() }
                    }
                    .disabled(isClearingCache || (usage?.cache ?? 0) == 0)
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Converted game music is cached so it starts faster. Clearing it is safe; it is rebuilt when needed.")
                }
                .contentTransition(.numericText())

                Section {
                    LabeledContent("Version", value: AppInfo.version)
                    Button("Show Introduction Again") {
                        dismiss()
                        hasCompletedOnboarding = false
                    }
                } header: {
                    Text(AppInfo.name)
                }

                Section("Legal") {
                    Link(destination: AppInfo.termsURL) {
                        Label("Terms of Use", systemImage: "doc.text")
                    }
                    Link(destination: AppInfo.privacyPolicyURL) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                    Group {
                        Text("This app is a player. It does not include, sell, host or distribute any games. Only import games you have legally obtained.")
                        Text("RPG Maker is a trademark of its respective owner. This app is not affiliated with or endorsed by it.")
                    }
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
                }

                Section {
                    NavigationLink("GNU General Public License v3") {
                        LicenseTextView(title: "GPL-3.0", resource: "License-GPL-3.0")
                    }
                    NavigationLink("App Store Exception") {
                        LicenseTextView(title: "App Store Exception", resource: "License-AppStoreException")
                    }
                } header: {
                    Text("Open Source")
                } footer: {
                    // GPL source offer: plain directions rather than a link (the App Store page links to it).
                    Text("This app is free software: you can redistribute and modify it under the GPL, version 3 or later. Its complete source code is available from the developer website listed on its App Store page. The app's name, icon and artwork are not covered by the GPL.")
                }

                Section("Acknowledgements") {
                    ForEach(Acknowledgement.all) { item in
                        NavigationLink {
                            LicenseTextView(title: item.name, resource: item.licenseResource)
                        } label: {
                            LabeledContent(item.name, value: item.license)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { AppBackground(style: .pattern) }
            #if DEBUG
            .navigationDestination(isPresented: .constant(ProcessInfo.processInfo.arguments.contains("-showLanguages"))) {
                LanguagePickerView()
            }
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-reportProblem") else { return }
                try? await Task.sleep(for: .seconds(1))
                print("REPORT_URL \(AppInfo.supportMailURL.absoluteString)")
                reportProblem()
            }
            #endif
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Theme.Colors.ember)
        .preferredColorScheme(.dark)
        .task { await refreshUsage() }
    }

    /// Opens the default mail app with the support address and the app's details filled in.
    private func reportProblem() {
        openURL(AppInfo.supportMailURL) { accepted in
            // No mail app set up: show the address so it can be copied.
            if !accepted { showsSupportAddress = true }
        }
    }

    private func refreshUsage() async {
        let directories = dependencies.directories
        let result = await Task.detached(priority: .utility) { StorageUsage.measure(directories) }.value
        withAnimation { usage = result }
    }

    private func clearCache() async {
        isClearingCache = true
        await Task.detached { OggTranscoder.clearCache() }.value
        await refreshUsage()
        isClearingCache = false
    }
}

nonisolated struct StorageUsage: Sendable {
    let games: Int64
    let saves: Int64
    let cache: Int64

    static func measure(_ directories: AppDirectories) -> StorageUsage {
        StorageUsage(
            games: DirectorySize.bytes(at: directories.games),
            saves: DirectorySize.bytes(at: directories.saves),
            cache: DirectorySize.bytes(at: OggTranscoder.cacheDirectory)
        )
    }
}

/// The app's language: the system's, or one of the translations.
/// How games are translated while playing: with what, into which language, and the API key for Claude.
/// Which games are translated is chosen in each game's details.
private struct TranslationSettingsSection: View {
    @State private var engine = TranslationSettings.engine
    @State private var target = TranslationSettings.targetLanguage
    @State private var model = TranslationSettings.claudeModel
    @State private var apiKey = TranslationSettings.claudeAPIKey

    private var targets: [String] {
        TranslationSettings.languages.contains(target) ? TranslationSettings.languages : [target] + TranslationSettings.languages
    }

    var body: some View {
        Section {
            Picker("Translate With", selection: $engine) {
                Text("On-Device Translation").tag(TranslationEngine.onDevice)
                Text("Claude (Your API Key)").tag(TranslationEngine.claude)
            }
            Picker("Translate Into", selection: $target) {
                ForEach(targets, id: \.self) { code in
                    Text(verbatim: TranslationSettings.name(of: code)).tag(code)
                }
            }
            if engine == .claude {
                SecureField("Anthropic API Key", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("Model", selection: $model) {
                    ForEach(ClaudeModel.allCases) { model in
                        Text(verbatim: model.displayName).tag(model)
                    }
                }
            }
        } header: {
            Text("Game Translation")
        } footer: {
            if engine == .claude {
                Text("The game's text is sent to Anthropic with your own API key, which stays in this device's Keychain. Anthropic bills your account for it. Turn translation on for a game in its details.")
            } else {
                Text("Translation happens on this device and needs iOS 18 or later; iOS asks to download a language the first time. Turn translation on for a game in its details.")
            }
        }
        .onChange(of: engine) { _, value in TranslationSettings.engine = value }
        .onChange(of: target) { _, value in TranslationSettings.targetLanguage = value }
        .onChange(of: model) { _, value in TranslationSettings.claudeModel = value }
        .onChange(of: apiKey) { _, value in TranslationSettings.claudeAPIKey = value }
    }
}

struct LanguagePickerView: View {
    @State private var selection = AppLanguage.current
    @AppStorage(PreferenceKey.hapticsEnabled) private var hapticsEnabled = true

    var body: some View {
        List {
            Section {
                ForEach(AppLanguage.allCases) { language in
                    Button {
                        guard language != selection else { return }
                        selection = language
                        AppLanguage.select(language)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                if language == .system {
                                    Text("System Language")
                                        .foregroundStyle(Theme.Colors.textPrimary)
                                    Text(AppLanguage.system.resolved.nativeName)
                                        .font(Theme.Fonts.caption)
                                        .foregroundStyle(Theme.Colors.textSecondary)
                                } else {
                                    Text(verbatim: language.nativeName)
                                        .foregroundStyle(Theme.Colors.textPrimary)
                                }
                            }
                            Spacer()
                            Text(verbatim: language.flag)
                                .font(.title2)
                                .accessibilityHidden(true)
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.Colors.ember)
                                .opacity(language == selection ? 1 : 0) // keeps the flags lined up
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(language == selection ? .isSelected : [])
                }
            } footer: {
                Text("Some system screens, like the file picker, change language the next time you open the app.")
            }
        }
        .scrollContentBackground(.hidden)
        .background { AppBackground(style: .pattern) }
        .navigationTitle("Language")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: selection) { _, _ in hapticsEnabled }
    }
}

/// Live miniature of the gamepad so opacity and size changes are visible right away.
private struct ControlsPreview: View {
    let opacity: Double
    let scale: CGFloat

    var body: some View {
        ZStack {
            Image(.coverForest)
                .interpolation(.none)
                .resizable()
                .scaledToFill()
                .frame(height: 120)
                .clipped()
            HStack {
                Image(systemName: "dpad.fill")
                    .font(.system(size: 44))
                Spacer()
                HStack(spacing: 10) {
                    Circle().frame(width: 34, height: 34).overlay(Text("B").font(.headline.weight(.heavy)).foregroundStyle(Theme.Colors.background)).offset(y: 12)
                    Circle().frame(width: 34, height: 34).overlay(Text("A").font(.headline.weight(.heavy)).foregroundStyle(Theme.Colors.background))
                }
            }
            .foregroundStyle(Theme.Colors.textPrimary)
            .scaleEffect(scale)
            .padding(.horizontal, 36)
            .opacity(opacity)
        }
        .frame(height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}

/// Shows a bundled license text file (Resources/Licenses).
struct LicenseTextView: View {
    let title: String
    let resource: String

    private var text: String {
        Bundle.main.url(forResource: resource, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Theme.Colors.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .background(Theme.Colors.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Third-party code compiled into the app. Keep in sync with THIRD_PARTY_NOTICES.md.
struct Acknowledgement: Identifiable {
    let name: String
    let license: String
    let licenseResource: String
    var id: String { name }

    static var all: [Acknowledgement] {
        let base = [
            Acknowledgement(name: "stb_vorbis", license: "MIT", licenseResource: "License-stb_vorbis"),
            Acknowledgement(name: "Pixelify Sans (font)", license: "SIL OFL 1.1", licenseResource: "License-PixelifySans"),
        ]
        return MKXPIsAvailable() ? base + rgssRuntime : base
    }

    /// The RPG Maker XP / VX / VX Ace runtime and what it bundles (ThirdParty/).
    private static let rgssRuntime = [
        Acknowledgement(name: "mkxp-z", license: "GPL-2.0-or-later", licenseResource: "License-mkxp-z"),
        Acknowledgement(name: "Ruby", license: "Ruby / BSD-2-Clause", licenseResource: "License-Ruby"),
        Acknowledgement(name: "SDL", license: "zlib", licenseResource: "License-SDL2"),
        Acknowledgement(name: "SDL_image", license: "zlib", licenseResource: "License-SDL_image"),
        Acknowledgement(name: "SDL_sound", license: "zlib", licenseResource: "License-SDL_sound"),
        Acknowledgement(name: "SDL_ttf", license: "zlib", licenseResource: "License-SDL_ttf"),
        Acknowledgement(name: "OpenAL Soft", license: "LGPL-2.0-or-later", licenseResource: "License-OpenAL-Soft"),
        Acknowledgement(name: "FluidSynth", license: "LGPL-2.1-or-later", licenseResource: "License-FluidSynth"),
        Acknowledgement(name: "PhysicsFS", license: "zlib", licenseResource: "License-PhysFS"),
        Acknowledgement(name: "pixman", license: "MIT", licenseResource: "License-pixman"),
        Acknowledgement(name: "FreeType", license: "FreeType License", licenseResource: "License-FreeType"),
        Acknowledgement(name: "libpng", license: "libpng License", licenseResource: "License-libpng"),
        Acknowledgement(name: "uchardet", license: "MPL-1.1 / GPL / LGPL", licenseResource: "License-uchardet"),
        Acknowledgement(name: "Ogg, Vorbis, Theora", license: "BSD-3-Clause", licenseResource: "License-Xiph"),
        Acknowledgement(name: "EasyRPG Player", license: "GPL-3.0-or-later", licenseResource: "License-EasyRPG-Player"),
        Acknowledgement(name: "liblcf", license: "MIT", licenseResource: "License-liblcf"),
        Acknowledgement(name: "{fmt}", license: "MIT", licenseResource: "License-fmt"),
        Acknowledgement(name: "mpg123", license: "LGPL-2.1", licenseResource: "License-mpg123"),
        Acknowledgement(name: "libsamplerate", license: "BSD-2-Clause", licenseResource: "License-libsamplerate"),
        Acknowledgement(name: "inih", license: "BSD-3-Clause", licenseResource: "License-inih"),
        Acknowledgement(name: "libarchive", license: "BSD-2-Clause", licenseResource: "License-libarchive"),
        Acknowledgement(name: "XZ Utils (liblzma)", license: "0BSD", licenseResource: "License-XZ"),
        Acknowledgement(name: "Liberation Sans", license: "SIL OFL 1.1", licenseResource: "License-Liberation"),
        Acknowledgement(name: "WenQuanYi Micro Hei", license: "Apache-2.0", licenseResource: "License-WenQuanYi"),
        Acknowledgement(name: "GeneralUser GS (MIDI sounds)", license: "GeneralUser GS License", licenseResource: "License-GeneralUser-GS"),
    ]
}

enum AppInfo {
    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ""
    }

    static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    static let supportEmail = "support@solidstudiogame.com"

    /// A new message to support, ending with the details every report needs (the sender sees and can edit them).
    static var supportMailURL: URL {
        let system = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        let details = ["\(name) \(version)", "\(system) · \(deviceModel)", "Language: \(AppLanguage.current.resolved.rawValue)"]
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = supportEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: "[\(name)] \(L("Report a Problem"))"),
            URLQueryItem(name: "body", value: "\r\n\r\n\r\n—\r\n" + details.joined(separator: "\r\n")),
        ]
        return components.url ?? URL(string: "mailto:\(supportEmail)")!
    }

    /// Hardware identifier such as "iPhone12,1", which tells models apart where the marketing name doesn't.
    private static var deviceModel: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static let privacyPolicyURL = URL(string: "https://solidstudiogame.com/privacy")!
    static let termsURL = URL(string: "https://solidstudiogame.com/terms")!
}

#Preview {
    SettingsView()
        .environment(AppDependencies.preview)
}
