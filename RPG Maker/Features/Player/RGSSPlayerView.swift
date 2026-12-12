//
//  RGSSPlayerView.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI
import os

/// Runs an RPG Maker XP / VX / VX Ace game in mkxp-z. SDL shows the game in its own window on top
/// of the app, with RGSSOverlayView laid over it, until the game quits; this view then records play
/// time and returns to the library.
struct RGSSPlayerView: View {
    let game: GameProject
    let directories: AppDirectories
    let repository: any ProjectRepository

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: RGSSSession?

    var body: some View {
        // Seen until SDL's window covers it; the overlay then shows the same loading screen.
        RGSSLoadingView(title: game.name, progress: session?.loadingProgress ?? 0)
            .statusBarHidden()
            .task { await run() }
            .onChange(of: scenePhase) { _, phase in
                guard let session else { return }
                if phase == .active {
                    session.appDidBecomeActive()
                } else {
                    session.appWillResignActive()
                    saves.collect()
                }
            }
    }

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

        let session = RGSSSession(game: game)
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
        MKXPSetLoadingHandler { progress, finished in
            // The bridge calls this on the main queue.
            MainActor.assumeIsolated { session.updateLoading(progress: progress, finished: finished) }
        }
        MKXPSetGameActionHandler { action, result in
            MainActor.assumeIsolated { session.handleGameAction(action, result: result) }
        }
        let loadingFallback = Task { await session.endLoadingIfSilent(after: .seconds(20)) }
        defer { loadingFallback.cancel() }
        #if DEBUG
        // `-tapKeys 40,40,27`: quick taps of these SDL scancodes, 3 s apart, once the game has loaded
        // (tests input in the simulator, where the on-screen controls can't be scripted).
        let arguments = ProcessInfo.processInfo.arguments
        let tapper = Task {
            guard let index = arguments.firstIndex(of: "-tapKeys"), arguments.indices.contains(index + 1) else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            for code in arguments[index + 1].split(separator: ",").compactMap({ Int32($0) }) {
                try await Task.sleep(for: .seconds(3))
                Logger.runtime.info("Debug tap \(code)")
                MKXPSetKey(code, true)
                try await Task.sleep(for: .milliseconds(40))
                MKXPSetKey(code, false)
            }
        }
        defer { tapper.cancel() }
        // `-quitAfterLoad 5`: quit the game this many seconds after it has loaded, as the pause menu does.
        let quitter = Task {
            guard let index = arguments.firstIndex(of: "-quitAfterLoad"), arguments.indices.contains(index + 1),
                  let seconds = Double(arguments[index + 1]) else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            try await Task.sleep(for: .seconds(seconds))
            Logger.runtime.info("Debug quit")
            session.quit()
        }
        defer { quitter.cancel() }
        // `-quickSaveEvery 10`: ask the game to save every 10 s once it has loaded (results are logged).
        let quickSaver = Task {
            guard let index = arguments.firstIndex(of: "-quickSaveEvery"), arguments.indices.contains(index + 1),
                  let seconds = Double(arguments[index + 1]) else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            while true {
                try await Task.sleep(for: .seconds(seconds))
                MKXPRequestGameAction(RGSSSession.GameAction.save.rawValue)
            }
        }
        defer { quickSaver.cancel() }
        // `-saveThenLoad`: save (retried until the player is free), walk down, then load the save.
        let saveThenLoad = Task {
            guard arguments.contains("-saveThenLoad") else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            repeat {
                try await Task.sleep(for: .seconds(6))
                session.lastGameAction = nil
                session.request(.save)
                try await Task.sleep(for: .seconds(1.5))
            } while !(session.lastGameAction?.action == 1 && session.lastGameAction?.result == 1)
            print("[SAVE-THEN-LOAD] saved")
            try await Task.sleep(for: .seconds(3))
            for _ in 0..<3 {
                MKXPSetKey(81, true)  // Down
                try await Task.sleep(for: .milliseconds(250))
                MKXPSetKey(81, false)
                try await Task.sleep(for: .milliseconds(150))
            }
            print("[SAVE-THEN-LOAD] walked")
            repeat {
                try await Task.sleep(for: .seconds(4))
                session.lastGameAction = nil
                session.request(.load)
                print("[SAVE-THEN-LOAD] load requested")
                try await Task.sleep(for: .seconds(1.5))
            } while session.lastGameAction?.result == 2
        }
        defer { saveThenLoad.cancel() }
        // `-quickLoadAfter 20`: ask the game to load its last save once, 20 s after it has loaded.
        let quickLoader = Task {
            guard let index = arguments.firstIndex(of: "-quickLoadAfter"), arguments.indices.contains(index + 1),
                  let seconds = Double(arguments[index + 1]) else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            try await Task.sleep(for: .seconds(seconds))
            MKXPRequestGameAction(RGSSSession.GameAction.load.rawValue)
        }
        defer { quickLoader.cancel() }
        // `-pointerScript "w:3;t:0.64,0.52;d:0.5,0.38>0.68,0.53"`: once the game has loaded, wait (seconds),
        // tap or drag at fractions of the screen (across, down), as touches on the game would.
        let pointerScript = Task {
            guard let index = arguments.firstIndex(of: "-pointerScript"), arguments.indices.contains(index + 1) else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            let screen = UIScreen.main.bounds.size
            let aspect = min(screen.width, screen.height) / max(screen.width, screen.height)
            func point(_ text: Substring) -> (x: Double, y: Double)? {
                let parts = text.split(separator: ",").compactMap { Double($0) }
                return parts.count == 2 ? (parts[0], parts[1] * aspect) : nil
            }
            for step in arguments[index + 1].split(separator: ";") {
                let value = step.dropFirst(2)
                switch step.prefix(2) {
                case "w:":
                    try await Task.sleep(for: .seconds(Double(value) ?? 1))
                case "t:":
                    guard let at = point(value) else { continue }
                    MKXPSetPointer(at.x, at.y, 0)
                    try await Task.sleep(for: .milliseconds(60))
                    MKXPSetPointer(at.x, at.y, 1)
                    try await Task.sleep(for: .milliseconds(90))
                    MKXPSetPointer(at.x, at.y, 0)
                case "d:":
                    let ends = value.split(separator: ">")
                    guard ends.count == 2, let from = point(ends[0]), let to = point(ends[1]) else { continue }
                    MKXPSetPointer(from.x, from.y, 0)
                    try await Task.sleep(for: .milliseconds(60))
                    for step in 0...20 {
                        let t = Double(step) / 20
                        MKXPSetPointer(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t, 1)
                        try await Task.sleep(for: .milliseconds(25))
                    }
                    MKXPSetPointer(to.x, to.y, 0)
                default:
                    continue
                }
                print("[POINTER] \(step)")
            }
        }
        defer { pointerScript.cancel() }
        // `-logFPS`: print the frames shown each second ("[FPS] 60") once the game has loaded.
        let frameCounter = Task {
            guard arguments.contains("-logFPS") else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            _ = MKXPTakeFrameCount()
            var last = ContinuousClock.now
            while true {
                try await Task.sleep(for: .seconds(1))
                let now = ContinuousClock.now
                let seconds = Double((now - last).components.attoseconds) / 1e18 + Double((now - last).components.seconds)
                last = now
                print("[FPS] \(Int((Double(MKXPTakeFrameCount()) / seconds).rounded()))")
            }
        }
        defer { frameCounter.cancel() }
        // `-fastForward`: turn on ×3 once the game has loaded.
        let fastForward = Task {
            guard arguments.contains("-fastForward") else { return }
            while session.isLoading { try await Task.sleep(for: .milliseconds(200)) }
            try await Task.sleep(for: .seconds(3))
            // As the pause menu: pause, pick Speed, which resumes the game.
            session.setPaused(true)
            try await Task.sleep(for: .seconds(1))
            session.toggleSpeed()
            if arguments.contains("-fastForward5") { session.toggleSpeed() }
            session.setPaused(false)
        }
        defer { fastForward.cancel() }
        let script = Task { await session.runDebugScript() }
        defer { script.cancel() }
        #endif
        MKXPSetOverlayProvider {
            let overlay = UIHostingController(rootView: RGSSOverlayView(session: session))
            overlay.view.backgroundColor = .clear
            return overlay
        }

