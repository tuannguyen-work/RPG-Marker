//
//  RGSSOverlay.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI

/// State of a running mkxp-z game, shared by its overlay and RGSSPlayerView.
@Observable
final class RGSSSession {
    let title: String
    private let gameID: UUID
    private(set) var isPaused = false
    /// Off for games played by touch: this game's choice in the pause menu.
    private(set) var showsControls: Bool
    /// True until the game shows its first frame. Large games (e.g. Pokémon Essentials) take up to
    /// a minute to prepare their scripts, with nothing on screen meanwhile.
    private(set) var isLoading = true
    /// 0...1 while the game's scripts are prepared.
    private(set) var loadingProgress = 0.0
    /// Fast-forward multiplier, as the MV/MZ player's Turbo.
    private(set) var speed = 1
    /// Paused because the app left the foreground, not by the player.
    private var pausedForBackground = false
    /// The game can save and load from the pause menu (Pokémon Essentials, VX Ace).
    private(set) var supportsQuickSave = false
    /// Short message over the game, e.g. "Game saved".
    private(set) var toast: GameToast?
    private var pendingAction: Task<Void, Never>?
    private var toastDismissal: Task<Void, Never>?
    #if DEBUG
    /// Latest result from the game, for the -saveThenLoad test.
    var lastGameAction: (action: Int32, result: Int32)?
    #endif

    init(title: String, gameID: UUID) {
        self.title = title
        self.gameID = gameID
        showsControls = ControlsVisibility.isVisible(for: gameID)
    }

    /// From the pause menu: remembered for this game.
    func toggleControls() {
        showsControls.toggle()
        ControlsVisibility.set(showsControls, for: gameID)
    }

    func updateLoading(progress: Double, finished: Bool) {
        guard isLoading else { return }
        if finished {
            isLoading = false
        } else {
            loadingProgress = max(loadingProgress, progress)
        }
    }

    /// A runtime built without the loading hooks never reports; don't cover its game forever.
    func endLoadingIfSilent(after delay: Duration) async {
        try? await Task.sleep(for: delay)
        if isLoading && loadingProgress == 0 { isLoading = false }
    }

    static let speeds = [1, 3, 5]

    func setSpeed(_ value: Int) {
        speed = value
        MKXPSetSpeed(Int32(value))
    }

    /// ×1 → ×3 → ×5 → ×1. Long cutscenes (e.g. Pokémon Insurgence's intro) still drag at ×3.
    func toggleSpeed() {
        let index = Self.speeds.firstIndex(of: speed) ?? 0
        setSpeed(Self.speeds[(index + 1) % Self.speeds.count])
    }

    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        MKXPSetPaused(paused)
    }

    func appDidBecomeActive() {
        if pausedForBackground {
            pausedForBackground = false
            setPaused(false)
        }
    }

    /// The game must not render while the app is in the background (iOS terminates GL apps that do).
    func appWillResignActive() {
        if !isPaused {
            pausedForBackground = true
            setPaused(true)
        }
    }

    enum GameAction: Int32 {
        case save = 1, load = 2
    }

    /// Asks the game to save or load; the game does it once the player is free on the map.
    func request(_ action: GameAction) {
        setPaused(false)
        MKXPRequestGameAction(action.rawValue)
        pendingAction?.cancel()
        pendingAction = Task { [weak self] in
            // The game answers within a frame or two; no answer means it's stuck in a long wait.
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            MKXPRequestGameAction(0)
            showToast(action == .save ? "Couldn't save right now" : "Couldn't load right now", isError: true)
        }
    }

    /// Results from the game (see MKXPRequestGameAction).
    func handleGameAction(_ action: Int32, result: Int32) {
        #if DEBUG
        print("[GAME-ACTION] action=\(action) result=\(result)")
        lastGameAction = (action, result)
        #endif
        if action == 0 {
            supportsQuickSave = result == 1
            return
        }
        pendingAction?.cancel()
        pendingAction = nil
        let isSave = action == GameAction.save.rawValue
        switch result {
        case 1: showToast(isSave ? "Game saved" : "Game loaded", isError: false)
        case 2: showToast(isSave ? "Can't save right now. Walk freely on the map first."
                                 : "Can't load right now. Walk freely on the map first.", isError: true)
        case 3: showToast("No save to load yet", isError: true)
        default: showToast(isSave ? "Save failed" : "Load failed", isError: true)
        }
    }

    private func showToast(_ message: LocalizedStringKey, isError: Bool) {
        toast = GameToast(message: message, isError: isError)
        toastDismissal?.cancel()
        toastDismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func quit() {
        // A halted game can't process the quit request.
        setPaused(false)
        MKXPRequestQuit()
    }

    /// SDL scancodes for mkxp-z's default bindings (src/input/keybindings.cpp).
    func handle(_ button: GamepadButton, isPressed: Bool) {
        let scancode: Int32 = switch button {
        case .up: 82
        case .down: 81
        case .left: 80
        case .right: 79
        case .confirm: 40  // Return → Input::C
        case .cancel: 27   // X → Input::B
        case .menu: 41     // Escape → Input::B (opens the menu)
        case .turbo: 225   // Left Shift → Input::A (dash)
        case .x: 4         // A → Input::X
        case .y: 22        // S → Input::Y
        case .z: 7         // D → Input::Z
        case .f5: 62       // F5 → Input::F5 (Essentials: registered item)
        }
        MKXPSetKey(scancode, isPressed)
    }
}

