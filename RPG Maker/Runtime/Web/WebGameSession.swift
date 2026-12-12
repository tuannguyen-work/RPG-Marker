//
//  WebGameSession.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation
import WebKit
import os

/// Runs an RPG Maker MV/MZ game in a WKWebView.
///
/// The game's own JavaScript engine does the work; this class serves its files, persists its saves
/// through `GameSaveStore`, and forwards controller input as keyboard events.
final class WebGameSession: NSObject {
    let webView: WKWebView
    /// Called with the game's resolution once it's known, and again if the game changes it.
    var onScreenSize: ((CGSize) -> Void)?
    private let saveStore: GameSaveStore
    private var saveWrites: Task<Void, Never>?

    /// Loads the saves first: they are handed to the page before any game script runs.
    /// A picture of the game as it is on screen.
    func capture() async -> UIImage? {
        try? await webView.takeSnapshot(configuration: nil)
    }

    /// `translation`: original → translated lines the page swaps in as the game draws text.
    /// With `reportsText` the page also tells the app which text it drew untranslated (`onText`).
    static func make(contentRoot: URL, engine: GameEngine, saveStore: GameSaveStore,
                     translation: [String: String] = [:], reportsText: Bool = false) async throws -> WebGameSession {
        let saves = try await saveStore.loadAll()
        return try WebGameSession(contentRoot: contentRoot, engine: engine, saveStore: saveStore, saves: saves,
                                  translation: translation, reportsText: reportsText)
    }

    /// Text the game drew without a translation: as the game has it, with its control codes
    /// resolved when known, and whether a message window drew it.
    var onText: ((_ raw: String, _ converted: String?, _ isMessage: Bool) -> Void)?

    /// Text the game can draw translated from now on.
    func addTranslations(_ entries: [String: String]) {
        webView.evaluateJavaScript("window.__qp && window.__qp.addTranslations(\(TranslationTable.javaScriptLiteral(entries)))")
    }

    private init(contentRoot: URL, engine: GameEngine, saveStore: GameSaveStore, saves: [String: String],
                 translation: [String: String], reportsText: Bool) throws {
        self.saveStore = saveStore

        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(GameFileSchemeHandler(root: contentRoot, engine: engine), forURLScheme: GameFileSchemeHandler.scheme)
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsInlineMediaPlayback = true
        // Saves go through the bridge; nothing needs to persist in WebKit's own storage.
        configuration.websiteDataStore = .nonPersistent()

        let bridgeURL = Bundle.main.url(forResource: "qp-bridge", withExtension: "js")!
        let bridge = try String(contentsOf: bridgeURL, encoding: .utf8)
        let savesJSON = String(decoding: try JSONEncoder().encode(saves), as: UTF8.self)
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.__QP_STORE__ = \(savesJSON);\nwindow.__QP_TEXT__ = \(TranslationTable.javaScriptLiteral(translation));\nwindow.__QP_LIVE__ = \(reportsText);\n\(bridge)",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-smoketest"),
           let url = Bundle.main.url(forResource: "qp-smoketest", withExtension: "js"),
           let smoketest = try? String(contentsOf: url, encoding: .utf8) {
            configuration.userContentController.addUserScript(WKUserScript(
                source: smoketest, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        #endif

        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = false
        #if DEBUG
        webView.isInspectable = true
        #endif

        super.init()
        // The content controller retains its handlers; a weak proxy avoids a retain cycle.
        configuration.userContentController.add(WeakMessageHandler(self), name: "qpStorage")
        webView.load(URLRequest(url: GameFileSchemeHandler.entryURL))
        #if DEBUG
        // `-webKeys 13,13,40,13`: key codes pressed 3 s apart, from 20 s after the page starts loading
        // (tests input in the simulator, where the on-screen controls can't be scripted).
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-webKeys"),
           ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
            let codes = ProcessInfo.processInfo.arguments[index + 1].split(separator: ",").compactMap { Int($0) }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(20))
                for code in codes {
                    guard let self else { return }
                    _ = try? await self.webView.evaluateJavaScript("window.__qp && window.__qp.key(\(code), true)")
                    try? await Task.sleep(for: .milliseconds(80))
                    _ = try? await self.webView.evaluateJavaScript("window.__qp && window.__qp.key(\(code), false)")
                    print("[WEBKEY] \(code)")
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
        // `-webProbe`: print where the game is every 5 s (scene, what it waits for, video state).
        if ProcessInfo.processInfo.arguments.contains("-webProbe") {
            let probe = """
            (function () { try {
              var s = window.SceneManager, g = window.Graphics, v = g && g._video;
              return JSON.stringify({
                scene: s && s._scene ? s._scene.constructor.name : null,
                next: s && s._nextScene ? s._nextScene.constructor.name : null,
                sceneReady: s && s._scene && s._scene.isReady ? s._scene.isReady() : null,
                stopped: s ? s._stopped : null,
                images: window.ImageManager ? ImageManager.isReady() : null,
                database: window.DataManager ? DataManager.isDatabaseLoaded() : null,
                font: g && g.isFontLoaded ? g.isFontLoaded('GameFont') : null,
                frames: g ? g.frameCount : null,
                video: v ? { src: (v.currentSrc || v.src || '').slice(-28), paused: v.paused, time: v.currentTime, ready: v.readyState,
                             error: v.error ? v.error.code : null, playing: g.isVideoPlaying ? g.isVideoPlaying() : null } : null,
                videos: window.PIXI && PIXI.utils && PIXI.utils.BaseTextureCache ? Object.keys(PIXI.utils.BaseTextureCache).map(function (k) {
                  var b = PIXI.utils.BaseTextureCache[k], e = b && b.source;
                  return e && e.tagName === 'VIDEO' ? { src: (e.currentSrc || e.src || '').slice(-24), ready: e.readyState, net: e.networkState,
                    error: e.error ? e.error.code + ' ' + (e.error.message || '') : null, loaded: b.hasLoaded, paused: e.paused, preload: e.preload, w: e.videoWidth } : null;
                }).filter(Boolean) : null,
                doc: document.readyState
              }); } catch (e) { return 'probe failed: ' + e; } })()
            """
            Task { @MainActor [weak self] in
                while let self {
                    try? await Task.sleep(for: .seconds(5))
                    let state = try? await self.webView.evaluateJavaScript(probe)
                    print("[WEBPROBE] \(state as? String ?? "no answer")")
                }
            }
        }
        #endif
    }

    func tearDown() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "qpStorage")
        webView.stopLoading()
    }

