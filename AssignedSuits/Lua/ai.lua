-- Bot AI diving suit preference & emergency fallback for AssignedSuits.
-- Scoped narrowly to AIObjectiveGetItem.CheckItem + diving-suit priority evaluation when
-- IsFindDivingGearSubObjective is true, leaving SBAI's Act/CheckObjectiveState/TryPutItem hooks untouched.

local AI = {}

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

function AI.is_emergency(character, config)
    if character == nil then return false end
    local hull = try_call(function() return character.CurrentHull end)
    if hull == nil then
        return true -- outside submarine
    end
    if try_call(function() return character.InPressure end) == true then
        return true
    end
    local threshold = 35
    if config ~= nil and tonumber(config.emergencyOxygenThreshold) ~= nil then
        threshold = tonumber(config.emergencyOxygenThreshold)
    end
    local oxygen = tonumber(try_call(function() return character.Oxygen end))
    if oxygen ~= nil and oxygen < threshold then
        return true
    end
    return false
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

local function is_held_by_other_character(item, bot_name, ownership)
    return try_call(function()
        local inv = item.ParentInventory
        if inv == nil or inv.Owner == nil then return false end
        local owner = inv.Owner
        if owner.Info == nil and owner.IsHuman == nil then return false end
        local holder_name = ownership.character_name(owner)
        if holder_name == nil then return false end
        return not ownership.same_owner(holder_name, bot_name)
    end) == true
end

local function container_blocks_taking(item, allow_stealing)
    if allow_stealing == true then return false end
    return try_call(function()
        local cont = item.Container
        if cont == nil then return false end
        if cont.HasTag ~= nil and cont.HasTag("donttakeitems") then return true end
        local tags = cont.Tags
        if type(tags) == "string" and string.find(string.lower(tags), "donttakeitems", 1, true) ~= nil then
            return true
        end
        return false
    end) == true
end

function AI.is_valid_suit_candidate(item, bot, opts)
    local ownership = (opts and opts.ownership) or get_ownership()
    if not ownership.is_diving_suit(item) then return false end
    if try_call(function() return item.Removed end) == true then return false end

    local target_cond = (opts and tonumber(opts.target_condition)) or 0
    local cond = tonumber(try_call(function() return item.Condition end))
    if cond ~= nil and cond <= target_cond then return false end

    local bot_prio = tonumber(try_call(function() return item.Prefab and item.Prefab.BotPriority end))
    if bot_prio ~= nil and bot_prio <= 0 then return false end

    if opts and opts.ignored_fn and opts.ignored_fn(item) == true then return false end
    if opts and opts.access_fn and opts.access_fn(item) == false then return false end
    if opts and opts.filter_fn and opts.filter_fn(item) == false then return false end

    local bot_name = ownership.character_name(bot)
    if bot_name ~= nil and is_held_by_other_character(item, bot_name, ownership) then
        return false
    end
    if container_blocks_taking(item, opts and opts.allow_stealing) then
        return false
    end
    return true
end

function AI.has_own_or_unassigned_suit(candidates, bot, opts)
    local ownership = (opts and opts.ownership) or get_ownership()
    local bot_name = ownership.character_name(bot)
    if bot_name == nil or candidates == nil then return false end
    for _, cand in ipairs(candidates) do
        if AI.is_valid_suit_candidate(cand, bot, opts) then
            local kind = AI.classify_suit(cand, bot_name, ownership)
            if kind == "own" or kind == "unassigned" then
                return true
            end
        end
    end
    return false
end

function AI.should_allow_suit(item, bot, candidates, config, opts)
    local ownership = (opts and opts.ownership) or get_ownership()
    if not ownership.is_diving_suit(item) then
        return true
    end
    if not AI.is_bot(bot) then
        return true
    end
    local bot_name = ownership.character_name(bot)
    if bot_name == nil then
        return true
    end
    local kind = AI.classify_suit(item, bot_name, ownership)
    if kind == "own" or kind == "unassigned" then
        return true
    end
    -- Someone else's suit: forbidden unless emergency AND no own/unassigned valid suit exists.
    if not AI.is_emergency(bot, config) then
        return false
    end
    if AI.has_own_or_unassigned_suit(candidates, bot, opts) then
        return false
    end
    return true
end

