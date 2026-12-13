-- Bot AI diving suit preference for AssignedSuits. Works with the LuaCs Lua sandbox on.
-- When a bot searches for diving gear (AIObjectiveGetItem with IsFindDivingGearSubObjective, or a search for the
-- "deepdiving" tag such as the Prepare for expedition order's), the mod scans the
-- sub's suits once and picks a starting tier: the bot's own suit, else unassigned suits, else other crew members'
-- suits. CheckItem then rejects suits below the current tier. If the search ends with no usable candidate (none
-- found, or every one unreachable) and the tier gate rejected a suit in that pass, the tier drops to the next one
-- that has suits and the search restarts. When the gate rejected nothing (a mask search, say), vanilla gives up as
-- usual. Inside a tier, vanilla's own priorities decide. Masks and other gear are never touched.

local AI = {}

-- Closed generic name without assembly names, so it resolves in Barotrauma.dll (client) and DedicatedServer.dll.
-- Registering it makes itemCandidates userdata, so its Count is readable. The sandbox allows System.Collections.*.
AI.CANDIDATE_LIST_TYPE = "System.Collections.Generic.List`1[[System.ValueTuple`2[[Barotrauma.Item],[System.Single]]]]"
AI.TIERS = { "own", "unassigned", "other" } -- best first
local TIER_RANK = { own = 3, unassigned = 2, other = 1 }

-- Per-bot search state, keyed by the bot's entity ID:
-- { objective = AIObjectiveGetItem, tier = "own"|"unassigned"|"other"|nil, available = {...}, abandon_delay = n,
--   rejected = true when the tier gate rejected a suit in the current search pass }
-- tier nil means the sub has no usable suit for this search, and the mod leaves it alone.
AI.state = {}
AI.skipped = {}

-- Set after any runtime error in the bot AI. The mod then leaves every search to vanilla until the next reload.
AI.disabled = false

local function get_ownership()
    if AssignedSuits ~= nil and AssignedSuits.Ownership ~= nil then
        return AssignedSuits.Ownership
    end
    return AI.Ownership
end

local function try_call(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

function AI.is_bot(character)
    if character == nil then return false end
    if try_call(function() return character.IsBot end) ~= true then return false end
    if try_call(function() return character.IsHuman end) == false then return false end
    if try_call(function() return character.IsDead end) == true then return false end
    return true
end

function AI.classify_suit(item, bot_name, ownership)
    ownership = ownership or get_ownership()
    local owner = ownership.get_suit_owner(item)
    if owner == nil then
        return "unassigned"
    end
    if ownership.same_owner(owner, bot_name) then
        return "own"
    end
    return "other"
end

-- Pure tier rules ------------------------------------------------------------------------------------

-- The best tier with a usable suit, or nil when there is none.
function AI.start_tier(available)
    for _, tier in ipairs(AI.TIERS) do
        if available[tier] then return tier end
    end
    return nil
end

-- True when a suit of item_tier may be taken while searching current_tier. Better tiers are always allowed.
function AI.allowed(item_tier, current_tier)
    return (TIER_RANK[item_tier] or 0) >= (TIER_RANK[current_tier] or 0)
end

-- The next worse tier that has a usable suit, or nil when there is none.
function AI.next_tier(current, available)
    local past_current = false
    for _, tier in ipairs(AI.TIERS) do
        if past_current and available[tier] then return tier end
        if tier == current then past_current = true end
    end
    return nil
end

-- Engine-facing helpers -------------------------------------------------------------------------------

-- True when another character (not the bot) carries or wears the item.
local function is_held_by_other(item, bot_id)
    return try_call(function()
        local owner = item.ParentInventory.Owner
        -- Only characters have Info; on an item (a locker) reading it raises, which counts as "not held".
        if owner == nil or owner.Info == nil then return false end
        return owner.ID ~= bot_id
    end) == true
end

-- Which tiers have at least one suit the bot could use: not removed, not broken, not held by someone else.
-- HasTag("deepdiving") is a cheap prefilter: vanilla's suit search looks for that tag (Tags.HeavyDivingGear), so an
-- item without it is never found. LuaCs converts the string to an Identifier. If the read fails, the tag scan decides.
function AI.scan_available(items, bot, ownership)
    ownership = ownership or get_ownership()
    local bot_name = ownership.character_name(bot)
    if bot_name == nil then return nil end
    local bot_id = try_call(function() return bot.ID end)
    local available = { own = false, unassigned = false, other = false }
    for _, item in ipairs(ownership.to_array(items)) do
        if try_call(function() return item.HasTag("deepdiving") end) ~= false
            and ownership.is_diving_suit(item)
            and try_call(function() return item.Removed end) ~= true
            and (tonumber(try_call(function() return item.Condition end)) or 0) > 0
            and not is_held_by_other(item, bot_id)
        then
            available[AI.classify_suit(item, bot_name, ownership)] = true
        end
    end
    return available
end

-- Starts (or keeps) the state for this bot's search. items is the sub's item list, the one vanilla searches.
-- A pass that starts over (currentSearchIndex 0) forgets the previous pass's rejections.
function AI.begin_search(objective, bot, items, ownership)
    local id = bot.ID
    local entry = AI.state[id]
    if entry ~= nil and entry.objective == objective then
        if try_call(function() return objective.currentSearchIndex end) == 0 then entry.rejected = false end
        return entry
    end
    local available = AI.scan_available(items, bot, ownership)
    entry = {
        objective = objective,
        available = available,
        tier = available and AI.start_tier(available) or nil,
        abandon_delay = try_call(function() return objective.abandonDelayIfItemNotFound end),
        rejected = false,
    }
    AI.state[id] = entry
    return entry
end

-- The active state for this objective, or nil when the mod isn't steering it.
function AI.state_for(objective)
    local id = try_call(function() return objective.character.ID end)
    if id == nil then return nil end
    local entry = AI.state[id]
    if entry == nil or entry.tier == nil or entry.objective ~= objective then return nil end
    return entry
end

-- CheckItem After: returns false to reject a suit below the current tier, nil to keep vanilla's result.
function AI.check_item(objective, item, original, ownership)
    if AI.disabled or original ~= true then return nil end
    local entry = AI.state_for(objective)
    if entry == nil then return nil end
    ownership = ownership or get_ownership()
    if not ownership.is_diving_suit(item) then return nil end
    local bot_name = ownership.character_name(objective.character)
    if bot_name == nil then return nil end
    if AI.allowed(AI.classify_suit(item, bot_name, ownership), entry.tier) then return nil end
    entry.rejected = true
    return false
end

-- HandlePotentialItems After: when the search found nothing usable and the tier gate rejected a suit, drop to the
-- next tier and restart the search. A lower tier can only let in suits the gate rejected, so with no rejection the
-- empty result is vanilla's own and is left alone. Returns the new tier, or nil when nothing changed.
function AI.escalate(objective)
    if AI.disabled then return nil end
    local entry = AI.state_for(objective)
    if entry == nil or entry.rejected ~= true then return nil end
    if objective.targetItem ~= nil or objective.isDoneSeeking ~= true then return nil end
    if objective.itemCandidates.Count ~= 0 then return nil end
    local lower = AI.next_tier(entry.tier, entry.available)
    if lower == nil then return nil end -- vanilla abandons as usual
    entry.tier = lower
    entry.rejected = false
    objective.currentSearchIndex = 0
    objective.isDoneSeeking = false
    if entry.abandon_delay ~= nil then
        objective.abandonDelayIfItemNotFound = entry.abandon_delay
    end
    return lower
end

function AI.clear_state()
    AI.state = {}
    AI.skipped = {} -- per bot ID: the last search that didn't qualify
end

local AI_PATCHES = { "FindTargetItemBefore", "CheckItem", "HandlePotentialItems" }

-- Turns the bot AI off after a runtime error: logs it once, drops all state, and shows it in the status output.
function AI.disable(AS, context, err)
    AI.disabled = true
    AI.clear_state()
    for _, name in ipairs(AI_PATCHES) do
        if AS.patches[name] == "on" then
            AS.patches[name] = "OFF: disabled after an error in " .. context .. "; bots use vanilla suit choice"
        end
    end
    AS.log_once(context, err)
end

-- True when the search is for a diving suit by tag: IdentifiersOrTags holds "deepdiving" (Tags.HeavyDivingGear).
-- The Prepare for expedition order (F8 suit-up) searches this way, without IsFindDivingGearSubObjective.
-- A mask search ("lightdiving" only) never matches.
function AI.searches_suits(objective)
    local tags = try_call(function() return objective.IdentifiersOrTags end)
    if tags == nil then return false end
    for _, tag in ipairs(get_ownership().to_array(tags)) do
        if string.lower(tostring(tag)) == "deepdiving" then return true end
    end
    return false
end

-- True when the objective is a bot's own diving gear search that this mod should steer.
function AI.qualifies(objective, config)
    if config ~= nil and config.enableBotAI == false then return false end
    if try_call(function() return objective.ContainTarget end) ~= nil then return false end
    local character = try_call(function() return objective.character end)
    -- Outpost NPCs, bandits and other teams' bots keep vanilla's choice; in singleplayer that includes the crew
    -- of an AI submarine (Team2 counts as a player team). In multiplayer both player teams are steered.
    local ownership = get_ownership()
    if not ownership.on_crew_team(character, ownership.local_team()) then return false end
    if not AI.is_bot(character) then return false end
    if try_call(function() return objective.IsFindDivingGearSubObjective end) == true then return true end
    return AI.searches_suits(objective) -- read last: it walks a collection
end

-- Barotrauma runtime integration ------------------------------------------------------------------

function AI.install(AS, authoritative)
    AI.Ownership = AS.Ownership
    AI.clear_state()
    AI.disabled = false
    if not authoritative then return end

    local patches = AS.patches
    local class_name = "Barotrauma.AIObjectiveGetItem"

    local function register(name, type_name)
        local ok, err = pcall(function() LuaUserData.RegisterType(type_name) end)
        patches[name] = ok and "on" or ("FAILED: " .. tostring(err))
        if not ok then AS.log("could not register " .. type_name .. ": " .. tostring(err)) end
        return ok
    end

    local function unlock_field(field_name)
        local ok, err = pcall(function()
            LuaUserData.MakeFieldAccessible(_G.Descriptors[class_name], field_name)
        end)
        patches["field_" .. field_name] = ok and "on" or ("FAILED: " .. tostring(err))
        if not ok then AS.log("could not unlock " .. class_name .. "." .. field_name .. ": " .. tostring(err)) end
        return ok
    end

    local function patch(name, method, params, fn, hook_type)
        local ok, err = pcall(function()
            if params ~= nil then
                Hook.Patch("AssignedSuits." .. name, class_name, method, params, fn, hook_type)
            else
                Hook.Patch("AssignedSuits." .. name, class_name, method, fn, hook_type)
            end
        end)
        patches[name] = ok and "on" or ("FAILED: " .. tostring(err))
        if not ok then AS.log("could not patch " .. class_name .. "." .. method .. ": " .. tostring(err)) end
        return ok
    end

    local ready = register("reg_AIObjectiveGetItem", class_name)
    ready = register("reg_CandidateList", AI.CANDIDATE_LIST_TYPE) and ready
    for _, field_name in ipairs({
        "isDoneSeeking", "currentSearchIndex", "itemCandidates", "targetItem", "abandonDelayIfItemNotFound",
    }) do
        ready = unlock_field(field_name) and ready
    end
    local function setup_failed(reason)
        for _, name in ipairs(AI_PATCHES) do
            local current = patches[name]
            if current == nil or string.sub(current, 1, 6) ~= "FAILED" then patches[name] = reason end
        end
        AS.log("bot suit preference is off: " .. reason)
    end
    if not ready then
        setup_failed("OFF: setup failed; bots use vanilla suit choice")
        return
    end

    -- Escalation goes in first: without it the tier gate could keep a bot from ever reaching a lower tier.
    if not patch("HandlePotentialItems", "HandlePotentialItems", { "System.Single" }, function(instance)
        local ok, result = pcall(AI.escalate, instance)
        if not ok then
            AI.disable(AS, "HandlePotentialItems", result)
            return
        end
        if result ~= nil and AS.Config.debug == true then
            AS.log("bot " .. tostring(AS.Ownership.character_name(instance.character))
                .. " found no reachable suit in its tier; now trying " .. result .. " suits")
        end
        AS.Watch.suit_choice(instance, result)
    end, Hook.HookMethodType.After) then
        setup_failed("OFF: HandlePotentialItems patch failed; bots use vanilla suit choice")
        return
    end

    local function find_before(instance)
        if AI.disabled or AS.Config.enableBotAI == false then return end
        local bot = instance.character
        local id = bot.ID
        local entry = AI.state[id]
        if entry ~= nil and entry.objective == instance then
            AI.begin_search(instance, bot, nil, AS.Ownership) -- keeps the state; resets rejections on a new pass
            return
        end
        -- FindTargetItem runs every frame while a bot searches; remember the search that didn't qualify.
        if AI.skipped[id] == instance then return end
        if not AI.qualifies(instance, AS.Config) then
            AI.skipped[id] = instance
            return
        end
        if instance.EvaluateAllItems ~= true then
            -- Collect every match into itemCandidates, so vanilla's HandlePotentialItems drops unreachable ones.
            instance.EvaluateAllItems = true
        end
        AI.begin_search(instance, bot, bot.Submarine.GetItems(true), AS.Ownership)
    end

    local searching = patch("FindTargetItemBefore", "FindTargetItem", nil, function(instance)
        local ok, err = pcall(find_before, instance)
        if not ok then AI.disable(AS, "FindTargetItemBefore", err) end
    end, Hook.HookMethodType.Before)

    local gating = patch("CheckItem", "CheckItem", { "Barotrauma.Item" }, function(instance, ptable)
        if AS.Config.enableBotAI == false then return end
        local ok, result = pcall(AI.check_item, instance, ptable["item"], ptable.OriginalReturnValue, AS.Ownership)
        if not ok then
            AI.disable(AS, "CheckItem", result)
            return
        end
        if result == false then return false end
    end, Hook.HookMethodType.After)

    if not (searching and gating) then
        AI.disable(AS, "install", "a bot AI patch failed to install")
    end

    Hook.Add("roundEnd", "AssignedSuits.AIRoundEnd", AI.clear_state)
end

return AI