    // MARK: - Input

    /// Keyboard codes understood by both MV and MZ (`Input.keyMapper`).
    private static func keyCode(for button: GamepadButton) -> Int? {
        switch button {
        case .up: 38
        case .down: 40
        case .left: 37
        case .right: 39
        case .confirm: 13  // Enter → "ok"
        case .cancel: 88   // X → "escape" (cancel)
        case .menu: 27     // Escape → "escape" (menu)
        case .turbo: nil   // handled by the app
        case .key(let key): key.keyCode
        }
    }

    func send(_ button: GamepadButton, isPressed: Bool) {
        guard let code = Self.keyCode(for: button) else { return }
        webView.evaluateJavaScript("window.__qp && window.__qp.key(\(code), \(isPressed))")
    }

    func setSpeed(_ speed: Int) {
        webView.evaluateJavaScript("window.__qp && window.__qp.setSpeed(\(speed))")
    }

    func setPaused(_ isPaused: Bool) {
        webView.evaluateJavaScript("window.__qp && window.__qp.setPaused(\(isPaused))")
    }

    // MARK: - Saves

    fileprivate func handle(_ body: Any) {
        guard let message = body as? [String: Any], let op = message["op"] as? String else { return }
        let key = message["key"] as? String
        switch op {
        case "set":
            guard let key, let value = message["value"] as? String else { return }
            enqueue { try await $0.set(value, for: key) }
        case "remove":
            guard let key else { return }
            enqueue { await $0.remove(key) }
        case "screen":
            if let width = message["width"] as? Double, let height = message["height"] as? Double, width > 0, height > 0 {
                onScreenSize?(CGSize(width: width, height: height))
            }
        case "text":
            if let raw = message["raw"] as? String {
                onText?(raw, message["converted"] as? String, message["message"] as? Bool ?? false)
            }
        case "log":
            let text = message["message"] as? String ?? ""
            Logger.runtime.error("Game \(message["level"] as? String ?? "", privacy: .public): \(text, privacy: .public)")
            DebugLog.write("[game \(message["level"] as? String ?? "")] \(text)")
        default:
            break
        }
    }

    /// Chains writes so they reach the disk in the order the game made them.
    private func enqueue(_ write: @escaping @Sendable (GameSaveStore) async throws -> Void) {
        let previous = saveWrites
        let store = saveStore
        saveWrites = Task {
            await previous?.value
            do {
                try await write(store)
            } catch {
                Logger.runtime.error("Save write failed: \(error.localizedDescription)")
            }
        }
    }

    /// Waits until every save the game made has been written.
    func flushSaves() async {
        await saveWrites?.value
    }
}

private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var session: WebGameSession?

    init(_ session: WebGameSession) {
        self.session = session
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        session?.handle(message.body)
    }
}
