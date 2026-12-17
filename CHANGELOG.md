# Changelog

## Unreleased

- Removed a hitch of up to about a tenth of a second each time a bot put a spare suit or another item away while a home locker was being kept free for its suit. Finding the next-best container now runs a little at a time over a few frames, so on a big sub the bot may take a moment longer to decide where the item goes. Where it goes is the same as before.
- Removed the hitches of about 10 to 30 ms that came every second or so while bots put things away on a big sub or at a busy outpost, and the freeze of more than a tenth of a second that came back every five minutes. Each time the mod looked for a suit or a home locker it made the game copy its whole list of items; now it builds its lists of diving suits and suit lockers while the round loads, adds new items as they are made, and refreshes the lists, and the record of which home lockers are being kept free, a little at a time in the background. A bot starting to look for a suit to wear no longer makes the game copy every item on the sub either (up to about 40 ms). When bots start putting things away after a quiet spell, a bot may wait a few frames (about a fifth of a second on a big sub) while that record is made, instead of the game hitching. Which suit, home or container a bot picks is the same as before.
- `assignedsuits perf` now starts with the mod's own timers since the round started (the slowest single call of each part of its work, the number of calls and the total), and `assignedsuits` shows `IndexUpkeep=on`.

## 1.0.1

- Bots' suit ranking (own, then unassigned, then other crew members' suits) now also reaches other AI mods that pick a diving suit in their own code and ask the game whether a suit holds the depth's pressure (such as Crew Initiative, Workshop 3852883015), while every deep-diving suit a bot could take (any suit nobody is holding, in any condition, on the sub or a docked crew sub, except disposable ones and ones marked to be ignored) holds the pressure at the bot's depth with 250 m to spare (deeper than that, the other mod chooses by its own rules); Crew Initiative's security gear pick scores armour first and uses the pressure answer only as a bonus. Works with the LuaCs Lua sandbox on.
- Added the `rankForOtherMods` setting in `AssignedSuits.json` (default `true`, applies on `assignedsuits reload`) and `PressureGate asked=N demoted=N depth=N` counters in `assignedsuits` status output.
- `assignedsuits perf` now times the pressure-protection gate as well (worn suit, locker suit with warm cache, and cold best-tier scan, in microseconds).
- Suits that are not aboard (worn by a station resident or other non-crew character, left at a station or wreck, on a body off the sub, or loose outside) are no longer shown or counted as available suits while keeping their owner and home tags for when they come back: `assignedsuits` and `!suits` list them under `Not aboard (the owner is kept):` with no `home:` and count off-sub unassigned suits as `(M more not aboard)`; F7 counts them as `(N not aboard)`; home lockers hold no slot for them and `assignedsuits tidy` says where an assigned one is, and never moves it or a station's suit; and multiplayer's one-suit cap skips a suit that someone outside the crew has taken. Once you leave a station, suits left there are not loaded and appear in neither list.
- Station residents no longer take the crew's assigned suits, for example off your docked sub when their station floods; they can still take unassigned suits and the station's own. Escort passengers and the hostages of an abandoned outpost may still take any suit. Turn it off with `protectFromResidents` in `AssignedSuits.json` (default `true`, applies on `assignedsuits reload`); `assignedsuits` shows `blocked=N`, which goes up each time a search passes over an assigned suit (several times per search), or `protectFromResidents=OFF` when the protection could not start or stopped after an error.
- The crew's team is now read correctly when no character is controlled in singleplayer (bot ranking, the picker and F8), and for docked crew subs on a server: LuaCs gives a team as a number, which the mod compared with a name.
- Removed a freeze of about 0.1 seconds that came back every time a bot put something away in a busy outpost. The lists of diving suits and suit lockers were rebuilt from every item in the world whenever the number of items changed, which at a station that makes and uses items is all the time. Now only new items are read.

## 1.0.0

First release, for Barotrauma 1.15.38.1 with LuaCsForBarotrauma (Lua For Barotrauma, Workshop 2559634234).

- Assign diving suits to crew members (F7, chat and console commands); a person can own several.
- Bots take their own suit first, then an unassigned one, then another crew member's.
- F8 suits up the crew and dismisses again; in singleplayer it includes the character you control.
- The F8 order, the picker's crew list and (in singleplayer) the suit ranking keep to your own team, so an AI-controlled enemy submarine's crew is left alone.
- Home lockers (off by default), the homes report, tidy, and the automatic tidy after a dismiss.
- An F8 dismiss also takes off suits that can be worn indoors.
- Settings → Mod Settings → Assigned Suits: change the picker and suit-up keys, and turn taking indoor suits off after a dismiss on or off. Where that page can't be read (an older LuaCs), `AssignedSuits.json` and the console commands still set them. A key changed in `AssignedSuits.json` by an earlier test build is not carried over: set it once on the page.
- `assignedsuits reset`, per-subcommand help with Tab completion, and `assignedsuits watch`.
- The mod keeps a list of diving suits and suit lockers instead of reading every item on each scan, which removes the stutter from the automatic tidy after a dismiss. `assignedsuits perf` times the scans.
