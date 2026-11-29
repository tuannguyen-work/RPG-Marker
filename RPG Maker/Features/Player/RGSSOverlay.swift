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
    private(set) var isPaused = false
    var showsControls = true
    /// True until the game shows its first frame. Large games (e.g. Pokémon Essentials) take up to
    /// a minute to prepare their scripts, with nothing on screen meanwhile.
    private(set) var isLoading = true
    /// 0...1 while the game's scripts are prepared.
    private(set) var loadingProgress = 0.0
    /// Fast-forward multiplier, as the MV/MZ player's Turbo.
    private(set) var speed = 1
    /// Paused because the app left the foreground, not by the player.
    private var pausedForBackground = false

    init(title: String) {
        self.title = title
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

    func toggleSpeed() {
        speed = speed == 1 ? 3 : 1
        MKXPSetSpeed(Int32(speed))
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

    var body: some View {
        ZStack {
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
                if session.speed > 1 {
                    Text("×\(session.speed)")
                        .font(Theme.Fonts.pixelLabel)
                        .foregroundStyle(Theme.Colors.background)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Theme.Colors.gold, in: Capsule())
                        .padding(.top, 10)
                        .accessibilityLabel("Fast forward \(session.speed) times")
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
            }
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

                Button {
                    session.toggleSpeed()
                    session.setPaused(false)
                } label: {
                    Text(session.speed == 1 ? "Speed ×1" : "Speed ×\(session.speed)").frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixelSecondary)

                Button {
                    session.showsControls.toggle()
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
