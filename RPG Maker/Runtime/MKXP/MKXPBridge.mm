//
//  MKXPBridge.mm
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

#import "MKXPBridge.h"
#import <UIKit/UIKit.h>
#import <OpenGLES/EAGL.h>
#import <objc/runtime.h>
#include <stdlib.h>
#include <atomic>

#if MKXPZ_AVAILABLE

// Only the handful of SDL declarations the bridge needs, to avoid depending on SDL's headers.
extern "C" {
typedef struct SDL_Window SDL_Window;
typedef union { unsigned int type; unsigned char padding[56]; } SDL_Event;
enum { SDL_QUIT = 0x100, SDL_APP_WILLENTERBACKGROUND = 0x103, SDL_APP_DIDENTERFOREGROUND = 0x106 };
int SDL_main(int argc, char *argv[]);
void SDL_SetMainReady(void);
SDL_Window *SDL_GL_GetCurrentWindow(void);
void SDL_GL_GetDrawableSize(SDL_Window *window, int *w, int *h);
int SDL_PushEvent(SDL_Event *event);

// Input injection from the RPGPlayer fork (src/eventthread.cpp): works for quick taps too.
void mkxpz_set_library_injected_key_state(int scancode, int pressed);
void mkxpz_reset_library_injected_key_state(void);
// The mouse pointer (ThirdParty/mkxp-ios/patches: src/eventthread.cpp).
void mkxpz_set_library_pointer_state(double widthsX, double widthsY, int buttons);
void mkxpz_reset_library_pointer_state(void);
// Fast-forward (ThirdParty/mkxp-ios/patches: src/display/graphics.cpp).
void mkxpz_set_speed(int speed);
// Quick save / load requests (ThirdParty/mkxp-ios/patches: ios/binding-mri-ios.cpp).
void mkxpz_request_game_action(int action);
// Scripts for the game's own thread, e.g. the Cheats page (same file).
void mkxpz_request_script(int identifier, const char *ruby);
void mkxpz_reset_scripts(void);

// ---- Symbols mkxp-z (RPGPlayer iOS fork) expects the host app to provide.

/// 1 = errors, 2 = +ok, 3 = +info, 4 = +debug.
int g_mkxpz_log_level = 2;

/// Drawable size of the GL view in pixels.
void mkxpz_get_ios_screen_size(int *w, int *h) {
    *w = 0;
    *h = 0;
    if (SDL_Window *window = SDL_GL_GetCurrentWindow()) {
        SDL_GL_GetDrawableSize(window, w, h);
    }
}

/// SDL draws into its own framebuffer object instead of 0; mkxp-z must render into it.
/// Called on mkxp-z's render thread right after it made SDL's GL context current. The main thread
/// is busy running SDL's event loop, so everything is read from that context: SDL's EAGLContext
/// subclass keeps a reference to its view, which owns the framebuffer.
static void installOverlay(void);

unsigned int mkxpz_get_sdl_framebuffer(void) {
    // The GL view now exists: lay the app's controls over it (the main queue is free, see MKXPStartGame).
    dispatch_async(dispatch_get_main_queue(), ^{ installOverlay(); });

    EAGLContext *context = [EAGLContext currentContext];
    if (![context respondsToSelector:NSSelectorFromString(@"sdlView")]) return 0;
    id view = [context valueForKey:@"sdlView"];
    if (!view) return 0;
    if ([view respondsToSelector:NSSelectorFromString(@"drawableFramebuffer")]) {
        return [[view valueForKey:@"drawableFramebuffer"] unsignedIntValue];
    }
    Ivar ivar = class_getInstanceVariable([view class], "viewFramebuffer");
    return ivar ? *(unsigned int *)((uint8_t *)(__bridge void *)view + ivar_getOffset(ivar)) : 0;
}

// ---- Loading progress (hooks added by ThirdParty/mkxp-ios/patches), called on the RGSS thread.

static void (^loadingHandler)(double progress, bool finished);
static std::atomic<bool> firstFramePresented{false};

static void reportLoading(double progress, bool finished) {
    void (^handler)(double, bool) = loadingHandler;
    if (!handler) return;
    dispatch_async(dispatch_get_main_queue(), ^{ handler(progress, finished); });
}

/// Each of the game's scripts has been prepared (decompressed and patched for Ruby 3), which is
/// most of the loading time for large games.
void mkxpz_host_loading_progress(long done, long total) {
    if (total > 0 && !firstFramePresented.load()) reportLoading((double)done / (double)total, false);
}

static void (^gameActionHandler)(int action, int result);

/// The game's answer to a quick save / load request, on the RGSS thread.
void mkxpz_host_game_action_result(int action, int result) {
    void (^handler)(int, int) = gameActionHandler;
    if (handler) dispatch_async(dispatch_get_main_queue(), ^{ handler(action, result); });
}

static NSMutableDictionary<NSNumber *, void (^)(NSString *)> *scriptHandlers;
static int nextScriptIdentifier = 1;

static void (^textHandler)(NSString *report);

/// What a script returned, on the RGSS thread. Number 0 is not a script: it is text the game drew
/// without a translation (live translation, see the Main patch).
void mkxpz_host_script_result(int identifier, const char *result) {
    NSString *text = result ? (@(result) ?: @"") : @"";
    if (identifier == 0) {
        void (^handler)(NSString *) = textHandler;
        if (handler) dispatch_async(dispatch_get_main_queue(), ^{ handler(text); });
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^handler)(NSString *) = scriptHandlers[@(identifier)];
        [scriptHandlers removeObjectForKey:@(identifier)];
        if (handler) handler(text);
    });
}

