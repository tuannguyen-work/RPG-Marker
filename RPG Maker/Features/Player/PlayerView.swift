//
//  PlayerView.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI
import WebKit

/// Full-screen, landscape game screen with the on-screen controller and a pause menu.
struct PlayerView: View {
    @State var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Game controllers and a hardware keyboard, while the game is on screen.
    @State private var externalInput: ExternalInput?
    @AppStorage(PreferenceKey.hasSeenControlsGuide) private var hasSeenControlsGuide = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let session = viewModel.session {
                WebGameView(webView: session.webView)
                    .ignoresSafeArea()
            } else if let message = viewModel.errorMessage {
                failure(message)
            } else {
                ProgressView()
                    .tint(Theme.Colors.gold)
                    .controlSize(.large)
            }

            if viewModel.session != nil && viewModel.showsControls {
                GeometryReader { geometry in
                    VirtualGamepadView(coversGame: coversGame(in: geometry.size), extraKeys: viewModel.extraKeys) { button, isPressed in
                        viewModel.handle(button, isPressed: isPressed)
                    }
                }
                .ignoresSafeArea(edges: .horizontal)
            }

            topBar
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            if viewModel.session != nil && viewModel.showsControls && !hasSeenControlsGuide {
                ControlsGuideOverlay(turboTitle: "Turbo", turboMeaning: "Tap to play at 3× speed, tap again for normal.") {
                    hasSeenControlsGuide = true
                }
                .environment(\.layoutDirection, .leftToRight) // callouts follow the unmirrored gamepad
            }

            if let translator = viewModel.translator, !viewModel.isPaused {
                TranslationCaptionView(translator: translator, onDevice: viewModel.onDeviceTranslation)
            }

