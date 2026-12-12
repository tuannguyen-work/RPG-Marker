//
//  LiveTranslator.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation
import Observation
import os

/// Translates a game's text while it is played. The runtime reports each piece of text it draws
/// that has no translation yet; the translation is shown as a caption over the game as soon as it
/// is ready, and remembered, so the next time the game draws that text it is already translated
/// in place.
@MainActor
@Observable
final class LiveTranslator {
    struct Caption: Equatable, Identifiable {
        let id = UUID()
        let text: String
        var isError = false
    }

    /// The translation of the message on screen (or why there is none).
    private(set) var caption: Caption?
    /// Text the game can draw translated from now on: as the game has it → laid out to fit.
    @ObservationIgnored var onTranslations: (([String: String]) -> Void)?

    @ObservationIgnored private let engine: any TextTranslating
    @ObservationIgnored private let source: String?
    @ObservationIgnored private let target: String
    @ObservationIgnored private let store: LiveTranslationStore
    @ObservationIgnored private var pending: [(raw: String, plain: String, isMessage: Bool)] = []
    @ObservationIgnored private var requested = Set<String>()
    @ObservationIgnored private var batch: Task<Void, Never>?
    @ObservationIgnored private var latestMessage: String?
    @ObservationIgnored private var pausedUntil = ContinuousClock.now

    init(game: GameProject, directories: AppDirectories, engine: any TextTranslating) {
        self.engine = engine
        source = TranslationSettings.sourceLanguage(for: game.id)
        target = TranslationSettings.targetLanguage
        store = LiveTranslationStore(game: game, directories: directories, target: target)
    }

    /// What earlier sessions translated, for the runtime's table at launch.
    var knownTranslations: [String: String] { store.table }

    /// The runtime drew `raw` untranslated. `converted` is the same text with its control codes
    /// resolved (names, numbers), when the engine could give it. `isMessage`: a dialogue window.
    func received(raw: String, converted: String?, isMessage: Bool) {
        let key = raw.replacingOccurrences(of: "\\n+$", with: "", options: .regularExpression)
        let plain = Self.plainText(converted ?? key)
        guard plain.count > 1, plain.rangeOfCharacter(from: .letters) != nil else { return }
        if isMessage { latestMessage = plain }

        if let known = store.translations[plain] {
            deliver(raw: key, plain: plain, translation: known, isMessage: isMessage)
            return
        }
        guard requested.insert(plain).inserted else { return }
        pending.append((key, plain, isMessage))
        if batch == nil {
            batch = Task { [weak self] in
                // Lines drawn in the same moment (a menu, a page of text) go out together.
                try? await Task.sleep(for: .milliseconds(150))
                await self?.sendBatches()
            }
        }
    }

    func captionExpired(_ id: UUID) {
        if caption?.id == id { caption = nil }
    }

    /// Writes what this session learned to disk.
    func finish() {
        batch?.cancel()
        store.save()
    }

    // MARK: - Translating

    private func sendBatches() async {
        while !pending.isEmpty, !Task.isCancelled {
            if ContinuousClock.now < pausedUntil {
                try? await Task.sleep(until: pausedUntil, clock: .continuous)
            }
            let items = Array(pending.prefix(24))
            pending.removeFirst(items.count)
            do {
                let translations = try await engine.translate(items.map(\.plain), from: source, to: target)
                for (item, translation) in zip(items, translations) {
                    let cleaned = translation.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleaned.isEmpty else { continue }
                    store.translations[item.plain] = cleaned
                    deliver(raw: item.raw, plain: item.plain, translation: cleaned, isMessage: item.isMessage)
                }
            } catch {
                Logger.runtime.error("Translation failed: \(error.localizedDescription, privacy: .public)")
                items.forEach { requested.remove($0.plain) }
                caption = Caption(text: error.localizedDescription, isError: true)
                // Don't hammer a service that is failing (no network, a wrong key, a missing language).
                pausedUntil = ContinuousClock.now + .seconds(8)
                pending.removeAll()
            }
        }
        batch = nil
        store.saveSoon()
    }

    private func deliver(raw: String, plain: String, translation: String, isMessage: Bool) {
        guard translation != plain else { return }
        if isMessage, latestMessage == plain {
            caption = Caption(text: translation)
        }
        // In place from now on, when the text has no part that changes between showings (a
        // variable, a name the player chose) and the translation fits where the original was.
        if !Self.hasChangingParts(raw), let laidOut = Self.layOut(translation, like: raw) {
            if store.table[raw] != laidOut {
                store.table[raw] = laidOut
                onTranslations?([raw: laidOut])
            }
        }
    }

    // MARK: - Text

