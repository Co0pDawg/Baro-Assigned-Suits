# In-game test script

Agents can't launch the game, so a person runs these checks. Mark each line **pass** or **fail** from your own run.

## Setup

1. Install the mod by copying (or linking) the `AssignedSuits` folder to `<Barotrauma install>\LocalMods\AssignedSuits`. In **Settings → Mods**, enable **Lua For Barotrauma** and **Assigned Suits**.
2. Delete `AssignedSuits.json` and `AssignedSuits.json.bak` from your save folder if they exist; a saved hotkey would override the new F7 default. The default save folder is `%LocalAppData%\Daedalic Entertainment GmbH\Barotrauma`.
3. Leave the LuaCs setting **Disable Lua Sandbox** off (the default); every check runs with the sandbox on.
4. Use a copy of a campaign save, or a new singleplayer campaign, on a sub with a diving suit locker. Include at least two bots, and four or more diving suits; spawn extra suits with the console if needed, e.g. `spawnitem divingsuit inventory`.
5. Open the console with **F3**. Useful commands: `assignedsuits` (status), `cl_reloadlua` (reload the Lua after a change to the mod files).

## Checks

| # | Area | Do | Expect |
|---|---|---|---|
| 0 | Load | Start a round. Scroll through the console. | The line `[AssignedSuits] loaded (v0.1.0, singleplayer). Type assignedsuits in console or press F7.` No red lines mentioning `AssignedSuits`. `AssignedSuits.json` now exists in the save folder, with `"hotkey":"F7"`. |
| 1 | Status | Type `assignedsuits` in the console. | A line with `hotkey=F7`, `botAI=true` and `tooltip=true`. A `patches:` line in which `FindTargetItemBefore`, `CheckItem`, `HandlePotentialItems`, `reg_AIObjectiveGetItem`, `reg_CandidateList`, the five `field_...` entries (`isDoneSeeking`, `currentSearchIndex`, `itemCandidates`, `targetItem`, `abandonDelayIfItemNotFound`), `SlotTooltip`, `WorldHudTexts` and `GameScreenGUI` are all `on`. Nothing reads `FAILED` or `OFF`. Then the suit list. |
| 2 | Picker | Open a diving suit locker, hover over a suit in it, press **F7**. Pick a bot. | The picker opens titled `Assign: <suit>`, listing the living crew (players first, bots marked `[Bot]`). After the pick, the screen shows `Assigned <suit> to <bot>.` |
| 3 | Picker | Close the locker. Look at the locker from outside (so it's highlighted) while it holds exactly one suit, and press **F7**. Then look at a suit lying on the floor, and press **F7**. | Each time, the picker opens for that suit. With two or more suits in the locker, the screen asks you to hover a suit instead. |
| 4 | Picker | Wear a suit and look at nothing. Press **F7**, pick yourself. Press **F7** again and press **Unassign Suit**. | The picker opens for the worn suit. Your name gets a `*` after the first assignment. After **Unassign Suit**: `Unassigned <suit> (was <you>).` |
| 5 | Tooltip | Hover over an assigned suit in an inventory. Then look at it in the world. | The tooltip has an orange `Assigned to: <name>` line, and the world HUD shows the same text. An unassigned suit shows neither. |
| 6 | Typing | Open the chat box, type a message containing F7 presses. Do the same in the console. | No picker opens while typing. |
| 7 | Commands | Look at a suit and type `!assignsuit me` in chat, then `!suits`, then `!unassignsuit`. | Replies: `Assigned <suit> to <you>.`, then a list with your suit and the unassigned count, then `Unassigned <suit> (was <you>).` The chat doesn't show the raw command as a message from you (a speech bubble may still show it). |
| 8 | Save | Assign two suits to two different bots. Save and quit, reload the save, run `assignedsuits`. | Both assignments are still listed, and their tooltips still show the owners. |
| 9 | Bots | Assign suit A to bot 1 and put it in the locker farthest from the bot. Leave an unassigned suit B nearer to the bot. Order the crew to fix a flooded room's leak (or flood a room with the console, e.g. by breaking a wall, and order **Fix Leaks**). | Bot 1 walks past suit B and puts on suit A. |
| 10 | Bots | Keep suit A assigned to bot 1, but make it unreachable: put it in a room behind a locked door bot 1 can't open, or on another docked sub with no path. Leave the unassigned suit B reachable. Repeat the flooded-room order. | After a short pause, bot 1 takes suit B. With `assignedsuits debug on`, the console shows `bot <bot 1> found no reachable suit in its tier; now trying unassigned suits`. |
| 11 | Bots | Unassign every suit. Assign the suit nearest to bot 1 to bot 2, and leave a farther suit unassigned. Bot 2 must already wear a suit (or be busy) so its suit stays in the locker. Repeat the order. | Bot 1 takes the farther unassigned suit, not bot 2's nearer one. |
| 12 | Bots | Make bot 2's suit the only diving suit bot 1 can reach (remove the others with the console, or make them unreachable). Repeat the order. | Bot 1 takes bot 2's suit rather than going without one. No red error lines mentioning `AssignedSuits`. |
| 13 | MP setup | From the main menu, **Host server** with LuaCs and Assigned Suits enabled. A second player joins from another PC with LuaCs enabled. Neither player is an admin on the second client; the host has admin rights. Start a round. | Both consoles show the `[AssignedSuits] loaded` line (the second player's says `client`). |
| 14 | MP sync | Host assigns a suit to the second player's character. Then a third player joins mid-round (or the second player rejoins). | The second player sees `Assigned to:` on that suit within a second. The newly joined player also sees it. |
| 15 | MP rights | The second player (not admin, not captain) presses **F7** on an unassigned suit. | The picker lists only their own character. Picking it works: `Assigned <suit> to <them>.` |
| 16 | MP rights | The second player types `!assignsuit <host's character>` while looking at an unassigned suit, then looks at the host's suit and types `!unassignsuit`, then `!assignsuit me`. | Each time the reply is a refusal (`You can only assign suits to yourself; ask the captain or an admin.` or `You can only unassign your own suit; ask the captain or an admin.`), and the owners don't change. On the host's suit the picker's **Unassign Suit** button is disabled for them. |
| 17 | MP rights | The host (admin) assigns the second player's suit to a bot, then unassigns it. Then make the second player a captain (new character or campaign job) and repeat check 16. | The host's changes work. As a living captain, the second player can assign to anyone and unassign any suit. |
| 18 | MP commands | Both players try `!suits`. | Each sees the list as a private reply. |
| 19 | Frame time | Singleplayer, on a sub with six bots and at least six diving suits (some assigned, some not). Flood a room and order all six bots to fix it at once, so they all search for suits together. Watch the frame rate (console `fpscounter`, if your build has it, or by eye). Then disable Assigned Suits in **Settings → Mods**, reload the same save and repeat. | No visible stutter or frame drop while the bots pick their suits, compared with the run without the mod. No red lines mentioning `AssignedSuits`, and `assignedsuits` still shows every bot AI entry `on`. |

Report the results in the PR, or to the orchestrator, as `# pass/fail note`.
