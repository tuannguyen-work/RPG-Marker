//
//  OnDeviceTranslation.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI
import Translation

/// Apple's on-device translation. The system hands a translation session only to a view, so the
/// caption view opens one (`onDeviceTranslation`) and this object passes the translator's requests to it.
@available(iOS 18.0, *)
@MainActor
final class OnDeviceTranslationBroker: TextTranslating {
    private struct Job {
        let texts: [String]
        let continuation: CheckedContinuation<[String], Error>
    }

    let configuration: TranslationSession.Configuration
    private var jobs: [Job] = []

    init(source: String?, target: String) {
        configuration = TranslationSession.Configuration(
            source: source.map { Locale.Language(identifier: $0) },
            target: Locale.Language(identifier: target)
        )
    }

    func translate(_ texts: [String], from source: String?, to target: String) async throws -> [String] {
        try await withCheckedThrowingContinuation { jobs.append(Job(texts: texts, continuation: $0)) }
    }

    /// Runs for as long as the view's session lives.
    func serve(_ session: TranslationSession) async {
        // Asks to download the languages the first time they are needed.
        try? await session.prepareTranslation()
        while !Task.isCancelled {
            guard !jobs.isEmpty else {
                try? await Task.sleep(for: .milliseconds(80))
                continue
            }
            let job = jobs.removeFirst()
            do {
                let requests = job.texts.enumerated().map { TranslationSession.Request(sourceText: $1, clientIdentifier: String($0)) }
                var translated = job.texts
                for response in try await session.translations(from: requests) {
                    if let index = response.clientIdentifier.flatMap({ Int($0) }), translated.indices.contains(index) {
                        translated[index] = response.targetText
                    }
                }
                job.continuation.resume(returning: translated)
            } catch {
                job.continuation.resume(throwing: error)
            }
        }
        // The view went away: nothing will answer what is still waiting.
        jobs.forEach { $0.continuation.resume(throwing: CancellationError()) }
        jobs = []
    }
}

extension View {
    /// Opens the on-device translation session `broker` works through (an `OnDeviceTranslationBroker`).
    @ViewBuilder
    func onDeviceTranslation(_ broker: AnyObject?) -> some View {
        if #available(iOS 18.0, *), let broker = broker as? OnDeviceTranslationBroker {
            translationTask(broker.configuration) { session in
                await broker.serve(session)
            }
        } else {
            self
        }
    }
}
