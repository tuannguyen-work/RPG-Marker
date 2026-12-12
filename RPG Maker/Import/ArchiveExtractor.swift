//
//  ArchiveExtractor.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation

/// Extracts 7z, RAR, TAR (plain, gzip, bzip2, xz), ISO, LHA and CAB archives with libarchive, as well
/// as the ZIP files `ZipArchive` can't read (encrypted, or an unusual compression method).
///
/// An archive split into parts is read from all of its `volumes`, in order.
nonisolated struct ArchiveExtractor {
    enum Error: Swift.Error, Equatable {
        /// Not an archive libarchive can read.
        case unrecognized
        case damaged
        /// An encrypted ZIP and no password was given.
        case passwordRequired
        case wrongPassword
        /// Encrypted 7z and RAR archives can't be decrypted.
        case encryptionNotSupported
    }

    let volumes: [URL]
    var password: String?

    func extract(to destination: URL, progress: (Double) -> Void = { _ in }) throws {
        guard let archive = archive_read_new() else { throw Error.damaged }
        defer { archive_read_free(archive) }

        archive_read_support_filter_gzip(archive)
        archive_read_support_filter_bzip2(archive)
        archive_read_support_filter_xz(archive)
        archive_read_support_filter_lzma(archive)
        archive_read_support_filter_lzip(archive)
        archive_read_support_filter_compress(archive)
        // No "raw" or "mtree": those accept almost any file, so a wrong file would look like an archive.
        archive_read_support_format_7zip(archive)
        archive_read_support_format_rar(archive)
        archive_read_support_format_rar5(archive)
        archive_read_support_format_tar(archive)
        archive_read_support_format_gnutar(archive)
        archive_read_support_format_iso9660(archive)
        archive_read_support_format_lha(archive)
        archive_read_support_format_cab(archive)
        archive_read_support_format_zip(archive)
        if let password { archive_read_add_passphrase(archive, password) }

        // Names stored as UTF-16 (7z, RAR, Joliet) are handed over in the thread's character set,
        // which is plain ASCII unless a UTF-8 locale is set. Only this thread is affected.
        let localeNames = ["en_US.UTF-8", "UTF-8", "C.UTF-8"]
        let locale = localeNames.lazy.compactMap { (name: String) -> locale_t? in newlocale(LC_CTYPE_MASK, name, nil) }.first
        let previousLocale = locale.map { uselocale($0) }
        defer {
            if let previousLocale { uselocale(previousLocale) }
            if let locale { freelocale(locale) }
        }

        var paths: [UnsafePointer<CChar>?] = volumes.map { UnsafePointer(strdup($0.path)) }
        paths.append(nil)
        defer { for path in paths { free(UnsafeMutablePointer(mutating: path)) } }
        guard archive_read_open_filenames(archive, &paths, 1 << 18) == ARCHIVE_OK else {
            throw failure(of: archive, opening: true)
        }

        let total = max(volumes.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }, 1)
        var lastReported = -1
        func report() {
            let percent = Int(min(max(archive_filter_bytes(archive, -1), 0) * 100 / total, 99))
            if percent != lastReported {
                lastReported = percent
                progress(Double(percent) / 100)
            }
        }

        let fileManager = FileManager.default
        let bufferSize = 1 << 20
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { buffer.deallocate() }
        var entries = 0

        while true {
            var entry: OpaquePointer?
            let status = archive_read_next_header(archive, &entry)
            if status == ARCHIVE_EOF { break }
            guard status >= Self.warning, let entry else { throw failure(of: archive, opening: entries == 0) }
            entries += 1

            guard let name = Self.name(of: entry), let path = ZipArchive.sanitize(name), !ZipArchive.isJunk(path) else { continue }
            let type = archive_entry_filetype(entry) & 0o170000
            if type == 0o040000 {
                try fileManager.createDirectory(at: destination.appending(path: path, directoryHint: .isDirectory),
                                                withIntermediateDirectories: true)
                continue
            }
            // Links and devices have no place in a game folder.
            guard type == 0o100000, archive_entry_hardlink(entry) == nil else { continue }

            if archive_entry_is_encrypted(entry) != 0 {
                guard archive_format(archive) & 0xFF0000 == 0x50000 else { throw Error.encryptionNotSupported }  // ZIP
                guard password != nil else { throw Error.passwordRequired }
            }

            let target = destination.appending(path: path, directoryHint: .notDirectory)
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let descriptor = open(target.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
            defer { close(descriptor) }

            while true {
                let count = archive_read_data(archive, buffer, bufferSize)
                if count == 0 { break }
                guard count > 0 else { throw failure(of: archive, opening: false) }
                var written = 0
                while written < count {
                    let result = write(descriptor, buffer + written, count - written)
                    guard result > 0 else { throw CocoaError(.fileWriteOutOfSpace) }
                    written += result
                }
                report()
            }
            report()
        }
        guard entries > 0 else { throw Error.unrecognized }
        progress(1)
    }

    // MARK: - Errors

    private static let warning: Int32 = -20  // ARCHIVE_WARN: the entry is usable

    private func failure(of archive: OpaquePointer, opening: Bool) -> Error {
        let message = archive_error_string(archive).map { String(cString: $0) } ?? ""
        let lowercased = message.lowercased()
        if lowercased.contains("passphrase") {
            return password == nil ? .passwordRequired : .wrongPassword
        }
        if lowercased.contains("crypt") || archive_read_has_encrypted_entries(archive) == 1 {
            // A ZIP whose password is wrong can also fail its checksum.
            return archive_format(archive) & 0xFF0000 == 0x50000 && password != nil ? .wrongPassword : .encryptionNotSupported
        }
        if password != nil, archive_format(archive) & 0xFF0000 == 0x50000, lowercased.contains("crc") {
            return .wrongPassword
        }
        if opening, lowercased.contains("unrecognized archive format") { return .unrecognized }
        return .damaged
    }

    // MARK: - Names

    /// The entry's path, composed (NFC) as Windows games expect. Names that aren't Unicode in the
    /// archive (old RAR, TAR, LHA, ZIP) arrive as raw bytes and are decoded by their likely code page.
    private static func name(of entry: OpaquePointer) -> String? {
        let name: String
        if let raw = archive_entry_pathname(entry) {
            let data = Data(bytes: raw, count: strlen(raw))
            name = String(data: data, encoding: .utf8) ?? LegacyText.decode(data) ?? String(decoding: data, as: UTF8.self)
        } else if let utf8 = archive_entry_pathname_utf8(entry) {
            name = String(cString: utf8)
        } else {
            return nil
        }
        return name.precomposedStringWithCanonicalMapping
    }
}

