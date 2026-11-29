//
//  GameAudioSession.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import AVFoundation
import os

/// Audio session while a game runs. Without one, iOS uses Solo Ambient, which the Ring/Silent switch
/// mutes: games would be silent on most phones. Playback plays regardless of the switch, as games
/// and video apps do, and other apps' audio resumes once the game ends.
enum GameAudioSession {
    static func begin() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            Logger.runtime.error("Audio session setup failed: \(error.localizedDescription)")
        }
    }

    static func end() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            Logger.runtime.error("Audio session deactivation failed: \(error.localizedDescription)")
        }
    }
}
