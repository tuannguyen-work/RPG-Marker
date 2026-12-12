//
//  EasyRPGBridge.h
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//
//  Starts and steers EasyRPG Player, the RPG Maker 2000/2003 runtime (ThirdParty/easyrpg-ios).
//  Like mkxp-z it shows the game in an SDL window over the app; the overlay set with
//  MKXPSetOverlayProvider is laid over that window.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// Starts a game from the main run loop. `arguments` are EasyRPG Player's command-line options.
/// `windowReady` is called on the main thread when the game's window exists (its controls are
/// installed by then); `completion` with the Player's exit status once the game has quit.
void EasyRPGStartGame(NSArray<NSString *> *arguments, void (^windowReady)(void), void (^completion)(int status));

/// Presses or releases a key (SDL scancode).
void EasyRPGSetKey(int scancode, bool pressed);

/// Pauses the game and its sound, or resumes it.
void EasyRPGSetPaused(bool paused);

/// 1 = normal speed, 3 or 5 = fast-forward.
void EasyRPGSetSpeed(int speed);

/// Asks the game to quit; `completion` of EasyRPGStartGame follows.
void EasyRPGRequestQuit(void);

/// The Cheats page (main thread): "gold" a, "heal", "level", "through" 0/1, "setitem" id count,
/// "setvariable" id value, "setswitch" id 0/1, and the lists "items", "variables", "switches",
/// which return lines of "id<TAB>value<TAB>name". Nil when no game is loaded.
NSString * _Nullable EasyRPGCheat(NSString *command, int a, int b);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