/// ×1 / ×3 / ×5 in the top-right corner: one tap changes the game speed.
struct SpeedPicker: View {
    let speed: Int
    let onSelect: (Int) -> Void
    @AppStorage(PreferenceKey.hapticsEnabled) private var hapticsEnabled = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach(RGSSSession.speeds, id: \.self) { value in
                let isSelected = value == speed
                Button {
                    onSelect(value)
                } label: {
                    Text("×\(value)")
                        .font(Theme.Fonts.pixelLabel)
                        .foregroundStyle(isSelected ? Theme.Colors.background : Theme.Colors.textPrimary)
                        .frame(width: 40, height: 28)
                        .background(isSelected ? Theme.Colors.gold : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(value == 1 ? Text("Normal speed") : Text("\(value) times speed"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.Colors.background.opacity(0.75), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.Colors.textPrimary.opacity(0.35), lineWidth: 1))
        .frame(minHeight: 44) // touch target
        .animation(.easeOut(duration: 0.15), value: speed)
        .sensoryFeedback(.selection, trigger: speed) { _, _ in hapticsEnabled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Game speed")
    }
}

struct GameToast: Equatable {
    let id = UUID()
    let message: LocalizedStringKey
    let isError: Bool

    static func == (lhs: GameToast, rhs: GameToast) -> Bool { lhs.id == rhs.id }
}

/// A short pixel-style notice at the top of the game, e.g. "Game saved".
struct GameToastView: View {
    let toast: GameToast

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? Theme.Colors.ember : Theme.Colors.gold)
            Text(toast.message)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textPrimary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .pixelFrame(.window)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// Shown while an XP/VX/VX Ace game loads, before its first frame.
struct RGSSLoadingView: View {
    let title: String
    let progress: Double

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: Theme.Spacing.md) {
                HStack(spacing: Theme.Spacing.sm) {
                    PixelCursor()
                    Text("LOADING")
                        .font(Theme.Fonts.pixelLabel)
                        .foregroundStyle(Theme.Colors.gold)
                }
                Text(title)
                    .font(Theme.Fonts.title)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                PixelProgressBar(value: progress, accessibilityTitle: "Loading progress")
                    .animation(.easeOut(duration: 0.2), value: progress)
                Text(progress < 1
                     ? "Preparing game scripts… \(Int(progress * 100))%"
                     : "Starting the game…")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .monospacedDigit()
                Text("Large games can take up to a minute.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary.opacity(0.7))
            }
            .padding(24)
            .frame(maxWidth: 380)
            .pixelFrame(.window)
            .padding(24)
        }
        .accessibilityElement(children: .combine)
    }
}

/// On-screen controls and pause menu laid over mkxp-z's window.
struct RGSSOverlayView: View {
    @Bindable var session: RGSSSession
    @AppStorage(PreferenceKey.hasSeenControlsGuide) private var hasSeenControlsGuide = false
    @State private var isConfirmingLoad = false

    var body: some View {
        ZStack {
            if !session.isLoading && !session.isPaused {
                // Under the controls: touches that miss them go to the game, as its mouse.
                GameTouchSurface()
                    .ignoresSafeArea()
            }

            if session.isLoading && !session.isPaused {
                RGSSLoadingView(title: session.title, progress: session.loadingProgress)
                    .transition(.opacity)
            }

            if session.showsControls && !session.isPaused && !session.isLoading {
                VirtualGamepadView(turboTitle: "Dash", showsExtraKeys: true) { button, isPressed in
                    session.handle(button, isPressed: isPressed)
                }
                .ignoresSafeArea(edges: .horizontal)
            }

            if !session.isPaused {
                HStack(alignment: .top) {
                Button {
                    session.setPaused(true)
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
                if !session.isLoading {
                    SpeedPicker(speed: session.speed) { session.setSpeed($0) }
                        .padding(.top, 6)
                }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .opacity(0.85)
            } else {
                pauseMenu
            }

            if session.showsControls && !session.isPaused && !session.isLoading && !hasSeenControlsGuide {
                ControlsGuideOverlay(turboTitle: "Dash", turboMeaning: "Hold while moving to run.") {
                    hasSeenControlsGuide = true
                }
                .environment(\.layoutDirection, .leftToRight) // callouts follow the unmirrored gamepad
            }
        }
        .overlay(alignment: .top) {
            if let toast = session.toast {
                GameToastView(toast: toast)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: session.toast)
        .alert("Load your last save?", isPresented: $isConfirmingLoad) {
            Button("Load", role: .destructive) { session.request(.load) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Progress since your last save will be lost.")
        }
        .animation(.easeOut(duration: 0.3), value: session.isLoading)
        .preferredColorScheme(.dark)
    }

    private var pauseMenu: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { session.setPaused(false) }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: Theme.Spacing.sm) {
                    PixelCursor()
                    Text("PAUSED")
                        .font(Theme.Fonts.pixelLabel)
                        .foregroundStyle(Theme.Colors.gold)
                }
                Text(session.title)
                    .font(Theme.Fonts.title)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .lineLimit(1)

                Button {
                    session.setPaused(false)
                } label: {
                    Text("Resume").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixel)

                if session.supportsQuickSave {
                    HStack(spacing: 10) {
                        Button {
                            session.request(.save)
                        } label: {
                            Text("Save Game").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pixelSecondary)
                        Button {
                            isConfirmingLoad = true
                        } label: {
                            Text("Load Game").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.pixelSecondary)
                    }
                }

                Button {
                    session.toggleControls()
                } label: {
                    Text(session.showsControls ? "Hide Controls" : "Show Controls").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixelSecondary)

                Button {
                    session.quit()
                } label: {
                    Text("Quit Game").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixelSecondary)

                Text("Save in the game's menu before quitting.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            .padding(22)
            .frame(width: 380)
            .pixelFrame(.window)
        }
    }
}
