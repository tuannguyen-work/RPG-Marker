//
//  SaveSnapshots.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation

/// Dated copies of a game's save files that the player can go back to.
///
///     <root>/Snapshots/<game id>/<time>/files/…      the save files as they were
///     <root>/Snapshots/<game id>/<time>/thumbnail.jpg  what the game showed (optional)
///     <root>/Snapshots/<game id>/<time>/info.json
///
/// A snapshot holds what the game had saved by then, not the moment itself: these engines can only
/// continue from their own save files. Restoring first takes a snapshot of the saves being
/// replaced, so a restore can be undone.
nonisolated struct SaveSnapshots: Sendable {
    enum Kind: String, Codable, Sendable {
        /// Taken by the player.
        case manual
        /// Taken automatically before a restore replaced these saves.
        case beforeRestore
    }

    struct Snapshot: Identifiable, Equatable, Sendable {
        let id: String
        let date: Date
        let kind: Kind
        let fileCount: Int
        let thumbnail: URL?
    }

    private struct Info: Codable {
        var date: Date
        var kind: Kind
    }

    /// The most snapshots kept per game; the oldest are removed beyond it.
    static let limit = 20

    let game: GameProject
    let directories: AppDirectories

    private var directory: URL {
        directories.snapshots.appending(path: game.id.uuidString, directoryHint: .isDirectory)
    }

    private var saveDirectory: URL { directories.saveDirectory(for: game.id) }

    /// XP, VX, VX Ace and 2000/2003 games keep their saves next to the game's files while playing.
    private var gameFolderSaves: RGSSSaveSync? {
        game.engine.usesWebRuntime ? nil : RGSSSaveSync(gameRoot: directories.contentRoot(for: game), saveDirectory: saveDirectory)
    }

    /// Newest first.
    func list() -> [Snapshot] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap(snapshot(at:)).sorted { $0.date > $1.date }
    }

    /// Copies the current saves. `thumbnail` is JPEG data of the game's screen, when there is one.
    /// Throws when the game has no saves yet.
    @discardableResult
    func create(kind: Kind = .manual, thumbnail: Data? = nil) throws -> Snapshot {
        let fileManager = FileManager.default
        gameFolderSaves?.collect()
        let saves = (try? fileManager.contentsOfDirectory(at: saveDirectory, includingPropertiesForKeys: nil)) ?? []
        guard !saves.isEmpty else { throw CocoaError(.fileNoSuchFile) }

        let date = Date.now
        let folder = directory.appending(path: String(Int(date.timeIntervalSince1970 * 1000)), directoryHint: .isDirectory)
        let files = folder.appending(path: "files", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: files, withIntermediateDirectories: true)
        for save in saves {
            try fileManager.copyItem(at: save, to: files.appending(path: save.lastPathComponent))
        }
        try JSONEncoder().encode(Info(date: date, kind: kind)).write(to: folder.appending(path: "info.json"))
        if let thumbnail { try? thumbnail.write(to: folder.appending(path: "thumbnail.jpg")) }
        prune()
        return snapshot(at: folder) ?? Snapshot(id: folder.lastPathComponent, date: date, kind: kind, fileCount: saves.count, thumbnail: nil)
    }

    /// Puts a snapshot's saves back. The saves it replaces are kept as a "before restore" snapshot.
    func restore(_ snapshot: Snapshot) throws {
        let fileManager = FileManager.default
        let files = directory.appending(path: snapshot.id).appending(path: "files", directoryHint: .isDirectory)
        let saved = try fileManager.contentsOfDirectory(at: files, includingPropertiesForKeys: nil)
        _ = try? create(kind: .beforeRestore)

        // Everything goes, the copies inside the game's folder too: a save made after the snapshot
        // must not come back.
        if let gameFolderSaves {
            gameFolderSaves.removeAll()
        } else {
            try? fileManager.removeItem(at: saveDirectory)
        }
        try fileManager.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
        for file in saved {
            try fileManager.copyItem(at: file, to: saveDirectory.appending(path: file.lastPathComponent))
        }
    }

    func delete(_ snapshot: Snapshot) {
        try? FileManager.default.removeItem(at: directory.appending(path: snapshot.id))
    }

    func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func snapshot(at folder: URL) -> Snapshot? {
        guard let data = try? Data(contentsOf: folder.appending(path: "info.json")),
              let info = try? JSONDecoder().decode(Info.self, from: data) else { return nil }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "files").path)) ?? []
        let thumbnail = folder.appending(path: "thumbnail.jpg")
        return Snapshot(id: folder.lastPathComponent, date: info.date, kind: info.kind, fileCount: files.count,
                        thumbnail: FileManager.default.fileExists(atPath: thumbnail.path) ? thumbnail : nil)
    }

    private func prune() {
        for old in list().dropFirst(Self.limit) { delete(old) }
    }
}
