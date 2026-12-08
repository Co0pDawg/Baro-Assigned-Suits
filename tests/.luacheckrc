-- luacheck config for the Assigned Suits mod. Run from the repo root:
--   luacheck --config tests/.luacheckrc AssignedSuits/Lua tests/run_tests.lua
-- MoonSharp (the LuaCs interpreter) is close to Lua 5.2.
std = "lua52"
max_line_length = 120

-- Engine globals provided by LuaCs, read-only for the mod. The mod reaches the other game classes through _G.
local luacs_globals = { "Hook", "Game", "CLIENT", "SERVER", "LuaUserData", "File", "json" }

files["AssignedSuits/Lua"] = {
    -- AssignedSuits is the mod's one global table (Lua/Autorun/init.lua creates it; the modules read it).
    globals = { "AssignedSuits" },
    read_globals = luacs_globals,
}

-- The test runner defines stubs for the engine globals and the mod's global table.
local test_globals = { "AssignedSuits" }
for _, name in ipairs(luacs_globals) do
    test_globals[#test_globals + 1] = name
end
files["tests/run_tests.lua"] = {
    globals = test_globals,
}
