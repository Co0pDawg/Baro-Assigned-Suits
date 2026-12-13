# Assigned Suits

A Barotrauma Lua mod for assigning diving suits to specific crew members, for singleplayer and multiplayer. Bots take their own suit first, and one key tells every bot to suit up.

Tested in singleplayer next to Advanced AI - Smarter Bots (KAIO, Workshop 3822006749); see "With other AI mods" below and `KAIO-INTEGRATION.md`.

## Requirements

- **Lua For Barotrauma** (Workshop 2559634234), on the client and on the server. In multiplayer, every player needs it.
- Barotrauma 1.15.38.1 or later.

## Features and rules

- **Ownership.** Each suit remembers its owner as an item tag, `suitowner:<encoded name>`, keyed by the character's name (not case-sensitive). The tag is saved with the campaign and survives a save and reload.
  - Only diving suits can be assigned: the vanilla diving, abyss, combat, respawn and broken suits, the clown exosuit, PUCS and the exosuit, plus modded suits worn as outer clothes.
  - Diving masks, oxygen tanks and lockers can't be assigned.
  - A person can own several suits. Assigning a suit to someone keeps the suits they already own.
- **Bots.** When a bot looks for a diving suit, it ranks the suits it can use in three tiers:
  1. its own suit;
  2. unassigned suits;
  3. other crew members' suits.

  A suit that someone else is wearing or carrying doesn't count. So if a bot owns an exosuit and a diving suit and you wear its exosuit, the bot takes its diving suit. The bot first looks only at the best tier that has a usable suit on the sub. If every suit in that tier turns out to be out of reach, it moves on to the next tier and searches again. So it takes another crew member's suit only when it can't use any own or unassigned suit. Within a tier, the game's usual choice decides (distance, condition, depth rating). Masks and other gear are left to the game. Only your own crew's bots are affected; outpost NPCs and other teams keep the game's choice. This works with the LuaCs Lua sandbox on (the default). If any part of the bot logic fails (for example after a game update), the mod switches bot suit preference off until the Lua reloads, so bots behave exactly as in vanilla. `assignedsuits status` then shows the patches as `OFF`.
