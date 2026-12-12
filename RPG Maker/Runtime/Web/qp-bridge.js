// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//
// Injected at document start into every MV/MZ game page.
//
// - Replaces window.localStorage (MV, plugins) and, once the engine has loaded,
//   window.localforage (MZ) with stores persisted by the app, one file per key.
// - Exposes window.__qp for the app: key(), setSpeed(), setPaused(), patchEngine().
(() => {
  "use strict";

  const post = (message) => window.webkit.messageHandlers.qpStorage.postMessage(message);
  const initial = window.__QP_STORE__ || {};

  // Keys are namespaced on the native side: "ls:" = localStorage, "lf:" = localforage.
  function makeNamespace(prefix) {
    const data = new Map();
    for (const [key, value] of Object.entries(initial)) {
      if (key.startsWith(prefix)) data.set(key.slice(prefix.length), value);
    }
    return {
      data,
      get: (key) => (data.has(key) ? data.get(key) : null),
      set: (key, value) => {
        data.set(key, value);
        post({ op: "set", key: prefix + key, value });
      },
      remove: (key) => {
        if (data.delete(key)) post({ op: "remove", key: prefix + key });
      },
      clear: () => {
        for (const key of data.keys()) post({ op: "remove", key: prefix + key });
        data.clear();
      },
    };
  }

  const ls = makeNamespace("ls:");
  const localStorageShim = {
    getItem: (key) => ls.get(String(key)),
    setItem: (key, value) => ls.set(String(key), String(value)),
    removeItem: (key) => ls.remove(String(key)),
    clear: () => ls.clear(),
    key: (index) => Array.from(ls.data.keys())[index] ?? null,
    get length() { return ls.data.size; },
  };
  try {
    Object.defineProperty(window, "localStorage", { value: localStorageShim, configurable: true });
  } catch (error) {
    console.error("qp: cannot replace localStorage", error);
  }

  // localforage stores any value; MZ only stores strings, anything else goes through JSON.
  const lf = makeNamespace("lf:");
  const JSON_MARK = "\u0000qpjson:";
  const encode = (value) => (typeof value === "string" ? value : JSON_MARK + JSON.stringify(value));
  const decode = (value) => (value !== null && value.startsWith(JSON_MARK) ? JSON.parse(value.slice(JSON_MARK.length)) : value);
  const localforageShim = {
    setItem: (key, value) => { lf.set(String(key), encode(value)); return Promise.resolve(value); },
    getItem: (key) => Promise.resolve(decode(lf.get(String(key)))),
    removeItem: (key) => { lf.remove(String(key)); return Promise.resolve(); },
    keys: () => Promise.resolve(Array.from(lf.data.keys())),
    length: () => Promise.resolve(lf.data.size),
    clear: () => { lf.clear(); return Promise.resolve(); },
    ready: () => Promise.resolve(),
    config: () => true,
    createInstance: () => localforageShim,
  };

  let speed = 1;
  let paused = false;

  // ---- Translation table (original text → translation), swapped in as the game draws text ----
  const textTable = new Map(Object.entries(window.__QP_TEXT__ || {}));
  // Live translation: text drawn without a translation is reported to the app once, which
  // translates it and hands the result back through addTranslations().
  const liveText = !!window.__QP_LIVE__;
  const reportedText = new Set();
  function reportText(raw, converted, isMessage) {
    if (!liveText || typeof raw !== "string" || raw.length < 2 || reportedText.size > 20000) return;
    const key = (isMessage ? "m" : "t") + raw;
    if (reportedText.has(key)) return;
    reportedText.add(key);
    post({ op: "text", raw: raw, converted: typeof converted === "string" ? converted : null, message: !!isMessage });
  }
  function addTranslations(entries) {
    for (const [raw, translation] of Object.entries(entries || {})) textTable.set(raw, translation);
  }

  // One line or label, as it is in the table.
  function translateLine(text) {
    if (typeof text !== "string" || text === "") return text;
    const hit = textTable.get(text);
    if (hit !== undefined) return hit;
    const trimmed = text.trim();
    if (trimmed !== text && trimmed !== "") {
      const inner = textTable.get(trimmed);
      if (inner !== undefined) return text.replace(trimmed, () => inner);
    }
    return text;
  }

  // A message: the whole block when the table has it, otherwise line by line.
  function translateBlock(text) {
    if (typeof text !== "string" || text === "") return text;
    const body = text.replace(/\n+$/, "");
    const tail = text.slice(body.length);
    const hit = textTable.get(body);
    if (hit !== undefined) return hit + tail;
    if (body.indexOf("\n") < 0) return translateLine(body) + tail;
    return body.split("\n").map(translateLine).join("\n") + tail;
  }

  let textHooksInstalled = false;
  function installTextHooks() {
    if (textHooksInstalled) return;
    textHooksInstalled = true;
    // Messages, choices, help texts and everything else drawn with control codes.
    if (window.Window_Base && typeof Window_Base.prototype.convertEscapeCharacters === "function") {
      const convert = Window_Base.prototype.convertEscapeCharacters;
      Window_Base.prototype.convertEscapeCharacters = function (text) {
        const translated = translateBlock(text);
        const converted = convert.call(this, translated);
        if (liveText && translated === text) {
          reportText(text, converted, !!window.Window_Message && this instanceof Window_Message);
        }
        return converted;
      };
    }
    // Plain labels: menu commands, names, terms.
    if (window.Bitmap && typeof Bitmap.prototype.drawText === "function") {
      const drawText = Bitmap.prototype.drawText;
      Bitmap.prototype.drawText = function (text, ...rest) {
        if (typeof text !== "string") return drawText.call(this, text, ...rest);
        const translated = translateLine(text);
        // Messages are drawn one character at a time through here; only whole labels are reported.
        if (liveText && translated === text && text.length > 1) reportText(text, null, false);
        return drawText.call(this, translated, ...rest);
      };
      const measure = Bitmap.prototype.measureTextWidth;
      if (typeof measure === "function") {
        Bitmap.prototype.measureTextWidth = function (text) {
          return measure.call(this, typeof text === "string" ? translateLine(text) : text);
        };
      }
    }
  }

  // Called by the app right after rpg_managers.js / rmmz_managers.js is evaluated.
  function patchEngine() {
    if (window.StorageManager && typeof StorageManager.forageKey === "function") {
      window.localforage = localforageShim;
    }
    // `class` declarations (VorbisDecoder) are globals but not window properties: check the binding.
    if (window.Utils && typeof VorbisDecoder === "function") {
      // MZ: WebKit on iOS claims Ogg support but can't decode Vorbis with decodeAudioData,
      // so use the decoder MZ ships with instead.
      Utils.canPlayOgg = () => false;
    }
    if (window.SceneManager) {
      // The engine only updates while document.hasFocus(), which a web view hosted behind native
      // controls rarely has. The app decides instead: the game runs unless it is paused.
      SceneManager.isGameActive = () => !paused;
    }
    if (window.SceneManager && typeof SceneManager.determineRepeatNumber === "function") {
      // MZ: run several updates per frame when fast-forwarding.
      const original = SceneManager.determineRepeatNumber;
      SceneManager.determineRepeatNumber = function (deltaTime) {
        return original.call(this, deltaTime) * speed;
      };
    } else if (window.SceneManager && typeof SceneManager.updateMain === "function") {
      // MV: on iOS it takes its "mobile Safari" path (one update per animation frame, no focus check).
      // Run `speed` updates per frame, refreshing input between them, and none while paused.
      SceneManager.updateMain = function () {
        if (!paused) {
          for (let i = 0; i < speed; i++) {
            if (i > 0 && typeof this.updateInputData === "function") {
              inputTick++;
              this.updateInputData();
            }
            this.changeScene();
            this.updateScene();
          }
        }
        this.renderScene();
        this.requestUpdate();
      };
      // MV already reads input once per frame on iOS (SceneManager.update). Plugins that replace
      // updateMain with their own loop (e.g. YEP_FpsSynchOption) read it again, which ages every
      // press before the scene sees it, so Input.isTriggered never fires. Read it once per update.
      let inputTick = 0;
      let inputReadAt = -1;
      const update = SceneManager.update;
      SceneManager.update = function () {
        inputTick++;
        return update.apply(this, arguments);
      };
      const updateInputData = SceneManager.updateInputData;
      if (typeof updateInputData === "function") {
        SceneManager.updateInputData = function () {
          if (inputReadAt === inputTick) return;
          inputReadAt = inputTick;
          updateInputData.apply(this, arguments);
        };
      }
    }
    if ((textTable.size > 0 || liveText) && window.SceneManager && typeof SceneManager.run === "function") {
      // The window classes and the plugins load after this point; hook text when the game starts.
      const run = SceneManager.run;
      SceneManager.run = function () {
        installTextHooks();
        return run.apply(this, arguments);
      };
    }
    if (window.WebAudio && typeof WebAudio.prototype._onXhrLoad === "function") {
      // MV: audio the app converted from Ogg to WAV carries its loop points in response headers.
      const onXhrLoad = WebAudio.prototype._onXhrLoad;
      WebAudio.prototype._onXhrLoad = function (xhr) {
        onXhrLoad.call(this, xhr);
        const sampleRate = Number(xhr.getResponseHeader("X-QP-Sample-Rate"));
        if (sampleRate > 0) {
          this._sampleRate = sampleRate;
          this._loopStart = Number(xhr.getResponseHeader("X-QP-Loop-Start")) || 0;
          this._loopLength = Number(xhr.getResponseHeader("X-QP-Loop-Length")) || 0;
        }
      };
    }
  }

  function setSpeed(value) {
    speed = value;
  }

  // MV/MZ read event.keyCode, which KeyboardEvent's initializer can't set.
  function key(code, isDown) {
    const event = new KeyboardEvent(isDown ? "keydown" : "keyup", { bubbles: true, cancelable: true });
    Object.defineProperty(event, "keyCode", { get: () => code });
    Object.defineProperty(event, "which", { get: () => code });
    document.dispatchEvent(event);
  }

  function setPaused(value) {
    paused = value;
    // Both engines fade audio out/in this way when the page is hidden or shown.
    if (window.WebAudio && typeof WebAudio._onHide === "function") {
      value ? WebAudio._onHide() : WebAudio._onShow();
    }
  }

  window.__qp = { patchEngine, setSpeed, setPaused, key, addTranslations };

  // Report the game's resolution so the app can tell whether its controls cover the game.
  let reportedSize = "";
  setInterval(() => {
    if (!window.Graphics || !Graphics.width || !Graphics.height) return;
    const size = Graphics.width + "x" + Graphics.height;
    if (size === reportedSize) return;
    reportedSize = size;
    post({ op: "screen", width: Graphics.width, height: Graphics.height });
  }, 1000);

  // iOS fetches only a video's metadata until it plays, whatever `preload` says, so "canplay" and
  // "loadeddata" never come for a video that is waiting to be played. Games wait for exactly
  // that: MV's own Play Movie, and plugins that preload videos as textures and loop until they are
  // ready (a black screen forever). Prime each video the way a desktop browser preloads it: play
  // it muted until it can play, then put it back, unless the game has started it meanwhile.
  const priming = new WeakMap();
  const nativePlay = HTMLMediaElement.prototype.play;
  const finishPriming = (video, rewind) => {
    const state = priming.get(video);
    if (!state || state.done) return;
    state.done = true;
    video.removeEventListener("canplay", state.onCanPlay);
    if (rewind) {
      video.pause();
      try { video.currentTime = 0; } catch (error) { /* not seekable yet */ }
    }
    video.muted = state.wasMuted;
  };
  const prime = (video) => {
    if (priming.has(video) || video.preload === "none" || !video.paused || video.readyState >= 3) return;
    const state = { wasMuted: video.muted, done: false, onCanPlay: () => finishPriming(video, true) };
    priming.set(video, state);
    video.muted = true;
    video.playsInline = true;
    video.addEventListener("canplay", state.onCanPlay);
    const started = nativePlay.call(video);
    if (started && started.catch) started.catch(() => finishPriming(video, false));
  };
  HTMLMediaElement.prototype.play = function () {
    finishPriming(this, false); // the game plays it itself: hand it over as it is, with its sound
    return nativePlay.apply(this, arguments);
  };
  const nativeCreateElement = Document.prototype.createElement;
  Document.prototype.createElement = function (name, options) {
    const element = nativeCreateElement.call(this, name, options);
    if (String(name).toLowerCase() === "video") {
      element.addEventListener("loadedmetadata", () => {
        priming.delete(element); // a new source starts over
        prime(element);
      });
    }
    return element;
  };

  // Surface script errors and console warnings in the app's log.
  for (const level of ["error", "warn"]) {
    const original = console[level].bind(console);
    console[level] = (...args) => {
      original(...args);
      post({ op: "log", level, message: args.map(String).join(" ") });
    };
  }
  window.addEventListener("error", (event) => {
    post({ op: "log", level: "error", message: `${event.message} (${event.filename}:${event.lineno})` });
  });
  window.addEventListener("unhandledrejection", (event) => {
    post({ op: "log", level: "error", message: `Unhandled rejection: ${event.reason}` });
  });
})();