        GameAudioSession.begin()
        defer { GameAudioSession.end() }
        let start = Date.now
        Logger.runtime.info("Starting mkxp-z for \(game.engine.displayName, privacy: .public)")
        // Live translation: the game reports the text it draws untranslated, and gets translations back.
        let live = LiveTranslation.setup(for: game, directories: directories)
        if let live {
            session.translator = live.translator
            session.onDeviceTranslation = live.onDevice
            MKXPSetTextHandler { [weak translator = live.translator] report in
                let parts = (report ?? "").split(separator: "\u{1F}", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count == 3 else { return }
                MainActor.assumeIsolated {
                    translator?.received(raw: String(parts[1]), converted: parts[2].isEmpty ? nil : String(parts[2]), isMessage: parts[0] == "M")
                }
            }
            live.translator.onTranslations = { entries in
                for (raw, translation) in entries {
                    MKXPRunScript("MKXPZText.add(\(TranslationTable.rubyLiteral(raw)), \(TranslationTable.rubyLiteral(translation))) if defined?(MKXPZText)") { _ in }
                }
            }
            setenv("MKXPZ_TRANSLATION_LIVE", "1", 1)
        } else {
            unsetenv("MKXPZ_TRANSLATION_LIVE")
        }
        defer {
            MKXPSetTextHandler(nil)
            live?.translator.finish()
        }
        // A translation table for this game (and what live translation learned before), in the form
        // the runtime's Ruby side reads.
        let known = live?.translator.knownTranslations ?? [:]
        if let table = await Task.detached(operation: { [game, directories] in
            TranslationTable.rubyTable(for: game, directories: directories, extra: known)
        }).value {
            setenv("MKXPZ_TRANSLATION", table.path, 1)
        } else {
            unsetenv("MKXPZ_TRANSLATION")
        }
        let status = await withCheckedContinuation { continuation in
            MKXPStartGame(directories.contentRoot(for: game).path) { continuation.resume(returning: $0) }
        }
        Logger.runtime.info("mkxp-z finished with status \(status)")
        MKXPSetLoadingHandler(nil)
        MKXPSetGameActionHandler(nil)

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

/// RGSS games write their saves (Save01.rvdata2, Save1.rxdata, Essentials' Game.rxdata, …) next to Game.ini, inside the game
/// folder, which is excluded from backups and removed with the game. They are kept in Saves/<id>
/// and copied in before playing and back out afterwards.
nonisolated struct RGSSSaveSync {
    let gameRoot: URL
    let saveDirectory: URL

    /// "lsd": RPG Maker 2000/2003 (Save01.lsd … Save15.lsd), which EasyRPG Player writes there too.
    private static let saveExtensions: Set<String> = ["rxdata", "rvdata", "rvdata2", "lsd"]

    func restore() {
        copy(from: saveDirectory, to: gameRoot) { _ in true }
    }

    func collect() {
        copy(from: gameRoot, to: saveDirectory, where: Self.isSaveFile)
    }

    /// Deletes every save, including the copies inside the game folder.
    func removeAll() {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: saveDirectory)
        let files = (try? fileManager.contentsOfDirectory(at: gameRoot, includingPropertiesForKeys: nil)) ?? []
        for file in files where Self.isSaveFile(file) {
            try? fileManager.removeItem(at: file)
        }
    }

    /// Any .rxdata/.rvdata/.rvdata2 file next to Game.ini. A game's own data lives in Data/, so these
    /// are saves: Save1.rxdata (RPG Maker), but also Game.rxdata, Game_1.rxdata and their backups
    /// (Pokémon Essentials, which falls back to the game folder when Windows' Saved Games is missing).
    static func isSaveFile(_ url: URL) -> Bool {
        saveExtensions.contains(url.pathExtension.lowercased())
    }

    private func copy(from source: URL, to destination: URL, where include: (URL) -> Bool) {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        for file in files where include(file) && (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            do {
                try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                let target = destination.appending(path: file.lastPathComponent)
                if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
                try fileManager.copyItem(at: file, to: target)
            } catch {
                Logger.runtime.error("Save sync failed for \(file.lastPathComponent, privacy: .public): \(error.localizedDescription)")
            }
        }
    }
}
