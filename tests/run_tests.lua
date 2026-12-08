-- Unit tests for Assigned Suits, run from the repo root:
--   lua tests/run_tests.lua                              (reference Lua)
--   pwsh -NoProfile -File tools/run_moonsharp.ps1        (the MoonSharp build LuaCs uses in the game)
-- Loads the mod's real Lua modules against stub game globals.

local script_dir = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local ROOT = script_dir .. "/../AssignedSuits"

local function load_module(name)
    return assert(loadfile(ROOT .. "/Lua/" .. name .. ".lua"))()
end

local default_config_fn = load_module("defaultConfig")
local Ownership = load_module("ownership")
local AI = load_module("ai")
local Net = load_module("net")
local Commands = load_module("commands")
local UI = load_module("ui")

local total, passed, failed = 0, 0, 0

-- Stub globals a test may set; cleared before every test so one test's stubs never leak into the next.
local STUB_GLOBALS = {
    "AssignedSuits", "Character", "Item", "Game", "Hook", "LuaUserData", "Descriptors", "CLIENT", "SERVER", "GUI",
    "Color", "ChatMessage", "ChatMessageType", "Networking", "DeliveryMethod", "ClientPermissions", "Entity",
    "Inventory", "Keys", "PlayerInput", "RichString", "ColoredText", "File", "json", "InvSlotType", "Client",
}

local function reset_globals()
    for _, name in ipairs(STUB_GLOBALS) do
        _G[name] = nil
    end
    Net.mp_client = false
    UI.picker_frame = nil
    UI.picker_suit = nil
end