static std::atomic<int> framesPresented{0};

/// Called after every frame: the first one of a game ends its loading screen.
void mkxpz_host_frame_presented(void) {
    framesPresented.fetch_add(1, std::memory_order_relaxed);
    if (!firstFramePresented.exchange(true)) reportLoading(1, true);
}
}

void MKXPSetLoadingHandler(void (^handler)(double progress, bool finished)) {
    loadingHandler = [handler copy];
}

bool MKXPIsAvailable(void) { return true; }

static UIViewController *(^overlayProvider)(void);
static UIViewController *installedOverlay;

void MKXPSetOverlayProvider(UIViewController *(^provider)(void)) {
    overlayProvider = [provider copy];
}

static void installOverlay(void) {
    if (!overlayProvider || installedOverlay) return;
    Class sdlWindowClass = NSClassFromString(@"SDL_uikitwindow");
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            UIViewController *root = window.rootViewController;
            if (![window isKindOfClass:sdlWindowClass] || !root) continue;
            UIViewController *overlay = overlayProvider();
            [root addChildViewController:overlay];
            overlay.view.frame = root.view.bounds;
            overlay.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            overlay.view.backgroundColor = UIColor.clearColor;
            [root.view addSubview:overlay.view];
            [overlay didMoveToParentViewController:root];
            installedOverlay = overlay;
            return;
        }
    }
}

void MKXPRunScript(NSString *ruby, void (^completion)(NSString *result)) {
    if (!scriptHandlers) scriptHandlers = [NSMutableDictionary dictionary];
    int identifier = nextScriptIdentifier++;
    scriptHandlers[@(identifier)] = [completion copy];
    mkxpz_request_script(identifier, ruby.UTF8String);
}

void MKXPSetTextHandler(void (^handler)(NSString *report)) {
    textHandler = [handler copy];
}

void MKXPInstallOverlay(void) { installOverlay(); }

UIImage *MKXPCaptureGame(void) {
    Class sdlWindowClass = NSClassFromString(@"SDL_uikitwindow");
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            UIView *view = window.rootViewController.view;
            if (![window isKindOfClass:sdlWindowClass] || !view) continue;
            // Without the app's controls and menus, which sit in the same view.
            BOOL wasHidden = installedOverlay.view.hidden;
            installedOverlay.view.hidden = YES;
            UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
            format.scale = 1;
            UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:view.bounds.size format:format];
            UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
                [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:YES];
            }];
            installedOverlay.view.hidden = wasHidden;
            return image;
        }
    }
    return nil;
}

void MKXPRemoveOverlay(void) {
    [installedOverlay willMoveToParentViewController:nil];
    [installedOverlay.view removeFromSuperview];
    [installedOverlay removeFromParentViewController];
    installedOverlay = nil;
}

