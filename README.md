# Assigned Suits

A Barotrauma Lua mod for assigning diving suits to specific crew members, for singleplayer and multiplayer. Bots take their own suit first.

Not yet tested with SBAI (3822006749).

## Requirements

- **Lua For Barotrauma** (Workshop 2559634234), on the client and on the server. In multiplayer, every player needs it.
- Barotrauma 1.15.34.1.

## Features and rules

- **Ownership.** Each suit remembers its owner as an item tag, `suitowner:<encoded name>`, keyed by the character's name (not case-sensitive). The tag is saved with the campaign and survives a save and reload.
  - Only diving suits can be assigned: the vanilla diving, abyss, combat, respawn and broken suits, the clown exosuit, PUCS and the exosuit, plus modded suits worn as outer clothes.
  - Diving masks, oxygen tanks and lockers can't be assigned.
- **Bots.** When a bot looks for a diving suit, it ranks the suits it can use in three tiers:
  1. its own suit;
  2. unassigned suits;
  3. other crew members' suits.

  The bot first looks only at the best tier that has a usable suit on the sub. If every suit in that tier turns out to be out of reach, it moves on to the next tier and searches again. So it takes another crew member's suit only when it can't use any own or unassigned suit. Within a tier, the game's usual choice decides (distance, condition, depth rating). Masks and other gear are left to the game. Only your own crew's bots are affected; outpost NPCs and other teams keep the game's choice. This works with the LuaCs Lua sandbox on (the default). If any part of the bot logic fails (for example after a game update), the mod switches bot suit preference off until the Lua reloads, so bots behave exactly as in vanilla. `assignedsuits status` then shows the patches as `OFF`.
- **Picker and tooltips.** Press **F7** while hovering over a suit's inventory slot, looking at a suit or a locker that holds one suit, or wearing a suit. A crew picker opens; choose someone to assign the suit to, or press **Unassign Suit**. Suit tooltips and the world HUD show `Assigned to: <name>`. The hotkey does nothing while you type in chat or the console.
- **Multiplayer permissions** (decided by the server; singleplayer has no restrictions):
  - Admins (Console Commands or Manage Campaign permission) and a living **captain** may assign any suit to anyone and unassign any suit.
  - Everyone else may assign a suit **only to their own character**, and only when the suit is unassigned or already theirs. They may unassign only their own suit. Anything else is refused with a chat reply: "You can only assign suits to yourself; ask the captain or an admin."
  - The picker of a player without these rights lists only their own character.
- **Sync.** The server sends assignment changes to every client, and a full list to anyone joining mid-round.

## Commands

Chat commands act on the hovered, looked-at or worn suit:

- `!assignsuit <name|me>`: assigns the suit. The name can be part of a crew member's name.
- `!unassignsuit`: clears the suit's owner.
- `!suits`: lists the assigned suits and counts the unassigned ones.

Console (**F3**): `assignedsuits [list | assign <name|me> | unassign | hotkey <key> | reload | debug <on|off> | help]`.
`assignedsuits` on its own shows the version, the settings, the state of each game patch and the assigned suits. The server console has admin rights.

## Configuration

The mod writes `AssignedSuits.json` in the game's save folder (`Game.SaveFolder`) on first run. Each save keeps the previous file as `AssignedSuits.json.bak`.

| Key | Default | Meaning |
|---|---|---|
| `hotkey` | `"F7"` | Picker hotkey. Modifiers are allowed, e.g. `Ctrl+Shift+U`. Change it in game with `assignedsuits hotkey <key>`. |
| `enableTooltip` | `true` | Shows `Assigned to:` in suit tooltips and the world HUD. |
| `enableBotAI` | `true` | Applies the bot tiers. |
| `debug` | `false` | Extra logging. |

Older config files may still contain `emergencyOxygenThreshold`, `ownSuitPriorityMultiplier` or `otherSuitPriorityMultiplier`. The mod no longer uses these keys and ignores them.

## Known issues

- **Custom save path.** LuaCs only lets mods write under the default save folder. If you set a custom save path in the game settings, the config can't be written; the mod logs the error and uses the defaults.
- **Renaming.** Ownership follows the character's name. A renamed character loses its suits, and two crew members with the same name share them.
- **Shallow own suit.** When the game isn't forcing a bot to find better pressure protection, a bot may take its own suit even when that suit isn't rated for the current depth and an unassigned one is.
- **Unreachable suits cost time.** Each tier whose suits all turn out to be out of reach costs the bot one more search, so it may take a moment longer to fall back to an unassigned or someone else's suit.

## Verification

From the repo root:

```powershell
lua tests/run_tests.lua
pwsh -NoProfile -File tools/run_moonsharp.ps1
luacheck --config tests/.luacheckrc AssignedSuits/Lua tests/run_tests.lua
```

The first command runs the tests on reference Lua. The second runs them on the MoonSharp build that LuaCs uses in the game. The third lints the mod and the tests. In-game checks are in [TESTING.md](TESTING.md).