- **Suit-up (F8).** Press **F8** to give every bot on your crew the game's own **Prepare for expedition** order, without the spare oxygen tanks and the scooter that the game would have them fetch first: each bot goes straight for a suit (its own first, by the tiers above), puts it on with whatever tank is in it, and keeps it on. A suit with an empty or missing tank gets a tank only when the bot next needs to dive. Press **F8** again to dismiss those orders; bots then take their suits off once they're in a dry, safe room. The order stays across campaign rounds until you dismiss it. Only bots on your own team get the order: the crew of an AI submarine you fight in a sub-versus-sub mission is left alone. The same goes for the picker, which lists only your own crew, and in singleplayer for the suit tiers. F8 never touches a Prepare for expedition order you gave by hand. In singleplayer the character you control gets the order and the dismissal too, so it suits up when you switch to another crew member; the text then reads `... and your character.` In multiplayer every player's character is skipped. The game itself never takes off a suit that can be worn indoors (PUCS, the exosuit and modded suits like them), so a dismiss also takes those off (on by default; **Take indoor suits off after a dismiss** in Mod Settings, see [Settings](#settings)): the dismiss text adds `; <n> indoor suits will come off.`, and for the next two minutes, every 5 seconds, each bot that had the order and wears one has it taken off once it is in a safe room (alive and awake, on its own team's main sub, not in water, in a room that isn't a wet room with at least 40% oxygen, and not ordered to suit up again). The suit goes straight into its home locker when it has a free slot there (recorded homes count here even while home lockers are off), else into a suit locker on the same sub that is nobody's home, with its oxygen tank still in it; when no locker takes it, it stays on. It is never dropped, and the character you control keeps its suit until you switch away. Each one prints `<bot>'s <suit> put in <locker> after the dismiss.` A new suit-up, the round end or the end of the two minutes stops it. If this fails, only it switches off (`assignedsuits status` shows `SuitUpIndoorOff` as `OFF`). In multiplayer only the captain or an admin can use it; anyone else gets "Only the captain or an admin can order everyone to suit up." If anything in suit-up fails, F8 is switched off (`assignedsuits status` shows `SuitUp` as `OFF`) and the rest of the mod keeps working.
- **Home lockers** (off by default; `assignedsuits homelockers on`). `assignedsuits homes` lists the suit lockers with a number (each locker that is a suit's home, and the other suit lockers on the same sub), the suits that call each one home and what it holds now. It marks the mix-ups with `<--`: `PROBLEM: <n> assigned suits share <n> slot(s)` on a home with more assigned suits than slots; `its home is Locker <n>` on an assigned suit sitting in another locker than its home; `in the way: this locker's own suits need the slot` on a suit with no claim on the locker (unassigned, or assigned with no home) that fills a slot one of the locker's own suits needs while it is out; and a `No home yet: <suit>` line for each assigned suit with no home. `assignedsuits tidy` moves misplaced suits at once, without a bot: each assigned suit that sits in another locker, or lies loose, on its home's sub goes home when the home has a slot for it (two suits in each other's homes swap), and a suit that is in the way moves to a locker on the same sub that is nobody's home, or is dropped where it is when there is none. Spares in a multi-slot home's free slots stay. Tidy makes no homes and does not split a shared one-slot home: a suit whose home is full stays where it is and is counted as "could not go home"; those need a hand-put (putting the suit in a locker by hand makes that locker its home). Tidy never moves a suit to another sub (an assigned suit sitting in a locker on another sub than its home is counted as "could not go home"), and leaves worn and carried suits alone. With home lockers on, the same tidy also runs by itself after you dismiss a suit-up with F8: every 15 seconds for two minutes, printing only when it moved a suit. Pressing F8 to suit up again, or the end of the round, stops it. If the automatic tidy fails, only it switches off until the Lua reloads (`assignedsuits status` shows `HomeLockerAutoTidy` as `OFF`); the command keeps working. When a bot puts away an assigned suit (taking it off after suit-up, cleaning up, and so on), it takes it back to that suit's home locker instead of the nearest one. The home is the diving suit locker the suit was in when it was assigned. When a player later puts the assigned suit into another diving suit locker, that locker becomes its home; bots moving suits never change a home. A worn or loose suit gets a home the first time a player puts it in a locker. If the home is one the game itself wouldn't pick right now (gone, broken, full, on a sub that isn't connected, locked to the bot, in use by someone else, too far away, or with no path to it, such as behind a welded door), the bot uses the game's usual choice. If the path check itself fails, only that check switches off (`assignedsuits status` shows `HomeLockerPath` as `OFF`) and home lockers keep working without it. Unassigning a suit keeps its home for the next owner; only `assignedsuits reset` (or `reset homes`) clears homes. Homes are recorded even while the setting is off (on assignment and when a player moves the suit), and used only while it's on. While it's on, a home is kept for its suit: bots put other suits and items in the game's next-best container instead (players can still put anything anywhere). The one exception is an assigned suit whose own home can't be used right now: it gets the game's usual choice, even if that is another suit's home. A locker with several slots holds one slot for each of its suits that is out; bots may fill the rest. If there is no other container, the bot leaves the item out of the home (it drops what it was carrying, or leaves a loose item where it lies when cleaning up). If that reservation fails, only it switches off (`assignedsuits status` shows `HomeLockerReserve` as `OFF`) and home lockers keep working. Homes are saved with the sub. Only lockers tagged `divingsuitcontainer` count (the vanilla diving suit lockers, not the wrecked one). No vanilla locker holds an exosuit, so exosuits get no home unless a modded locker takes them. In multiplayer the server's config decides. If home lockers fail, they switch off (`assignedsuits status` shows `HomeLockers` as `OFF`), bots use the game's choice, and the rest of the mod keeps working.
- **Picker and tooltips.** Press **F7** (the default; both keys can be changed, see [Settings](#settings)) while hovering over a suit's inventory slot, looking at a suit or a locker that holds one suit, or wearing a suit. A crew picker opens; choose someone to assign the suit to, or press **Unassign Suit**. Each row shows the suits that person owns, e.g. `Bob (Mechanic) [Bot] — Exosuit, Diving Suit`, `— Exosuit, Diving Suit +1` for three or more, or `— no suit`. Suit tooltips and the world HUD show `Assigned to: <name>`. The hotkey does nothing while you type in chat or the console.
- **Multiplayer permissions** (decided by the server; singleplayer has no restrictions):
  - Admins (Console Commands or Manage Campaign permission) and a living **captain** may assign any suit to anyone and unassign any suit.
  - Everyone else may assign a suit **only to their own character**, and only when the suit is unassigned or already theirs. They may hold **one suit at a time**: claiming a second is refused with "You already have a suit; unassign it first, or ask the captain or an admin." Only the captain or an admin can give someone several suits. They may unassign only their own suit. Anything else is refused with a chat reply: "You can only assign suits to yourself; ask the captain or an admin."
  - The picker of a player without these rights lists only their own character.
- **Sync.** The server sends assignment changes to every client, and a full list to anyone joining mid-round.

- **With other AI mods.** An AI mod that takes suits off and stows them through its own code (KAIO's "Take diving gear off when safe", for example) bypasses the game's container search, so home lockers and reservations can't act on those put-aways. With home lockers on, the automatic tidy after an F8 dismiss puts those suits back, and `assignedsuits watch` shows when it happens.

## Commands

Chat commands act on the hovered, looked-at or worn suit:

- `!assignsuit <name|me>`: assigns the suit. The name can be part of a crew member's name.
- `!unassignsuit`: clears the suit's owner.
- `!suits`: lists the assigned suits and counts the unassigned ones. With a home locker, a suit's line ends in `home: <locker> (<room>)`.

Console (**F3**): `assignedsuits [list | assign <name|me> | unassign | suitup | hotkey <key> | suithotkey <key> | homelockers <on|off> | indoorsuits <on|off> | homes | tidy | perf | reset [homes|assignments] | watch [stop|report] | reload | debug <on|off> | help]`. `assignedsuits suitup` does the same as F8. `assignedsuits help` lists every subcommand with a one-line description, and **Tab** completes the subcommand (and `on`, `off`, `homes`, `assignments`, `stop` or `report` as the second word).
`hotkey`, `suithotkey` and `indoorsuits` write `AssignedSuits.json` only where the Mod Settings page doesn't decide (see [Settings](#settings)); where it does, they change nothing and print `Change the keys in Settings > Mod Settings > Assigned Suits.` (or `Change this in ...` for `indoorsuits`).
`assignedsuits reset` unassigns every suit, worn and carried ones too, and clears every home locker, with no confirmation; `reset assignments` only unassigns and `reset homes` only clears the homes. It works on the server or in singleplayer, and reaches only the suits and lockers that are loaded, the subs in the current round: between rounds it finds nothing. Suits get a home again when you assign them in a locker or put them in one by hand.
`assignedsuits` on its own shows the version, the settings, the state of each game patch and the assigned suits (with each suit's home locker and room, on the server or in singleplayer). The server console has admin rights.

**Watching an F8 cycle.** When bots suit up or put their suits away in a way you don't expect, record one cycle: type `assignedsuits watch`, press **F8**, wait for the bots to suit up, press **F8** again, wait about two minutes while they put their suits away, then type `assignedsuits watch stop`. The report prints in the console and is saved as `AssignedSuits-watch.txt` in the save folder, next to `AssignedSuits.json`; `assignedsuits watch report` prints it again without stopping or saving. Its header also counts how often the container search hooks ran (`Container search hooks: before <n>, after <n>, for suits <n>.`) and, when bots put suits away without the game's container search (another mod did it), how many. Then comes an **Abnormal** list: a bot that got the order and wore no suit a minute later; a bot that took its suit off while it still had the order (another mod or the game removed it); a bot still suited two minutes after the order was dismissed (it may be in a wet or unsafe room); a bot that took another crew member's suit while its own or an unassigned one was on the sub; an assigned suit put somewhere other than its home, with the reason the home wasn't used (or that another mod placed it); an item a reserved home left on the floor; tidy lines that say a suit could not move or stays; every error; and the current home-locker mix-ups. Then the **Timeline** lists the suits bots already wore when the recording started (and whether they can be worn indoors), every F8 press, suit choice, put-away decision, actual put (marked when it bypassed the container search), tidy run, indoor suit taken off and suit change by time. The character you control in singleplayer is listed with `(player-controlled)`, and the rules above skip it while you control it. The watch works on the server or in singleplayer, stops by itself after 10 minutes, 2000 events or at round end, and costs nothing while it isn't recording. If the watch itself fails, it stops and `assignedsuits` shows `Watch` as `OFF`; the rest of the mod is not affected.

## Settings

**Settings → Mod Settings → Assigned Suits**. Press **Apply** to use your changes. The settings are the same for every save, and they belong to the game on your computer (client-side): in multiplayer each player sets their own keys.

| Setting | Default | Meaning |
|---|---|---|
| Assign picker key | F7 | Opens the crew picker (see Picker above). Any key or mouse button. |
| Suit-up key | F8 | Suit-up and dismiss (see Suit-up above). In multiplayer only the captain or an admin can use it. |
| Take indoor suits off after a dismiss | on | After an F8 dismiss, bots also take off suits that can be worn indoors (PUCS and the like) and put them in a locker once their room is safe. It decides in singleplayer, read at each dismiss; in multiplayer the server's `AssignedSuits.json` (`dismissIndoorSuits`) decides. |

The page's **Reset** puts back the defaults above. If a key is also bound in **Controls**, one press does both. Neither key fires while you type in chat or the console, or while a menu that blocks input is open.

With the page in use, `assignedsuits` shows `KeySettings=on`. When the page can't be read (an older LuaCs without Mod Settings, for example, or a key that starts failing during play), the console shows `key settings unavailable (<why>); using hotkey=<key>, suitUpHotkey=<key> from AssignedSuits.json`, `assignedsuits` shows `KeySettings=OFF: <why>`, and the keys and the indoor-suits setting come from `AssignedSuits.json` as before (with modifiers such as `Ctrl+Shift+U`).

Changed a key in `AssignedSuits.json` with an earlier build? That key is not carried over: set it once on the page. The `hotkey` and `suitUpHotkey` entries stay in the file and count only when the page can't be read.

## Configuration

The mod writes `AssignedSuits.json` in the game's save folder (`Game.SaveFolder`) on first run. Each save keeps the previous file as `AssignedSuits.json.bak`.

| Key | Default | Meaning |
|---|---|---|
| `hotkey` | `"F7"` | Fallback only: the picker key when the Mod Settings page can't be read. Modifiers are allowed, e.g. `Ctrl+Shift+U`. Change it in game with `assignedsuits hotkey <key>`. |
| `suitUpHotkey` | `"F8"` | Fallback only: the suit-up key when the Mod Settings page can't be read. Change it in game with `assignedsuits suithotkey <key>`. |
| `enableTooltip` | `true` | Shows `Assigned to:` in suit tooltips and the world HUD. |
| `enableBotAI` | `true` | Applies the bot tiers. |
| `debug` | `false` | Extra logging. |
| `dismissIndoorSuits` | `true` | An F8 dismiss also takes off suits that can be worn indoors. In singleplayer the Mod Settings checkbox decides instead, unless the page can't be read. Change it in game with `assignedsuits indoorsuits on\|off`. In multiplayer only the server's file counts. |
| `homeLockers` | `false` | Bots put an assigned suit back in its home locker. Change it in game with `assignedsuits homelockers on\|off`. In multiplayer only the server's file counts; a client's setting changes nothing. |

Older config files may still contain `emergencyOxygenThreshold`, `ownSuitPriorityMultiplier` or `otherSuitPriorityMultiplier`. The mod no longer uses these keys and ignores them.

## Known issues

- **Custom save path.** LuaCs only lets mods write under the default save folder. If you set a custom save path in the game settings, the config can't be written; the mod logs the error and uses the defaults.
- **Renaming.** Ownership follows the character's name. A renamed character loses its suits, and two crew members with the same name share them.
- **Shallow own suit.** When the game isn't forcing a bot to find better pressure protection, a bot may take its own suit even when that suit isn't rated for the current depth and an unassigned one is.
- **Suit-up order slots.** The suit-up order behaves like a Prepare for expedition order you give by hand (top priority): it moves the bot's other orders down a slot, and when all three slots are full the lowest one is dropped.
- **Hand-given Prepare orders after a reload.** F8 recognises its own orders because they have no order giver. A Prepare for expedition order you gave by hand also loses its giver when the round loads before the giver is spawned: in singleplayer, when the crew member you control comes after that bot in the crew list; in multiplayer, when the player who gave it has left. F8 then treats that order as its own and dismisses it with the others.
- **Your own character in singleplayer.** F8 gives the character you control the suit-up order too, which takes one of its order slots like any other order.
- **Crew list icon.** In multiplayer the suit-up order doesn't show as an icon in other players' crew lists. The bots still follow it.
- **Tankless suits.** A bot wearing a suit with no oxygen tank in it may still take the suit off when it runs short of air in a breathable room. That's the game's own rule.
- **Unreachable suits cost time.** Each tier whose suits all turn out to be out of reach costs the bot one more search, so it may take a moment longer to fall back to an unassigned or someone else's suit.

## Verification

From the repo root:

```powershell
lua tests/run_tests.lua
pwsh -NoProfile -File tools/run_moonsharp.ps1
luacheck --config tests/.luacheckrc AssignedSuits/Lua tests/run_tests.lua
pwsh -NoProfile -File tests/check_xml.ps1 -GameDir "<Barotrauma install>"
```

The first command runs the tests on reference Lua. The second runs them on the MoonSharp build that LuaCs uses in the game. The third lints the mod and the tests. The fourth checks the XML files (`filelist.xml`, `ModConfig.xml`, the Mod Settings file and its texts), and with `-GameDir` also the installed LuaCs's own shapes. `AssignedSuits/ModConfig.xml` tells LuaCs which Lua file to run: with it, LuaCs no longer scans `Lua/Autorun`, so a new autorun script must be listed there (modules loaded by `init.lua` with `dofile` need no entry). In-game checks are in [TESTING.md](TESTING.md).
