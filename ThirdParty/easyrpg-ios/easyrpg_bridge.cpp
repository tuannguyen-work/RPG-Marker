// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//
// The functions the app calls to run an RPG Maker 2000/2003 game with EasyRPG Player. They are the
// only symbols of the Player's library that stay visible (exported_symbols.txt).
#include <atomic>
#include <string>
#include <vector>
#include <SDL.h>
#include <cstring>
#include <lcf/data.h>
#include "game_actor.h"
#include "game_party.h"
#include "game_player.h"
#include "game_switches.h"
#include "game_variables.h"
#include "input.h"
#include "main_data.h"
#include "output.h"
#include "player.h"
#include "scene.h"

namespace {

std::atomic<bool> running{false};

void pushWindowEvent(Uint8 kind) {
	SDL_Event event;
	SDL_zero(event);
	event.type = SDL_WINDOWEVENT;
	event.window.event = kind;
	SDL_PushEvent(&event);
}

void pushKey(int scancode, bool pressed) {
	SDL_Event event;
	SDL_zero(event);
	event.type = pressed ? SDL_KEYDOWN : SDL_KEYUP;
	event.key.state = pressed ? SDL_PRESSED : SDL_RELEASED;
	event.key.keysym.scancode = (SDL_Scancode)scancode;
	event.key.keysym.sym = SDL_GetKeyFromScancode((SDL_Scancode)scancode);
	SDL_PushEvent(&event);
}

}

extern "C" {

// Runs the game on the calling thread (the main thread: SDL's window lives there) until it quits;
// returns the Player's exit code. `argv` are the Player's command-line options, without the program
// name. `window_ready` is called once the game's window exists, before its first frame.
int easyrpg_run(int argc, const char *const *argv, void (*window_ready)(void)) {
	std::vector<std::string> arguments = {"easyrpg-player"};
	arguments.insert(arguments.end(), argv, argv + argc);

	SDL_SetMainReady();
	Player::exit_flag = false;
	Player::reset_flag = false;
	Player::exit_code = 0;
	running = true;
	try {
		Player::Init(std::move(arguments));
		// The second fast-forward speed of the app's controls (the first one is the Player's own x3).
		if (Input::GetInputSource()) {
			Input::GetInputSource()->GetConfig().speed_modifier_b.Set(5);
		}
		if (window_ready) window_ready();
		Player::Run();
	} catch (const Output::FatalError&) {
		// The error was shown on screen (output.cpp); leave as a normal quit does.
		try {
			Scene::PopUntil(Scene::Null);
			Player::Exit();
		} catch (...) {
		}
	}
	running = false;
	return Player::exit_code;
}

// Asks the running game to quit, from any thread; easyrpg_run returns soon after.
void easyrpg_request_exit(void) {
	if (!running) return;
	SDL_Event event;
	SDL_zero(event);
	event.type = SDL_QUIT;
	SDL_PushEvent(&event);
}

// Presses or releases a key (an SDL scancode), from any thread.
void easyrpg_set_key(int scancode, int pressed) {
	if (running) pushKey(scancode, pressed != 0);
}

// Pauses the game and its sound, or resumes it: the Player does this when its window loses and
// regains focus (--pause-focus-lost).
void easyrpg_set_paused(int paused) {
	if (running) pushWindowEvent(paused ? SDL_WINDOWEVENT_FOCUS_LOST : SDL_WINDOWEVENT_FOCUS_GAINED);
}

// 1 = normal speed, 3 and 5 = fast-forward: the Player's two fast-forward keys, held down.
void easyrpg_set_speed(int speed) {
	if (!running) return;
	pushKey(SDL_SCANCODE_F, speed == 3);
	pushKey(SDL_SCANCODE_G, speed >= 5);
}

// The app's Cheats page. Called on the main thread, where the game runs. Lists come back in `out`
// as lines of "id<TAB>value<TAB>name". Returns 0 when no game is loaded.
int easyrpg_cheat(const char *command, int a, int b, char *out, int capacity) {
	if (out && capacity > 0) out[0] = 0;
	if (!running || !Main_Data::game_party || !Main_Data::game_variables || !Main_Data::game_switches) return 0;
	std::string name = command ? command : "";
	std::string text;
	auto row = [&text](int id, long value, std::string_view label) {
		std::string clean(label);
		for (char &c : clean) if (c == '\t' || c == '\n' || c == '\r') c = ' ';
		text += std::to_string(id) + "\t" + std::to_string(value) + "\t" + clean + "\n";
	};

	if (name == "gold") {
		Main_Data::game_party->GainGold(a);
	} else if (name == "heal") {
		for (Game_Actor *actor : Main_Data::game_party->GetActors()) actor->FullHeal();
	} else if (name == "level") {
		for (Game_Actor *actor : Main_Data::game_party->GetActors()) {
			if (actor->GetLevel() < actor->GetMaxLevel()) actor->ChangeLevel(actor->GetLevel() + 1, nullptr);
		}
	} else if (name == "through") {
		if (Main_Data::game_player) Main_Data::game_player->SetThrough(a != 0);
	} else if (name == "items") {
		for (const auto &item : lcf::Data::items) {
			if (!item.name.empty()) row(item.ID, Main_Data::game_party->GetItemCount(item.ID), lcf::ToString(item.name));
		}
	} else if (name == "setitem") {
		if (b >= 0) Main_Data::game_party->AddItem(a, b); else Main_Data::game_party->RemoveItem(a, -b);
	} else if (name == "variables") {
		// The database's list: the game's own storage only grows as variables are first written.
		for (const auto &variable : lcf::Data::variables) {
			row(variable.ID, Main_Data::game_variables->Get(variable.ID), lcf::ToString(variable.name));
		}
	} else if (name == "setvariable") {
		Main_Data::game_variables->Set(a, b);
	} else if (name == "switches") {
		for (const auto &item : lcf::Data::switches) {
			row(item.ID, Main_Data::game_switches->Get(item.ID) ? 1 : 0, lcf::ToString(item.name));
		}
	} else if (name == "setswitch") {
		Main_Data::game_switches->Set(a, b != 0);
	} else {
		return 0;
	}
	if (out && capacity > 0) {
		std::strncpy(out, text.c_str(), (size_t)capacity - 1);
		out[capacity - 1] = 0;
	}
	return 1;
}

}
