# Assigned Suits

Lets you assign diving suits to specific crew members, in singleplayer and multiplayer. Bots take their own suit first, and one key tells every bot to suit up.

<!-- screenshot: docs/images/assigned-suits.png (in-game, added later) -->

## Get it

[Assigned Suits on the Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3855798324). To install it from this repo instead, copy the `AssignedSuits` folder into your Barotrauma `LocalMods` folder and enable it in **Settings → Mods**, with Lua For Barotrauma.

Requirements:

- **Lua For Barotrauma** (Workshop 2559634234), on the client and on the server. In multiplayer, every player needs it.
- Barotrauma 1.15.38.1 or later.

## What it does

- **Ownership.** Each suit remembers its owner, by the character's name. It is saved with the campaign. A person can own several suits. Only diving suits can be assigned: not diving masks, oxygen tanks or lockers.
- **Bots take their own suit first.** When a bot looks for a diving suit, it ranks the suits it can use: its own suit, then unassigned suits, then other crew members' suits. A suit that someone else is wearing or carrying doesn't count. Only your own crew's bots are affected.
- **Suit-up (F8).** Press **F8** to give every bot on your crew the game's own **Prepare for expedition** order, without the spare oxygen tanks and scooter the game would have them fetch first: each bot goes straight for a suit (its own first) and puts it on. Press **F8** again to dismiss those orders; bots then take their suits off once they're in a dry, safe room. In multiplayer only the captain or an admin can use it.
- **Home lockers** (off by default; `assignedsuits homelockers on`). Bots put an assigned suit back in its home locker instead of the nearest one, and `assignedsuits tidy` moves misplaced suits home.
- **Picker and tooltips.** Press **F7** while hovering over a suit's inventory slot, looking at a suit or a locker that holds one suit, or wearing a suit. A crew picker opens; choose someone to assign the suit to, or press **Unassign Suit**. Suit tooltips and the world HUD show `Assigned to: <name>`.
- **Multiplayer permissions** (decided by the server). Admins and a living captain may assign any suit to anyone. Everyone else may assign a suit only to their own character, one suit at a time. The server sends assignment changes to every client.
- **With other AI mods.** The bots' suit ranking also reaches other AI mods that choose a diving suit in their own code and ask the game whether a suit holds the depth's pressure (such as Crew Initiative, Workshop 3852883015).
- **Commands.** Chat: `!assignsuit <name|me>`, `!unassignsuit` and `!suits`. Console (F3): `assignedsuits help` lists every subcommand.

The full rules are in [docs/features.md](docs/features.md), and every command and the `AssignedSuits.json` settings are in [docs/commands-and-configuration.md](docs/commands-and-configuration.md).

## Testing status

- The Lua logic has offline tests run under MoonSharp, the Lua engine LuaCs uses.
- Tested in singleplayer next to Advanced AI - Smarter Bots (KAIO, Workshop 3822006749); see [KAIO-INTEGRATION.md](KAIO-INTEGRATION.md). The in-game checks are in [TESTING.md](TESTING.md).
- Multiplayer has not been tested.

## Settings

**Settings → Mod Settings → Assigned Suits**. Press **Apply** to use your changes. The settings are the same for every save, and they belong to the game on your computer (client-side): in multiplayer each player sets their own keys.

| Setting | Default | Meaning |
|---|---|---|
| Assign picker key | F7 | Opens the crew picker (see What it does above). Any key or mouse button. |
| Suit-up key | F8 | Suit-up and dismiss (see What it does above). In multiplayer only the captain or an admin can use it. |
| Take indoor suits off after a dismiss | on | After an F8 dismiss, bots also take off suits that can be worn indoors (PUCS and the like) and put them in a locker once their room is safe. It decides in singleplayer, read at each dismiss; in multiplayer the server's `AssignedSuits.json` (`dismissIndoorSuits`) decides. |

The page's **Reset** puts back the defaults above. If a key is also bound in **Controls**, one press does both. Neither key fires while you type in chat or the console, or while a menu that blocks input is open.

With the page in use, `assignedsuits` shows `KeySettings=on`. When the page can't be read (an older LuaCs without Mod Settings, for example, or a key that starts failing during play), the console shows `key settings unavailable (<why>); using hotkey=<key>, suitUpHotkey=<key> from AssignedSuits.json`, `assignedsuits` shows `KeySettings=OFF: <why>`, and the keys and the indoor-suits setting come from `AssignedSuits.json` as before (with modifiers such as `Ctrl+Shift+U`).

Changed a key in `AssignedSuits.json` with an earlier build? That key is not carried over: set it once on the page. The `hotkey` and `suitUpHotkey` entries stay in the file and count only when the page can't be read.

## Known issues

- **Custom save path.** LuaCs only lets mods write under the default save folder. If you set a custom save path in the game settings, the config can't be written; the mod logs the error and uses the defaults.
- **Not aboard.** In a sub-versus-sub round, a suit on the other team's main sub counts as aboard. A suit carried by someone outside your crew is listed as not aboard even while they are on your sub.
- **Renaming.** Ownership follows the character's name. A renamed character loses its suits, and two crew members with the same name share them.
- **Shallow own suit.** When the game isn't forcing a bot to find better pressure protection, a bot may take its own suit even when that suit isn't rated for the current depth and an unassigned one is.
- **Suit-up order slots.** The suit-up order behaves like a Prepare for expedition order you give by hand (top priority): it moves the bot's other orders down a slot, and when all three slots are full the lowest one is dropped.
- **Hand-given Prepare orders after a reload.** F8 recognises its own orders because they have no order giver. A Prepare for expedition order you gave by hand also loses its giver when the round loads before the giver is spawned: in singleplayer, when the crew member you control comes after that bot in the crew list; in multiplayer, when the player who gave it has left. F8 then treats that order as its own and dismisses it with the others.
- **Your own character in singleplayer.** F8 gives the character you control the suit-up order too, which takes one of its order slots like any other order.
- **Crew list icon.** In multiplayer the suit-up order doesn't show as an icon in other players' crew lists. The bots still follow it.
- **Tankless suits.** A bot wearing a suit with no oxygen tank in it may still take the suit off when it runs short of air in a breathable room. That's the game's own rule.
- **A suit that appears late.** New suits and lockers show at once. Only when the mod can't follow new items (`assignedsuits` then shows `NewItems=FAILED`) does it read the item lists instead, at most once a second, and rebuild them when the item count has changed. A new suit or locker can then take up to a second to show, and a suit that spawns in the same moment another item is removed can take up to five minutes to show in the homes report, tidy, `list`, `!suits` and the picker. Assigning it, a new round or `assignedsuits reload` shows it at once. The same goes for a suit locker that is built in the same moment another container is removed.
- **Unreachable suits cost time.** Each tier whose suits all turn out to be out of reach costs the bot one more search, so it may take a moment longer to fall back to an unassigned or someone else's suit.


## For developers

The test, lint and XML check commands are in [docs/development.md](docs/development.md). Run the tests with `lua tests/run_tests.lua` (or `pwsh -NoProfile -File tools/run_moonsharp.ps1` for MoonSharp) and lint with `luacheck --config tests/.luacheckrc AssignedSuits/Lua tests/run_tests.lua`. Changes are listed in [CHANGELOG.md](CHANGELOG.md).

<sub>🤖 Generated with [Claude Code](https://claude.com/claude-code), built with [Orc-istration](https://github.com/Co0pDawg/Orc-istration) 🧌 in [Orca ADE](https://github.com/stablyai/orca) 🐋</sub>