static int runGame(const char *gameRoot) {
    if (const char *level = getenv("MKXPZ_LOG_LEVEL")) g_mkxpz_log_level = atoi(level);
    setenv("MKXPZ_GAME_ROOT", gameRoot, 1);
    // MIDI soundfont for games that don't name one (built into Assets.bundle by build.sh).
    NSString *soundFont = [NSBundle.mainBundle pathForResource:@"GeneralUser-GS" ofType:@"sf2" inDirectory:@"Assets.bundle"];
    if (soundFont) setenv("MKXPZ_SOUNDFONT", soundFont.fileSystemRepresentation, 1);
    // No Bluetooth: SDL's HIDAPI joystick driver scans for Bluetooth LE controllers with CoreBluetooth,
    // which asks for Bluetooth permission. Controllers aren't supported yet; touch controls are used.
    setenv("SDL_JOYSTICK_HIDAPI", "0", 1);
    // Controllers are read by the app (ExternalInput) and arrive as key presses, so a button isn't
    // also reported through SDL's own controller driver with a different meaning.
    setenv("SDL_JOYSTICK_MFI", "0", 1);
    static char name[] = "mkxp-z";
    char *argv[] = { name, NULL };

    mkxpz_reset_library_injected_key_state();
    mkxpz_reset_library_pointer_state();
    mkxpz_reset_scripts();
    [scriptHandlers removeAllObjects];
    firstFramePresented = false;
    mkxpz_set_speed(1);
    // SDL creates its window in the app's window scene (ThirdParty/mkxp-deps/patches).
    SDL_SetMainReady();
    int status = SDL_main(1, argv);

    MKXPRemoveOverlay();
    return status;
}

void MKXPStartGame(const char *gameRoot, void (^completion)(int status)) {
    NSString *root = @(gameRoot);
    // Run from a run-loop callout rather than a main-queue block: SDL_main doesn't return until the
    // game quits, and while it runs the main queue (Swift's MainActor, dispatch_async) must keep working.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        int status = runGame(root.fileSystemRepresentation);
        completion(status);
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void MKXPSetKey(int scancode, bool pressed) {
    mkxpz_set_library_injected_key_state(scancode, pressed ? 1 : 0);
}

void MKXPSetPointer(double x, double y, int buttons) {
    mkxpz_set_library_pointer_state(x, y, buttons);
}

int MKXPTakeFrameCount(void) {
    return framesPresented.exchange(0);
}

void MKXPSetSpeed(int speed) {
    mkxpz_set_speed(speed);
}

void MKXPRequestGameAction(int action) {
    mkxpz_request_game_action(action);
}

void MKXPSetGameActionHandler(void (^handler)(int action, int result)) {
    gameActionHandler = [handler copy];
}

void MKXPSetPaused(bool paused) {
    // mkxp-z's event filter halts its threads and audio device for these, as on app backgrounding.
    SDL_Event event = {};
    event.type = paused ? SDL_APP_WILLENTERBACKGROUND : SDL_APP_DIDENTERFOREGROUND;
    SDL_PushEvent(&event);
}

void MKXPRequestQuit(void) {
    SDL_Event event = {};
    event.type = SDL_QUIT;
    SDL_PushEvent(&event);
}

#else

bool MKXPIsAvailable(void) { return false; }
void MKXPStartGame(const char *gameRoot, void (^completion)(int status)) { completion(-1); }
void MKXPSetOverlayProvider(UIViewController *(^provider)(void)) {}
void MKXPInstallOverlay(void) {}
void MKXPRemoveOverlay(void) {}
UIImage *MKXPCaptureGame(void) { return nil; }
void MKXPRunScript(NSString *ruby, void (^completion)(NSString *result)) { completion(@""); }
void MKXPSetTextHandler(void (^handler)(NSString *report)) {}
void MKXPSetLoadingHandler(void (^handler)(double progress, bool finished)) {}
void MKXPSetKey(int scancode, bool pressed) {}
void MKXPSetPointer(double x, double y, int buttons) {}
int MKXPTakeFrameCount(void) { return 0; }
void MKXPSetSpeed(int speed) {}
void MKXPRequestGameAction(int action) {}
void MKXPSetGameActionHandler(void (^handler)(int action, int result)) {}
void MKXPSetPaused(bool paused) {}
void MKXPRequestQuit(void) {}

#endif
