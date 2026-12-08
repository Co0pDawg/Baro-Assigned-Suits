-- AssignedSuits: persistent per-suit crew ownership, bot AI preference + emergency fallback,
-- hotkey crew-picker UI, slot/world tooltips, and SP/MP sync.

AssignedSuits = {}
AssignedSuits.Path = ...
AssignedSuits.VERSION = "0.1.0"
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
AS.Net = dofile(AS.Path .. "/Lua/net.lua")
AS.Commands = dofile(AS.Path .. "/Lua/commands.lua")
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
        if loaded.emergencyOxygenThreshold < 0 or loaded.emergencyOxygenThreshold > 100 then
            AS.log("emergencyOxygenThreshold out of range (0..100); using default (" .. defaults.emergencyOxygenThreshold .. ").")
            loaded.emergencyOxygenThreshold = defaults.emergencyOxygenThreshold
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
AS.Net.install(AS, authoritative, client)
AS.Commands.install(AS, authoritative, client)
if client and AS.UI ~= nil then
    AS.UI.install(AS)
end

AS.log("loaded (v" .. AS.VERSION .. ", "
    .. (authoritative and client and "singleplayer" or (authoritative and "server" or "client"))
    .. "). Type assignedsuits in console or press " .. tostring(AS.Config.hotkey) .. ".")
