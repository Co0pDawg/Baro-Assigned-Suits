-- Bot AI diving suit preference for AssignedSuits. Works with the LuaCs Lua sandbox on.
-- When a bot searches for diving gear (AIObjectiveGetItem with IsFindDivingGearSubObjective, or a search for the
-- "deepdiving" tag such as the Prepare for expedition order's), the mod scans the
-- sub's suits once and picks a starting tier: the bot's own suit, else unassigned suits, else other crew members'
-- suits. CheckItem then rejects suits below the current tier. If the search ends with no usable candidate (none
-- found, or every one unreachable) and the tier gate rejected a suit in that pass, the tier drops to the next one
-- that has suits and the search restarts. When the gate rejected nothing (a mask search, say), vanilla gives up as
-- usual. Inside a tier, vanilla's own priorities decide. Masks and other gear are never touched.
-- For other AI mods that rank suits by AIObjectiveFindDivingGear.IsSuitablePressureProtection (such as Crew
-- Initiative), an After patch on that check demotes non-held suits below the bot's best tier whenever every
-- non-held deepdiving suit a picker could take holds the pressure at the bot's depth with PRESSURE_HEADROOM to
-- spare, bracketed out of vanilla's own searches and swaps.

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

-- Pressure-protection gate (for other AI mods such as Crew Initiative): caches each bot's best available tier
-- for PRESSURE_CACHE_SECONDS, bracketed out of vanilla's FindTargetItem and AIController.TakeItem.
AI.PRESSURE_CACHE_SECONDS = 1
AI.PRESSURE_HEADROOM = 250
AI.pressure_gate_disabled = false
AI.gate_stats = { asked = 0, demoted = 0, depth = 0 }
AI._in_find_target = false
AI._in_take_item = false
AI._in_pressure_scan = false
AI.diving_gear_type = nil
local pressure_tier_cache = {}
local pressure_suit_facts = nil
local PRESSURE_GATE_ERROR_STATUS = "OFF: disabled after an error; other mods use their own suit choice"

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

local function get_owner_tier(owner, bot_name, ownership)
    if owner == nil then return "unassigned" end
    if ownership.same_owner(owner, bot_name) then return "own" end
    return "other"
end

function AI.classify_suit(item, bot_name, ownership)
    ownership = ownership or get_ownership()
    return get_owner_tier(ownership.get_suit_owner(item), bot_name, ownership)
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

-- The deepdiving items on `sub` and the crew subs docked to it: what sub.GetItems(true) holds of them, by the same test
-- (Submarine.GetEntities), without copying every item of the sub into a Lua table (10 to 40 ms on a big one).
function AI.deepdiving_on_sub(sub, ownership)
    local out, n = {}, 0
    if sub == nil then return out end -- a bot outside: no suit counts, and vanilla's search runs as it is
    local list = ownership.deepdiving_index()
    for i = 1, list.n do
        local item = list[i]
        if item.Removed ~= true and sub.IsEntityFoundOnThisSub(item, true) == true then
            n = n + 1
            out[n] = item
        end
    end
    return out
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

-- Starts (or keeps) the state for this bot's search. items holds the sub's deepdiving items (deepdiving_on_sub).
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

-- True for a friendly NPC outside the crew who must leave the crew's assigned suits alone: a station resident, guard
-- or merchant. The game spawns them only in outpost levels. Two groups share their team and may take any suit: escort
-- mission passengers (IsEscorted), and the hostages of an abandoned outpost, which is not a friendly one.
local function is_resident(character, ownership)
    if ownership.team_of(character) ~= "FriendlyNPC" then return false end
    if character.IsEscorted == true then return false end
    return _G.Level ~= nil and _G.Level.IsLoadedFriendlyOutpost == true
end

-- CheckItem After, for an item vanilla accepted: true when a resident's search must not take this suit because it is
-- assigned to someone else. A suit the resident already has on them stays theirs to use: CheckItem also runs on the
-- searcher's own inventory.
function AI.blocks_resident(objective, item, ownership)
    local character = objective.character
    if character == nil or character.IsOnPlayerTeam ~= false then return false end
    ownership = ownership or get_ownership()
    if not is_resident(character, ownership) then return false end
    if not ownership.is_diving_suit(item) then return false end
    local owner = ownership.get_suit_owner(item)
    if owner == nil or ownership.same_owner(owner, ownership.character_name(character)) then return false end
    local holder = item.GetRootInventoryOwner()
    return holder == nil or holder.ID ~= character.ID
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
    pressure_tier_cache = {}
    pressure_suit_facts = nil
    AI.gate_stats = { asked = 0, demoted = 0, depth = 0 }
    AI._in_find_target = false
    AI._in_take_item = false
    AI._in_pressure_scan = false
end

function AI.clear_pressure_cache()
    pressure_tier_cache = {}
    pressure_suit_facts = nil
end

-- True when `item` is worn, carried, or inside something a character carries. Non-raising on Item and Character
-- userdata (unlike reading owner.Info on an Item, which raises on the worn-suit hot path).
local function is_in_character_inventory(item)
    if item == nil then return false end
    local owner = item.GetRootInventoryOwner()
    if owner == nil or owner == item then return false end
    return LuaUserData.IsTargetType(owner, "Barotrauma.Character") == true
end

local function read_prefab_id(prefab)
    if prefab == nil then return nil end
    local id = try_call(function() return prefab.Identifier end)
    if id == nil then return nil end
    local str = try_call(tostring, id)
    if str == nil or str == "" then return nil end
    return str
end

-- Mirrors Crew Initiative's DivingSuits.IsDisposable: broken or disposable suits are excluded from candidates.
local function is_disposable_suit(item, prefab, prefab_id)
    if prefab_id ~= nil then
        local low = string.lower(prefab_id)
        if string.find(low, "brokendivingsuit", 1, true) ~= nil
            or string.find(low, "disposable", 1, true) ~= nil
        then
            return true
        end
    end
    local prefab_name = prefab ~= nil and try_call(function() return prefab.Name end) or nil
    if prefab_name ~= nil and string.find(string.lower(tostring(prefab_name)), "disposable", 1, true) ~= nil then
        return true
    end
    local name = try_call(function() return item.Name end)
    if name ~= nil and string.find(string.lower(tostring(name)), "disposable", 1, true) ~= nil then
        return true
    end
    return false
end

local function is_pressure_suitable(item, tag, character)
    local target = AI.diving_gear_type or _G.AIObjectiveFindDivingGear
    if target == nil or target.IsSuitablePressureProtection == nil then
        error("AIObjectiveFindDivingGear.IsSuitablePressureProtection is unavailable")
    end
    AI._in_pressure_scan = true
    local ok, suitable = pcall(target.IsSuitablePressureProtection, item, tag, character)
    AI._in_pressure_scan = false
    if not ok then error(suitable) end
    return suitable == true
end

local function get_loaded_level()
    return _G.Level ~= nil and _G.Level.Loaded or nil
end

local function get_level_depth(loaded, character)
    return loaded.GetRealWorldDepth(character.WorldPosition.Y)
end

-- Real-world depth at the character's position (0 when no level is loaded, matching AIObjectiveFindDivingGear.cs:224),
-- or nil when the level or depth cannot be read.
local function read_character_depth(character)
    local ok_lvl, loaded = pcall(get_loaded_level)
    if not ok_lvl then return nil end
    if loaded == nil then return 0 end
    local ok_depth, depth = pcall(get_level_depth, loaded, character)
    if not ok_depth or type(depth) ~= "number" or depth ~= depth then return nil end
    return depth
end

local function get_wearable_pressure(item)
    if item.GetComponentString == nil then return nil end
    local wearable = item.GetComponentString("Wearable")
    if wearable == nil then return nil end
    return wearable.PressureProtection
end

local function read_pressure_protection(item)
    local ok, rating = pcall(get_wearable_pressure, item)
    if not ok or type(rating) ~= "number" or rating ~= rating then return nil end
    return rating
end

local function is_crew_sub(suit_sub)
    local team1 = _G.CharacterTeamType.Team1
    if suit_sub.TeamID ~= team1 then return false end
    local info = suit_sub.Info
    return info == nil or info.IsOutpost ~= true
end

-- Whether another mod's picker could take a suit from suit_sub: the bot's submarine, MainSub, or a crew-team
-- submarine that is not an outpost, such as a docked drone (Crew Initiative, SecurityGear.GetCandidateItems). A team
-- or outpost flag that cannot be read counts as yes. Remembered per distinct submarine for one scan (compared with ==
-- in a short list, never as table keys).
local function is_in_safety_sub(suit_sub, sub, main_sub, subs, results)
    if suit_sub == sub or suit_sub == main_sub then return true end
    for i = 1, #subs do
        if subs[i] == suit_sub then return results[i] end
    end
    local ok, hit = pcall(is_crew_sub, suit_sub)
    local ans = not ok or hit == true
    local n = #subs + 1
    subs[n] = suit_sub
    results[n] = ans
    return ans
end

local function is_cache_fresh(at, now)
    return now >= at and now - at < AI.PRESSURE_CACHE_SECONDS
end

-- The shared facts hold one entry per listed suit, and the first scan of any bot that reaches a step below reads it for
-- all of them. A step stores what it read only once every read has worked, so after an error the next scan reads it
-- again, and a suit no scan reaches is never read.

-- Step 1: the suit's submarine, or false when it was removed or is on none.
local function get_entry_sub(entry)
    if entry.sub == nil then
        local suit_sub = entry.suit.Submarine
        local removed = entry.suit.Removed == true
        entry.sub = not removed and suit_sub ~= nil and suit_sub or false
    end
    return entry.sub
end

-- Step 2 (is_entry_usable): false for a suit no scan counts (ignored, disposable or held), otherwise its pressure
-- rating and the key its pressure check is remembered by.
local function read_suit_details(entry)
    local suit = entry.suit
    if suit.OrderedToBeIgnored == true or suit.HasTag("ignorebyai") == true then return false end
    local prefab = try_call(function() return suit.Prefab end)
    local prefab_id = read_prefab_id(prefab)
    if is_disposable_suit(suit, prefab, prefab_id) or is_in_character_inventory(suit) then return false end
    local rating = read_pressure_protection(suit)
    local dedupe_key = nil
    if prefab_id ~= nil and rating ~= nil then
        dedupe_key = string.lower(prefab_id) .. "|" .. tostring(rating)
    end
    entry.rating = rating
    entry.dedupe_key = dedupe_key
    return true
end

local function is_entry_usable(entry)
    if entry.usable == nil then entry.usable = read_suit_details(entry) end
    return entry.usable
end

-- Step 3, for a suit on the bot's submarine or MainSub that holds the depth: whether it can count for a tier, and if so
-- its owner.
local function is_entry_tier_eligible(entry, ownership)
    if entry.tier_eligible == nil then
        local suit = entry.suit
        local eligible = (tonumber(suit.ConditionPercentage) or 0) > 10 and ownership.is_diving_suit(suit)
        local owner = nil
        if eligible then owner = ownership.get_suit_owner(suit) end
        entry.owner = owner
        entry.tier_eligible = eligible
    end
    return entry.tier_eligible
end

-- The suits every bot scan shares, listed from deepdiving_index() at most once per PRESSURE_CACHE_SECONDS without
-- reading them. A change to a suit that was already read reaches the scans when the list is next built.
local function build_pressure_suit_facts(ownership, now)
    local list = ownership.deepdiving_index()
    local entries = {}
    for i, suit in ipairs(list) do entries[i] = { suit = suit } end
    local done = ownership.clock()
    ownership.stage_add("pressure suit facts", done - now)
    local facts = {
        at = now,
        entries = entries,
    }
    pressure_suit_facts = facts
    pressure_tier_cache = {}
    return facts, done
end

-- Best tier ("own", "unassigned", "other", or nil) among tier-set suits on the bot's submarine or MainSub, gated by
-- a wider safety set: every non-held deepdiving item, in any condition and outer-clothes or not, on those submarines
-- or another crew-team submarine, that is not ignored and not disposable (no Crew Initiative picker takes an ignored
-- or disposable suit, and it stocks lockers with disposable ones). Returns nil, "depth" if any safety-set item fails
-- the game's pressure check or the headroom margin (or has unreadable depth/rating), or nil, "none" when the tier set
-- is empty. Cached per bot ID for PRESSURE_CACHE_SECONDS on Ownership.clock(), over shared suit facts: a suit
-- whose details an earlier scan read is not read again, only passed to the game's pressure check (once per distinct
-- prefab and rating a scan). The scan stops at the first suit that fails, leaving the ones after it unread.
function AI.best_pressure_tier(character, tag, ownership)
    ownership = ownership or get_ownership()
    local bot_id = character.ID
    local now = ownership.clock()
    local facts = pressure_suit_facts
    if facts ~= nil and not is_cache_fresh(facts.at, now) then
        pressure_suit_facts = nil
        pressure_tier_cache = {}
        facts = nil
    end
    if bot_id ~= nil then
        local cached = pressure_tier_cache[bot_id]
        if cached ~= nil and is_cache_fresh(cached.at, now) and cached.facts == facts then
            return cached.tier, cached.reason
        end
    end
    local best = nil
    local best_rank = 0
    local reason = "none"
    local main_sub = _G.Submarine ~= nil and _G.Submarine.MainSub or nil
    local sub = character.Submarine or main_sub
    local bot_name = sub ~= nil and ownership.character_name(character) or nil
    if bot_name ~= nil then
        local scan_start = now
        if facts == nil then
            facts, scan_start = build_pressure_suit_facts(ownership, now)
        end
        local depth_read = false
        local depth = nil
        local checked_subs = {}
        local checked_sub_ans = {}
        local checked_keys = {}
        for _, entry in ipairs(facts.entries) do
            local suit_sub = get_entry_sub(entry)
            if suit_sub and is_in_safety_sub(suit_sub, sub, main_sub, checked_subs, checked_sub_ans)
                and is_entry_usable(entry)
            then
                local key = entry.dedupe_key
                if key == nil or not checked_keys[key] then
                    if not is_pressure_suitable(entry.suit, tag, character) then
                        best = nil
                        reason = "depth"
                        break
                    end
                    if key ~= nil then checked_keys[key] = true end
                end
                if not depth_read then
                    depth_read = true
                    depth = read_character_depth(character)
                end
                local rating = entry.rating
                if depth == nil or rating == nil or rating < depth + 500 + AI.PRESSURE_HEADROOM then
                    best = nil
                    reason = "depth"
                    break
                end
                if (suit_sub == sub or suit_sub == main_sub) and is_entry_tier_eligible(entry, ownership) then
                    local tier = get_owner_tier(entry.owner, bot_name, ownership)
                    local rank = TIER_RANK[tier] or 0
                    if rank > best_rank then
                        best = tier
                        best_rank = rank
                        reason = nil
                    end
                end
            end
        end
        ownership.stage_add("pressure scan", ownership.clock() - scan_start)
    end
    if bot_id ~= nil then
        pressure_tier_cache[bot_id] = {
            tier = best,
            reason = reason,
            at = now,
            facts = facts,
        }
    end
    return best, reason
