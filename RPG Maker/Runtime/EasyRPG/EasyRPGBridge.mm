//
//  EasyRPGBridge.mm
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

#import "EasyRPGBridge.h"
#import "../MKXP/MKXPBridge.h"
#include <stdlib.h>
#include <vector>

// The library's only visible functions (ThirdParty/easyrpg-ios/easyrpg_bridge.cpp).
extern "C" {
int easyrpg_run(int argc, const char *const *argv, void (*window_ready)(void));
void easyrpg_request_exit(void);
void easyrpg_set_key(int scancode, int pressed);
void easyrpg_set_paused(int paused);
void easyrpg_set_speed(int speed);
int easyrpg_cheat(const char *command, int a, int b, char *out, int capacity);
}

static void (^pendingWindowReady)(void);

/// Called by the Player on the main thread once its window exists.
static void windowReady(void) {
    MKXPInstallOverlay();
    void (^handler)(void) = pendingWindowReady;
    pendingWindowReady = nil;
    if (handler) handler();
}

void EasyRPGStartGame(NSArray<NSString *> *arguments, void (^windowReadyHandler)(void), void (^completion)(int status)) {
    NSArray<NSString *> *options = [arguments copy];
    // From a run-loop callout, as mkxp-z is started: the Player's loop runs here until the game
    // quits, and it pumps the main run loop itself between frames, so the app's UI keeps working.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        // No Bluetooth scan for controllers (it would ask for Bluetooth permission), as for mkxp-z.
        setenv("SDL_JOYSTICK_HIDAPI", "0", 1);
        // Controllers are read by the app (ExternalInput) and arrive as key presses.
        setenv("SDL_JOYSTICK_MFI", "0", 1);
        // The Player doesn't say which way its window faces; without this SDL sizes it for portrait.
        setenv("SDL_IOS_ORIENTATIONS", "LandscapeLeft LandscapeRight", 1);
        std::vector<const char *> argv;
        for (NSString *option in options) argv.push_back(option.UTF8String);
        pendingWindowReady = [windowReadyHandler copy];
        int status = easyrpg_run((int)argv.size(), argv.data(), windowReady);
        pendingWindowReady = nil;
        MKXPRemoveOverlay();
        completion(status);
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void EasyRPGSetKey(int scancode, bool pressed) { easyrpg_set_key(scancode, pressed ? 1 : 0); }
void EasyRPGSetPaused(bool paused) { easyrpg_set_paused(paused ? 1 : 0); }
void EasyRPGSetSpeed(int speed) { easyrpg_set_speed(speed); }
void EasyRPGRequestQuit(void) { easyrpg_request_exit(); }

NSString *EasyRPGCheat(NSString *command, int a, int b) {
    static char buffer[1 << 18];
    if (!easyrpg_cheat(command.UTF8String, a, b, buffer, sizeof(buffer))) return nil;
    return [NSString stringWithUTF8String:buffer] ?: @"";
}
