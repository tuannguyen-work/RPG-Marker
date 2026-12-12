//
//  GameCheats.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import Foundation
import WebKit

/// What the pause menu's Cheats page can change in the game that is running. Each runtime
/// provides its own way in: JavaScript for MV and MZ, Ruby for XP, VX and VX Ace, the Player's own
/// functions for 2000 and 2003.
@MainActor
struct GameCheats {
    enum List: String, CaseIterable, Identifiable {
        case items, variables, switches
        var id: Self { self }
    }

    /// An item (value = how many the party has), a variable (its number) or a switch (0 or 1).
    struct Entry: Identifiable, Equatable {
        let id: Int
        let name: String
        var value: Int
    }

    var addGold: (Int) async -> Void
    var healParty: () async -> Void
    var levelUp: () async -> Void
    /// Nil where the engine has no switch for random battles.
    var setNoEncounters: ((Bool) async -> Void)?
    var setWalkThroughWalls: (Bool) async -> Void
    var list: (List) async -> [Entry]
    /// Items: the new count. Variables: the new value. Switches: 0 or 1.
    var set: (List, Entry, Int) async -> Void

    /// "id<TAB>value<TAB>name" per line.
    static func entries(from text: String) -> [Entry] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let id = Int(parts[0]), let value = Int(parts[1]) else { return nil }
            let name = parts[2].trimmingCharacters(in: .whitespaces)
            return Entry(id: id, name: name.isEmpty ? "#\(id)" : name, value: value)
        }
    }

    // MARK: - MV / MZ

    static func web(_ session: WebGameSession) -> GameCheats {
        @MainActor func run(_ script: String) async -> String {
            let wrapped = "(function () { try { \(script) } catch (e) { return 'error: ' + e; } })()"
            return (try? await session.webView.evaluateJavaScript(wrapped) as? String) ?? ""
        }
        let rows = "function row(id, value, name) { return id + '\\t' + value + '\\t' + String(name || '').replace(/[\\t\\n\\r]/g, ' '); }"
        return GameCheats(
            addGold: { _ = await run("$gameParty.gainGold(\($0)); return 'ok';") },
            healParty: { _ = await run("$gameParty.members().forEach(function (a) { a.recoverAll(); }); return 'ok';") },
            levelUp: { _ = await run("$gameParty.members().forEach(function (a) { a.changeLevel(a.level + 1, false); }); return 'ok';") },
            setNoEncounters: { off in
                _ = await run("""
                    if (!$gamePlayer.__qpCanEncounter) $gamePlayer.__qpCanEncounter = $gamePlayer.canEncounter;
                    $gamePlayer.canEncounter = \(off) ? function () { return false; } : $gamePlayer.__qpCanEncounter;
                    return 'ok';
                    """)
            },
            setWalkThroughWalls: { on in _ = await run("$gamePlayer.setThrough(\(on)); return 'ok';") },
            list: { list in
                let body: String = switch list {
                case .items:
                    "return $dataItems.filter(function (i) { return i && i.name; }).map(function (i) { return row(i.id, $gameParty.numItems(i), i.name); }).join('\\n');"
                case .variables:
                    "var out = []; for (var i = 1; i < $dataSystem.variables.length; i++) { var v = $gameVariables.value(i); out.push(row(i, typeof v === 'number' ? Math.floor(v) : 0, $dataSystem.variables[i])); } return out.join('\\n');"
                case .switches:
                    "var out = []; for (var i = 1; i < $dataSystem.switches.length; i++) { out.push(row(i, $gameSwitches.value(i) ? 1 : 0, $dataSystem.switches[i])); } return out.join('\\n');"
                }
                return entries(from: await run(rows + body))
            },
            set: { list, entry, value in
                switch list {
                case .items: _ = await run("var item = $dataItems[\(entry.id)]; $gameParty.gainItem(item, \(value) - $gameParty.numItems(item)); return 'ok';")
                case .variables: _ = await run("$gameVariables.setValue(\(entry.id), \(value)); return 'ok';")
                case .switches: _ = await run("$gameSwitches.setValue(\(entry.id), \(value != 0)); return 'ok';")
                }
            }
        )
    }

    // MARK: - XP / VX / VX Ace

    /// Defined in the game's Ruby the first time a cheat runs. XP keeps its party in `actors` and
    /// counts items by id; VX and VX Ace use `members` and the item itself. Pokémon Essentials
    /// games keep money and the party in $Trainer.
    private static let rubyHelpers = #"""
        unless defined?(MKXPZCheat)
          module MKXPZCheat
            def self.xp?; $game_party && !$game_party.respond_to?(:members); end
            def self.party; $game_party ? (xp? ? $game_party.actors : $game_party.members) : []; end
            def self.trainer; (defined?($Trainer) && $Trainer && $Trainer.respond_to?(:party)) ? $Trainer : nil; end
            def self.gold(n)
              if trainer && trainer.respond_to?(:money=) then trainer.money = [trainer.money + n, 0].max
              elsif $game_party then $game_party.gain_gold(n) end
              "ok"
            end
            def self.heal
              if trainer then trainer.party.each { |p| p.heal rescue nil } else party.each { |a| a.recover_all } end
              "ok"
            end
            def self.level
              if trainer
                trainer.party.each { |p| (p.level += 1; p.calcStats) rescue nil }
              else
                party.each { |a| a.respond_to?(:change_level) ? a.change_level(a.level + 1, false) : (a.level += 1) }
              end
              "ok"
            end
            def self.encounters(off)
              $game_system.encounter_disabled = off if $game_system && $game_system.respond_to?(:encounter_disabled=)
              "ok"
            end
            def self.through(on); $game_player.instance_variable_set(:@through, on) if $game_player; "ok"; end
            def self.row(id, value, name); "#{id}\t#{value}\t#{name.to_s.gsub(/[\t\n\r]/, ' ')}"; end
            def self.count(item, id); xp? ? $game_party.item_number(id) : $game_party.item_number(item); end
            def self.items
              return "" unless $data_items && $game_party
              rows = []
              $data_items.each_with_index { |item, id| rows << row(id, count(item, id), item.name) if item && !item.name.to_s.empty? }
              rows.join("\n")
            end
            def self.set_item(id, n)
              item = $data_items[id]
              return "" unless item
              change = n - count(item, id)
              xp? ? (change >= 0 ? $game_party.gain_item(id, change) : $game_party.lose_item(id, -change)) : $game_party.gain_item(item, change)
              "ok"
            end
            def self.names(kind); ($data_system && $data_system.respond_to?(kind)) ? $data_system.send(kind) : []; end
            def self.variables
              list = names(:variables)
              (1...list.size).map { |i| v = $game_variables[i]; row(i, v.is_a?(Numeric) ? v.to_i : 0, list[i]) }.join("\n")
            end
            def self.switches
              list = names(:switches)
              (1...list.size).map { |i| row(i, $game_switches[i] ? 1 : 0, list[i]) }.join("\n")
            end
            def self.refresh; $game_map.need_refresh = true if $game_map && $game_map.respond_to?(:need_refresh=); "ok"; end
          end
        end

        """#

    static func rgss() -> GameCheats {
        @MainActor func run(_ script: String) async -> String {
            await withCheckedContinuation { continuation in
                MKXPRunScript(rubyHelpers + script) { continuation.resume(returning: $0 ?? "") }
            }
        }
        return GameCheats(
            addGold: { _ = await run("MKXPZCheat.gold(\($0))") },
            healParty: { _ = await run("MKXPZCheat.heal") },
            levelUp: { _ = await run("MKXPZCheat.level") },
            setNoEncounters: { off in _ = await run("MKXPZCheat.encounters(\(off))") },
            setWalkThroughWalls: { on in _ = await run("MKXPZCheat.through(\(on))") },
            list: { list in entries(from: await run("MKXPZCheat.\(list.rawValue)")) },
            set: { list, entry, value in
                switch list {
                case .items: _ = await run("MKXPZCheat.set_item(\(entry.id), \(value))")
                case .variables: _ = await run("$game_variables[\(entry.id)] = \(value); MKXPZCheat.refresh")
                case .switches: _ = await run("$game_switches[\(entry.id)] = \(value != 0); MKXPZCheat.refresh")
                }
            }
        )
    }

    // MARK: - 2000 / 2003

    static func easyRPG() -> GameCheats {
        GameCheats(
            addGold: { _ = EasyRPGCheat("gold", Int32($0), 0) },
            healParty: { _ = EasyRPGCheat("heal", 0, 0) },
            levelUp: { _ = EasyRPGCheat("level", 0, 0) },
            setNoEncounters: nil,
            setWalkThroughWalls: { on in _ = EasyRPGCheat("through", on ? 1 : 0, 0) },
            list: { list in entries(from: EasyRPGCheat(list.rawValue, 0, 0) ?? "") },
            set: { list, entry, value in
                switch list {
                case .items: _ = EasyRPGCheat("setitem", Int32(entry.id), Int32(value - entry.value))
                case .variables: _ = EasyRPGCheat("setvariable", Int32(entry.id), Int32(value))
                case .switches: _ = EasyRPGCheat("setswitch", Int32(entry.id), Int32(value))
                }
            }
        )
    }
}
