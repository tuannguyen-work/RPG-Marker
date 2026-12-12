//
//  PlayerViewModel.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation
import SwiftUI
import Observation
import os

@Observable
final class PlayerViewModel {
    private(set) var game: GameProject
    private(set) var session: WebGameSession?
    private(set) var errorMessage: String?
    private(set) var speed = 1
    var isPaused = false {
        didSet { session?.setPaused(isPaused) }
    }
    /// Off for games played by touch: this game's choice in the pause menu.
    private(set) var showsControls: Bool
    /// The game's own resolution, reported by the engine after it boots.
    private(set) var gameSize: CGSize?

    private let directories: AppDirectories
    private let repository: any ProjectRepository
    /// Start of the current foreground stretch; nil while in the background or stopped.
    private var activeSince: Date?
    private var playedThisSession: TimeInterval = 0

    init(game: GameProject, directories: AppDirectories, repository: any ProjectRepository) {
        self.game = game
        self.directories = directories
        self.repository = repository
        showsControls = ControlsVisibility.isVisible(for: game.id)
        extraKeys = ExtraKeys.keys(for: game)
    }

    /// From the pause menu: remembered for this game.
    func toggleControls() {
        showsControls.toggle()
        ControlsVisibility.set(showsControls, for: game.id)
    }

    func start() async {
        guard session == nil else { return }
        GameAudioSession.begin()
        do {
            let store = GameSaveStore(directory: directories.saveDirectory(for: game.id))
            var translation = await Task.detached { [game, directories] in
                TranslationTable.load(for: game, directories: directories)
            }.value
            // Live translation: what earlier sessions translated is in the table from the start.
            let live = LiveTranslation.setup(for: game, directories: directories)
            if let live {
                translation.merge(live.translator.knownTranslations) { table, _ in table }
            }
            let session = try await WebGameSession.make(contentRoot: directories.contentRoot(for: game), engine: game.engine,
                                                        saveStore: store, translation: translation, reportsText: live != nil)
            if let live {
                session.onText = { [weak translator = live.translator] raw, converted, isMessage in
                    translator?.received(raw: raw, converted: converted, isMessage: isMessage)
                }
                live.translator.onTranslations = { [weak session] entries in session?.addTranslations(entries) }
                translator = live.translator
                onDeviceTranslation = live.onDevice
            }
            session.onScreenSize = { [weak self] size in self?.gameSize = size }
            self.session = session
            activeSince = .now
            game.lastPlayedAt = .now
            try? await repository.save(game)
        } catch {
            Logger.runtime.error("Could not start game: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
        }
    }

    /// Records play time and makes sure every save reached the disk.
    func stop() async {
        translator?.finish()
        await recordProgress()
        session?.tearDown()
        session = nil
        GameAudioSession.end()
    }

    /// Flushes saves and adds the play time so far to the library, so nothing is lost
    /// if the app is closed while in the background.
    private func recordProgress() async {
        pauseClock()
        guard let session else { return }
        await session.flushSaves()
        game.playTime += playedThisSession
        playedThisSession = 0
        game.lastPlayedAt = .now
        game.updatedAt = .now
        try? await repository.save(game)
    }

    func handle(_ button: GamepadButton, isPressed: Bool) {
        if button == .turbo {
            if isPressed { toggleSpeed() }
            return
        }
        session?.send(button, isPressed: isPressed)
    }

    func toggleSpeed() {
        speed = speed == 1 ? 3 : 1
        session?.setSpeed(speed)
    }

    // MARK: - Live translation

    /// Translates the game's text as it is drawn, when the player turned that on for this game.
    private(set) var translator: LiveTranslator?
    /// Apple's on-device translation works through a session the caption view opens.
    private(set) var onDeviceTranslation: AnyObject?

    // MARK: - Extra keys

    /// The extra on-screen buttons the player picked for this game.
    var extraKeys: [GameKey] = [] {
        didSet { ExtraKeys.set(extraKeys, for: game) }
    }
    /// The pause menu's Cheats page is open.
    var isCheating = false
    /// The pause menu's Buttons page is open.
    var isEditingKeys = false
    /// The on-screen keyboard is up.
    var showsKeyboard = false

    // MARK: - Save snapshots

    /// Short message over the game, e.g. "Snapshot saved".
    private(set) var toast: GameToast?
    private var toastDismissal: Task<Void, Never>?

    /// From the pause menu: keeps a copy of the game's saves, with the screen as its picture.
    func snapshot() async {
        guard let session else { return }
        await session.flushSaves()
        let picture = await session.capture().flatMap { GameScreenshot.jpeg(from: $0) }
        let saved = await Task.detached { [game, directories] in
            (try? SaveSnapshots(game: game, directories: directories).create(thumbnail: picture)) != nil
        }.value
        toast = GameToast(message: saved ? "Snapshot saved" : "Save in the game first", isError: !saved)
        toastDismissal?.cancel()
        toastDismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: - Play time

    func appDidBecomeActive() {
        if session != nil, activeSince == nil { activeSince = .now }
    }

    func appWillResignActive() {
        Task { await recordProgress() }
    }

    private func pauseClock() {
        if let activeSince {
            playedThisSession += Date.now.timeIntervalSince(activeSince)
        }
        activeSince = nil
    }
}