// MARK: - Split archives

/// Finds the parts of an archive that was split into several files.
nonisolated enum ArchiveVolumes {
    /// One import: the files of an archive in reading order. `looksSplit` is true when the names say
    /// the archive comes in parts.
    struct Group: Equatable {
        var volumes: [URL]
        var looksSplit: Bool
        var first: URL { volumes[0] }
    }

    /// Groups picked files into archives: parts of the same archive form one group, in order.
    static func groups(of urls: [URL]) -> [Group] {
        var order: [String] = []
        var parts: [String: [(index: Int, url: URL)]] = [:]
        var singles: [String: URL] = [:]
        for url in urls {
            if let part = part(of: url) {
                if parts[part.key] == nil { order.append(part.key) }
                parts[part.key, default: []].append((part.index, url))
            } else {
                let key = "file:" + url.path
                order.append(key)
                singles[key] = url
            }
        }
        // "game.rar" is the first part of "game.r00", "game.r01"…
        for (key, url) in singles {
            guard let partsKey = oldStyleKey(forFirstPart: url), parts[partsKey] != nil else { continue }
            parts[partsKey, default: []].append((0, url))
            singles[key] = nil
            order.removeAll { $0 == key }
        }
        return order.map { key in
            if let url = singles[key] { return Group(volumes: [url], looksSplit: false) }
            let sorted = parts[key, default: []].sorted { $0.index < $1.index }
            return Group(volumes: sorted.map(\.url), looksSplit: true)
        }
    }

    /// For a single picked file: every part next to it that the app is allowed to read (files inside
    /// the app's own folders; a part picked alone from the Files app has no visible neighbors).
    static func group(around url: URL) -> Group {
        let isPart = part(of: url) != nil
        guard let key = part(of: url)?.key ?? oldStyleKey(forFirstPart: url) else { return Group(volumes: [url], looksSplit: false) }
        let siblings = (try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        var found = siblings.filter { sibling in
            sibling.lastPathComponent != url.lastPathComponent && (part(of: sibling)?.key == key || oldStyleKey(forFirstPart: sibling) == key)
        }
        guard !found.isEmpty else { return Group(volumes: [url], looksSplit: isPart) }
        found.append(url)
        return groups(of: found).first ?? Group(volumes: [url], looksSplit: true)
    }

    /// "game.part2.rar" is part 2 of "game"; "game.7z.003" part 3; "game.r00" part 1, after "game.rar".
    private static func part(of url: URL) -> (key: String, index: Int)? {
        let folder = url.deletingLastPathComponent().path
        let pieces = url.lastPathComponent.lowercased().split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard pieces.count >= 2, let last = pieces.last else { return nil }
        let stem = pieces.dropLast().joined(separator: ".")

        if last == "rar", pieces.count >= 3, pieces[pieces.count - 2].hasPrefix("part"),
           let index = Int(pieces[pieces.count - 2].dropFirst(4)) {
            return ("\(folder)/\(pieces.dropLast(2).joined(separator: "."))#rar-parts", index)
        }
        if last.count >= 2, last.allSatisfy(\.isNumber), let index = Int(last) {
            return ("\(folder)/\(stem)#numbered", index)
        }
        if last.count == 3, last.hasPrefix("r"), let index = Int(last.dropFirst()) {
            return ("\(folder)/\(stem)#old-rar", index + 1)
        }
        return nil
    }

    private static func oldStyleKey(forFirstPart url: URL) -> String? {
        guard url.pathExtension.lowercased() == "rar" else { return nil }
        return "\(url.deletingLastPathComponent().path)/\(url.deletingPathExtension().lastPathComponent.lowercased())#old-rar"
    }
}
