//
//  ExternalInput.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import GameController

/// Game controllers and hardware keyboards, turned into the same button presses as the on-screen
/// controls. One instance lives for as long as a game is on screen.
@MainActor
final class ExternalInput {
    /// A button went down or up.
    private let onButton: (GamepadButton, Bool) -> Void
    /// The controller's Menu (Options, Start) button was pressed.
    private let onPause: () -> Void
    /// Hardware keyboard keys are read here; false when the runtime reads them itself (SDL does).
    private let readsKeyboard: Bool
    private var observers: [NSObjectProtocol] = []
    private var held: Set<GamepadButton> = []

    init(readsKeyboard: Bool, onButton: @escaping (GamepadButton, Bool) -> Void, onPause: @escaping () -> Void) {
        self.readsKeyboard = readsKeyboard
        self.onButton = onButton
        self.onPause = onPause

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { (note.object as? GCController).map { self?.attach($0) } }
        })
        observers.append(center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attachKeyboard() }
        })
        GCController.controllers().forEach(attach)
        attachKeyboard()
    }

    /// Releases whatever is held and stops listening.
    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        for controller in GCController.controllers() {
            controller.extendedGamepad?.valueChangedHandler = nil
            controller.microGamepad?.valueChangedHandler = nil
        }
        if readsKeyboard { GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = nil }
        held.forEach { onButton($0, false) }
        held = []
    }

    // MARK: - Controllers

    private func attach(_ controller: GCController) {
        if let gamepad = controller.extendedGamepad {
            gamepad.valueChangedHandler = { [weak self] gamepad, _ in
                MainActor.assumeIsolated { self?.update(Self.buttons(of: gamepad)) }
            }
            gamepad.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in
                if pressed { MainActor.assumeIsolated { self?.onPause() } }
            }
        } else if let gamepad = controller.microGamepad {
            // A remote with a touch surface and two buttons.
            gamepad.valueChangedHandler = { [weak self] gamepad, _ in
                var buttons = Self.directions(x: gamepad.dpad.xAxis.value, y: gamepad.dpad.yAxis.value)
                if gamepad.buttonA.isPressed { buttons.insert(.confirm) }
                if gamepad.buttonX.isPressed { buttons.insert(.cancel) }
                MainActor.assumeIsolated { self?.update(buttons) }
            }
        }
    }

    /// What a controller holds down, as the game's buttons: the pad or the left stick to move,
    /// A to confirm, B to cancel, X for the menu, Y for Turbo or Dash, the shoulders as the L and R
    /// keys (Q and W) that XP, VX and VX Ace games read for paging.
    static func buttons(of gamepad: GCExtendedGamepad) -> Set<GamepadButton> {
        let stick = gamepad.leftThumbstick
        var buttons = directions(x: gamepad.dpad.xAxis.value, y: gamepad.dpad.yAxis.value)
            .union(directions(x: stick.xAxis.value, y: stick.yAxis.value))
        if gamepad.buttonA.isPressed { buttons.insert(.confirm) }
        if gamepad.buttonB.isPressed { buttons.insert(.cancel) }
        if gamepad.buttonX.isPressed { buttons.insert(.menu) }
        if gamepad.buttonY.isPressed { buttons.insert(.turbo) }
        if gamepad.leftShoulder.isPressed, let q = GameKey.named("Q") { buttons.insert(.key(q)) }
        if gamepad.rightShoulder.isPressed, let w = GameKey.named("W") { buttons.insert(.key(w)) }
        return buttons
    }

    /// Half a push of a stick counts as a direction.
    static func directions(x: Float, y: Float) -> Set<GamepadButton> {
        var buttons: Set<GamepadButton> = []
        if x <= -0.5 { buttons.insert(.left) }
        if x >= 0.5 { buttons.insert(.right) }
        if y >= 0.5 { buttons.insert(.up) }
        if y <= -0.5 { buttons.insert(.down) }
        return buttons
    }

    private func update(_ buttons: Set<GamepadButton>) {
        for released in held.subtracting(buttons) { onButton(released, false) }
        for pressed in buttons.subtracting(held) { onButton(pressed, true) }
        held = buttons
    }

    // MARK: - Keyboard

    private func attachKeyboard() {
        guard readsKeyboard else { return }
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = { [weak self] _, _, keyCode, pressed in
            // Key codes are USB keyboard usage numbers, as SDL scancodes are.
            guard let key = GameKey.scancode(keyCode.rawValue) else { return }
            MainActor.assumeIsolated { self?.onButton(.key(key), pressed) }
        }
    }
}
