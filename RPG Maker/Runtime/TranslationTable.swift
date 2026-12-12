//
//  TranslationTable.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation

/// A game's table of original → translated text, in the format MTool exports
/// (ManualTransFile.json: one JSON object whose keys are the game's lines and whose values are
/// their translations). The runtimes swap the text as the game draws it; no game file changes.
nonisolated enum TranslationTable {
    static let fileName = "ManualTransFile.json"

    enum TableError: LocalizedError {
        case notATable

        var errorDescription: String? {
            L("This file isn't a translation table. It should be a ManualTransFile.json made with MTool.")
        }
    }

    /// The table added through the app, kept outside the game's files.
    static func installedFile(for game: GameProject, directories: AppDirectories) -> URL {
        directories.translations.appending(path: game.id.uuidString + ".json", directoryHint: .notDirectory)
    }

    /// The table in use: the one added through the app, otherwise a ManualTransFile.json that came
    /// with the game (in its folder or the one above, where MTool writes it).
    static func activeFile(for game: GameProject, directories: AppDirectories) -> URL? {
        let installed = installedFile(for: game, directories: directories)
        if FileManager.default.fileExists(atPath: installed.path) { return installed }
        let contentRoot = directories.contentRoot(for: game)
        let gameDirectory = directories.gameDirectory(for: game.id).standardizedFileURL
        var folder = contentRoot.standardizedFileURL
        while folder.path.hasPrefix(gameDirectory.path) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            if let name = names.first(where: { $0.lowercased() == fileName.lowercased() }) {
                return folder.appending(path: name, directoryHint: .notDirectory)
            }
            if folder.path == gameDirectory.path { break }
            folder = folder.deletingLastPathComponent().standardizedFileURL
        }
        return nil
    }

    /// Checks that `file` is a table and stores it for `game`. Returns its number of lines.
    @discardableResult
    static func install(from file: URL, for game: GameProject, directories: AppDirectories) throws -> Int {
        let isAccessing = file.startAccessingSecurityScopedResource()
        defer { if isAccessing { file.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: file)
        let table = try parse(data)
        try FileManager.default.createDirectory(at: directories.translations, withIntermediateDirectories: true)
        try data.write(to: installedFile(for: game, directories: directories), options: .atomic)
        return table.count
    }

    static func remove(for game: GameProject, directories: AppDirectories) {
        try? FileManager.default.removeItem(at: installedFile(for: game, directories: directories))
        try? FileManager.default.removeItem(at: rubyFile(for: game))
    }

    /// Everything kept about a game's translation, when the game is deleted: its table and what
    /// live translation learned.
    static func removeAll(for game: GameProject, directories: AppDirectories) {
        remove(for: game, directories: directories)
        let files = (try? FileManager.default.contentsOfDirectory(at: directories.translations, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(game.id.uuidString + ".live.") {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The lines of the table in use; empty when the game has none.
    static func load(for game: GameProject, directories: AppDirectories) -> [String: String] {
        guard let file = activeFile(for: game, directories: directories), let data = try? Data(contentsOf: file) else { return [:] }
        return (try? parse(data)) ?? [:]
    }

    /// Keeps the entries that translate something: string → different, non-empty string.
    static func parse(_ data: Data) throws -> [String: String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw TableError.notATable }
        var table: [String: String] = [:]
        table.reserveCapacity(object.count)
        for (key, value) in object {
            guard let value = value as? String, !key.isEmpty, !value.isEmpty, value != key else { continue }
            table[key.replacingOccurrences(of: "\r", with: "")] = value.replacingOccurrences(of: "\r", with: "")
        }
        guard !table.isEmpty else { throw TableError.notATable }
        return table
    }

    // MARK: - For the XP/VX/VX Ace runtime

    private static func rubyFile(for game: GameProject) -> URL {
        URL.cachesDirectory.appending(path: "Translations", directoryHint: .isDirectory)
            .appending(path: game.id.uuidString + ".txt", directoryHint: .notDirectory)
    }

    /// The table as the Ruby side reads it: original and translation on alternating lines, with
    /// "\n" and "\\" escaped. `extra` (what live translation learned) is added to the game's own
    /// table, which wins. Nil when there is nothing to write.
    static func rubyTable(for game: GameProject, directories: AppDirectories, extra: [String: String] = [:]) -> URL? {
        var table = extra
        table.merge(load(for: game, directories: directories)) { _, own in own }
        guard !table.isEmpty else { return nil }
        let output = rubyFile(for: game)
        var lines: [String] = []
        lines.reserveCapacity(table.count * 2)
        for (original, translation) in table {
            lines.append(rubyEscaped(original))
            lines.append(rubyEscaped(translation))
        }
        do {
            try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(lines.joined(separator: "\n").utf8).write(to: output, options: .atomic)
            return output
        } catch {
            return nil
        }
    }

    private static func rubyEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\n", with: "\\n")
    }

    /// `text` as a Ruby double-quoted string literal, for scripts sent to the running game.
    static func rubyLiteral(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "#": result += "\\#"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 { result += String(format: "\\x%02X", scalar.value) } else { result.unicodeScalars.append(scalar) }
            }
        }
        return result + "\""
    }

    // MARK: - For the MV/MZ runtime

    /// The table as a JavaScript object literal for the page's bridge script.
    static func javaScriptLiteral(_ table: [String: String]) -> String {
        guard !table.isEmpty, let data = try? JSONSerialization.data(withJSONObject: table) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
