//
//  EasyRPGLauncher.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation

/// Works out how to start an RPG Maker 2000/2003 game in EasyRPG Player.
nonisolated enum EasyRPGLauncher {
    /// The Player's command-line options for the game in `contentRoot` (the folder with RPG_RT.ldb).
    static func arguments(contentRoot: URL) -> [String] {
        var arguments = ["--project-path", contentRoot.path, "--pause-focus-lost", "--fullscreen"]
        // The Player's own settings (its F1 menu), shared by every game.
        let settings = URL.applicationSupportDirectory.appending(path: "EasyRPG", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        arguments += ["--config-path", settings.path]
        // MIDI music with the same instruments as XP/VX/VX Ace games (built into Assets.bundle).
        if let soundFont = Bundle.main.path(forResource: "GeneralUser-GS", ofType: "sf2", inDirectory: "Assets.bundle") {
            arguments += ["--soundfont", soundFont]
        }
        if let codePage = codePage(contentRoot: contentRoot) {
            arguments += ["--encoding", String(codePage)]
        }
        return arguments
    }

    // MARK: - Text encoding

    /// The Windows code page the game's text is written in (932 Japanese, 936 and 950 Chinese,
    /// 949 Korean, 1251 Cyrillic, 1252 Western European…), when it can be told from the game's
    /// database. Nil leaves the choice to the Player: RPG_RT.ini says it, or the text is plain ASCII.
    static func codePage(contentRoot: URL) -> Int? {
        let files = (try? FileManager.default.contentsOfDirectory(at: contentRoot, includingPropertiesForKeys: nil)) ?? []
        func file(_ name: String) -> URL? { files.first { $0.lastPathComponent.lowercased() == name } }

        if let ini = file("rpg_rt.ini"), let data = try? Data(contentsOf: ini),
           String(decoding: data, as: UTF8.self).lowercased().contains("encoding=") {
            return nil
        }
        var sample = Data()
        for name in ["rpg_rt.ldb", "rpg_rt.lmt"] {
            guard let url = file(name), let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            sample.append(strings(in: data, limit: 48_000 - sample.count))
        }
        guard !sample.isEmpty, let encoding = LegacyText.encoding(of: sample) else { return nil }
        if encoding == .utf8 { return 65001 }
        if encoding == .windowsCP1252 { return looksNonLatin(sample) ? nonLatinCodePage : 1252 }
        if encoding == .shiftJIS { return 932 }
        // The code pages of Chinese and Korean Windows, named by the encodings LegacyText tells apart.
        func isEncoding(_ code: CFStringEncodings) -> Bool {
            encoding.rawValue == CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(code.rawValue))
        }
        if isEncoding(.GB_18030_2000) { return 936 }
        if isEncoding(.big5) { return 950 }
        if isEncoding(.EUC_KR) { return 949 }
        let page = CFStringConvertEncodingToWindowsCodepage(CFStringConvertNSStringEncodingToEncoding(encoding.rawValue))
        return page == kCFStringEncodingInvalidId || page == 0 ? nil : Int(page)
    }

    /// The database's non-ASCII strings, one per line. The files store each string as a length
    /// byte followed by that many bytes, between chunk numbers that are small values, so a run of
    /// text bytes with the right length in front of it and a small value behind it is a string.
    static func strings(in data: Data, limit: Int) -> Data {
        var result = Data()
        var seen = Set<Data>()
        let count = data.count
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var index = 0
            while index < count - 2, result.count < limit {
                let length = Int(bytes[index])
                let end = index + 1 + length
                guard length >= 2, length < 128, end <= count, end == count || bytes[end] < 0x20 else {
                    index += 1
                    continue
                }
                var hasHighByte = false
                var isText = true
                for position in (index + 1)..<end {
                    let byte = bytes[position]
                    if byte < 0x20 || byte == 0x7F { isText = false; break }
                    if byte >= 0x80 { hasHighByte = true }
                }
                guard isText else {
                    index += 1
                    continue
                }
                if hasHighByte {
                    let string = Data(bytes: bytes.baseAddress! + index + 1, count: length)
                    if seen.insert(string).inserted {
                        result.append(string)
                        result.append(0x0A)
                    }
                }
                index = end
            }
        }
        return result
    }

    /// Text in a one-byte code page whose letters are all above ASCII (Cyrillic, Greek, Hebrew,
    /// Arabic, Thai) has whole words of high bytes; Western European text has single accented
    /// letters between ASCII ones.
    private static func looksNonLatin(_ sample: Data) -> Bool {
        var highBytes = 0, inWords = 0, run = 0
        for byte in sample {
            if byte >= 0x80 {
                highBytes += 1
                run += 1
            } else {
                if run >= 3 { inWords += run }
                run = 0
            }
        }
        if run >= 3 { inWords += run }
        return highBytes >= 12 && Double(inWords) / Double(highBytes) > 0.6
    }

    /// Cyrillic unless the player's language points to another of these scripts.
    private static var nonLatinCodePage: Int {
        switch Locale.preferredLanguages.first.map({ String($0.prefix(2)) }) {
        case "el": 1253
        case "he": 1255
        case "ar", "fa", "ur": 1256
        case "th": 874
        default: 1251
        }
    }
}