end

local function disable_pressure_gate(AS, context, err)
    AI.pressure_gate_disabled = true
    pressure_tier_cache = {}
    pressure_suit_facts = nil
    if AS ~= nil then
        if AS.patches ~= nil then
            AS.patches["PressureGate"] = PRESSURE_GATE_ERROR_STATUS
        end
        if AS.log_once ~= nil then
            AS.log_once(context, err)
        end
    end
end

local function pressure_gate_body(ptable, AS)
    local item = ptable["item"]
    local tag = ptable["tag"]
    local character = ptable["character"]
    if item == nil or tag == nil or character == nil then return end
    local tag_str = tostring(tag)
    if tag_str ~= "deepdiving" and string.lower(tag_str) ~= "deepdiving" then return end
    if is_in_character_inventory(item) then return end
    local ownership = (AS ~= nil and AS.Ownership) or get_ownership()
    if not ownership.on_crew_team(character, ownership.local_team()) then return end
    if not AI.is_bot(character) then return end
    if not ownership.is_diving_suit(item) then return end
    local bot_name = ownership.character_name(character)
    if bot_name == nil then return end
    AI.gate_stats.asked = AI.gate_stats.asked + 1
    local best, reason = AI.best_pressure_tier(character, tag, ownership)
    if best == nil then
        if reason == "depth" then
            AI.gate_stats.depth = AI.gate_stats.depth + 1
        end
        return
    end
    if AI.allowed(AI.classify_suit(item, bot_name, ownership), best) then return end
    AI.gate_stats.demoted = AI.gate_stats.demoted + 1
    return false
