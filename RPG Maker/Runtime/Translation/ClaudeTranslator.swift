//
//  ClaudeTranslator.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation

/// Something that translates a batch of lines.
protocol TextTranslating: Sendable {
    /// `source` is a language code or nil when unknown. Returns one translation per input, in order.
    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String]
}

nonisolated enum TranslationFailure: LocalizedError {
    case missingAPIKey
    case declined
    case server(status: Int, message: String)
    case unexpectedAnswer
    case notAvailable

    var errorDescription: String? {
        switch self {
        case .missingAPIKey: L("Add your Anthropic API key in Settings to translate with Claude.")
        case .declined: L("The translation service declined this text.")
        case .server(let status, let message): message.isEmpty ? L("The translation service answered with an error (\(status)).") : message
        case .unexpectedAnswer: L("The translation service sent an answer the app couldn't read.")
        case .notAvailable: L("On-device translation needs iOS 18 or later.")
        }
    }
}

/// Translates with Claude through the Messages API (there is no official Swift SDK, so this is
/// the documented HTTP request). The player's own API key is used; the lines are sent to Anthropic.
nonisolated struct ClaudeTranslator: TextTranslating {
    var apiKey: String
    var model: ClaudeModel
    /// Anthropic's API; another address only in tests.
    var endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    var session: URLSession = .shared

    private static let instructions = """
        You translate the text of a role-playing game for a player. You receive a JSON array of strings: \
        dialogue lines, menu labels, item names and descriptions. Translate each one into the target language \
        and return them in the same order, one output per input. Keep names of people and places recognizable, \
        keep numbers and symbols, keep line breaks where the input has them, and keep the tone of the original. \
        Do not add notes or explanations. A string that is already in the target language, or that is not \
        language at all, is returned unchanged.
        """

    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        guard !apiKey.isEmpty else { throw TranslationFailure.missingAPIKey }

        let targetName = Locale(identifier: "en").localizedString(forIdentifier: target) ?? target
        let sourceName = source.flatMap { Locale(identifier: "en").localizedString(forIdentifier: $0) }
        let lines = String(decoding: try JSONSerialization.data(withJSONObject: texts), as: UTF8.self)
        let prompt = "Target language: \(targetName).\n" + (sourceName.map { "Source language: \($0).\n" } ?? "") + "Strings:\n" + lines

        var body: [String: Any] = [
            "model": model.rawValue,
            "max_tokens": 16000,
            "system": Self.instructions,
            "messages": [["role": "user", "content": prompt]],
            // Short, mechanical work: the lowest effort keeps the wait and the cost down.
            "output_config": [
                "effort": "low",
                "format": [
                    "type": "json_schema",
                    "schema": [
                        "type": "object",
                        "properties": ["translations": ["type": "array", "items": ["type": "string"]]],
                        "required": ["translations"],
                        "additionalProperties": false,
                    ] as [String: Any],
                ] as [String: Any],
            ] as [String: Any],
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        if model.hasServerSideFallback {
            // A request the model's safety checks decline is run on another model by the API.
            body["fallbacks"] = "default"
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200, let answer else {
            let message = ((answer?["error"] as? [String: Any])?["message"] as? String) ?? ""
            throw TranslationFailure.server(status: status, message: message)
        }
        // A refusal is a normal answer with this stop reason; its content doesn't follow the schema.
        if answer["stop_reason"] as? String == "refusal" { throw TranslationFailure.declined }
        let blocks = answer["content"] as? [[String: Any]] ?? []
        guard let text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
              let parsed = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let translations = parsed["translations"] as? [String], translations.count == texts.count else {
            throw TranslationFailure.unexpectedAnswer
        }
        return translations
    }
}

#if DEBUG
/// For tests of the pipeline without a translation service: marks each line as translated.
nonisolated struct MockTranslator: TextTranslating {
    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        try await Task.sleep(for: .milliseconds(300))
        return texts.map { "[\(target)] " + $0 }
    }
}
#endif