            if viewModel.showsKeyboard && !viewModel.isPaused && viewModel.session != nil {
                OnScreenKeyboardView { key, isPressed in
                    viewModel.handle(.key(key), isPressed: isPressed)
                } onClose: {
                    viewModel.showsKeyboard = false
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if viewModel.isPaused {
                PauseMenu(viewModel: viewModel) {
                    Task {
                        await viewModel.stop()
                        dismiss()
                    }
                }
            }

            if let toast = viewModel.toast {
                GameToastView(toast: toast)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { OrientationLock.set(.landscape) }
        .onDisappear {
            OrientationLock.set(.portrait)
            externalInput?.stop()
            externalInput = nil
        }
        .task {
            externalInput = ExternalInput(readsKeyboard: true) { button, isPressed in
                viewModel.handle(button, isPressed: isPressed)
            } onPause: {
                viewModel.isPaused.toggle()
            }
            await viewModel.start()
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            // `-webExtraKeys Q,W,F1`: give the game these extra buttons; `-webKeyboard`: show the on-screen
            // keyboard; `-webEditKeys`: open the pause menu's Buttons page, each 12 s after the start.
            if let index = arguments.firstIndex(of: "-webExtraKeys"), arguments.indices.contains(index + 1) {
                viewModel.extraKeys = arguments[index + 1].split(separator: ",").compactMap { GameKey.named(String($0)) }
            }
            if arguments.contains("-webKeyboard") || arguments.contains("-webEditKeys") {
                try? await Task.sleep(for: .seconds(12))
                if arguments.contains("-webKeyboard") {
                    viewModel.showsKeyboard = true
                } else {
                    viewModel.isPaused = true
                    viewModel.isEditingKeys = true
                }
            }
            // `-webCheats`: 14 s after the start, add 5,000 gold, print the lists and open the Cheats page.
            if arguments.contains("-webCheats"), let session = viewModel.session {
                try? await Task.sleep(for: .seconds(14))
                let cheats = GameCheats.web(session)
                await cheats.addGold(5000)
                for list in GameCheats.List.allCases {
                    let entries = await cheats.list(list)
                    print("[CHEAT] \(list.rawValue): \(entries.count) entries, first: \(entries.prefix(3).map { "\($0.id)=\($0.value) \($0.name)" })")
                }
                if let item = await cheats.list(.items).first {
                    await cheats.set(.items, item, 7)
                    print("[CHEAT] item \(item.id) now \(await cheats.list(.items).first?.value ?? -1)")
                }
                let gold = try? await session.webView.evaluateJavaScript("$gameParty.gold()")
                print("[CHEAT] gold now \(String(describing: gold))")
                viewModel.isPaused = true
                viewModel.isCheating = true
            }
            // `-webSnapshot 25`: take a save snapshot this many seconds after the game starts, as the pause menu does.
            if let index = arguments.firstIndex(of: "-webSnapshot"), arguments.indices.contains(index + 1),
               let seconds = Double(arguments[index + 1]) {
                try? await Task.sleep(for: .seconds(seconds))
                // `-webForceSave`: first save into file 1 the way the game's own Save screen does.
                if arguments.contains("-webForceSave") {
                    let saved = try? await viewModel.session?.webView.evaluateJavaScript(
                        "(function () { try { $gameSystem.onBeforeSave(); return String(DataManager.saveGame(1)); } catch (e) { return String(e); } })()")
                    print("[SNAPSHOT] forced save: \(String(describing: saved))")
                    try? await Task.sleep(for: .seconds(1))
                }
                await viewModel.snapshot()
                print("[SNAPSHOT] web: \(viewModel.toast?.isError == false)")
            }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                viewModel.appDidBecomeActive()
            } else {
                viewModel.appWillResignActive()
            }
        }
    }

    /// Whether the side bars next to the letterboxed game are too narrow for the controls,
    /// as with widescreen games.
    private func coversGame(in screen: CGSize) -> Bool {
        guard let game = viewModel.gameSize, screen.height > 0 else { return false }
        let gameWidth = min(screen.width, screen.height * game.width / game.height)
        return (screen.width - gameWidth) / 2 < VirtualGamepadView.sideBarWidth
    }

    private var topBar: some View {
        HStack {
            Button {
                viewModel.isPaused = true
            } label: {
                Image(systemName: "pause.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .frame(width: 40, height: 32)
                    .background {
                        Image(.padButtonSmall)
                            .resizable(capInsets: EdgeInsets(top: 19, leading: 20, bottom: 19, trailing: 20), resizingMode: .stretch)
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Pause")
            Spacer()
            if viewModel.speed > 1 {
                Text("×\(viewModel.speed)")
                    .font(Theme.Fonts.pixelLabel)
                    .foregroundStyle(Theme.Colors.background)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Theme.Colors.gold, in: Capsule())
                    .accessibilityLabel("Fast forward \(viewModel.speed) times")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .opacity(viewModel.isPaused ? 0 : 0.85)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Text("Couldn't start this game")
                .font(Theme.Fonts.title)
                .foregroundStyle(Theme.Colors.textPrimary)
            Text(message)
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.Colors.textSecondary)
                .multilineTextAlignment(.center)
            Button("Back to Library") { dismiss() }
                .buttonStyle(.pixel)
        }
        .padding(24)
        .frame(maxWidth: 420)
        .pixelFrame(.window)
    }
}

private struct PauseMenu: View {
    @Bindable var viewModel: PlayerViewModel
    let onQuit: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { viewModel.isPaused = false }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: Theme.Spacing.sm) {
                    PixelCursor()
                    Text("PAUSED")
                        .font(Theme.Fonts.pixelLabel)
                        .foregroundStyle(Theme.Colors.gold)
                }
                Text(viewModel.game.name)
                    .font(Theme.Fonts.title)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .lineLimit(1)

                Button {
                    viewModel.isPaused = false
                } label: {
                    Text("Resume").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixel)

                HStack(spacing: 12) {
                    Button {
                        viewModel.toggleSpeed()
                    } label: {
                        Text(viewModel.speed == 1 ? "Speed ×1" : "Speed ×\(viewModel.speed)").frame(maxWidth: .infinity)
                    }
                    Button {
                        viewModel.toggleControls()
                    } label: {
                        Text(viewModel.showsControls ? "Hide Controls" : "Show Controls").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.pixelSecondary)

                HStack(spacing: 12) {
                    Button {
                        viewModel.isEditingKeys = true
                    } label: {
                        Text("Buttons").frame(maxWidth: .infinity)
                    }
                    Button {
                        viewModel.showsKeyboard = true
                        viewModel.isPaused = false
                    } label: {
                        Text("Keyboard").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.pixelSecondary)

                HStack(spacing: 12) {
                    Button {
                        Task { await viewModel.snapshot() }
                    } label: {
                        Text("Snapshot").frame(maxWidth: .infinity)
                    }
                    Button {
                        viewModel.isCheating = true
                    } label: {
                        Text("Cheats").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.pixelSecondary)

                Button(action: onQuit) {
                    Text("Quit Game").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixelSecondary)

                Text("Save in the game's menu before quitting.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .frame(width: 400)
            .pixelFrame(.window)
            .opacity(viewModel.isEditingKeys || viewModel.isCheating ? 0 : 1)

            if viewModel.isCheating, let session = viewModel.session {
                CheatsView(cheats: .web(session)) {
                    viewModel.isCheating = false
                }
            }

            if viewModel.isEditingKeys {
                KeysEditorView(selection: $viewModel.extraKeys, defaults: ExtraKeys.defaults(for: viewModel.game.engine)) {
                    viewModel.isEditingKeys = false
                }
            }
        }
    }
}

/// Hosts the session's web view. The view is owned by the session, so SwiftUI never recreates it.
private struct WebGameView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
