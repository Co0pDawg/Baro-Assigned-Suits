-- Default configuration for AssignedSuits.
-- Saved per-player/server in Game.SaveFolder .. "/AssignedSuits.json".

local function default_config()
    return {
        hotkey = "F7",
        suitUpHotkey = "F8",
        enableTooltip = true,
        enableBotAI = true,
        rankForOtherMods = true,
        protectFromResidents = true,
        debug = false,
        homeLockers = false,
    }
end

return default_config
