-- Default configuration for AssignedSuits.
-- Saved per-player/server in Game.SaveFolder .. "/AssignedSuits.json".

local function default_config()
    return {
        hotkey = "Alt+E",
        emergencyOxygenThreshold = 35,
        ownSuitPriorityMultiplier = 100,
        otherSuitPriorityMultiplier = 0.0005,
        enableTooltip = true,
        enableBotAI = true,
        debug = false,
    }
end

return default_config
