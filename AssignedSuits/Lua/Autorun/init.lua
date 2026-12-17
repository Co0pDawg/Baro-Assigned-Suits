-- AssignedSuits: persistent per-suit crew ownership, bot suit preference (own, then unassigned, then other),
-- hotkey crew-picker UI, slot/world tooltips, SP/MP sync, and a suit-up hotkey for every bot.

AssignedSuits = {}
-- The package folder: LuaCs calls each autorun listed in ModConfig.xml with it (LuaScriptManagementService.cs:581).
AssignedSuits.Path = ...
AssignedSuits.VERSION = "1.0.1"
AssignedSuits.patches = {}
AssignedSuits.errors = {}

local AS = AssignedSuits

function AS.log(message)
    print("[AssignedSuits] " .. tostring(message))
end

function AS.log_once(context, err)
    local msg = tostring(context) .. ": " .. (tostring(err):match("^[^\r\n]*") or "")
    if AS.errors[msg] then return end
    AS.errors[msg] = true
    AS.log("error (logged once) in " .. msg)
end

local function try_call(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

local load_defaults = dofile(AS.Path .. "/Lua/defaultConfig.lua")
AS.Ownership = dofile(AS.Path .. "/Lua/ownership.lua")
AS.AI = dofile(AS.Path .. "/Lua/ai.lua")
AS.SuitUp = dofile(AS.Path .. "/Lua/suitup.lua")
AS.Net = dofile(AS.Path .. "/Lua/net.lua")
AS.Commands = dofile(AS.Path .. "/Lua/commands.lua")
AS.HomeLocker = dofile(AS.Path .. "/Lua/homelocker.lua")
AS.Watch = dofile(AS.Path .. "/Lua/watch.lua")
if CLIENT then
    AS.UI = dofile(AS.Path .. "/Lua/ui.lua")
end

function AS.config_path()
    return Game.SaveFolder .. "/AssignedSuits.json"
end

local function read_json(path)
    local ok_read, text = pcall(function() return File.Read(path) end)
    if not ok_read then return nil, "read error: " .. tostring(text) end
    local ok_parse, parsed = pcall(function() return json.parse(text) end)
    if not ok_parse then return nil, "parse error: " .. tostring(parsed) end
    if type(parsed) ~= "table" then return nil, "parse error: expected JSON object" end
    return parsed
end

local function checked_value(source, key, default, source_path)
    local value = source[key]
    if value == nil then return default end
    if type(value) ~= type(default) then
        AS.log(key .. " in " .. tostring(source_path) .. " is a " .. type(value) .. ", not a "
            .. type(default) .. "; using default (" .. tostring(default) .. ").")
        return default
    end
    return value
end

function AS.save_config()
    local ok_path, path = pcall(AS.config_path)
    if not ok_path then return false end
    if File.Exists(path) and read_json(path) ~= nil then
        pcall(function() File.Write(path .. ".bak", File.Read(path)) end)
    end
    local ok, err = pcall(function()
        File.Write(path, json.serialize(AS.Config))
    end)
    if not ok then
        AS.log("could not write " .. tostring(path) .. ": " .. tostring(err))
        return false
    end
    return true
end

function AS.load_config()
    local defaults = load_defaults()
    -- F8's dismiss also takes off suits that are wearable indoors (SuitUp); on unless the file says false.
    defaults.dismissIndoorSuits = true
    local ok_path, path = pcall(AS.config_path)
    if not ok_path then
        AS.Config = defaults
        return
    end
    if File.Exists(path) then
        local loaded, cause = read_json(path)
        if loaded == nil then
            AS.log("could not read " .. path .. " (" .. tostring(cause) .. "); using defaults for this session.")
            AS.Config = defaults
            return
        end
        for key, default in pairs(defaults) do
            loaded[key] = checked_value(loaded, key, default, path)
        end
        AS.Config = loaded
        return
    end
    AS.Config = defaults
    AS.save_config()
end

AS.load_config()

local authoritative = (SERVER == true) or (try_call(function() return Game.IsSingleplayer end) == true)
local client = (CLIENT == true)

AS.AI.install(AS, authoritative)
AS.SuitUp.install(AS, authoritative)
AS.Net.install(AS, authoritative, client)
AS.Commands.install(AS, authoritative, client)
if client and AS.UI ~= nil then
    AS.UI.install(AS)
end
-- Last, and protected: a home-locker failure must never stop the rest of the mod.
local home_ok, home_err = pcall(AS.HomeLocker.install, AS, authoritative)
if not home_ok then
    AS.HomeLocker.disabled = true
    AS.patches["HomeLockers"] = "OFF: install failed; bots use vanilla containers"
    AS.log("home lockers are off: " .. tostring(home_err))
end
local watch_ok, watch_err = pcall(AS.Watch.install, AS, authoritative)
if not watch_ok then
    AS.Watch.broken = true
    AS.patches["Watch"] = "FAILED: " .. tostring(watch_err)
    AS.log("watch is off: " .. tostring(watch_err))
end
-- The suit and locker indexes hold the old round's items: a round start or end drops both (clients too, for the
-- picker and list). A round start then builds them in its hook, inside the loading time (on the server or in
-- singleplayer for the locker index), and restarts the stage timers of assignedsuits perf.
local function drop_indexes()
    AS.Ownership.invalidate_suit_index()
    AS.HomeLocker.invalidate_locker_index()
