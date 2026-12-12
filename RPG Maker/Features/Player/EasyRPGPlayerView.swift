//
//  EasyRPGPlayerView.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI
import os

/// Runs an RPG Maker 2000 / 2003 game in EasyRPG Player. Like mkxp-z it shows the game in an SDL
/// window on top of the app, with RGSSOverlayView laid over it, until the game quits; this view
/// then records play time and returns to the library.
struct EasyRPGPlayerView: View {
    let game: GameProject
    let directories: AppDirectories
    let repository: any ProjectRepository

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: RGSSSession?

    var body: some View {
        // Seen until SDL's window covers it.
        RGSSLoadingView(title: game.name, progress: 1)
            .statusBarHidden()
            .task { await run() }
            .onChange(of: scenePhase) { _, phase in
                guard let session else { return }
                if phase == .active {
                    session.appDidBecomeActive()
                    // The Player resumes by itself when its window is back in front; a game the
                    // player had paused stays paused.
                    if session.isPaused { EasyRPGSetPaused(true) }
                } else {
                    session.appWillResignActive()
                    saves.collect()
                }
            }
    }

    /// The Player writes Save01.lsd … next to the game's files, as RPG_RT.exe does; they are kept
    /// in Saves/<id> like every other game's saves.
    private var saves: RGSSSaveSync {
        RGSSSaveSync(gameRoot: directories.contentRoot(for: game), saveDirectory: directories.saveDirectory(for: game.id))
    }

    private func run() async {
        OrientationLock.set(.landscape)
        // Let the rotation finish so SDL creates its window in landscape.
        try? await Task.sleep(for: .milliseconds(400))

        var played = game
        played.lastPlayedAt = .now
        try? await repository.save(played)
        saves.restore()

        let session = RGSSSession(game: game, driver: .easyRPG)
        self.session = session
        // Controllers and a hardware keyboard press the same keys as the on-screen controls.
        let external = ExternalInput(readsKeyboard: true) { button, isPressed in
            session.handle(button, isPressed: isPressed)
        } onPause: {
            session.setPaused(!session.isPaused)
        }
        defer { external.stop() }
        session.takeSnapshot = { [game, directories] in
            let picture = MKXPCaptureGame().flatMap { GameScreenshot.jpeg(from: $0) }
            return await Task.detached {
                (try? SaveSnapshots(game: game, directories: directories).create(thumbnail: picture)) != nil
            }.value
        }
        MKXPSetOverlayProvider {
            let overlay = UIHostingController(rootView: RGSSOverlayView(session: session))
            overlay.view.backgroundColor = .clear
            return overlay
        }
        #if DEBUG
        // `-tapKeys 40,40,27`: quick taps of these SDL scancodes, 3 s apart, once the game's window is up.
        let arguments = ProcessInfo.processInfo.arguments
        let tapper = Task {
            guard let index = arguments.firstIndex(of: "-tapKeys"), arguments.indices.contains(index + 1) else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            for code in arguments[index + 1].split(separator: ",").compactMap({ Int32($0) }) {
                try await Task.sleep(for: .seconds(3))
                EasyRPGSetKey(code, true)
                try await Task.sleep(for: .milliseconds(120))
                EasyRPGSetKey(code, false)
            }
        }
        defer { tapper.cancel() }
        // `-quitAfterLoad 5`: quit the game this many seconds after its window is up, as the pause menu does.
        let quitter = Task {
            guard let index = arguments.firstIndex(of: "-quitAfterLoad"), arguments.indices.contains(index + 1),
                  let seconds = Double(arguments[index + 1]) else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            try await Task.sleep(for: .seconds(seconds))
            session.quit()
        }
        defer { quitter.cancel() }
        let script = Task { await session.runDebugScript() }
        defer { script.cancel() }
        #endif

        GameAudioSession.begin()
        defer { GameAudioSession.end() }
        let start = Date.now
        let contentRoot = directories.contentRoot(for: game)
        let options = await Task.detached { EasyRPGLauncher.arguments(contentRoot: contentRoot) }.value
        Logger.runtime.info("Starting EasyRPG Player: \(options.dropFirst(2).joined(separator: " "), privacy: .public)")
        let status = await withCheckedContinuation { continuation in
            EasyRPGStartGame(options, {
                MainActor.assumeIsolated { session.updateLoading(progress: 1, finished: true) }
            }, { continuation.resume(returning: $0) })
        }
        Logger.runtime.info("EasyRPG Player finished with status \(status)")

        saves.collect()
        played.playTime += Date.now.timeIntervalSince(start)
        played.lastPlayedAt = .now
        played.updatedAt = .now
        try? await repository.save(played)

        self.session = nil
        OrientationLock.set(.portrait)
        dismiss()
    }
}