end

-- After Barotrauma.AIObjectiveFindDivingGear.IsSuitablePressureProtection: returns false only when every gate
-- condition holds, and nothing otherwise. The cheap early exits (disabled flags, brackets, config, original result)
-- are plain field reads with no closure, table or pcall.
local function make_pressure_gate(AS)
    return function(_, ptable)
        if AI.pressure_gate_disabled or AI.disabled then return end
        if AI._in_find_target or AI._in_take_item or AI._in_pressure_scan then return end
        local cfg = AS ~= nil and AS.Config or nil
        if cfg ~= nil and (cfg.enableBotAI == false or cfg.rankForOtherMods == false) then return end
        if ptable.OriginalReturnValue ~= true then return end
        local ok, result = pcall(pressure_gate_body, ptable, AS)
        if not ok then
            disable_pressure_gate(AS, "PressureGate", result)
            return
        end
        if result == false then return false end
    end
end

-- `assignedsuits perf` lines for the pressure gate: microseconds per call for (a) a worn suit,
-- (b) a locker suit with a warm cache, (c) one cold best-tier scan (lists the suits and reads their details), and
-- (d) one best-tier scan with the shared suit facts already read, on the real objects in the round. A time from (c) or
-- (d) that is not a full scan's, because the scan stopped at a suit that fails at this depth, says so.
-- Its own runs are not counted in the stage timers.
function AI.perf_pressure_gate(AS, clock_fn, runs)
    local own = (AS ~= nil and AS.Ownership) or get_ownership()
    clock_fn = clock_fn or own.clock
    runs = runs or 5
    if AI.pressure_gate_disabled or AI.disabled then
        return { "Pressure gate: off (disabled)." }
    end
    local cfg = AS ~= nil and AS.Config or nil
    if cfg ~= nil and (cfg.enableBotAI == false or cfg.rankForOtherMods == false) then
        return { "Pressure gate: off in config." }
    end

    local saved_stats = {
        asked = AI.gate_stats.asked,
        demoted = AI.gate_stats.demoted,
        depth = AI.gate_stats.depth,
    }
    local paused = own.stages_paused
    own.stages_paused = true
    local ok_perf, perf_result = pcall(function()
        local bot = nil
        local chars = try_call(function() return _G.Character and _G.Character.CharacterList or nil end)
        local team = own.local_team()
        for _, ch in ipairs(own.to_array(chars)) do
            if own.on_crew_team(ch, team) and AI.is_bot(ch) then
                bot = ch
                break
            end
        end
        if bot == nil then
            return { "Pressure gate: no crew bot to time with." }
        end

        local ok_suits, suit_list = pcall(own.suit_index)
        if not ok_suits then
            return { "Pressure gate: suit list unavailable: " .. tostring(suit_list) }
        end

        local worn_suit, locker_suit, lookup_err = nil, nil, nil
        for _, suit in ipairs(suit_list or {}) do
            if try_call(function() return suit.Removed end) ~= true then
                local ok_held, held = pcall(is_in_character_inventory, suit)
                if ok_held and held then
                    if worn_suit == nil then worn_suit = suit end
                elseif ok_held then
                    if locker_suit == nil or (suit.Container ~= nil and locker_suit.Container == nil) then
                        locker_suit = suit
                    end
                elseif lookup_err == nil then
                    lookup_err = held
                end
            end
        end

        if worn_suit == nil and locker_suit == nil then
            if lookup_err ~= nil then
                return { "Pressure gate: suit lookup failed: " .. tostring(lookup_err) }
            end
            return { "Pressure gate: no suits to time." }
        end

        local tag = "deepdiving"
        if _G.Identifier ~= nil then
            local ok_id, id = pcall(_G.Identifier, "deepdiving")
            if ok_id and id ~= nil then tag = id end
        end

        local gate = make_pressure_gate(AS)
        local lines = {}
        local function time_us(label, n, warmup_fn, fn)
            if AI.pressure_gate_disabled then
                lines[#lines + 1] = label .. ": failed: the gate turned itself off (see the log)"
                return
            end
            local ok, result = pcall(warmup_fn)
            if not ok then
                lines[#lines + 1] = label .. ": failed: " .. tostring(result)
                return
            end
            if AI.pressure_gate_disabled then
                lines[#lines + 1] = label .. ": failed: the gate turned itself off (see the log)"
                return
            end
            local start = clock_fn()
            for _ = 1, n do
                result = fn()
                if AI.pressure_gate_disabled then
                    lines[#lines + 1] = label .. ": failed: the gate turned itself off (see the log)"
                    return
                end
            end
            local per_call = (clock_fn() - start) * 1000000 / n
            -- `result` is the last timed call's: a best-tier scan returns its reason, the other lines nothing.
            local note = result == "depth" and " (stopped early: depth)" or ""
            lines[#lines + 1] = string.format("%s: %.1f us%s", label, per_call, note)
        end

        local worn_label = "Pressure gate, worn suit (every frame per suited bot, 1000 calls)"
        if worn_suit ~= nil then
            local ptable = { item = worn_suit, tag = tag, character = bot, OriginalReturnValue = true }
            time_us(worn_label, 1000,
                function() pressure_gate_body(ptable, AS) end,
                function() gate(nil, ptable) end)
        else
            lines[#lines + 1] = worn_label .. ": no suits to time."
        end

        local locker_label = "Pressure gate, locker suit (warm cache, 200 calls)"
        if locker_suit ~= nil then
            local ptable = { item = locker_suit, tag = tag, character = bot, OriginalReturnValue = true }
            AI.clear_pressure_cache()
            time_us(locker_label, 200,
                function() pressure_gate_body(ptable, AS) end,
                function() gate(nil, ptable) end)
        else
            lines[#lines + 1] = locker_label .. ": no suits to time."
        end

        local function cold_scan()
            AI.clear_pressure_cache()
            local _, reason = AI.best_pressure_tier(bot, tag, own)
            return reason
        end
        local run_word = runs == 1 and " call)" or " calls)"
        local cold_label = "Pressure gate, cold best-tier scan (builds the shared suit facts, at most once a second "
            .. "for all bots, "
            .. runs .. run_word
        time_us(cold_label, runs, cold_scan, cold_scan)

        local function warm_facts_scan()
            pressure_tier_cache = {}
            local _, reason = AI.best_pressure_tier(bot, tag, own)
            return reason
        end
        local warm_label = "Pressure gate, best-tier scan (shared suit facts warm, " .. runs .. run_word
        time_us(warm_label, runs, cold_scan, warm_facts_scan)

        AI.clear_pressure_cache()
        return lines
    end)
    own.stages_paused = paused
    AI.gate_stats.asked = saved_stats.asked
    AI.gate_stats.demoted = saved_stats.demoted
    AI.gate_stats.depth = saved_stats.depth
    if not ok_perf then error(perf_result, 0) end
    return perf_result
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
    -- The pressure gate checks AI.disabled too, so its status line must not keep saying "on".
    if AS.patches["PressureGate"] == "on" then
        AS.patches["PressureGate"] = "OFF: bot AI disabled after an error in " .. context
            .. "; other mods use their own suit choice"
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
    AI.pressure_gate_disabled = false
    AI.resident_guard_disabled = false
    AI.residents_blocked = 0
    AI.diving_gear_type = nil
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

    local function patch(name, method, params, fn, hook_type, target_class)
        local target = target_class or class_name
        local ok, err = pcall(function()
            if params ~= nil then
                Hook.Patch("AssignedSuits." .. name, target, method, params, fn, hook_type)
            else
                Hook.Patch("AssignedSuits." .. name, target, method, fn, hook_type)
            end
        end)
        patches[name] = ok and "on" or ("FAILED: " .. tostring(err))
        if not ok then AS.log("could not patch " .. target .. "." .. method .. ": " .. tostring(err)) end
        return ok
    end

    local function gate_off(why)
        AI.pressure_gate_disabled = true
        patches["PressureGate"] = "OFF: " .. why .. "; other mods use their own suit choice"
    end

    local ready = register("reg_AIObjectiveGetItem", class_name)
    ready = register("reg_CandidateList", AI.CANDIDATE_LIST_TYPE) and ready
    for _, field_name in ipairs({
        "isDoneSeeking", "currentSearchIndex", "itemCandidates", "targetItem", "abandonDelayIfItemNotFound",
    }) do
        ready = unlock_field(field_name) and ready
    end
    local function setup_failed(why)
        local reason = "OFF: " .. why .. "; bots use vanilla suit choice"
        for _, name in ipairs(AI_PATCHES) do
            local current = patches[name]
            if current == nil or string.sub(current, 1, 6) ~= "FAILED" then patches[name] = reason end
        end
        gate_off(why)
        patches["ResidentGuard"] = "OFF: " .. why .. "; station residents can take assigned suits"
        AS.log("bot suit preference is off: " .. reason)
    end
    if not ready then
        setup_failed("setup failed")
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
        setup_failed("HandlePotentialItems patch failed")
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
        AI.begin_search(instance, bot, AI.deepdiving_on_sub(bot.Submarine, AS.Ownership), AS.Ownership)
    end

    local searching = patch("FindTargetItemBefore", "FindTargetItem", nil, function(instance)
        AI._in_find_target = true
        local ok, err = pcall(find_before, instance)
        if not ok then AI.disable(AS, "FindTargetItemBefore", err) end
    end, Hook.HookMethodType.Before)

    -- Shares the CheckItem patch with the bot tiers, but has its own setting and its own off switch. An error lets
    -- the resident have the suit (vanilla's result).
    local function resident_blocked(instance, item)
        if AI.resident_guard_disabled or AS.Config.protectFromResidents == false then return false end
        local ok, blocked = pcall(AI.blocks_resident, instance, item, AS.Ownership)
        if not ok then
            AI.resident_guard_disabled = true
            patches["ResidentGuard"] = "OFF: disabled after an error until the Lua reloads;"
                .. " station residents can take assigned suits"
            AS.log_once("ResidentGuard", blocked)
            return false
        end
        if blocked then AI.residents_blocked = AI.residents_blocked + 1 end
        return blocked
    end

    local gating = patch("CheckItem", "CheckItem", { "Barotrauma.Item" }, function(instance, ptable)
        -- Runs for every item a search looks at; vanilla has already turned most of them down.
        local original = ptable.OriginalReturnValue
        if original ~= true then return end
        local item = ptable["item"]
        if resident_blocked(instance, item) then return false end
        if AS.Config.enableBotAI == false then return end
        local ok, result = pcall(AI.check_item, instance, item, original, AS.Ownership)
        if not ok then
            AI.disable(AS, "CheckItem", result)
            return
        end
        if result == false then return false end
    end, Hook.HookMethodType.After)

    patches["ResidentGuard"] = gating and "on"
        or "OFF: CheckItem patch failed; station residents can take assigned suits"

    if not (searching and gating) then
        AI.disable(AS, "install", "a bot AI patch failed to install")
        gate_off((not searching and "FindTargetItemBefore" or "CheckItem") .. " patch failed")
        Hook.Add("roundEnd", "AssignedSuits.AIRoundEnd", AI.clear_state)
        return
    end

    -- Pressure gate brackets: never install the gate without both brackets (FindTargetItem and TakeItem).
    -- AIController.TakeItem has one overload and its 8th parameter is IEnumerable<Identifier> (an interface, which
    -- LuaCs's GetType rejects when parameterTypes are passed), so TakeItem is patched without parameterTypes.
    local find_after_ok = patch("FindTargetItemAfter", "FindTargetItem", nil, function()
        AI._in_find_target = false
    end, Hook.HookMethodType.After)
    local take_before_ok = find_after_ok and patch("TakeItemBefore", "TakeItem", nil, function()
        AI._in_take_item = true
    end, Hook.HookMethodType.Before, "Barotrauma.AIController")
    local take_after_ok = take_before_ok and patch("TakeItemAfter", "TakeItem", nil, function()
        AI._in_take_item = false
    end, Hook.HookMethodType.After, "Barotrauma.AIController")

    if not take_after_ok then
        gate_off("bracket patch failed")
        AS.log("pressure gate is off: a bracket patch failed to install")
    else
        local dg_class = "Barotrauma.AIObjectiveFindDivingGear"
        if not register("reg_AIObjectiveFindDivingGear", dg_class) then
            gate_off("could not register AIObjectiveFindDivingGear")
            AS.log("pressure gate is off: could not register " .. dg_class)
        else
            local ok_st, static_dg = pcall(function() return LuaUserData.CreateStatic(dg_class) end)
            AI.diving_gear_type = (ok_st and static_dg ~= nil) and static_dg or _G.AIObjectiveFindDivingGear
            if AI.diving_gear_type == nil then
                local why = "could not bind AIObjectiveFindDivingGear"
                if not ok_st then why = why .. ": " .. tostring(static_dg) end
                gate_off(why)
                AS.log("pressure gate is off: " .. why)
            else
                local gate_ok = patch("PressureGate", "IsSuitablePressureProtection",
                    { "Barotrauma.Item", "Barotrauma.Identifier", "Barotrauma.Character" },
                    make_pressure_gate(AS), Hook.HookMethodType.After, dg_class)
                if not gate_ok then
                    AI.pressure_gate_disabled = true
                end
            end
        end
    end

    Hook.Add("roundEnd", "AssignedSuits.AIRoundEnd", AI.clear_state)
    -- Bots may still ask after roundEnd, which builds facts that hold the old round's suits and submarines, so they are
    -- dropped here too.
    Hook.Add("roundStart", "AssignedSuits.AIRoundStart", AI.clear_pressure_cache)
end

return AI
