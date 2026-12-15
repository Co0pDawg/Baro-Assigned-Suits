# Assigned Suits: development

## Verification

From the repo root:

```powershell
lua tests/run_tests.lua
pwsh -NoProfile -File tools/run_moonsharp.ps1
luacheck --config tests/.luacheckrc AssignedSuits/Lua tests/run_tests.lua
pwsh -NoProfile -File tests/check_xml.ps1 -GameDir "<Barotrauma install>"
```

The first command runs the tests on reference Lua. The second runs them on the MoonSharp build that LuaCs uses in the game. The third lints the mod and the tests. The fourth checks the XML files (`filelist.xml`, `ModConfig.xml`, the Mod Settings file and its texts), and with `-GameDir` also the installed LuaCs's own shapes. `AssignedSuits/ModConfig.xml` tells LuaCs which Lua file to run: with it, LuaCs no longer scans `Lua/Autorun`, so a new autorun script must be listed there (modules loaded by `init.lua` with `dofile` need no entry). In-game checks are in [TESTING.md](../TESTING.md).
