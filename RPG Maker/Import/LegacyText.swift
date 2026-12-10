//
//  LegacyText.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation

/// Text from a Windows game's own files (Game.ini, the file names in its ZIP), which is in the
/// author's code page rather than UTF-8: Japanese (Shift-JIS), Chinese (GBK, Big5), Korean, or
/// Western European.
nonisolated enum LegacyText {
    static func decode(_ data: Data) -> String? {
        encoding(of: data).flatMap { String(data: data, encoding: $0) }
    }

    /// UTF-8, or else the code page `data` most likely is. Korean and Chinese share most byte
    /// pairs, so text that reads as pure Hangul is taken as Korean only when `prefersKorean` (the
    /// player's language) says so.
    static func encoding(of data: Data, prefersKorean: Bool = Locale.preferredLanguages.first?.hasPrefix("ko") == true) -> String.Encoding? {
        if String(data: data, encoding: .utf8) != nil { return .utf8 }
        func codePage(_ code: CFStringEncodings) -> String.Encoding {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(code.rawValue)))
        }
        let chinese = codePage(.GB_18030_2000), korean = codePage(.EUC_KR)
        let eastAsian = [chinese, codePage(.big5), korean]
        let guess = NSString.stringEncoding(for: data, encodingOptions: [
            .suggestedEncodingsKey: ([.shiftJIS] + eastAsian + [.windowsCP1252]).map(\.rawValue),
            .useOnlySuggestedEncodingsKey: true,
            .allowLossyKey: false,
        ], convertedString: nil, usedLossyConversion: nil)
        // Shift-JIS first when it reads cleanly: short Japanese titles get guessed as Chinese,
        // while Chinese or Korean bytes read as Shift-JIS turn into half-width katakana.
        let hasShiftJISLeadBytes = data.contains { (0x81...0x9F).contains($0) }
        if guess != String.Encoding.shiftJIS.rawValue, eastAsian.map(\.rawValue).contains(guess) || hasShiftJISLeadBytes,
           let japanese = String(data: data, encoding: .shiftJIS), isClean(japanese) {
            return .shiftJIS
        }
        if prefersKorean, guess == chinese.rawValue, let hangul = String(data: data, encoding: korean),
           hangul.unicodeScalars.allSatisfy({ $0.isASCII || (0xAC00...0xD7A3).contains($0.value) }) {
            return korean
        }
        if guess != 0 { return String.Encoding(rawValue: guess) }
        return String(data: data, encoding: .shiftJIS) != nil ? .shiftJIS : nil
    }

    /// No half-width katakana, private-use or replacement characters: what other code pages become.
    private static func isClean(_ text: String) -> Bool {
        !text.unicodeScalars.contains { (0xFF61...0xFF9F).contains($0.value) || (0xE000...0xF8FF).contains($0.value) || $0.value == 0xFFFD }
    }
}