local function assert_eq(actual, expected, msg)
    if actual ~= expected then
        error((msg or "assertion failed") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

local function assert_true(val, msg)
    if val ~= true then
        error((msg or "expected true") .. ": got " .. tostring(val), 2)
    end
end

local function assert_false(val, msg)
    if val ~= false then
        error((msg or "expected false") .. ": got " .. tostring(val), 2)
    end
end

local function assert_nil(val, msg)
    if val ~= nil then
        error((msg or "expected nil") .. ": got " .. tostring(val), 2)
    end
end

local function assert_contains(text, fragment, msg)
    if type(text) ~= "string" or string.find(text, fragment, 1, true) == nil then
        error((msg or "missing text") .. ": '" .. tostring(fragment) .. "' not in '" .. tostring(text) .. "'", 2)
    end
end

local function assert_list(actual, expected, msg)
    local a = table.concat(actual, ",")
    local e = table.concat(expected, ",")
    if a ~= e then
        error((msg or "list mismatch") .. ": expected {" .. e .. "}, got {" .. a .. "}", 2)
    end
end

local function test(name, fn)
    total = total + 1
    reset_globals()
    local ok, err = pcall(fn)
    reset_globals()
    if ok then
        passed = passed + 1
        print("PASS: " .. name)
    else
        failed = failed + 1
        print("FAIL: " .. name .. "\n  " .. tostring(err))
    end
end

-- Real tags of the vanilla suits (Content/Items/Diving/divinggear.xml and the Jobgear talent items, 1.15.34.1).
-- All of them wear in the OuterClothes slot. The DLC folder adds no suit items.
local VANILLA_SUITS = {
    { id = "divingsuit", tags = "diving,deepdiving,human" },
    { id = "abyssdivingsuit", tags = "diving,deepdiving,human" },
    { id = "combatdivingsuit", tags = "diving,deepdiving,human" },
    { id = "respawndivingsuit", tags = "diving,deepdiving,human,respawnsuit" },
    { id = "brokendivingsuit", tags = "deepdiving,human" },
    { id = "clownexosuit", tags = "clowngear,diving,deepdiving,deepdivinglarge,clowns,human" },
    { id = "pucs", tags = "diving,deepdiving,divinggear_wearableindoors,human,coalition" },
    { id = "exosuit", tags = "diving,deepdiving,deepdivinglarge,human,armor,divinggear_wearableindoors" },
}
local SUIT_TAGS = "diving,deepdiving,human"
local MASK_TAGS = "smallitem,diving,lightdiving"
local TANK_TAGS = "smallitem,oxygensource,oxygentank"

-- Lightweight mock builders -----------------------------------------------------------------------

local next_id = 100
local function new_id()
    next_id = next_id + 1
    return next_id
end

local function make_item(opts)
    opts = opts or {}
    local tag_list = Ownership.split_tags(opts.tags or "")
    local tag_set = {}
    for _, t in ipairs(tag_list) do tag_set[t] = true end

    local item
    item = {
        ID = opts.id or new_id(),
        Name = opts.name or "Diving Suit",
        Condition = opts.condition ~= nil and opts.condition or 100,
        Removed = opts.removed == true,
        AllowedSlots = opts.allowed_slots,
        ParentInventory = opts.parent_inventory,
        Container = opts.container,
        Tags = opts.tags or "",
        Prefab = {
            Identifier = opts.identifier or "divingsuit",
            Name = opts.name or "Diving Suit",
            Tags = opts.prefab_tags,
        },
        GetTags = function()
            local copy = {}
            for _, t in ipairs(tag_list) do copy[#copy + 1] = t end
            return copy
        end,
        AddTag = function(t)
            if not tag_set[t] then
                tag_set[t] = true
                tag_list[#tag_list + 1] = t
                item.Tags = table.concat(tag_list, ",")
            end
        end,
        RemoveTag = function(t)
            local target = string.lower(tostring(t))
            for i = #tag_list, 1, -1 do
                if string.lower(tag_list[i]) == target then
                    tag_set[tag_list[i]] = nil
                    table.remove(tag_list, i)
                end
            end
            item.Tags = table.concat(tag_list, ",")
        end,
    }
    return item
end

local function make_suit(name, owner, tags)
    local suit = make_item({ name = name, tags = tags or SUIT_TAGS, allowed_slots = { "OuterClothes" } })
    if owner ~= nil then Ownership.set_suit_owner(suit, owner) end
    return suit
end

-- Stand-in for Barotrauma.Identifier userdata: not a string, but tostring() gives its value.
local function identifier(value)
    return setmetatable({}, { __tostring = function() return value end })
end

local function make_char(opts)
    opts = opts or {}
    local worn_suit = opts.worn_suit
    return {
        Name = opts.name or "Bot",
        IsBot = opts.is_bot ~= false,
        IsHuman = opts.is_human ~= false,
        IsDead = opts.is_dead == true,
        IsOnPlayerTeam = opts.on_player_team ~= false,
        FocusedItem = opts.focused_item,
        Info = {
            Name = opts.name or "Bot",
            Job = {
                Name = opts.job or "Mechanic",
                Prefab = { Identifier = identifier(opts.job_id or "mechanic") },
            },
        },
        Inventory = {
            GetItemInLimbSlot = function(slot_type)
                if tostring(slot_type) == "OuterClothes" then
                    return worn_suit
                end
                return nil
            end,
        },
    }
end

-- A connected client as the server sees it. perms lists the ClientPermissions it holds.
local function make_client(character, perms)
    local held = {}
    for _, p in ipairs(perms or {}) do held[p] = true end
    return {
        Name = character and character.Name or "Ghost",
        Character = character,
        HasPermission = function(permission) return held[permission] == true end,
    }
end

local function stub_permissions()
    _G.ClientPermissions = { ConsoleCommands = "ConsoleCommands", ManageCampaign = "ManageCampaign" }
end

local function make_env(crew_chars, world_items)
    local env = {
        Ownership = Ownership,
        AI = AI,
        Net = Net,
        Commands = Commands,
        UI = UI,
        Config = default_config_fn(),
        VERSION = "0.1.0",
        patches = {},
        logs = {},
        once = {},
    }
    env.log = function(message) env.logs[#env.logs + 1] = tostring(message) end
    env.log_once = function(context, err) env.once[#env.once + 1] = tostring(context) .. ": " .. tostring(err) end
    _G.Character = { CharacterList = crew_chars or {}, Controlled = crew_chars and crew_chars[1] or nil }
    _G.Item = { ItemList = world_items or {} }
    _G.Game = { GameSession = nil }
    AI.Ownership = Ownership
    Net.Ownership = Ownership
    UI.Ownership = Ownership
    return env
end

-- Records Hook.Patch and Hook.Add calls. Accepts both Patch overloads (with and without parameter types).
local function make_hook()
    local hook = {
        HookMethodType = { Before = "Before", After = "After" },
        patch_calls = {},
        patches = {},
        adds = {},
    }
    hook.Patch = function(id, class_name, method, params, fn, hook_type)
        if type(params) == "function" then
            hook_type = fn
            fn = params
            params = nil
        end
        local call = {
            id = id, class_name = class_name, method = method, params = params, fn = fn, hook_type = hook_type,
        }
        hook.patch_calls[#hook.patch_calls + 1] = call
        hook.patches[id] = call
    end
    hook.Add = function(event, id, fn)
        hook.adds[#hook.adds + 1] = { event = event, id = id, fn = fn }
    end
    return hook
end

-- Stand-in for the engine's List<(Item, float)>: 0-based indexer that throws out of range, like C#.
local function make_list(entries)
    local store = {}
    for i, entry in ipairs(entries) do store[i] = entry end
    local list = { inserts = 0, removes = 0, insert_calls = 0 }
    list.Insert = function(index, entry)
        list.insert_calls = list.insert_calls + 1
        if list.insert_calls == list.fail_insert_at then
            error("Insert failed (test)")
        end
        if index < 0 or index > #store then error("Index must be within the bounds of the List.") end
        table.insert(store, index + 1, entry)
        list.inserts = list.inserts + 1
    end
    list.RemoveAt = function(index)
        if index < 0 or index >= #store then error("Index was out of range.") end
        table.remove(store, index + 1)
        list.removes = list.removes + 1
    end
    list.snapshot = function()
        local copy = {}
        for i, entry in ipairs(store) do copy[i] = entry end
        return copy
    end
    return setmetatable(list, {
        __index = function(_, key)
            if key == "Count" then return #store end
            if type(key) == "number" then
                if key < 0 or key >= #store or key % 1 ~= 0 then error("Index was out of range.") end
                return store[key + 1]
            end
            return nil
        end,
    })
end

local function entry(item, priority)
    return { Item1 = item, Item2 = priority or 1 }
end

-- An entry whose Item1 can't be read, like an unregistered ValueTuple under the Lua sandbox.
local function unreadable_entry()
    return setmetatable({}, {
        __index = function() error("cannot convert clr type System.ValueTuple`2") end,
    })
end

local function names_of(entries)
    local out = {}
    for i, e in ipairs(entries) do out[i] = e.Item1 and e.Item1.Name or "?" end
    return out
end

local function same_entries(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

local BOT_NAME = "Artie Doolittle"
local OTHER_NAME = "O'Connor, Jr."

-- Installs ai.lua as the server would, with LuaUserData and Hook stubs. refuse = set of type names to refuse.
local function install_ai(refuse)
    local AS = make_env({}, {})
    local unlocked, registered = {}, {}
    _G.Descriptors = { ["Barotrauma.AIObjectiveGetItem"] = { name = "GetItem" } }
    _G.LuaUserData = {
        RegisterType = function(type_name)
            if refuse ~= nil and refuse[type_name] then error("Type " .. type_name .. " can't be registered") end
            registered[#registered + 1] = type_name
            return {}
        end,
        MakeFieldAccessible = function(descriptor, field)
            unlocked[#unlocked + 1] = descriptor.name .. "." .. field
        end,
    }
    _G.Hook = make_hook()
    AI.install(AS, true)
    return AS, _G.Hook, unlocked, registered
end

local function make_objective(bot, list)
    return {
        IsFindDivingGearSubObjective = true,
        ContainTarget = nil,
        character = bot,
        EvaluateAllItems = false,
        isDoneSeeking = true,
        itemCandidates = list,
    }
end

-- Tests: config and ownership -----------------------------------------------------------------------

test("defaultConfig: hotkey F7, and the removed emergency/multiplier keys are gone", function()
    local cfg = default_config_fn()
    assert_eq(cfg.hotkey, "F7")
    assert_true(cfg.enableTooltip)
    assert_true(cfg.enableBotAI)
    assert_nil(cfg.emergencyOxygenThreshold)
    assert_nil(cfg.ownSuitPriorityMultiplier)
    assert_nil(cfg.otherSuitPriorityMultiplier)
end)

test("tag encode/decode round-trips real names with spaces, apostrophes, commas, colons, percent", function()
    for _, name in ipairs({ "Artie Doolittle", "O'Connor, Jr.", "100%:Captain,Bob", "H. R. Giger" }) do
        local tag = Ownership.make_tag(name)
        assert_true(tag ~= nil, "tag nil for " .. name)
        assert_nil(string.find(tag, ",", 1, true), "tag must never contain comma: " .. tag)
        assert_nil(string.find(tag, " ", 1, true), "tag must never contain space: " .. tag)
        assert_eq(string.sub(tag, 1, 10), "suitowner:")
        assert_nil(string.find(string.sub(tag, 11), ":", 1, true), "encoded payload must not contain colon: " .. tag)
        assert_eq(Ownership.parse_tag(tag), name, "round-trip failed for " .. name)
    end
    assert_eq(Ownership.parse_tag("SUITOWNER:Artie%20Doolittle"), "Artie Doolittle")
    assert_nil(Ownership.parse_tag("deepdiving"))
    assert_nil(Ownership.parse_tag("suitowner:"))
end)

test("ownership persists on a real suit's tags without corrupting them and overwrites cleanly", function()
    local suit = make_suit("Combat Diving Suit")
    assert_true(Ownership.is_diving_suit(suit))
    assert_nil(Ownership.get_suit_owner(suit))

    local ok, assigned = Ownership.set_suit_owner(suit, BOT_NAME)
    assert_true(ok)
    assert_eq(assigned, BOT_NAME)
    assert_eq(Ownership.get_suit_owner(suit), BOT_NAME)
    assert_contains(suit.Tags, "deepdiving")
    assert_contains(suit.Tags, "suitowner:Artie%20Doolittle")

    assert_true((Ownership.set_suit_owner(suit, OTHER_NAME)))
    assert_eq(Ownership.get_suit_owner(suit), OTHER_NAME)
    local owner_tag_count = 0
    for _, t in ipairs(Ownership.get_instance_tags(suit)) do
        if Ownership.parse_tag(t) ~= nil then owner_tag_count = owner_tag_count + 1 end
    end
    assert_eq(owner_tag_count, 1, "reassignment must leave exactly one suitowner tag")

    local ok_clr, prev = Ownership.clear_suit_owner(suit)
    assert_true(ok_clr)
    assert_eq(prev, OTHER_NAME)
    assert_nil(Ownership.get_suit_owner(suit))
    assert_eq(suit.Tags, SUIT_TAGS)
end)

test("ownership works on plain string-tag items without AddTag/RemoveTag methods", function()
    local suit = { Tags = SUIT_TAGS }
    assert_true((Ownership.set_suit_owner(suit, OTHER_NAME)))
    assert_eq(Ownership.get_suit_owner(suit), OTHER_NAME)
    assert_contains(suit.Tags, "suitowner:O'Connor%2C%20Jr.")
    local ok_clr, prev = Ownership.clear_suit_owner(suit)
    assert_true(ok_clr)
    assert_eq(prev, OTHER_NAME)
    assert_eq(suit.Tags, SUIT_TAGS)
end)

test("ownership keys by character name, case-insensitively", function()
    local suit = make_suit("Suit", nil)
    Ownership.set_suit_owner(suit, make_char({ name = BOT_NAME }))
    assert_eq(AI.classify_suit(suit, "artie doolittle", Ownership), "own")
    assert_eq(AI.classify_suit(suit, "Jocelyn Vance", Ownership), "other")
    assert_eq(AI.classify_suit(make_suit("Free"), BOT_NAME, Ownership), "unassigned")
end)

test("is_diving_suit accepts every vanilla suit and rejects masks, tanks, lockers and tools (real tags)", function()
    for _, suit in ipairs(VANILLA_SUITS) do
        local item = make_item({ identifier = suit.id, tags = suit.tags, allowed_slots = { "OuterClothes" } })
        assert_true(Ownership.is_diving_suit(item), suit.id .. " must classify as a diving suit")
    end
    assert_false(Ownership.is_diving_suit(make_item({ tags = MASK_TAGS, allowed_slots = { "Any", "Head" } })),
        "divingmask")
    assert_false(Ownership.is_diving_suit(make_item({
        tags = "smallitem,clownmask,diving,lightdiving", allowed_slots = { "Any", "Head" },
    })), "clowndivingmask")
    assert_false(Ownership.is_diving_suit(make_item({ tags = TANK_TAGS })), "oxygentank")
    assert_false(Ownership.is_diving_suit(make_item({ tags = "smallitem,oxygensource,oxygenitetank" })), "oxygenite")
    assert_false(Ownership.is_diving_suit(make_item({ tags = "divingsuitcontainer,divingsuitcontainervertical" })))
    assert_false(Ownership.is_diving_suit(make_item({ tags = "smallitem,weldingtool" })))
    assert_false(Ownership.is_diving_suit(make_item({ tags = "clothing", allowed_slots = { "InnerClothes" } })))
end)

test("crew resolution supports exact case-insensitive, prefix, substring, and detects ambiguity", function()
    local crew = {
        { name = BOT_NAME, job = "Assistant" },
        { name = "Arthur Pendelton", job = "Captain" },
        { name = OTHER_NAME, job = "Security Officer" },
    }
    assert_eq(Ownership.resolve_crew_member("artie doolittle", crew).name, BOT_NAME)
    assert_eq(Ownership.resolve_crew_member("artie", crew).name, BOT_NAME)
    assert_eq(Ownership.resolve_crew_member("connor", crew).name, OTHER_NAME)
    local m4, err4 = Ownership.resolve_crew_member("art", crew)
    assert_nil(m4)
    assert_eq(err4, "ambiguous")
    local m5, err5 = Ownership.resolve_crew_member("nobody", crew)
    assert_nil(m5)
    assert_eq(err5, "not_found")
end)

-- Tests: A. bot AI candidate ordering ---------------------------------------------------------------

test("order_candidates: own first, unassigned next, other last, vanilla order kept inside each tier", function()
    local items = {
        make_suit("other1", OTHER_NAME),
        make_suit("free1"),
        make_suit("own1", BOT_NAME),
        make_suit("free2"),
        make_suit("other2", "Jocelyn Vance"),
        make_suit("own2", "artie doolittle"),
    }
    local order, changed = AI.order_candidates(items, BOT_NAME, Ownership)
    assert_list(order, { 3, 6, 2, 4, 1, 5 })
    assert_true(changed)
end)

test("order_candidates: another crew member's suit stays when no own or unassigned suit is listed", function()
    local items = { make_suit("other1", OTHER_NAME), make_suit("other2", "Jocelyn Vance") }
    local order, changed = AI.order_candidates(items, BOT_NAME, Ownership)
    assert_list(order, { 1, 2 })
    assert_false(changed)

    local e1, e2 = entry(items[1], 1000), entry(items[2], 900)
    local list = make_list({ e1, e2 })
    assert_false(AI.reorder_candidate_list(list, BOT_NAME, Ownership))
    assert_eq(list.Count, 2, "the other crew member's suits stay available to the bot")
    assert_true(same_entries(list.snapshot(), { e1, e2 }))
end)

test("order_candidates: non-suit entries are untouched and keep their place among the 'other' tier", function()
    local mask = make_item({ name = "mask", tags = MASK_TAGS, allowed_slots = { "Any", "Head" } })
    local mask2 = make_item({ name = "mask2", tags = MASK_TAGS, allowed_slots = { "Any", "Head" } })
    Ownership.set_suit_owner(mask2, BOT_NAME) -- an owner tag on a mask must not promote it
    local order, changed = AI.order_candidates({ mask, mask2 }, BOT_NAME, Ownership)
    assert_list(order, { 1, 2 })
    assert_false(changed, "a masks-only list must not change")

    local tank = make_item({ name = "tank", tags = TANK_TAGS })
    local other = make_suit("other", OTHER_NAME)
    local own = make_suit("own", BOT_NAME)
    order = AI.order_candidates({ mask, other, own, tank }, BOT_NAME, Ownership)
    assert_list(order, { 3, 1, 2, 4 })
end)

test("reorder_candidate_list: 0-based List reorder re-inserts the same entry objects", function()
    local e_other = entry(make_suit("other", OTHER_NAME), 1000)
    local e_free = entry(make_suit("free"), 900)
    local e_mask = entry(make_item({ name = "mask", tags = MASK_TAGS, allowed_slots = { "Head" } }), 800)
    local e_own = entry(make_suit("own", BOT_NAME), 1)
    local list = make_list({ e_other, e_free, e_mask, e_own })

    assert_true(AI.reorder_candidate_list(list, BOT_NAME, Ownership))
    assert_eq(list.Count, 4)
    assert_true(same_entries(list.snapshot(), { e_own, e_free, e_other, e_mask }),
        "got " .. table.concat(names_of(list.snapshot()), ","))
end)

test("reorder_candidate_list: an unreadable entry leaves the list exactly as vanilla built it", function()
    local e_other = entry(make_suit("other", OTHER_NAME))
    local e_own = entry(make_suit("own", BOT_NAME))
    local bad = unreadable_entry()
    local list = make_list({ e_other, bad, e_own })
    local ok = pcall(AI.reorder_candidate_list, list, BOT_NAME, Ownership)
    assert_false(ok, "a failed read must raise so the patch logs it")
    assert_true(same_entries(list.snapshot(), { e_other, bad, e_own }))
    assert_eq(list.inserts + list.removes, 0, "nothing may be moved before every entry is read")
end)

test("reorder_candidate_list: a failing Insert leaves or restores vanilla's order", function()
    local e_other = entry(make_suit("other", OTHER_NAME))
    local e_free = entry(make_suit("free"))
    local e_own = entry(make_suit("own", BOT_NAME))
    for _, fail_at in ipairs({ 1, 2 }) do -- 1: the first move fails; 2: the first move succeeds, the second fails
        local list = make_list({ e_other, e_free, e_own })
        list.fail_insert_at = fail_at
        local ok = pcall(AI.reorder_candidate_list, list, BOT_NAME, Ownership)
        assert_false(ok)
        assert_true(same_entries(list.snapshot(), { e_other, e_free, e_own }),
            "fail at " .. fail_at .. ", got " .. table.concat(names_of(list.snapshot()), ","))
    end
end)

test("AI.install: unlocks only the fields it uses and patches only FindTargetItem Before/After", function()
    local AS, hook, unlocked, registered = install_ai()
    assert_list(unlocked, { "GetItem.itemCandidates", "GetItem.isDoneSeeking" })
    assert_list(registered, { "Barotrauma.AIObjectiveGetItem", AI.CANDIDATE_LIST_TYPE, AI.CANDIDATE_ENTRY_TYPE })
    assert_eq(#hook.patch_calls, 2)
    for _, call in ipairs(hook.patch_calls) do
        assert_eq(call.class_name, "Barotrauma.AIObjectiveGetItem")
        assert_eq(call.method, "FindTargetItem")
    end
    assert_eq(hook.patches["AssignedSuits.FindTargetItemBefore"].hook_type, "Before")
    assert_eq(hook.patches["AssignedSuits.FindTargetItemAfter"].hook_type, "After")
    assert_eq(AS.patches["FindTargetItemAfter"], "on")
    assert_eq(AS.patches["reg_CandidateEntry"], "on")
end)

test("AI.install: when the sandbox refuses ValueTuple, no patch is installed and the status says why", function()
    local AS, hook = install_ai({ [AI.CANDIDATE_ENTRY_TYPE] = true })
    assert_eq(#hook.patch_calls, 0, "EvaluateAllItems must stay vanilla when the reorder can't run")
    assert_contains(AS.patches["reg_CandidateEntry"], "FAILED")
    assert_contains(AS.patches["FindTargetItemAfter"], "OFF")
    assert_contains(AS.logs[#AS.logs], "bot suit preference is off")
end)

test("AI.install: a client (not authoritative) installs nothing", function()
    local AS = make_env({}, {})
    _G.Hook = make_hook()
    _G.LuaUserData = { RegisterType = function() error("must not register") end }
    AI.install(AS, false)
    assert_eq(#_G.Hook.patch_calls, 0)
end)

test("FindTargetItem: Before sets EvaluateAllItems, After reorders a finished qualifying search", function()
    local AS, hook = install_ai()
    local bot = make_char({ name = BOT_NAME })
    local e_other = entry(make_suit("other", OTHER_NAME), 1000)
    local e_free = entry(make_suit("free"), 900)
    local e_own = entry(make_suit("own", BOT_NAME), 1)
    local list = make_list({ e_other, e_free, e_own })
    local obj = make_objective(bot, list)

    hook.patches["AssignedSuits.FindTargetItemBefore"].fn(obj)
    assert_true(obj.EvaluateAllItems)
    hook.patches["AssignedSuits.FindTargetItemAfter"].fn(obj)
    assert_true(same_entries(list.snapshot(), { e_own, e_free, e_other }))
    assert_eq(#AS.once, 0)
end)

test("FindTargetItem After: acts only when isDoneSeeking is true and the objective qualifies", function()
    local AS, hook = install_ai()
    local before = hook.patches["AssignedSuits.FindTargetItemBefore"].fn
    local after = hook.patches["AssignedSuits.FindTargetItemAfter"].fn
    local function fresh(mutate)
        local e_other = entry(make_suit("other", OTHER_NAME))
        local e_own = entry(make_suit("own", BOT_NAME))
        local list = make_list({ e_other, e_own })
        local obj = make_objective(make_char({ name = BOT_NAME }), list)
        mutate(obj)
        before(obj)
        after(obj)
        return list, { e_other, e_own }, obj
    end
    local cases = {
        { "search not finished", function(o) o.isDoneSeeking = false end },
        { "not a diving gear search", function(o) o.IsFindDivingGearSubObjective = false end },
        { "contain-target search", function(o) o.ContainTarget = {} end },
        { "player character", function(o) o.character = make_char({ name = BOT_NAME, is_bot = false }) end },
        { "dead bot", function(o) o.character = make_char({ name = BOT_NAME, is_dead = true }) end },
    }
    for _, case in ipairs(cases) do
        local list, original, obj = fresh(case[2])
        assert_true(same_entries(list.snapshot(), original), case[1] .. ": list must stay vanilla")
        if case[1] ~= "search not finished" then
            assert_false(obj.EvaluateAllItems, case[1] .. ": EvaluateAllItems must stay vanilla")
        end
    end
    AS.Config.enableBotAI = false
    local list, original, obj = fresh(function() end)
    assert_true(same_entries(list.snapshot(), original), "enableBotAI=false: list must stay vanilla")
    assert_false(obj.EvaluateAllItems)
end)

test("FindTargetItem After: a failing engine access is logged once and leaves the list unchanged", function()
    local AS, hook = install_ai()
    local e_other = entry(make_suit("other", OTHER_NAME))
    local bad = unreadable_entry()
    local e_own = entry(make_suit("own", BOT_NAME))
    local list = make_list({ e_other, bad, e_own })
    hook.patches["AssignedSuits.FindTargetItemAfter"].fn(make_objective(make_char({ name = BOT_NAME }), list))
    assert_true(same_entries(list.snapshot(), { e_other, bad, e_own }))
    assert_eq(#AS.once, 1)
    assert_contains(AS.once[1], "FindTargetItemAfter")
end)

-- Tests: B. multiplayer permissions -----------------------------------------------------------------

test("check_permission matrix: privileged, own, other, clear-own, clear-other, clear-unassigned, dead", function()
    local bob, artie = "Bob", BOT_NAME
    local function check(privileged, sender, current, requested)
        return Net.check_permission(privileged, sender, current, requested, Ownership)
    end
    -- privileged (admin, captain, server console): anything
    assert_true(check(true, bob, artie, OTHER_NAME))
    assert_true(check(true, bob, artie, nil))
    assert_true(check(true, nil, nil, artie))
    -- not privileged: assign to self when unassigned or already own
    assert_true(check(false, bob, nil, bob))
    assert_true(check(false, bob, "bob", "BOB"))
    -- not privileged: assign to someone else, or take someone else's suit
    local ok, reason = check(false, bob, nil, artie)
    assert_false(ok)
    assert_eq(reason, Net.REFUSE_ASSIGN)
    ok, reason = check(false, bob, artie, bob)
    assert_false(ok)
    assert_eq(reason, Net.REFUSE_ASSIGN)
    -- not privileged: clear own, clear unassigned (no-op), not someone else's
    assert_true(check(false, bob, bob, nil))
    assert_true(check(false, bob, nil, nil))
    ok, reason = check(false, bob, artie, nil)
    assert_false(ok)
    assert_eq(reason, Net.REFUSE_UNASSIGN)
    -- not privileged and no living character
    ok, reason = check(false, nil, nil, bob)
    assert_false(ok)
    assert_contains(reason, "living character")
end)

test("is_privileged: ConsoleCommands, ManageCampaign, living captain, server console; not a plain client", function()
    stub_permissions()
    assert_true(Net.is_privileged(nil), "server console")
    assert_true(Net.is_privileged(make_client(make_char({ name = "Ann" }), { "ConsoleCommands" })))
    assert_true(Net.is_privileged(make_client(make_char({ name = "Ann" }), { "ManageCampaign" })))
    assert_true(Net.is_privileged(make_client(make_char({ name = "Cap", job_id = "captain" }))))
    assert_false(Net.is_privileged(make_client(make_char({ name = "Cap", job_id = "captain", is_dead = true }))))
    assert_false(Net.is_privileged(make_client(make_char({ name = "Bob", job_id = "mechanic" }))))
    assert_false(Net.is_privileged(make_client(nil)))
end)

-- Server-side world for the permission tests: Bob (player), Artie (bot), a captain and an admin.
local function permission_world()
    stub_permissions()
    local bob_char = make_char({ name = "Bob", is_bot = false, job_id = "mechanic" })
    local artie = make_char({ name = BOT_NAME, job_id = "assistant" })
    local cap_char = make_char({ name = "Cap", is_bot = false, job_id = "captain" })
    local admin_char = make_char({ name = "Ann", is_bot = false, job_id = "engineer" })
    local free_suit = make_suit("Free Suit")
    local artie_suit = make_suit("Artie Suit", BOT_NAME)
    local AS = make_env({ bob_char, artie, cap_char, admin_char }, { free_suit, artie_suit })
    return {
        AS = AS,
        bob = make_client(bob_char),
        cap = make_client(cap_char),
        admin = make_client(admin_char, { "ConsoleCommands" }),
        dead = make_client(make_char({ name = "Ghost", is_bot = false, is_dead = true })),
        bob_char = bob_char,
        free_suit = free_suit,
        artie_suit = artie_suit,
    }
end

test("server NET_ASSIGN_REQ handler enforces the permission matrix", function()
    local w = permission_world()
    local AS = w.AS
    -- Bob assigns the free suit to himself, by a partial name that resolves to "Bob"
    assert_contains(Net.handle_assign_request(w.bob, w.free_suit, false, "bo", AS), "Assigned Free Suit to Bob")
    assert_eq(Ownership.get_suit_owner(w.free_suit), "Bob")
    -- Bob may not give his suit to Artie, take Artie's suit, or clear Artie's suit
    assert_eq(Net.handle_assign_request(w.bob, w.free_suit, false, BOT_NAME, AS), Net.REFUSE_ASSIGN)
    assert_eq(Ownership.get_suit_owner(w.free_suit), "Bob")
    assert_eq(Net.handle_assign_request(w.bob, w.artie_suit, false, "Bob", AS), Net.REFUSE_ASSIGN)
    assert_eq(Net.handle_assign_request(w.bob, w.artie_suit, true, "", AS), Net.REFUSE_UNASSIGN)
    assert_eq(Ownership.get_suit_owner(w.artie_suit), BOT_NAME)
    -- Bob may clear his own suit
    assert_contains(Net.handle_assign_request(w.bob, w.free_suit, true, "", AS), "Unassigned Free Suit (was Bob)")
    -- a dead client without rights is refused
    assert_contains(Net.handle_assign_request(w.dead, w.free_suit, false, "Ghost", AS), "living character")
    -- the captain and an admin may assign to anyone and clear anyone's suit
    assert_contains(Net.handle_assign_request(w.cap, w.free_suit, false, BOT_NAME, AS), "to " .. BOT_NAME)
    assert_contains(Net.handle_assign_request(w.admin, w.free_suit, false, "Cap", AS), "to Cap")
    assert_contains(Net.handle_assign_request(w.admin, w.artie_suit, true, "", AS), "Unassigned Artie Suit")
    assert_nil(Ownership.get_suit_owner(w.artie_suit))
end)

test("server chatMessage hook enforces the permission matrix (no bypass through plain chat)", function()
    local w = permission_world()
    local AS = w.AS
    AS.UI = nil -- the server has no UI module
    _G.SERVER = true
    _G.ChatMessageType = { Default = "Default" }
    local replies = {}
    _G.Game.Server = {
        SendDirectChatMessage = function(text, client) replies[#replies + 1] = { text = text, client = client } end,
    }
    _G.Game.AddCommand = function() end
    _G.Hook = make_hook()
    Commands.install(AS, true, false)
    local chat = nil
    for _, add in ipairs(_G.Hook.adds) do
        if add.event == "chatMessage" then chat = add.fn end
    end
    assert_true(chat ~= nil, "chatMessage hook must be registered on the server")

    -- Bob looks at Artie's suit: may not take it, give it away or clear it
    w.bob_char.FocusedItem = w.artie_suit
    assert_true(chat("!assignsuit me", w.bob), "the command must be suppressed from chat")
    assert_eq(replies[#replies].text, Net.REFUSE_ASSIGN)
    assert_eq(replies[#replies].client, w.bob)
    chat("!unassignsuit", w.bob)
    assert_eq(replies[#replies].text, Net.REFUSE_UNASSIGN)
    assert_eq(Ownership.get_suit_owner(w.artie_suit), BOT_NAME)

    -- Bob looks at the free suit: may not give it to Artie, may take it
    w.bob_char.FocusedItem = w.free_suit
    chat("!assignsuit Artie", w.bob)
    assert_eq(replies[#replies].text, Net.REFUSE_ASSIGN)
    assert_nil(Ownership.get_suit_owner(w.free_suit))
    chat("!assignsuit me", w.bob)
    assert_eq(Ownership.get_suit_owner(w.free_suit), "Bob")

    -- an admin may hand Bob's suit to Artie
    local admin_char = w.admin.Character
    admin_char.FocusedItem = w.free_suit
    chat("!assignsuit Artie", w.admin)
    assert_eq(Ownership.get_suit_owner(w.free_suit), BOT_NAME)
end)

test("server console (no sender) is privileged", function()
    local w = permission_world()
    local replies = {}
    w.bob_char.FocusedItem = w.artie_suit
    Commands.execute_chat({ cmd = "assignsuit", arg = "Cap" }, w.bob_char, nil, nil, w.AS, function(line)
        replies[#replies + 1] = line
    end)
    assert_eq(Ownership.get_suit_owner(w.artie_suit), "Cap")
    assert_contains(replies[#replies], "Assigned Artie Suit to Cap")
end)

test("picker: a restricted client sees only their own character, and Unassign only for their own suit", function()
    local crew = {
        { name = "Bob", job = "Mechanic", is_bot = false },
        { name = BOT_NAME, job = "Assistant", is_bot = true },
    }
    local artie_suit = make_suit("Artie Suit", BOT_NAME)
    local model = UI.build_picker_entries(artie_suit, crew, Ownership, "Bob")
    assert_eq(#model.entries, 1)
    assert_eq(model.entries[1].name, "Bob")
    assert_false(model.can_unassign, "Bob may not unassign Artie's suit")

    local bob_suit = make_suit("Bob Suit", "bob")
    assert_true(UI.build_picker_entries(bob_suit, crew, Ownership, "Bob").can_unassign)
    assert_false(UI.build_picker_entries(make_suit("Free"), crew, Ownership, "Bob").can_unassign)

    local open = UI.build_picker_entries(artie_suit, crew, Ownership, nil)
    assert_eq(#open.entries, 2)
    assert_true(open.can_unassign)
    assert_eq(open.entries[2].label, "* " .. BOT_NAME .. " (Assistant) [Bot]")
end)

test("picker_restriction: none in singleplayer, for admins, captains or unknown rights; own name otherwise", function()
    stub_permissions()
    local AS = make_env({}, {})
    local bob = make_char({ name = "Bob", is_bot = false })
    _G.Character.Controlled = bob
    _G.Game = { IsMultiplayer = false }
    assert_nil(UI.picker_restriction(AS), "singleplayer")

    local held = {}
    _G.Game = {
        IsMultiplayer = true,
        Client = { HasPermission = function(p) return held[p] == true end },
    }
    assert_eq(UI.picker_restriction(AS), "Bob")
    held.ManageCampaign = true
    assert_nil(UI.picker_restriction(AS), "admin")
    held.ManageCampaign = nil
    _G.Character.Controlled = make_char({ name = "Cap", is_bot = false, job_id = "captain" })
    assert_nil(UI.picker_restriction(AS), "captain")
    _G.Game.Client = { HasPermission = function() error("no such member") end }
    assert_nil(UI.picker_restriction(AS), "unknown rights: show everyone, the server decides")
end)

-- Tests: C. hotkey, hooks, config load --------------------------------------------------------------

test("hotkey: F7 by default; not while typing; not with Alt; Alt+E still parses", function()
    local cfg = default_config_fn()
    local hit_f7 = function(k) return k == "F7" end
    local hit_e = function(k) return k == "E" end
    local down_none = function() return false end
    local down_alt = function(k) return k == "LeftAlt" end

    assert_eq(UI.parse_hotkey(cfg.hotkey).key, "F7")
    assert_true(UI.is_hotkey_triggered(cfg, hit_f7, down_none, false))
    assert_false(UI.is_hotkey_triggered(cfg, hit_f7, down_none, true), "typing in chat must not open the picker")
    assert_false(UI.is_hotkey_triggered(cfg, hit_f7, down_alt, false))
    assert_false(UI.is_hotkey_triggered(cfg, hit_e, down_none, false), "E is Use; it must not open the picker")

    local alt_e = UI.parse_hotkey("Alt+E")
    assert_eq(alt_e.key, "E")
    assert_true(alt_e.alt)
    local combo = UI.parse_hotkey("Ctrl+Shift+f6")
    assert_eq(combo.key, "F6")
    assert_true(combo.ctrl and combo.shift)
    assert_nil(UI.parse_hotkey("Alt+"))
end)

test("UI target resolution (hovered slot, focused suit, focused locker, worn suit) and tooltip text", function()
    local slot_suit = make_suit("Locker Suit")
    local focused_suit = make_suit("Floor Suit")
    local worn_suit = make_suit("Worn Suit")
    local locker = { Tags = "divingsuitcontainer", OwnInventory = { AllItems = { slot_suit } } }
    local ch = make_char({ name = BOT_NAME, focused_item = focused_suit, worn_suit = worn_suit })

    assert_eq(UI.resolve_target_suit(ch, { Item = slot_suit }, Ownership), slot_suit)
    assert_eq(UI.resolve_target_suit(ch, nil, Ownership), focused_suit)
    ch.FocusedItem = locker
    assert_eq(UI.resolve_target_suit(ch, nil, Ownership), slot_suit)
    ch.FocusedItem = nil
    assert_eq(UI.resolve_target_suit(ch, nil, Ownership), worn_suit)

    local tip = UI.format_tooltip_text("Diving Suit\nCondition: 100%", OTHER_NAME)
    assert_contains(tip, "Assigned to: " .. OTHER_NAME)
    assert_nil(UI.format_tooltip_text("Diving Suit", nil))
    assert_nil(UI.format_tooltip_text(tip, OTHER_NAME), "must not duplicate the Assigned to line")
end)

test("UI.install: GameScreen GUI patch, ColoredText static, HUD line; no 'stop' hook", function()
    local AS = make_env({}, {})
    local static_calls = {}
    local add_gui_calls = 0
    local texts_added = {}
    _G.CLIENT = true
    _G.LuaUserData = {
        RegisterType = function() end,
        CreateStatic = function(type_name, add_call)
            static_calls[type_name] = add_call
            if type_name == "Barotrauma.ColoredText" then
                return function(text, color, is_cmd, is_err)
                    return { Text = text, Color = color, IsCommand = is_cmd, IsError = is_err }
                end
            end
        end,
    }
    _G.Color = function(r, g, b) return { r = r, g = g, b = b } end
    _G.Hook = make_hook()

    UI.install(AS)
    local hook = _G.Hook
    assert_true(static_calls["Barotrauma.ColoredText"] == true, "must use CreateStatic for ColoredText")
    assert_eq(AS.patches["static_ColoredText"], "on")
    for _, add in ipairs(hook.adds) do
        assert_true(add.event ~= "stop", "LuaCs has no 'stop' event")
    end

    UI.picker_frame = {
        AddToGUIUpdateList = function(ignore_children, order)
            assert_false(ignore_children)
            assert_eq(order, 0)
            add_gui_calls = add_gui_calls + 1
        end,
    }
    hook.patches["AssignedSuits.GameScreenGUI"].fn()
    assert_eq(add_gui_calls, 1)
    UI.picker_frame = nil
    hook.patches["AssignedSuits.GameScreenGUI"].fn()
    assert_eq(add_gui_calls, 1)

    local suit = make_suit("Suit", BOT_NAME)
    local texts = { Count = 0, Add = function(e) texts_added[#texts_added + 1] = e end }
    hook.patches["AssignedSuits.WorldHudTexts"].fn(suit, { OriginalReturnValue = texts })
    assert_eq(#texts_added, 1)
    assert_eq(texts_added[1].Text, "Assigned to: " .. BOT_NAME)

    _G.GUI = { KeyboardDispatcher = {}, PauseMenuOpen = false, SettingsMenuOpen = false, InputBlockingMenuOpen = false }
    _G.Character = { DisableControls = false }
    _G.Game = { Paused = false }
    assert_false(UI.is_input_blocked())
    _G.GUI.InputBlockingMenuOpen = true
    assert_true(UI.is_input_blocked())
    _G.GUI.InputBlockingMenuOpen = false
    _G.GUI.KeyboardDispatcher.Subscriber = {}
    assert_true(UI.is_input_blocked(), "typing in chat blocks the hotkey")
end)

test("no Hook.Patch targets a compiler-generated member (AI, UI and the MP client chat patch)", function()
    local hook = make_hook()
    local AS = make_env({}, {})
    _G.Hook = hook
    _G.Descriptors = { ["Barotrauma.AIObjectiveGetItem"] = { name = "GetItem" } }
    _G.LuaUserData = {
        RegisterType = function() return {} end,
        MakeFieldAccessible = function() end,
        CreateStatic = function() return function() return {} end end,
    }
    _G.CLIENT = true
    AI.install(AS, true)
    UI.install(AS)
    _G.Game.IsMultiplayer = true
    _G.Game.AddCommand = function() end
    Commands.install(AS, false, true)

    local seen = {}
    for _, call in ipairs(hook.patch_calls) do
        local target = tostring(call.class_name) .. "." .. tostring(call.method)
        seen[#seen + 1] = target
        assert_nil(string.find(target, "<", 1, true), "compiler-generated target: " .. target)
        assert_nil(string.find(target, "DisplayClass", 1, true), "compiler-generated target: " .. target)
    end
    local all = table.concat(seen, " ")
    for _, expected in ipairs({ "FindTargetItem", "GetTooltip", "GetHUDTexts", "AddToGUIUpdateList",
        "SendChatMessage" }) do
        assert_contains(all, expected, "patch call not recorded")
    end
end)

test("init.lua loads an old config that still holds the removed keys", function()
    local written = {}
    _G.SERVER = false
    _G.CLIENT = false
    _G.Game = { SaveFolder = "C:/Saves", IsSingleplayer = false, AddCommand = function() end }
    _G.File = {
        Exists = function() return true end,
        Read = function() return "{...}" end,
        Write = function(path, text) written[path] = text end,
    }
    _G.json = {
        parse = function()
            return {
                hotkey = "F9",
                emergencyOxygenThreshold = 500,
                ownSuitPriorityMultiplier = 100,
                otherSuitPriorityMultiplier = 0.0005,
                enableTooltip = false,
            }
        end,
        serialize = function() return "{}" end,
    }
    assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT)
    local config = _G.AssignedSuits.Config
    assert_eq(config.hotkey, "F9")
    assert_false(config.enableTooltip)
    assert_true(config.enableBotAI)
    assert_eq(next(written), nil, "loading must not rewrite the config")
end)

-- Tests: chat commands, sync and replies ----------------------------------------------------------

test("chat commands parse and run in singleplayer; net sync collects assigned suits", function()
    local outer = { "OuterClothes" }
    local suit = make_item({ id = 501, name = "Abyss Diving Suit", tags = SUIT_TAGS, allowed_slots = outer })
    local suit2 = make_item({ id = 502, name = "PUCS", tags = VANILLA_SUITS[7].tags, allowed_slots = outer })
    local tank = make_item({ id = 503, tags = TANK_TAGS })
    local artie = make_char({ name = BOT_NAME, job = "Assistant" })
    local connor = make_char({ name = OTHER_NAME, is_bot = false, job = "Captain", focused_item = suit })
    local AS = make_env({ connor, artie }, { suit, suit2, tank })

    local p1 = Commands.parse_chat_command("!assignsuit me")
    assert_eq(p1.cmd, "assignsuit")
    assert_eq(p1.arg, "me")
    assert_eq(Commands.parse_chat_command("  !assignsuit   Artie  ").arg, "Artie")
    assert_eq(Commands.parse_chat_command("!unassignsuit").cmd, "unassignsuit")
    assert_eq(Commands.parse_chat_command("!suits").cmd, "suits")
    assert_nil(Commands.parse_chat_command("!assignsuitsomething"))

    local replies = {}
    local capture = function(msg) replies[#replies + 1] = msg end
    Commands.execute_chat(Commands.parse_chat_command("!assignsuit Artie"), connor, nil, nil, AS, capture)
    assert_eq(Ownership.get_suit_owner(suit), BOT_NAME)
    assert_contains(replies[#replies], BOT_NAME)
    Commands.execute_chat(Commands.parse_chat_command("!assignsuit me"), connor, nil, nil, AS, capture)
    assert_eq(Ownership.get_suit_owner(suit), OTHER_NAME)

    local list_replies = {}
    Commands.execute_chat(Commands.parse_chat_command("!suits"), connor, nil, nil, AS, function(m)
        list_replies[#list_replies + 1] = m
    end)
    assert_contains(list_replies[1], OTHER_NAME)
    assert_eq(list_replies[2], "Unassigned diving suits: 1")

    local entries = Net.collect_assigned_entries({ suit2, tank, suit }, Ownership)
    assert_eq(#entries, 1)
    assert_eq(entries[1].id, 501)

    Commands.execute_chat(Commands.parse_chat_command("!unassignsuit"), connor, nil, nil, AS, capture)
    assert_nil(Ownership.get_suit_owner(suit))
end)

test("Commands.send_reply uses the ChatBox in MP; MP client sends a request without changing tags", function()
    local sp_calls = 0
    local mp_msgs = {}
    _G.CLIENT = true
    _G.SERVER = false
    _G.ChatMessageType = { Default = "Default" }
    _G.ChatMessage = {
        Create = function(sender, text, mtype) return { SenderName = sender, Text = text, Type = mtype } end,
    }
    _G.Game = {
        IsSingleplayer = false,
        IsMultiplayer = true,
        GameSession = { CrewManager = { AddSinglePlayerChatMessage = function() sp_calls = sp_calls + 1 end } },
        ChatBox = { AddMessage = function(chat_msg) mp_msgs[#mp_msgs + 1] = chat_msg end },
    }
    Commands.send_reply(nil, "Suit list reply")
    assert_eq(sp_calls, 0, "must never call AddSinglePlayerChatMessage in multiplayer")
    assert_eq(#mp_msgs, 1)
    assert_eq(mp_msgs[1].Text, "Suit list reply")
    _G.Game.IsSingleplayer = true
    Commands.send_reply(nil, "SP reply")
    assert_eq(sp_calls, 1)

    local suit_a = make_item({ id = 801, name = "Suit A", tags = SUIT_TAGS })
    local suit_b = make_item({ id = 802, name = "Suit B", tags = SUIT_TAGS })
    Ownership.set_suit_owner(suit_b, "Stale Owner")
    local sent = {}
    _G.DeliveryMethod = { Reliable = "Reliable" }
    _G.Networking = {
        Start = function(net_id)
            local pkt = { net_id = net_id, fields = {} }
            pkt.WriteUInt16 = function(v) pkt.fields[#pkt.fields + 1] = v end
            pkt.WriteBoolean = function(v) pkt.fields[#pkt.fields + 1] = v end
            pkt.WriteString = function(v) pkt.fields[#pkt.fields + 1] = v end
            return pkt
        end,
        Send = function(pkt) sent[#sent + 1] = pkt end,
    }
    local actor = make_char({ name = BOT_NAME, focused_item = suit_a })
    local AS = make_env({ actor }, { suit_a, suit_b })
    Net.mp_client = true
    local local_replies = {}
    Commands.execute_chat(Commands.parse_chat_command("!assignsuit me"), actor, nil, nil, AS, function(m)
        local_replies[#local_replies + 1] = m
    end)
    assert_eq(#sent, 1)
    assert_eq(sent[1].net_id, Net.NET_ASSIGN_REQ)
    assert_nil(Ownership.get_suit_owner(suit_a), "MP client must not change tags before the server confirms")
    assert_eq(#local_replies, 0, "MP client must not reply locally while the server decides")

    Net.apply_sync_all({ suit_a, suit_b }, { { id = 801, owner = BOT_NAME } }, Ownership)
    assert_eq(Ownership.get_suit_owner(suit_a), BOT_NAME)
    assert_nil(Ownership.get_suit_owner(suit_b), "SyncAll must clear stale owner tags on omitted suits")
end)

print(string.format("\nResults: %d/%d passed, %d failed", passed, total, failed))
if failed > 0 then os.exit(1) end