function AI.score_suit_priority(base_priority, item, bot, config, ownership)
    ownership = ownership or get_ownership()
    local base = tonumber(base_priority) or 0
    if base <= 0 or not ownership.is_diving_suit(item) or not AI.is_bot(bot) then
        return base
    end
    local bot_name = ownership.character_name(bot)
    if bot_name == nil then return base end
    local kind = AI.classify_suit(item, bot_name, ownership)
    if kind == "own" then
        local mult = (config and tonumber(config.ownSuitPriorityMultiplier)) or 100
        return base * mult
    elseif kind == "other" then
        local mult = (config and tonumber(config.otherSuitPriorityMultiplier)) or 0.0005
        return base * mult
    end
    return base
end

-- Pure helper to pick the highest-scoring allowed diving suit from a list.
function AI.pick_preferred_suit(candidates, bot, config, opts)
    local ownership = (opts and opts.ownership) or get_ownership()
    local best_item = nil
    local best_score = -1
    for _, cand in ipairs(candidates or {}) do
        if AI.is_valid_suit_candidate(cand, bot, opts)
            and AI.should_allow_suit(cand, bot, candidates, config, opts)
        then
            local raw_prio = tonumber(try_call(function() return cand.Prefab and cand.Prefab.BotPriority end)) or 1
            if raw_prio <= 0 then raw_prio = 1 end
            local score = AI.score_suit_priority(raw_prio, cand, bot, config, ownership)
            if score > best_score then
                best_score = score
                best_item = cand
            end
        end
    end
    return best_item, best_score
end

local SUIT_TIER_RANK = { own = 3, unassigned = 2, other = 1 }

-- Pure fallback override used when <Act>b__20_7 / <Act>b__8 did not run (e.g. renamed or LightDivingGear).
-- Handles both direct targetItem selection and post-isDoneSeeking / post-HandlePotentialItems states.
function AI.apply_fallback_override(state, candidates, bot, config, opts)
    if state == nil or state.prio_hook_fired == true then return false end
    local ownership = (opts and opts.ownership) or get_ownership()
    if not AI.is_bot(bot) then return false end
    local bot_name = ownership.character_name(bot)
    if bot_name == nil then return false end
    if state.isDoneSeeking ~= true then return false end

    local chosen = state.targetItem
    if chosen == nil then
        if not (opts and opts.allow_from_candidates == true) then
            return false
        end
        local preferred = AI.pick_preferred_suit(candidates, bot, config, opts)
        if preferred == nil then return false end
        state.targetItem = preferred
        state.moveToTarget = try_call(function() return preferred.GetRootInventoryOwner() end) or preferred
        return true, preferred
    end

    if not ownership.is_diving_suit(chosen) then return false end

    local chosen_allowed = AI.should_allow_suit(chosen, bot, candidates, config, opts)
    local chosen_kind = AI.classify_suit(chosen, bot_name, ownership)
    if chosen_allowed and chosen_kind == "own" then
        return false
    end

    local preferred = AI.pick_preferred_suit(candidates, bot, config, opts)
    if preferred == nil or preferred == chosen then
        return false
    end

    local pref_kind = AI.classify_suit(preferred, bot_name, ownership)
    local should_replace = (not chosen_allowed)
        or (SUIT_TIER_RANK[pref_kind] or 0) > (SUIT_TIER_RANK[chosen_kind] or 0)
    if not should_replace then
        return false
    end

    state.targetItem = preferred
    state.moveToTarget = try_call(function() return preferred.GetRootInventoryOwner() end) or preferred
    return true, preferred
end

-- Barotrauma runtime integration ------------------------------------------------------------------