    /// Without RPG Maker's control codes (colors, pauses, icons), as one line of prose.
    static func plainText(_ text: String) -> String {
        var result = text
        // Codes the engine already resolved start with ESC; in raw text they start with a backslash.
        for pattern in ["\u{1B}[A-Za-z]+(\\[[^\\]]*\\])?", "\u{1B}[.|!><^${}\\\\]",
                        "\\\\[A-Za-z]+\\[[^\\]]*\\]", "\\\\[A-Za-z.|!><^${}\\\\]"] {
            result = result.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        let lines = result.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.joined(separator: isMostlyWide(result) ? "" : " ")
    }

    /// \V[n] (a variable), \N[n] and \P[n] (names), \G (the currency) change from one showing to the next.
    static func hasChangingParts(_ raw: String) -> Bool {
        raw.range(of: "\\\\[VvNnPp]\\[|\\\\[Gg](?![A-Za-z])", options: .regularExpression) != nil
    }

    /// `translation` broken into lines no wider than the original's, or nil when it would need
    /// more lines than a message window shows.
    static func layOut(_ translation: String, like raw: String) -> String? {
        let originalLines = raw.split(separator: "\n", omittingEmptySubsequences: false)
        guard originalLines.count > 1 else { return translation }
        let width = max(originalLines.map { displayWidth(plainText(String($0))) }.max() ?? 0, 28)
        var lines: [String] = []
        var current = ""
        for word in words(of: translation) {
            let candidate = current.isEmpty ? word : current + (needsSpace(current, word) ? " " : "") + word
            if displayWidth(candidate) <= width || current.isEmpty {
                current = candidate
            } else {
                lines.append(current)
                current = word
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines.count <= max(originalLines.count, 4) ? lines.joined(separator: "\n") : nil
    }

    private static func isWide(_ scalar: Unicode.Scalar) -> Bool {
        (0x1100...0x115F).contains(scalar.value) || (0x2E80...0xA4CF).contains(scalar.value)
            || (0xAC00...0xD7A3).contains(scalar.value) || (0xF900...0xFAFF).contains(scalar.value)
            || (0xFF00...0xFF60).contains(scalar.value)
    }

    private static func isMostlyWide(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        return !letters.isEmpty && letters.filter(isWide).count * 2 > letters.count
    }

    /// Columns the text takes in a monospaced grid: two for Chinese, Japanese and Korean characters.
    private static func displayWidth(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + (isWide($1) ? 2 : 1) }
    }

    /// Words, with each wide character as its own word (those scripts break anywhere).
    private static func words(of text: String) -> [String] {
        var result: [String] = []
        for part in text.split(whereSeparator: \.isWhitespace) {
            var current = ""
            for character in part {
                if character.unicodeScalars.contains(where: isWide) {
                    if !current.isEmpty { result.append(current); current = "" }
                    result.append(String(character))
                } else {
                    current.append(character)
                }
            }
            if !current.isEmpty { result.append(current) }
        }
        return result
    }

    private static func needsSpace(_ left: String, _ right: String) -> Bool {
        guard let last = left.unicodeScalars.last, let first = right.unicodeScalars.first else { return false }
        return !(isWide(last) && isWide(first))
    }
}

/// What live translation has learned about a game, kept between sessions (one file per language).
@MainActor
final class LiveTranslationStore {
    nonisolated private struct Contents: Codable {
        var translations: [String: String] = [:]
        var table: [String: String] = [:]
    }

    /// Plain text → its translation: everything translated so far.
    var translations: [String: String]
    /// Text as the game has it → translation laid out to fit, for the runtime's table.
    var table: [String: String]
    private let file: URL
    private var pendingSave: Task<Void, Never>?

    init(game: GameProject, directories: AppDirectories, target: String) {
        file = Self.file(for: game, directories: directories, target: target)
        let contents = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Contents.self, from: $0) } ?? Contents()
        translations = contents.translations
        table = contents.table
    }

    nonisolated static func file(for game: GameProject, directories: AppDirectories, target: String) -> URL {
        directories.translations.appending(path: "\(game.id.uuidString).live.\(target).json", directoryHint: .notDirectory)
    }

    /// The table part alone, for a runtime that is starting (any thread).
    nonisolated static func table(for game: GameProject, directories: AppDirectories, target: String) -> [String: String] {
        guard let data = try? Data(contentsOf: file(for: game, directories: directories, target: target)),
              let contents = try? JSONDecoder().decode(Contents.self, from: data) else { return [:] }
        return contents.table
    }

    func save() {
        pendingSave?.cancel()
        guard !translations.isEmpty else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Contents(translations: translations, table: table)).write(to: file, options: .atomic)
    }

    func saveSoon() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }
}

/// Builds the translator for a game whose live translation is on.
@MainActor
enum LiveTranslation {
    /// The broker to attach to a view when Apple's on-device translation is used (it needs a
    /// session that only a view can open).
    struct Setup {
        let translator: LiveTranslator
        let onDevice: AnyObject?
    }

    static func setup(for game: GameProject, directories: AppDirectories) -> Setup? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        // `-mockTranslation`: mark lines instead of translating them. `-claudeEndpoint <url>`: send
        // Claude's requests to a local test server.
        if arguments.contains("-mockTranslation") {
            return Setup(translator: LiveTranslator(game: game, directories: directories, engine: MockTranslator()), onDevice: nil)
        }
        if let index = arguments.firstIndex(of: "-claudeEndpoint"), arguments.indices.contains(index + 1),
           let url = URL(string: arguments[index + 1]) {
            let engine = ClaudeTranslator(apiKey: "test-key", model: TranslationSettings.claudeModel, endpoint: url)
            return Setup(translator: LiveTranslator(game: game, directories: directories, engine: engine), onDevice: nil)
        }
        #endif
        guard TranslationSettings.isEnabled(for: game.id) else { return nil }
        switch TranslationSettings.engine {
        case .claude:
            let engine = ClaudeTranslator(apiKey: TranslationSettings.claudeAPIKey, model: TranslationSettings.claudeModel)
            return Setup(translator: LiveTranslator(game: game, directories: directories, engine: engine), onDevice: nil)
        case .onDevice:
            if #available(iOS 18.0, *) {
                let broker = OnDeviceTranslationBroker(source: TranslationSettings.sourceLanguage(for: game.id),
                                                       target: TranslationSettings.targetLanguage)
                return Setup(translator: LiveTranslator(game: game, directories: directories, engine: broker), onDevice: broker)
            }
            return Setup(translator: LiveTranslator(game: game, directories: directories, engine: UnavailableTranslator()), onDevice: nil)
        }
    }
}

nonisolated struct UnavailableTranslator: TextTranslating {
    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        throw TranslationFailure.notAvailable
    }
}
