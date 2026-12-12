# Changelog

## 1.0.0

First release, for Barotrauma 1.15.38.1 with Lua For Barotrauma.

- Assign diving suits to crew members (F7, chat and console commands); a person can own several.
- Bots take their own suit first, then an unassigned one, then another crew member's.
- F8 suits up the crew and dismisses again; in singleplayer it includes the character you control.
- Home lockers (off by default), the homes report, tidy, and the automatic tidy after a dismiss.
- An F8 dismiss also takes off suits that can be worn indoors.
- Settings → Mod Settings → Assigned Suits: change the picker and suit-up keys, and turn taking indoor suits off after a dismiss on or off. Where that page can't be read (an older LuaCs), `AssignedSuits.json` and the console commands still set them. A key changed in `AssignedSuits.json` by an earlier test build is not carried over: set it once on the page.
- `assignedsuits reset`, per-subcommand help with Tab completion, and `assignedsuits watch`.