local function gather_objective_candidates(objective, bot, ownership)
    local out = {}
    local seen = {}
    local function push(it)
        if it == nil then return end
        local id = try_call(function() return it.ID end)
        if id ~= nil then
            if seen[id] then return end
            seen[id] = true
        end
        out[#out + 1] = it
    end
    for _, it in ipairs(ownership.to_array(try_call(function() return objective.itemList end))) do
        push(it)
    end
    if try_call(function() return objective.checkInventory end) == true then
        for _, it in ipairs(ownership.to_array(try_call(function() return bot.Inventory.AllItems end))) do
            push(it)
        end
    end
    return out
end

local function build_objective_opts(objective, bot, ownership)
    local target_cond = tonumber(try_call(function() return objective.TargetCondition end)) or 0
    local allow_stealing = try_call(function() return objective.AllowStealing end) == true
    local ignored_set = try_call(function() return objective.ignoredItems end)
    local ignored_tags = try_call(function() return objective.ignoredIdentifiersOrTags end)
    local item_filter = try_call(function() return objective.ItemFilter end)

    local function ignored_fn(cand)
        if ignored_set ~= nil and try_call(function() return ignored_set.Contains(cand) end) == true then
            return true
        end
        if ignored_tags ~= nil and try_call(function() return cand.HasIdentifierOrTags(ignored_tags) end) == true then
            return true
        end
        if try_call(function() return bot.IsItemTakenBySomeoneElse(cand) end) == true then
            return true
        end
        return false
    end

    local function access_fn(cand)
        if try_call(function() return cand.HasAccess(bot) end) == false then
            return false
        end
        if not allow_stealing
            and try_call(function() return bot.IsOnPlayerTeam end) == true
            and try_call(function() return cand.Illegitimate end) == true
        then
            return false
        end
        return true
    end

    local function filter_fn(cand)
        if item_filter == nil then return true end
        local ok, res = pcall(function() return item_filter.Invoke(cand) == true end)
        if ok then return res end
        return true
    end

    return {
        ownership = ownership,
        target_condition = target_cond,
        allow_stealing = allow_stealing,
        ignored_fn = ignored_fn,
        access_fn = access_fn,
        filter_fn = filter_fn,
    }
end

function AI.install(AS, authoritative)
    AI.Ownership = AS.Ownership
    if not authoritative then return end

    local patches = AS.patches
    local eval_stack = {}

    local function register(name, class_name)
        local ok, err = pcall(function() LuaUserData.RegisterType(class_name) end)
        patches[name] = ok and "on" or ("FAILED: " .. tostring(err))
        if not ok then AS.log("could not register " .. class_name .. ": " .. tostring(err)) end
        return ok
    end

    local function patch(name, class_name, method, params, fn, hook_type)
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

    register("reg_AIObjective", "Barotrauma.AIObjective")
    register("reg_AIObjectiveGetItem", "Barotrauma.AIObjectiveGetItem")
    register("reg_AIObjectiveFindDivingGear", "Barotrauma.AIObjectiveFindDivingGear")

    local function unlock_field(type_name, field_name)
        local ok, err = pcall(function()
            local descriptor = _G.Descriptors[type_name]
            LuaUserData.MakeFieldAccessible(descriptor, field_name)
        end)
        patches["field_" .. field_name] = ok and "on" or ("FAILED: " .. tostring(err))
        if not ok then AS.log("could not unlock " .. type_name .. "." .. field_name .. ": " .. tostring(err)) end
        return ok
    end

    for _, field_name in ipairs({
        "itemList",
        "checkInventory",
        "targetItem",
        "moveToTarget",
        "isDoneSeeking",
        "itemCandidates",
        "currItemPriority",
        "currentSearchIndex",
    }) do
        unlock_field("Barotrauma.AIObjectiveGetItem", field_name)
    end
    for _, field_name in ipairs({ "getDivingGear", "gearTag", "targetItem" }) do
        unlock_field("Barotrauma.AIObjectiveFindDivingGear", field_name)
    end

    local after = Hook.HookMethodType.After
    local before = Hook.HookMethodType.Before

    local function check_item_after(instance, ptable)
        if AS.Config.enableBotAI == false then return end
        if ptable.OriginalReturnValue ~= true then return end
        if try_call(function() return instance.IsFindDivingGearSubObjective end) ~= true then return end
        if try_call(function() return instance.ContainTarget end) ~= nil then return end

        local bot = try_call(function() return instance.character end)
        if not AI.is_bot(bot) then return end

        local item = ptable["item"]
        if not AS.Ownership.is_diving_suit(item) then return end

        local candidates = gather_objective_candidates(instance, bot, AS.Ownership)
        local opts = build_objective_opts(instance, bot, AS.Ownership)
        local allowed = AI.should_allow_suit(item, bot, candidates, AS.Config, opts)
        if not allowed then
            return false
        end
    end

    local function priority_after(_, ptable)
        if AS.Config.enableBotAI == false then return end
        local top = eval_stack[#eval_stack]
        if top == nil then return end
        local item = ptable["it"]
        if not AS.Ownership.is_diving_suit(item) then return end
        top.prio_hook_fired = true
        local orig = tonumber(ptable.OriginalReturnValue)
        if orig == nil or orig <= 0 then return end
        local scored = AI.score_suit_priority(orig, item, top.character, AS.Config, AS.Ownership)
        if scored ~= orig then
            return scored
        end
    end

    local prio1_ok = patch(
        "Priority20_7",
        "Barotrauma.AIObjectiveFindDivingGear",
        "<Act>b__20_7",
        { "Barotrauma.Item" },
        function(inst, ptable)
            local ok, res = pcall(priority_after, inst, ptable)
            if not ok then
                AS.log_once("Priority20_7", res)
                return
            end
            if res ~= nil then return res end
        end,
        after
    )

    local prio2_ok = patch(
        "Priority20_8",
        "Barotrauma.AIObjectiveFindDivingGear+<>c__DisplayClass20_0",
        "<Act>b__8",
        { "Barotrauma.Item" },
        function(inst, ptable)
            local ok, res = pcall(priority_after, inst, ptable)
            if not ok then
                AS.log_once("Priority20_8", res)
                return
            end
            if res ~= nil then return res end
        end,
        after
    )

    local priority_patches_ok = prio1_ok or prio2_ok

    local prio_fired_by_obj = setmetatable({}, { __mode = "k" })

    local function find_before(instance)
        if AS.Config.enableBotAI == false then return end
        if try_call(function() return instance.IsFindDivingGearSubObjective end) ~= true then return end
        if try_call(function() return instance.ContainTarget end) ~= nil then return end
        local bot = try_call(function() return instance.character end)
        if not AI.is_bot(bot) then return end

        eval_stack[#eval_stack + 1] = { objective = instance, character = bot, prio_hook_fired = false }
        pcall(function()
            if instance.EvaluateAllItems == false then
                instance.EvaluateAllItems = true
            end
        end)
    end

    local function run_fallback_for_instance(instance, prio_fired)
        if AS.Config.enableBotAI == false then return end
        if prio_fired == true then return end
        if try_call(function() return instance.IsFindDivingGearSubObjective end) ~= true then return end
        if try_call(function() return instance.ContainTarget end) ~= nil then return end
        local bot = try_call(function() return instance.character end)
        if not AI.is_bot(bot) then return end

        local done = try_call(function() return instance.isDoneSeeking end) == true
        if not done then return end
        local chosen = try_call(function() return instance.targetItem end)
        if chosen == nil or not AS.Ownership.is_diving_suit(chosen) then return end

        local candidates = gather_objective_candidates(instance, bot, AS.Ownership)
        local opts = build_objective_opts(instance, bot, AS.Ownership)
        local state = {
            targetItem = chosen,
            moveToTarget = try_call(function() return instance.moveToTarget end),
            isDoneSeeking = done,
            prio_hook_fired = false,
        }
        if AI.apply_fallback_override(state, candidates, bot, AS.Config, opts) then
            pcall(function()
                instance.targetItem = state.targetItem
                instance.moveToTarget = state.moveToTarget
            end)
        end
    end

    local function find_after(instance)
        local entry = nil
        local top = eval_stack[#eval_stack]
        if top ~= nil and top.objective == instance then
            entry = top
            eval_stack[#eval_stack] = nil
        else
            for i = #eval_stack, 1, -1 do
                if eval_stack[i].objective == instance then
                    entry = eval_stack[i]
                    table.remove(eval_stack, i)
                    break
                end
            end
        end

        local fired = entry ~= nil and entry.prio_hook_fired == true
        prio_fired_by_obj[instance] = fired
        run_fallback_for_instance(instance, fired)
    end

    local function handle_potential_after(instance)
        run_fallback_for_instance(instance, prio_fired_by_obj[instance] == true)
    end

    patch(
        "CheckItem",
        "Barotrauma.AIObjectiveGetItem",
        "CheckItem",
        { "Barotrauma.Item" },
        function(inst, ptable)
            local ok, res = pcall(check_item_after, inst, ptable)
            if not ok then
                AS.log_once("CheckItem", res)
                return
            end
            if res ~= nil then return res end
        end,
        after
    )

    patch("FindTargetItemBefore", "Barotrauma.AIObjectiveGetItem", "FindTargetItem", nil, function(inst)
        local ok, err = pcall(find_before, inst)
        if not ok then AS.log_once("FindTargetItemBefore", err) end
    end, before)

    patch("FindTargetItemAfter", "Barotrauma.AIObjectiveGetItem", "FindTargetItem", nil, function(inst)
        local ok, err = pcall(find_after, inst)
        if not ok then AS.log_once("FindTargetItemAfter", err) end
    end, after)

    patch("HandlePotentialItemsAfter", "Barotrauma.AIObjectiveGetItem", "HandlePotentialItems", { "System.Single" }, function(inst)
        local ok, err = pcall(handle_potential_after, inst)
        if not ok then AS.log_once("HandlePotentialItemsAfter", err) end
    end, after)
end

return AI
