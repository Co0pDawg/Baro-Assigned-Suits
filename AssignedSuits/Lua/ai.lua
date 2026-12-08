-- Bot AI diving suit preference for AssignedSuits.
-- When a bot searches for diving gear (AIObjectiveGetItem with IsFindDivingGearSubObjective), the search is forced to
-- collect every passing item into itemCandidates. When the search ends, vanilla sorts that list by priority and
-- HandlePotentialItems takes the first reachable entry. This module reorders the sorted list into tiers:
-- the bot's own suit, then unassigned suits, then everything else (other crew members' suits and non-suit gear),
-- keeping vanilla's order inside each tier.

local AI = {}

-- Closed generic names, without assembly names, so they resolve in Barotrauma.dll (client) and DedicatedServer.dll.
AI.CANDIDATE_LIST_TYPE = "System.Collections.Generic.List`1[[System.ValueTuple`2[[Barotrauma.Item],[System.Single]]]]"
AI.CANDIDATE_ENTRY_TYPE = "System.ValueTuple`2[[Barotrauma.Item],[System.Single]]"

local TIER_RANK = { own = 1, unassigned = 2 }
local OTHER_RANK = 3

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

-- Pure ordering. items is the candidate list's items in vanilla order (1-based).
-- Returns the new order as an array of 1-based source positions, and whether it differs from vanilla's.
-- Diving suits rank own > unassigned > other; anything Ownership.is_diving_suit rejects ranks with "other".
function AI.order_candidates(items, bot_name, ownership)
    ownership = ownership or get_ownership()
    local buckets = { {}, {}, {} }
    for index, item in ipairs(items) do
        local rank = OTHER_RANK
        if ownership.is_diving_suit(item) then
            rank = TIER_RANK[AI.classify_suit(item, bot_name, ownership)] or OTHER_RANK
        end
        local bucket = buckets[rank]
        bucket[#bucket + 1] = index
    end
    local order = {}
    local changed = false
    for _, bucket in ipairs(buckets) do
        for _, index in ipairs(bucket) do
            order[#order + 1] = index
            if index ~= #order then changed = true end
        end
    end
    return order, changed
end

-- Reads the Item of one List<(Item, float)> entry. Raises when neither accessor works.
function AI.read_entry_item(entry)
    local ok, item = pcall(function() return entry.Item1 end)
    if ok and item ~= nil then return item end
    local ok_named, named = pcall(function() return entry.item end)
    if ok_named and named ~= nil then return named end
    error("cannot read the item of a candidate entry: " .. tostring(ok and "Item1 is nil" or item))
end

-- Moves entries so that position p holds the entry first seen at order[p]. mirror tracks which original position
-- sits at each list position, and is updated after every engine call so a rollback can start from it.
local function apply_order(list, entries, mirror, order)
    for position = 1, #order do
        local wanted = order[position]
        if mirror[position] ~= wanted then
            local current = nil
            for probe = position + 1, #mirror do
                if mirror[probe] == wanted then
                    current = probe
                    break
                end
            end
            if current == nil then error("candidate order lost track of entry " .. tostring(wanted)) end
            -- Insert first, then remove the old copy, so a failure never drops an entry.
            list.Insert(position - 1, entries[wanted])
            table.insert(mirror, position, wanted)
            list.RemoveAt(current)
            table.remove(mirror, current + 1)
        end
    end
end

-- Reorders the engine's itemCandidates list in place. Every entry is read before the first change; if a read
-- fails the list is untouched. If a change fails, the original order is restored before the error is raised.
-- Returns true when the order changed.
function AI.reorder_candidate_list(list, bot_name, ownership)
    ownership = ownership or get_ownership()
    local count = list.Count
    if count < 2 then return false end

    local entries, items = {}, {}
    for index = 0, count - 1 do
        local entry = list[index]
        entries[index + 1] = entry
        items[index + 1] = AI.read_entry_item(entry)
    end

    local order, changed = AI.order_candidates(items, bot_name, ownership)
    if not changed then return false end

    local mirror = {}
    for index = 1, count do mirror[index] = index end
    local ok, err = pcall(apply_order, list, entries, mirror, order)
    if not ok then
        local identity = {}
        for index = 1, count do identity[index] = index end
        pcall(apply_order, list, entries, mirror, identity)
        error(err, 0)
    end
    return true
end

-- True when the objective is a bot's own diving gear search that this mod should steer.
function AI.qualifies(objective, config)
    if config ~= nil and config.enableBotAI == false then return false end
    if try_call(function() return objective.IsFindDivingGearSubObjective end) ~= true then return false end
    if try_call(function() return objective.ContainTarget end) ~= nil then return false end
    return AI.is_bot(try_call(function() return objective.character end))
end

-- Barotrauma runtime integration ------------------------------------------------------------------

function AI.install(AS, authoritative)
    AI.Ownership = AS.Ownership
    if not authoritative then return end

    local patches = AS.patches

    local function register(name, type_name)
        local ok, err = pcall(function() LuaUserData.RegisterType(type_name) end)
        patches[name] = ok and "on" or ("FAILED: " .. tostring(err))
        if not ok then AS.log("could not register " .. type_name .. ": " .. tostring(err)) end
        return ok
    end

    local function unlock_field(type_name, field_name)
        local ok, err = pcall(function()
            LuaUserData.MakeFieldAccessible(_G.Descriptors[type_name], field_name)
        end)
        patches["field_" .. field_name] = ok and "on" or ("FAILED: " .. tostring(err))
        if not ok then AS.log("could not unlock " .. type_name .. "." .. field_name .. ": " .. tostring(err)) end
        return ok
    end

    local function patch(name, method, fn, hook_type)
        local ok, err = pcall(function()
            Hook.Patch("AssignedSuits." .. name, "Barotrauma.AIObjectiveGetItem", method, fn, hook_type)
        end)
        patches[name] = ok and "on" or ("FAILED: " .. tostring(err))
        if not ok then AS.log("could not patch Barotrauma.AIObjectiveGetItem." .. method .. ": " .. tostring(err)) end
        return ok
    end

    register("reg_AIObjectiveGetItem", "Barotrauma.AIObjectiveGetItem")
    local fields_ok = unlock_field("Barotrauma.AIObjectiveGetItem", "itemCandidates")
    fields_ok = unlock_field("Barotrauma.AIObjectiveGetItem", "isDoneSeeking") and fields_ok
    -- The list must be userdata (not a copied table) to reorder it, and its entries must be readable.
    -- The Lua sandbox (LuaCs default) refuses to register System.ValueTuple, so the entries cannot be read there.
    local list_ok = register("reg_CandidateList", AI.CANDIDATE_LIST_TYPE)
    local entry_ok = register("reg_CandidateEntry", AI.CANDIDATE_ENTRY_TYPE)

    if not (fields_ok and list_ok and entry_ok) then
        local reason = "OFF: bot candidates unreadable (Lua sandbox on?); bots use vanilla suit choice"
        patches["FindTargetItemBefore"] = reason
        patches["FindTargetItemAfter"] = reason
        AS.log("bot suit preference is off: " .. reason)
        return
    end

    local function find_before(instance)
        if not AI.qualifies(instance, AS.Config) then return end
        if instance.EvaluateAllItems ~= true then
            instance.EvaluateAllItems = true
        end
    end

    local function find_after(instance)
        if not AI.qualifies(instance, AS.Config) then return end
        if instance.isDoneSeeking ~= true then return end
        local list = instance.itemCandidates
        if list == nil then return end
        local bot_name = AS.Ownership.character_name(instance.character)
        if bot_name == nil then return end
        AI.reorder_candidate_list(list, bot_name, AS.Ownership)
    end

    patch("FindTargetItemBefore", "FindTargetItem", function(instance)
        local ok, err = pcall(find_before, instance)
        if not ok then AS.log_once("FindTargetItemBefore", err) end
    end, Hook.HookMethodType.Before)

    patch("FindTargetItemAfter", "FindTargetItem", function(instance)
        local ok, err = pcall(find_after, instance)
        if not ok then AS.log_once("FindTargetItemAfter", err) end
    end, Hook.HookMethodType.After)
end

return AI
