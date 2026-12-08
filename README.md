# AssignedSuits

Pure-Lua Barotrauma mod (Singleplayer + Multiplayer via LuaForBarotrauma, SBAI-compatible) for assigning diving suits to specific crew members.

## Features
- **Persistent per-suit ownership:** Stored in `Item.Tags` with safe percent-encoding under `suitowner:<encoded_name>`, keyed by case-insensitive `Character.Name` / `CharacterInfo.Name` so ownership survives campaign XML saves and reloads.
- **Bot AI preference & emergency fallback:** Bots prefer their assigned suit (priority bonus), never take another crew member's suit during normal operation, and only fall back to another crew member's suit at lowest priority during an emergency (oxygen below threshold, `InPressure`, or outside the sub) when no valid own or unassigned diving suit is available. Scoped strictly to diving suits in `AIObjectiveGetItem.CheckItem` and priority evaluation so SBAI (`3822006749`) hooks stay intact.
- **Crew-picker UI & tooltips:** Press `Alt+E` (configurable) while hovering a diving suit inventory/locker slot, looking at a suit/locker in the world, or wearing a diving suit to assign or unassign it. Hovered suit tooltips and world HUD text display `Assigned to: <Name>`.
- **Chat & console commands:**
  - `!assignsuit <name|me>` — assigns the hovered, focused, or worn diving suit.
  - `!unassignsuit` — clears ownership on the targeted diving suit.
  - `!suits` — lists assigned diving suits and unassigned count.
  - `assignedsuits [list | assign <name|me> | unassign | hotkey <key> | threshold <0-100> | reload | debug <on|off> | help]` — console management.
- **Singleplayer & Multiplayer:** Syncs real-time suit assignments and mid-round joins over `Networking.Start`/`Networking.Send`/`Networking.Receive`.

## Configuration
Created automatically at `Game.SaveFolder .. "/AssignedSuits.json"` (with `.bak` backup on save):
```json
{
  "hotkey": "Alt+E",
  "emergencyOxygenThreshold": 35,
  "ownSuitPriorityMultiplier": 100,
  "otherSuitPriorityMultiplier": 0.0005,
  "enableTooltip": true,
  "enableBotAI": true,
  "debug": false
}
```

## Verification
```powershell
lua tests/run_tests.lua
```
