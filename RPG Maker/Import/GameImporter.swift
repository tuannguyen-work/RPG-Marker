//
//  GameImporter.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation
import os

/// Copies or extracts a user-picked game into app storage, detects its engine and adds it to the library.
actor GameImporter {
    enum ImportError: LocalizedError, Equatable {
        case unsupportedFile
        /// An encrypted ZIP: ask for its password and import again.
        case passwordRequired
        case wrongPassword
        case encryptedArchiveNotSupported
        case damagedArchive
        /// A split archive that couldn't be read through: parts are missing or damaged.
        case missingParts
        case noGameFound
        case missingImages

        var errorDescription: String? {
            switch self {
            case .unsupportedFile:
                L("This file type isn't supported. Import a ZIP, 7z or RAR file, or a folder.")
            case .passwordRequired:
                L("This archive is protected with a password.")
            case .wrongPassword:
                L("That password didn't work. Check it and try again.")
            case .encryptedArchiveNotSupported:
                L("Password-protected 7z and RAR archives aren't supported yet. Extract the archive with another app first, then import the folder.")
            case .damagedArchive:
                L("The archive seems to be damaged or incomplete.")
            case .missingParts:
                L("This archive comes in several parts, and some are missing or damaged. Select all of its parts together when importing.")
            case .noGameFound:
                L("No RPG Maker game was found in this file.")
            case .missingImages:
                L("This game is missing its image files. It may be the game's source code rather than a playable build; download the full release instead.")
            }
        }
    }

    private let directories: AppDirectories
    private let repository: any ProjectRepository
    private var attemptedCovers = Set<GameProject.ID>()

    init(directories: AppDirectories, repository: any ProjectRepository) {
        self.directories = directories
        self.repository = repository
    }

    /// Imports an archive or a folder. `progress` receives 0...1 while extracting.
    func importGame(from source: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> GameProject {
        try await importGame(from: ArchiveVolumes.group(around: source), password: nil, progress: progress)
    }

    /// Imports an archive (all of its parts when it is split) or a folder.
    func importGame(from group: ArchiveVolumes.Group, password: String?,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> GameProject {
        let source = group.first
        let accessed = group.volumes.filter { $0.startAccessingSecurityScopedResource() }
        var awaitsPassword = false
        defer {
            accessed.forEach { $0.stopAccessingSecurityScopedResource() }
            // When a file is shared as a copy, iOS puts it in Documents/Inbox; it's no longer needed,
            // unless the next attempt (with a password) reads it again.
            if !awaitsPassword { Self.removeInboxCopies(of: group) }
        }

        try directories.prepare()
        let id = UUID()
        let staging = directories.staging.appending(path: id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        do {
            try ArchiveUnpacker.unpack(group, password: password, into: staging, progress: progress)
        } catch let error as ImportError where error == .passwordRequired || error == .wrongPassword {
            awaitsPassword = true
            throw error
        }

        let detection: EngineDetector.Detection
        do {
            detection = try EngineDetector.detect(in: staging)
        } catch {
            throw ImportError.noGameFound
        }

        // Only MV/MZ keep their UI images in img/system. XP/VX/VX Ace games (e.g. Pokémon Essentials
        // fan games) use Graphics/ or pack everything into Game.rgssad, so this check must not apply.
        if detection.engine.usesWebRuntime, !Self.hasSystemImages(in: detection.root) {
            throw ImportError.missingImages
        }

        // Resolve while staging still exists: symlinks (/var → /private/var) only resolve for existing paths.
        let contentPath = Self.relativePath(of: detection.root, in: staging)
        let gameDirectory = directories.gameDirectory(for: id)
        try FileManager.default.moveItem(at: staging, to: gameDirectory)

        let game = GameProject(
            id: id,
            name: Self.name(title: detection.title, contentPath: contentPath, source: source),
            engine: detection.engine,
            contentPath: contentPath
        )
        CoverExtractor.writeCover(for: game.engine, contentRoot: directories.contentRoot(for: game), to: directories.coverFile(for: id))
        do {
            try await repository.save(game)
        } catch {
            try? FileManager.default.removeItem(at: gameDirectory)
            try? FileManager.default.removeItem(at: directories.coverFile(for: id))
            throw error
        }
        Logger.data.info("Imported \(game.engine.displayName, privacy: .public) game at \(game.contentPath, privacy: .public)")
        return game
    }

    func deleteGame(_ game: GameProject) async throws {
        try? FileManager.default.removeItem(at: directories.gameDirectory(for: game.id))
        try? FileManager.default.removeItem(at: directories.coverFile(for: game.id))
        try? FileManager.default.removeItem(at: directories.saveDirectory(for: game.id))
        TranslationTable.removeAll(for: game, directories: directories)
        SaveSnapshots(game: game, directories: directories).deleteAll()
        try await repository.delete(id: game.id)
    }

    /// Creates covers for games imported before covers existed. Games without usable artwork are
    /// retried at most once per launch.
    func addMissingCovers(for games: [GameProject]) {
        for game in games where !attemptedCovers.contains(game.id) {
            attemptedCovers.insert(game.id)
            let cover = directories.coverFile(for: game.id)
            guard !FileManager.default.fileExists(atPath: cover.path) else { continue }
            CoverExtractor.writeCover(for: game.engine, contentRoot: directories.contentRoot(for: game), to: cover)
        }
    }

    /// Call when the user gives up on an archive that asked for a password.
    nonisolated static func removeInboxCopies(of group: ArchiveVolumes.Group) {
        for volume in group.volumes where isInboxCopy(volume) { try? FileManager.default.removeItem(at: volume) }
    }

    /// The game's own title, unless it is what the editor fills in for a new project ("Project",
    /// "Untitled"); then the name of its folder inside the archive, or of the archive.
    private static func name(title: String?, contentPath: String, source: URL) -> String {
        let placeholders: Set<String> = ["project", "project1", "untitled", "untitled game", "new project", "game"]
        if let title, !placeholders.contains(title.trimmingCharacters(in: .whitespaces).lowercased()) { return title }
        // "My Game/www" → "My Game"; a game at the top of the archive has no folder of its own.
        let folders = contentPath.split(separator: "/").filter { $0.lowercased() != "www" }
        return folders.last.map(String.init) ?? displayName(of: source)
    }

    /// "My Game.part1.rar" and "My Game.7z.001" are called "My Game".
    static func displayName(of source: URL) -> String {
        var name = source.lastPathComponent
        let suffixes = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "xz", "iso", "lzh", "lha", "cab", "exe"]
        while true {
            let ext = (name as NSString).pathExtension.lowercased()
            let isPart = ext.hasPrefix("part") && Int(ext.dropFirst(4)) != nil
            let isNumbered = ext.count >= 2 && ext.allSatisfy(\.isNumber)
            let isOldRarPart = ext.count == 3 && ext.hasPrefix("r") && Int(ext.dropFirst()) != nil
            guard suffixes.contains(ext) || isPart || isNumbered || isOldRarPart else { break }
            name = (name as NSString).deletingPathExtension
        }
        return name.isEmpty ? source.lastPathComponent : name
    }

    /// MV/MZ can't draw a single window without img/system (plain or encrypted files).
    private static func hasSystemImages(in root: URL) -> Bool {
        guard let system = CaseInsensitiveResolver(root: root).resolve("img/system") else { return false }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: system.path)) ?? []
        return files.contains { $0.lowercased().hasPrefix("window.") }
    }

    private static func isInboxCopy(_ url: URL) -> Bool {
        let inbox = URL.documentsDirectory.appending(path: "Inbox").resolvingSymlinksInPath().path + "/"
        return url.resolvingSymlinksInPath().path.hasPrefix(inbox)
    }

    private static func relativePath(of url: URL, in base: URL) -> String {
        let components = url.resolvingSymlinksInPath().pathComponents
        let baseComponents = base.resolvingSymlinksInPath().pathComponents
        return components.dropFirst(baseComponents.count).joined(separator: "/")
    }
}

