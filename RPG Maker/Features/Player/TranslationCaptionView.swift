//
//  TranslationCaptionView.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI

/// The translation of the message the game is showing, as a caption at the top of the screen.
/// It goes away by itself after a reading time, or when tapped.
struct TranslationCaptionView: View {
    let translator: LiveTranslator
    /// Apple's on-device translation works through a session this view opens.
    var onDevice: AnyObject?

    var body: some View {
        VStack {
            if let caption = translator.caption {
                Text(verbatim: caption.text)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(caption.isError ? Theme.Colors.ember : Color.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(5)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 10))
                    .frame(maxWidth: 520)
                    .padding(.top, 10)
                    .onTapGesture { translator.captionExpired(caption.id) }
                    .task(id: caption.id) {
                        // Long enough to read: a few seconds plus time per character.
                        let seconds = min(4 + Double(caption.text.count) / 14, 14)
                        try? await Task.sleep(for: .seconds(seconds))
                        if !Task.isCancelled { translator.captionExpired(caption.id) }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: translator.caption)
        .onDeviceTranslation(onDevice)
    }
}
