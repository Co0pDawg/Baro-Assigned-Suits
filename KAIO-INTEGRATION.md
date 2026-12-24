# Assigned Suits: notes for the KAIO author

Assigned Suits is a small Lua mod (Lua For Barotrauma, default sandbox, no C#) that gives each diving suit an owner
and, optionally, a home locker. You are welcome to take any of it into KAIO. The code is MIT.

- Repo: https://github.com/Co0pDawg/Baro-Assigned-Suits (`main`), Workshop 3855798324
- Mod folder: `AssignedSuits/`, Lua under `AssignedSuits/Lua/`
- Played next to KAIO 3.5.7 on Barotrauma 1.15.38.1. The section on 3.5.13 comes from reading the Workshop build, not
  from an in-game test.

Assigned Suits stays a separate mod. The useful outcomes are either that KAIO does the same thing natively, or that
the two mods cooperate through the tags below.

## What it does

1. **Ownership.** A suit has an owner. Bots rank suits: their own, then unassigned, then another crew member's.
2. **Suit-up key (F8).** Every crew bot gets a Prepare for expedition order with the tank and scooter fetch removed,
   so they go straight for a suit and keep it on. F8 again dismisses it.
3. **Home lockers** (optional). A bot putting an assigned suit away takes it to that suit's home locker. A home is
   kept free for its suit while the suit is aboard: other items go to the game's next-best container.
4. **Tidy.** `assignedsuits tidy` moves misplaced suits home without a bot. It also runs after an F8 dismiss.
5. **Watch.** `assignedsuits watch` records one F8 cycle and writes a report of anything abnormal.

## Data you can read (no dependency on our code)

Everything is stored as item tags, so it saves with the campaign and the sub and any mod can read it.

| Tag | On | Meaning |
|---|---|---|
| `suitowner:<name>` | the suit | Owner, by character name, percent-encoded, compared case-insensitively |
| `suithomeid:<token>` | the suit | The suit's permanent home token |
| `suithome:<token>` | a container | This container is the home of the suit with that token (a container can carry several) |

- A person can own several suits. A suit has at most one owner and one home.
- Only containers tagged `divingsuitcontainer` become homes.
- Encoding and parsing: `ownership.lua` (`encode_name`, `parse_tag`, `get_suit_owner`, `is_diving_suit`).
- Home lookup: `homelocker.lua` (`get_token`, `find_home`).
- The F8 order is `prepareforexpedition` with **no order giver** and manual priority 3. That is how the mod tells its
  own order from one given by hand (`SuitUp.is_mod_order` in `suitup.lua`).

## Game methods it patches

All through `Hook.Patch`, each wrapped so a failure switches that one feature off and leaves vanilla behaviour.

| Feature | Patch |
|---|---|
| Suit choice | `AIObjectiveGetItem.CheckItem` (After) rejects suits below the bot's current tier; `HandlePotentialItems` (After) drops a tier and restarts when nothing was usable. Applies to searches for the `deepdiving` tag. |
| Station residents | The same `CheckItem` patch rejects a suit assigned to someone else when a friendly NPC (not an escort passenger) searches at a friendly station. |
| Suit choice (other mods) | `AIObjectiveFindDivingGear.IsSuitablePressureProtection` (After) returns `false` for non-held suits below the bot's best available tier only while every non-held `deepdiving` item a picker could take (any condition; on the bot's submarine, the main submarine or another crew-team submarine that is not an outpost; ignored and disposable ones left out; from the mod's cached suit list, docs/features.md limit 4) holds the pressure at the bot's depth with 250 m to spare (otherwise it stays silent, so it never ties a suit that holds that depth with one that does not; a picker that scores armour first and uses the pressure answer only as a bonus, such as Crew Initiative's security gear pick, can still take a different suit); bracketed by `AIObjectiveGetItem.FindTargetItem` (Before/After) and `AIController.TakeItem` (Before/After) so the game's own searches and swaps are untouched. |
| Suit-up | `AIObjectiveGetItems.Act(float)` removes the tank and scooter sub-objectives from the mod's own order only. |
| Home lockers | `HumanAIController.FindSuitableContainer`, the static 5-parameter overload: Before keeps other items out of reserved homes: when a reserved home could take the item, it skips the game's search and gives the next-best container itself, returning `false` (the game's own "still searching") with an empty slot for a few frames until it has one. Right after a round start, a home change or a quiet spell it also returns `false` for a few frames (one second at most) for any item except an assigned suit with a home, while it lists the reserved homes. After sets the home as the result for an assigned suit. |
| Homes follow players | `inventoryPutItem` hook: a player putting an assigned suit in a suit locker makes it the home. Bots never change a home. |

## What we saw running with KAIO

One recorded F8 cycle in singleplayer: ten bots, eleven assigned suits with homes, home lockers on.

- **Suit choice worked.** All eight bots that needed a suit took their own.
- **Suits came off while the order was still held.** Seven bots took their suits off 25 to 60 seconds after
  suiting up, before the dismiss. Our order relies on the Prepare order's `KeepDivingGearOn` behaviour.
- **Put-aways did not pass through `FindSuitableContainer`.** Eight suits were put away and our Before/After hooks
  recorded no call for any of them. Five landed in a locker that was not the suit's home.
- **Tidy repaired it.** The automatic tidy moved all five home within about 15 seconds of the dismiss.

A second recorded cycle, same save and crew, with KAIO's "Take diving gear off when safe" turned **off**:

- No suit came off while the order was held.
- All eight put-aways went through `FindSuitableContainer` and landed in the suit's home locker, within about 25
  seconds of the dismiss.

So the setting is the difference. Our reading of the cause, which you can confirm or correct: with it on, KAIO
removes the suit during an active order and picks the locker in its own code, so nothing that patches the game's
container search can influence where the suit goes. We did not find a conflict in the patches themselves; KAIO's
`FindSuitableContainer` prefixes pass suits through, and both mods' patches coexist.

## Where KAIO 3.5.13 chooses a suit or a locker itself

We read the current build only to find where the two mods meet. None of KAIO's code is copied here or in our mod.
KAIO does not read our tags today, and in these places it does not go through the game search we hook:

| Where | What happens now | What a player with assigned suits sees |
|---|---|---|
| Flood and pressure fetch (`PressureSuitRescue.lua`) | The nearest free suit becomes the fetch target and the search is marked finished | A bot takes a crewmate's suit because it is closer than its own |
| Ore Run (`SuitFor` in `KAIOOreRunPlan.cs`) | The lowest-rated suit that holds the depth, then the nearest | A diver takes a crewmate's suit when its own would also hold the depth |
| Suit put-away (`EquipItems.lua`, `KAIOSuitDrop.cs`) | A suit locker with room, starting with the bot's own room | The suit lands in a locker that is not its home |

The put-away in `EquipItems.lua` depends on "Take diving gear off when safe". The one in `KAIOSuitDrop.cs` is for a bot
low on air with no spare tank.

## What would make the two fit together

In order of value to players who run both. None of it needs Assigned Suits to be installed: a suit without our tags
counts as unassigned, so nothing changes for everyone else.

1. **Rank by owner before distance.** In the flood and pressure fetch and in Ore Run, keep your own checks (free,
   reachable, holds the depth), then prefer the bot's own suit, then an unassigned one, then another crew member's.
   Your current order breaks ties. The owner is in the suit's `suitowner:<name>` tag; `Ownership.parse_tag` in
   `ownership.lua` decodes it.
2. **Prefer the home when stowing a suit.** Check the suit for `suithomeid:<token>` and try the container carrying
   `suithome:<token>` first when it is usable.
3. **Leave reserved homes free.** When stowing any other suit, skip a container that carries a `suithome:` tag whose
   suit is out of it but still aboard (`Ownership.away_reason` returns nil). (We keep one slot per such suit in a
   multi-slot locker; a suit left at a station holds none. The rule is in `in_the_way` and the reservation code in
   `homelocker.lua`.)
4. **Respect the giver-less Prepare order.** Treat a `prepareforexpedition` order with no order giver as "keep the
   suit on", so "Take diving gear off when safe" does not undo an F8 suit-up.

If you would rather take the whole feature into KAIO, the parts are independent: `ownership.lua` (tags and suit
classification, pure Lua), `ai.lua` (tiers), `suitup.lua` (F8), `homelocker.lua` (homes, reservation, tidy),
`watch.lua` (recorder). `tests/run_tests.lua` covers them with stubbed game objects and runs on plain Lua and on
MoonSharp.

## Added since the first runs

- An F8 dismiss also takes off suits that are wearable indoors (PUCS and similar, tagged
  `divinggear_wearableindoors`), which the game never removes by itself. The mod puts the suit straight into its
  home, or a free suit locker, once the bot's room passes the game's own keep-it-on rule (`suitup.lua`,
  `is_safe_to_undress`). Setting: `assignedsuits indoorsuits <on|off>`.
- In singleplayer F8 also orders the character the player controls, so it suits up when the player switches away.
- F8 orders only the pressing player's team, not the crew of an AI submarine in a sub-versus-sub mission.
- The watch report marks put-aways that bypassed the game's container search and counts them.
- A pressure-protection gate (`AIObjectiveFindDivingGear.IsSuitablePressureProtection`, After) extends suit ownership
  ranking to other AI mods that sort suits by that check (such as Crew Initiative, though its security gear pick scores
  armour first and uses the pressure answer only as a bonus), staying silent whenever any non-held `deepdiving` item a
  picker could take (any condition; on the bot's submarine, the main submarine or another crew-team submarine that is
  not an outpost; ignored and disposable ones left out) fails the pressure check at the bot's depth with 250 m to spare (`rankForOtherMods` in
  `AssignedSuits.json`).

## Known limits

- Ownership follows the character's name, so a rename loses the suits and two characters with one name share them.
- Home lockers, tidy, reset and the watch run on the server or in singleplayer only.
- Full rules are in the repo's `docs/features.md`, known issues in the `README.md`; the in-game checklist is `TESTING.md`.