/// Copies a picked folder, or extracts a picked archive (all of its parts), into a folder.
nonisolated enum ArchiveUnpacker {
    static func unpack(_ group: ArchiveVolumes.Group, password: String?, into staging: URL,
                        progress: @escaping @Sendable (Double) -> Void) throws {
        let source = group.first
        let isDirectory = (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDirectory {
            try coordinatedRead([source]) { urls in
                try FileManager.default.copyItem(at: urls[0], to: staging.appending(path: urls[0].lastPathComponent))
            }
            progress(1)
            return
        }

        try coordinatedRead(group.volumes) { urls in
            // Plain ZIP files take the built-in reader, which knows the code pages of Windows file names.
            if urls.count == 1, password == nil, source.pathExtension.lowercased() == "zip" {
                do {
                    try ZipArchive(url: urls[0]).extract(to: staging, progress: progress)
                    return
                } catch ZipArchive.Error.encrypted, ZipArchive.Error.unsupportedCompression {
                    // Encrypted, or packed with a method only libarchive reads: start over below.
                    try? FileManager.default.removeItem(at: staging)
                    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                } catch is ZipArchive.Error {
                    throw GameImporter.ImportError.damagedArchive
                }
            }
            do {
                try ArchiveExtractor(volumes: urls, password: password).extract(to: staging, progress: progress)
            } catch ArchiveExtractor.Error.passwordRequired {
                throw GameImporter.ImportError.passwordRequired
            } catch ArchiveExtractor.Error.wrongPassword {
                throw GameImporter.ImportError.wrongPassword
            } catch ArchiveExtractor.Error.encryptionNotSupported {
                throw GameImporter.ImportError.encryptedArchiveNotSupported
            } catch ArchiveExtractor.Error.unrecognized {
                throw group.looksSplit ? GameImporter.ImportError.missingParts : GameImporter.ImportError.unsupportedFile
            } catch ArchiveExtractor.Error.damaged {
                throw group.looksSplit ? GameImporter.ImportError.missingParts : GameImporter.ImportError.damagedArchive
            }
        }
    }

    /// Reads through a file coordinator so iCloud Drive files are downloaded first.
    private static func coordinatedRead(_ urls: [URL], _ body: ([URL]) throws -> Void) throws {
        var coordinatorError: NSError?
        var bodyError: Error?
        func coordinate(_ remaining: ArraySlice<URL>, _ readable: [URL]) {
            guard let next = remaining.first else {
                do { try body(readable) } catch { bodyError = error }
                return
            }
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: next, options: [], error: &error) { readableURL in
                coordinate(remaining.dropFirst(), readable + [readableURL])
            }
            if let error, coordinatorError == nil { coordinatorError = error }
        }
        coordinate(urls[...], [])
        if let error = bodyError ?? coordinatorError { throw error }
    }
}