end
local function start_round()
    drop_indexes()
    local built, build_err = pcall(AS.Ownership.suit_index)
    if not built then AS.log_once("IndexRoundStart", build_err) end
    if AS.HomeLocker.authoritative and not AS.HomeLocker.disabled then
        built, build_err = pcall(AS.HomeLocker.locker_list)
        if not built then AS.log_once("LockerIndexRoundStart", build_err) end
    end
    AS.Ownership.reset_stages()
end
local index_ok, index_err = pcall(function()
    Hook.Add("roundStart", "AssignedSuits.IndexRoundStart", start_round)
    Hook.Add("roundEnd", "AssignedSuits.IndexRoundEnd", drop_indexes)
end)
if not index_ok then
    AS.log("could not add the round hooks that refresh the suit and locker lists: " .. tostring(index_err))
end
-- New items are added to both indexes one at a time. Without this hook the lists are read again, at most once a
-- second, to find a changed item count.
local created_ok, created_err = pcall(function()
    Hook.Add("item.created", "AssignedSuits.IndexItemCreated", function(item)
        AS.Ownership.note_created_item(item)
        AS.HomeLocker.note_created_item(item)
    end)
end)
AS.Ownership.created_items_tracked = created_ok
AS.patches["NewItems"] = created_ok and "on" or ("FAILED: " .. tostring(created_err))
if not created_ok then
    AS.log("could not add the hook for new items, so bots putting things away in a busy outpost may cause hitches: "
        .. tostring(created_err))
end
-- The indexes' background work (Ownership.background_tick): old indexes rebuilt a little each frame, new items read,
-- the reserved homes refreshed. An error stops only that: the calls that ask then do the work themselves.
local upkeep_ok, upkeep_err = pcall(function()
    Hook.Add("think", "AssignedSuits.IndexUpkeep", function()
        if not AS.Ownership.background then return end
        local done, tick_err = pcall(AS.Ownership.background_tick)
        if not done then
            AS.Ownership.stop_background()
            AS.patches["IndexUpkeep"] = "OFF: " .. tostring(tick_err)
            AS.log_once("IndexUpkeep", tick_err)
        end
    end)
end)
AS.Ownership.background = upkeep_ok
AS.patches["IndexUpkeep"] = upkeep_ok and "on" or ("FAILED: " .. tostring(upkeep_err))
if not upkeep_ok then
    AS.log("could not add the think hook that keeps the suit and locker lists up to date: " .. tostring(upkeep_err))
end

AS.log("loaded (v" .. AS.VERSION .. ", "
    .. (authoritative and client and "singleplayer" or (authoritative and "server" or "client"))
    .. "). Type assignedsuits in console or press " .. AS.Commands.key_label(AS, "picker") .. "; "
    .. AS.Commands.key_label(AS, "suit_up") .. " suits up the bots.")
