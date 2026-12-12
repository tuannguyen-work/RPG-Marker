//
//  GamePatcher.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation
import os

/// Copies a patch (a translation, a fix, a newer version of the game) over an imported game, the
/// way its files would be dropped into the game's folder on a computer. Saves live elsewhere and
/// are not touched.
nonisolated enum GamePatcher {
    enum PatchError: LocalizedError, Equatable {
        /// Nothing in the patch lines up with the game's folders.
        case doesNotMatch

        var errorDescription: String? {
            L("These files don't match this game. A patch has the same folders as the game, such as data, img or Graphics.")
        }
    }

    struct Outcome: Equatable, Sendable {
        var replaced = 0
        var added = 0
        /// Lines of a translation table found in the patch (ManualTransFile.json).
        var translationLines: Int?
    }

    /// Extracts `group` and merges it into `game`. `progress` receives 0...1 while extracting.
    static func apply(_ group: ArchiveVolumes.Group, password: String?, to game: GameProject, directories: AppDirectories,
                      progress: @escaping @Sendable (Double) -> Void) throws -> Outcome {
        let accessed = group.volumes.filter { $0.startAccessingSecurityScopedResource() }
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }
        let gameDirectory = directories.gameDirectory(for: game.id)
        let contentRoot = directories.contentRoot(for: game)

        // A single loose file: a translation table, or a replacement for the file with that name.
        let source = group.first
        let isDirectory = (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if group.volumes.count == 1, !isDirectory, let outcome = try applyLooseFile(source, to: game, directories: directories) {
            progress(1)
            return outcome
        }

        try FileManager.default.createDirectory(at: directories.staging, withIntermediateDirectories: true)
        let staging = directories.staging.appending(path: "patch-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try ArchiveUnpacker.unpack(group, password: password, into: staging, progress: progress)

        var outcome = Outcome()
        // A translation table may come alone or next to other patch files.
        if let table = findFile(named: TranslationTable.fileName, in: staging, maxDepth: 3),
           let lines = try? TranslationTable.install(from: table, for: game, directories: directories) {
            outcome.translationLines = lines
            try? FileManager.default.removeItem(at: table)
        }

        guard let match = bestMatch(patch: staging, gameDirectory: gameDirectory, contentRoot: contentRoot) else {
            if outcome.translationLines != nil { return outcome }
            throw PatchError.doesNotMatch
        }
        try merge(match.patchRoot, into: match.anchor, outcome: &outcome)
        Logger.data.info("Patched \(game.name, privacy: .public): \(outcome.replaced) replaced, \(outcome.added) added")
        return outcome
    }

    // MARK: - Loose files

    private static func applyLooseFile(_ file: URL, to game: GameProject, directories: AppDirectories) throws -> Outcome? {
        let name = file.lastPathComponent.lowercased()
        let gameDirectory = directories.gameDirectory(for: game.id)
        if file.pathExtension.lowercased() == "json" {
            let existing = findFile(named: name, in: gameDirectory, maxDepth: 6)
            // A JSON file the game doesn't have is a translation table, when it reads as one.
            if existing == nil || name == TranslationTable.fileName.lowercased(),
               let lines = try? TranslationTable.install(from: file, for: game, directories: directories) {
                return Outcome(translationLines: lines)
            }
        }
        // Archives go through the extractor; anything else replaces the game's file of that name.
        let archiveEndings: Set<String> = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "xz", "iso", "lzh", "lha", "cab", "exe"]
        guard !archiveEndings.contains(file.pathExtension.lowercased()), !looksLikeArchivePart(name),
              let existing = findFile(named: name, in: gameDirectory, maxDepth: 6) else { return nil }
        _ = try FileManager.default.replaceItemAt(existing, withItemAt: try temporaryCopy(of: file))
        return Outcome(replaced: 1)
    }

    private static func looksLikeArchivePart(_ name: String) -> Bool {
        let ending = (name as NSString).pathExtension
        return ending.count >= 2 && ending.allSatisfy(\.isNumber) || (ending.count == 3 && ending.hasPrefix("r") && Int(ending.dropFirst()) != nil)
    }

    private static func temporaryCopy(of file: URL) throws -> URL {
        let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "-" + file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }

    // MARK: - Matching the patch to the game

    /// The folder inside the patch and the folder of the game it lines up with: the pair sharing the
    /// most entry names. The game is tried at its content root and at each folder above it, because
    /// a patch for "www/data/…" is made for the folder that holds "www".
    private static func bestMatch(patch: URL, gameDirectory: URL, contentRoot: URL) -> (patchRoot: URL, anchor: URL)? {
        var anchors: [URL] = []
        var anchor = contentRoot.standardizedFileURL
        let top = gameDirectory.standardizedFileURL
        while anchor.path.hasPrefix(top.path) {
            anchors.append(anchor)
            if anchor.path == top.path { break }
            anchor = anchor.deletingLastPathComponent().standardizedFileURL
        }
        let anchorEntries = anchors.map { ($0, entries(of: $0)) }

        var best: (score: Int, depth: Int, anchorIndex: Int, patchRoot: URL, anchor: URL)?
        var queue: [(url: URL, depth: Int)] = [(patch, 0)]
        while !queue.isEmpty {
            let (folder, depth) = queue.removeFirst()
            let children = entries(of: folder)
            for (index, (anchor, existing)) in anchorEntries.enumerated() {
                let score = children.reduce(0) { $0 + (existing[$1.key]?.isDirectory == $1.value.isDirectory ? 1 : 0) }
                guard score > 0 else { continue }
                // More shared names wins; then the shallower patch folder; then the folder closest to the game's files.
                if best == nil || (score, -depth, -index) > (best!.score, -best!.depth, -best!.anchorIndex) {
                    best = (score, depth, index, folder, anchor)
                }
            }
            if depth < 4 {
                for child in children.values where child.isDirectory && child.url.lastPathComponent != "__MACOSX" {
                    queue.append((child.url, depth + 1))
                }
            }
        }
        return best.map { ($0.patchRoot, $0.anchor) }
    }

    /// Lower-cased name → (url, is a folder) of a folder's visible children.
    private static func entries(of folder: URL) -> [String: (url: URL, isDirectory: Bool)] {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        var result: [String: (url: URL, isDirectory: Bool)] = [:]
        for child in children {
            let isDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            result[child.lastPathComponent.lowercased()] = (child, isDirectory)
        }
        return result
    }

    private static func findFile(named name: String, in folder: URL, maxDepth: Int) -> URL? {
        let wanted = name.lowercased()
        var queue: [(url: URL, depth: Int)] = [(folder, 0)]
        while !queue.isEmpty {
            let (current, depth) = queue.removeFirst()
            let children = entries(of: current)
            if let hit = children[wanted], !hit.isDirectory { return hit.url }
            if depth < maxDepth {
                for child in children.values.sorted(by: { $0.url.path < $1.url.path }) where child.isDirectory {
                    queue.append((child.url, depth + 1))
                }
            }
        }
        return nil
    }

    // MARK: - Merging

    /// Copies everything below `source` into `destination`. Names are matched without regard to
    /// case, as on Windows: "Data/Map001.json" replaces "data/Map001.json" instead of sitting next to it.
    private static func merge(_ source: URL, into destination: URL, outcome: inout Outcome) throws {
        let fileManager = FileManager.default
        let existing = entries(of: destination)
        for (name, child) in entries(of: source) {
            let target = existing[name]
            if child.isDirectory {
                if let target, target.isDirectory {
                    try merge(child.url, into: target.url, outcome: &outcome)
                } else {
                    if let target { try fileManager.removeItem(at: target.url) }
                    let folder = destination.appending(path: child.url.lastPathComponent, directoryHint: .isDirectory)
                    try fileManager.moveItem(at: child.url, to: folder)
                    outcome.added += fileCount(in: folder)
                }
            } else if let target {
                try fileManager.removeItem(at: target.url)
                // Keep the game's spelling of the name: its scripts may ask for exactly that.
                let name = target.isDirectory ? child.url.lastPathComponent : target.url.lastPathComponent
                try fileManager.moveItem(at: child.url, to: destination.appending(path: name, directoryHint: .notDirectory))
                outcome.replaced += 1
            } else {
                try fileManager.moveItem(at: child.url, to: destination.appending(path: child.url.lastPathComponent, directoryHint: .notDirectory))
                outcome.added += 1
            }
        }
    }

    private static func fileCount(in folder: URL) -> Int {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return 0 }
        return enumerator.reduce(0) { $0 + (((try? ($1 as? URL)?.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false) ? 1 : 0) }
    }
}
