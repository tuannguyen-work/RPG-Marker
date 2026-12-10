//
//  MKXPBridge.h
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//
//  C interface between the app and mkxp-z (RPG Maker XP / VX / VX Ace runtime).
//

#ifndef MKXPBridge_h
#define MKXPBridge_h

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Whether this build links mkxp-z (see ThirdParty/mkxp-ios/build.sh).
bool MKXPIsAvailable(void);

@class UIViewController;

/// Starts the game in `gameRoot` (the folder with Game.ini) from the main run loop and calls
/// `completion` with mkxp-z's exit status once it quits. SDL runs its own event loop meanwhile.
void MKXPStartGame(const char *gameRoot, void (^completion)(int status));

/// Provides the view controller laid over the game (on-screen controls, pause menu). It is asked
/// for on the main thread once the game's window and GL view exist.
void MKXPSetOverlayProvider(UIViewController *(^provider)(void));

/// Reports how far the next game has loaded, on the main thread: `progress` (0...1) while mkxp-z
/// prepares the game's scripts, then `finished` once the game shows its first frame.
void MKXPSetLoadingHandler(void (^handler)(double progress, bool finished));

/// Presses or releases a key, as an SDL scancode (e.g. 40 = Return).
void MKXPSetKey(int scancode, bool pressed);

/// Moves the game's mouse pointer to (`x`, `y`), both measured in widths of the game window (x from
/// 0 to 1, y from 0 to height / width), and sets its buttons (bit 0 = left, bit 1 = right).
/// Touches on the game are passed on this way, for games played with the mouse.
void MKXPSetPointer(double x, double y, int buttons);

/// Fast-forward: the game runs `speed` times faster (1 = normal). Reset to 1 for every game.
void MKXPSetSpeed(int speed);

/// Asks the game to save (1) or load its last save (2) from the pause menu. The result arrives
/// through the game action handler: action, then 1 = done, 0 = failed, 2 = not possible right
/// now, 3 = nothing to load. Action 0 reports, once the game has started, whether it supports
/// this (result 1).
void MKXPRequestGameAction(int action);
void MKXPSetGameActionHandler(void (^handler)(int action, int result));

/// Frames the game has shown since the last call (to measure its frame rate).
int MKXPTakeFrameCount(void);

/// Halts the game and its audio, or resumes them.
void MKXPSetPaused(bool paused);

/// Asks the running game to quit, as closing its window would.
void MKXPRequestQuit(void);

#ifdef __cplusplus
}
#endif

#endif
