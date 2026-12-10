//
//  GameTouchSurface.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI

/// Lets the game itself be touched: XP, VX and VX Ace games made for the mouse (menus that are
/// clicked, pieces that are dragged) see a touch as the mouse pointer with its left button held.
///
/// It lies under the on-screen controls, so only touches that miss them reach the game.
/// - One finger: the pointer moves there, then the left button goes down until the finger lifts.
/// - Two fingers: a right click where the first finger is, which mouse games use for "cancel".
struct GameTouchSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> PointerView { PointerView() }
    func updateUIView(_ view: PointerView, context: Context) {}

    final class PointerView: UIView {
        /// A real mouse arrives before it clicks. Games that highlight what is under the pointer
        /// and click "the highlighted one" need those frames in between (XP runs at 40 a second).
        private static let pressDelay: TimeInterval = 0.06
        /// The shortest click: a tap can be over before the game has looked at the button once.
        private static let shortestClick: TimeInterval = 0.09

        private var finger: UITouch?
        private var isRightClick = false
        private var position = CGPoint.zero
        private var buttons: Int32 = 0
        private var pressedAt = Date.distantPast
        private var pendingPress: DispatchWorkItem?
        private var pendingRelease: DispatchWorkItem?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isMultipleTouchEnabled = true
            backgroundColor = .clear
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard finger == nil, let touch = touches.first else {
                // Another finger joined: a right click, sent when the first finger lifts.
                isRightClick = true
                pendingPress?.cancel()
                set(buttons: 0)
                return
            }
            // A click still being held from the last tap ends here.
            pendingPress?.cancel()
            pendingRelease?.cancel()
            finger = touch
            isRightClick = touches.count > 1
            position = touch.location(in: window)
            set(buttons: 0)
            guard !isRightClick else { return }
            pendingPress = after(Self.pressDelay) { [weak self] in
                guard let self else { return }
                pressedAt = .now
                set(buttons: 1)
                // Already lifted (a quick tap): hold the click long enough to be seen.
                if finger == nil { release(after: Self.shortestClick) }
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let finger, touches.contains(finger) else { return }
            position = finger.location(in: window)
            send()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            lift(touches)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            lift(touches)
        }

        /// Leaving the screen (pause menu, the game quitting) lets go of the button.
        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            guard newWindow == nil else { return }
            pendingPress?.cancel()
            pendingRelease?.cancel()
            finger = nil
            set(buttons: 0)
        }

        private func lift(_ touches: Set<UITouch>) {
            guard let finger, touches.contains(finger) else { return }
            position = finger.location(in: window)
            self.finger = nil
            if isRightClick {
                set(buttons: 2)
                release(after: Self.shortestClick)
            } else if buttons & 1 != 0 {
                send()
                release(after: max(0, Self.shortestClick - Date.now.timeIntervalSince(pressedAt)))
            }
            // Otherwise the press is still pending and releases itself.
        }

        private func release(after delay: TimeInterval) {
            pendingRelease?.cancel()
            pendingRelease = after(delay) { [weak self] in self?.set(buttons: 0) }
        }

        private func set(buttons: Int32) {
            self.buttons = buttons
            send()
        }

        /// In widths of the window, not points: a game that resizes its screen changes the units
        /// its window is measured in, but not where on the device it is.
        private func send() {
            guard let width = window?.bounds.width, width > 0 else { return }
            MKXPSetPointer(position.x / width, position.y / width, buttons)
        }

        private func after(_ delay: TimeInterval, _ work: @escaping () -> Void) -> DispatchWorkItem {
            let item = DispatchWorkItem(block: work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        }
    }
}
