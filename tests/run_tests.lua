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
    AI.disabled = false
    AI.clear_state()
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
        HasTag = function(t)
            local target = string.lower(tostring(t))
            for _, tag in ipairs(tag_list) do
                if string.lower(tag) == target then return true end
            end
            return false
        end,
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
        ID = opts.id or new_id(),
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
        if method == hook.fail_method then error("no method " .. method) end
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

local BOT_NAME = "Artie Doolittle"
local OTHER_NAME = "O'Connor, Jr."

-- Mirror of LuaCs SafeLuaUserDataService.CanBeRegistered (v1.0.122). The Lua sandbox is on by default, so every
-- type the mod registers must pass it.
local function sandbox_allows(type_name)
    local function starts(prefix) return string.sub(type_name, 1, #prefix) == prefix end
    if starts("Barotrauma.Lua") or starts("Barotrauma.Cs") then return false end
    if type_name == "System.Single" or type_name == "System.Console" then return true end
    for _, prefix in ipairs({ "System.Collections", "Microsoft.Xna", "FarseerPhysics", "HomeAndHarbor." }) do
        if starts(prefix) then return true end
    end
    for _, prefix in ipairs({ "Barotrauma.IO", "Barotrauma.ToolBox", "Barotrauma.SaveUtil", "Barotrauma.Steam." }) do
        if starts(prefix) then return false end
    end
    return starts("Barotrauma.")
end

-- Installs ai.lua as the server would, under the sandbox rules. fail_field = a field whose unlock fails,
-- fail_method = a method whose Hook.Patch fails.
local function install_ai(fail_field, fail_method)
    local AS = make_env({}, {})
    local unlocked, registered = {}, {}
    _G.Descriptors = { ["Barotrauma.AIObjectiveGetItem"] = { name = "GetItem" } }
    _G.LuaUserData = {
        RegisterType = function(type_name)
            if not sandbox_allows(type_name) then error("Type " .. type_name .. " can't be registered") end
            registered[#registered + 1] = type_name
            return {}
        end,
        MakeFieldAccessible = function(descriptor, field)
            if field == fail_field then error("field " .. field .. " not found") end
            unlocked[#unlocked + 1] = descriptor.name .. "." .. field
        end,
    }
    _G.Hook = make_hook()
    _G.Hook.fail_method = fail_method
    AI.install(AS, true)
    return AS, _G.Hook, unlocked, registered
end

-- A bot on a sub whose GetItems(true) returns items (vanilla's own search list).
local function make_bot(name, items)
    local bot = make_char({ name = name })
    bot.items = items
    bot.get_items_calls = 0
    bot.Submarine = {
        GetItems = function(also_connected)
            if also_connected ~= true then error("GetItems must include connected subs") end
            bot.get_items_calls = bot.get_items_calls + 1
            return items
        end,
    }
    return bot
end

-- An AIObjectiveGetItem for diving gear. itemCandidates stands in for the engine List: only Count is read.
local function make_objective(bot)
    return {
        IsFindDivingGearSubObjective = true,
        ContainTarget = nil,
        character = bot,
        EvaluateAllItems = false,
        isDoneSeeking = false,
        currentSearchIndex = 57,
        targetItem = nil,
        abandonDelayIfItemNotFound = 5,
        itemCandidates = { Count = 0 },
    }
end

local function run_patch(hook, name, ...)
    return hook.patches["AssignedSuits." .. name].fn(...)
end

-- CheckItem After for an item vanilla accepted (or rejected, when original is false).
local function check_item(hook, objective, item, original)
    if original == nil then original = true end
    return run_patch(hook, "CheckItem", objective, { item = item, OriginalReturnValue = original })
end

-- One vanilla search pass from index 0: CheckItem runs on every item on the bot's sub. accepts(item) is vanilla's
-- own verdict; by default it accepts the suits (a suit search), so the tier gate decides.
local function search_pass(hook, objective, accepts)
    accepts = accepts or function(item) return Ownership.is_diving_suit(item) end
    objective.currentSearchIndex = 0
    run_patch(hook, "FindTargetItemBefore", objective)
    for _, item in ipairs(objective.character.items) do
        check_item(hook, objective, item, accepts(item))
    end
end

-- A search pass that ends with nothing usable (none found, or HandlePotentialItems dropped every unreachable one).
local function finish_empty(hook, objective, accepts)
    search_pass(hook, objective, accepts)
    objective.isDoneSeeking = true
    objective.currentSearchIndex = 99
    objective.itemCandidates.Count = 0
    objective.targetItem = nil
    objective.abandonDelayIfItemNotFound = 4.9
    run_patch(hook, "HandlePotentialItems", objective, { deltaTime = 0.1 })
end

-- Suits for the bot-tier tests: own, unassigned, another crew member's, and a mask that never takes part.
local function tier_items()
    local items = {
        own = make_suit("own", BOT_NAME),
        free = make_suit("free"),
        other = make_suit("other", OTHER_NAME),
        mask = make_item({ name = "mask", tags = MASK_TAGS, allowed_slots = { "Any", "Head" } }),
    }
    items.list = { items.other, items.free, items.mask, items.own }
    return items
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

-- A stand-in for a C# collection as MoonSharp exposes it in game: it works in a generic for (here a function
-- iterator) and has no working GetEnumerator(); calling that from Lua fails in game.
local function clr_enumerable(values)
    local i = 0
    return function()
        i = i + 1
        return values[i]
    end
end

test("to_array reads C# collections by generic for, not GetEnumerator (in-game F7 bug)", function()
    local got = Ownership.to_array(clr_enumerable({ "a", "b", "c" }))
    assert_eq(#got, 3)
    assert_eq(got[3], "c")
    -- A combat suit whose AllowedSlots is a real C# collection must still count as a diving suit.
    local suit = make_item({ name = "combat", tags = "diving,deepdiving,human" })
    suit.AllowedSlots = clr_enumerable({ "OuterClothes" })
    assert_true(Ownership.is_diving_suit(suit), "suit with enumerable AllowedSlots")
    local shirt = make_item({ name = "shirt", tags = "diving,deepdiving" })
    shirt.AllowedSlots = clr_enumerable({ "InnerClothes" })
    assert_false(Ownership.is_diving_suit(shirt), "slots read and not outer clothes")
    -- Unreadable slots (empty) no longer reject a suit; the tags decide.
    local unknown = make_item({ name = "unknown", tags = "diving,deepdiving,human" })
    unknown.AllowedSlots = clr_enumerable({})
    assert_true(Ownership.is_diving_suit(unknown), "unreadable slots")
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

-- Tests: A. bot AI suit tiers ---------------------------------------------------------------------

test("tier rules: start_tier, allowed and next_tier", function()
    local all = { own = true, unassigned = true, other = true }
    assert_eq(AI.start_tier(all), "own")
    assert_eq(AI.start_tier({ unassigned = true, other = true }), "unassigned")
    assert_eq(AI.start_tier({ other = true }), "other")
    assert_nil(AI.start_tier({ own = false, unassigned = false, other = false }))

    assert_true(AI.allowed("own", "own"))
    assert_false(AI.allowed("unassigned", "own"))
    assert_false(AI.allowed("other", "own"))
    assert_true(AI.allowed("own", "unassigned"), "a better tier is always allowed")
    assert_true(AI.allowed("unassigned", "unassigned"))
    assert_false(AI.allowed("other", "unassigned"))
    assert_true(AI.allowed("own", "other"))
    assert_true(AI.allowed("unassigned", "other"))
    assert_true(AI.allowed("other", "other"))

    assert_eq(AI.next_tier("own", all), "unassigned")
    assert_eq(AI.next_tier("own", { own = true, other = true }), "other", "skips a tier with no suits")
    assert_eq(AI.next_tier("unassigned", all), "other")
    assert_nil(AI.next_tier("other", all))
    assert_nil(AI.next_tier("unassigned", { own = true, unassigned = true }), "never climbs back up")
end)

test("scan_available: counts usable suits by tier (real tags); skips broken, removed, worn by others, masks", function()
    local bot = make_bot(BOT_NAME, {})
    local other_char = make_char({ name = OTHER_NAME })
    local locker = { Name = "Suit locker" } -- an item owner: has no Info
    local own_in_hand = make_suit("own", BOT_NAME)
    own_in_hand.ParentInventory = { Owner = bot }
    local free_in_locker = make_suit("free")
    free_in_locker.ParentInventory = { Owner = locker }
    local other_worn = make_suit("other", OTHER_NAME)
    other_worn.ParentInventory = { Owner = other_char }
    local free_broken = make_suit("broken", nil, VANILLA_SUITS[5].tags)
    free_broken.Condition = 0
    local other_removed = make_suit("removed", OTHER_NAME)
    other_removed.Removed = true
    local own_mask = make_item({ tags = MASK_TAGS, allowed_slots = { "Head" } })
    Ownership.set_suit_owner(own_mask, BOT_NAME)

    local available = AI.scan_available({ own_in_hand, free_in_locker, other_worn, free_broken, other_removed },
        bot, Ownership)
    assert_true(available.own, "the bot's own suit, even in its own hands")
    assert_true(available.unassigned, "a suit in a locker")
    assert_false(available.other, "worn by its owner, or removed")

    available = AI.scan_available({ free_broken, other_worn, own_mask }, bot, Ownership)
    assert_false(available.own, "an owner tag on a mask doesn't count")
    assert_false(available.unassigned, "a broken suit doesn't count")
    assert_false(available.other)
end)

test("scan_available: prefilters on HasTag('deepdiving'), the tag vanilla's suit search uses", function()
    local bot = make_bot(BOT_NAME, {})
    local shallow = make_suit("shallow", nil, "diving,human") -- is_diving_suit accepts it; vanilla never finds it
    assert_true(Ownership.is_diving_suit(shallow))
    local asked = {}
    local has_tag = shallow.HasTag
    shallow.HasTag = function(t)
        asked[#asked + 1] = tostring(t)
        return has_tag(t)
    end
    assert_false(AI.scan_available({ shallow }, bot, Ownership).unassigned)
    assert_list(asked, { "deepdiving" })

    local plain = make_suit("plain")
    plain.HasTag = nil -- a failing HasTag read falls back to the tag scan
    assert_true(AI.scan_available({ plain }, bot, Ownership).unassigned)
end)

test("AI.install: sandbox-allowed types only, the five fields used, three patches, roundEnd hook", function()
    local AS, hook, unlocked, registered = install_ai()
    assert_list(registered, { "Barotrauma.AIObjectiveGetItem", AI.CANDIDATE_LIST_TYPE })
    assert_list(unlocked, {
        "GetItem.isDoneSeeking", "GetItem.currentSearchIndex", "GetItem.itemCandidates", "GetItem.targetItem",
        "GetItem.abandonDelayIfItemNotFound",
    })
    local before = hook.patches["AssignedSuits.FindTargetItemBefore"]
    assert_eq(before.method, "FindTargetItem")
    assert_eq(before.hook_type, "Before")
    assert_nil(before.params)
    local check = hook.patches["AssignedSuits.CheckItem"]
    assert_eq(check.method, "CheckItem")
    assert_eq(check.hook_type, "After")
    assert_list(check.params, { "Barotrauma.Item" })
    local handle = hook.patches["AssignedSuits.HandlePotentialItems"]
    assert_eq(handle.hook_type, "After")
    assert_list(handle.params, { "System.Single" })
    assert_eq(#hook.patch_calls, 3)
    for _, call in ipairs(hook.patch_calls) do assert_eq(call.class_name, "Barotrauma.AIObjectiveGetItem") end
    assert_eq(hook.adds[1].event, "roundEnd")
    assert_eq(AS.patches["CheckItem"], "on")
    assert_false(sandbox_allows("System.ValueTuple`2[[Barotrauma.Item],[System.Single]]"), "mirror sanity")
end)

test("AI.install: a failed setup step installs no patch and says so in the status", function()
    local AS, hook = install_ai("currentSearchIndex")
    assert_eq(#hook.patch_calls, 0)
    assert_contains(AS.patches["field_currentSearchIndex"], "FAILED")
    assert_contains(AS.patches["CheckItem"], "OFF")
    assert_contains(AS.logs[#AS.logs], "bot suit preference is off")
end)

test("AI.install: HandlePotentialItems patch fails -> no tier gate is installed", function()
    local AS, hook = install_ai(nil, "HandlePotentialItems")
    assert_contains(AS.patches["HandlePotentialItems"], "FAILED")
    assert_contains(AS.patches["CheckItem"], "OFF")
    assert_contains(AS.patches["FindTargetItemBefore"], "OFF")
    assert_nil(hook.patches["AssignedSuits.CheckItem"])
    assert_nil(hook.patches["AssignedSuits.FindTargetItemBefore"])
end)

test("AI.install: FindTargetItem or CheckItem patch fails -> the mod stays out of every search", function()
    for _, method in ipairs({ "FindTargetItem", "CheckItem" }) do
        local _, hook = install_ai(nil, method)
        local s = tier_items()
        local obj = make_objective(make_bot(BOT_NAME, s.list))
        if hook.patches["AssignedSuits.FindTargetItemBefore"] then
            run_patch(hook, "FindTargetItemBefore", obj)
        end
        assert_false(obj.EvaluateAllItems, method)
        if hook.patches["AssignedSuits.CheckItem"] then
            assert_nil(check_item(hook, obj, s.free), method)
        end
    end
end)

test("AI.install: a client (not authoritative) installs nothing", function()
    local AS = make_env({}, {})
    _G.Hook = make_hook()
    _G.LuaUserData = { RegisterType = function() error("must not register") end }
    AI.install(AS, false)
    assert_eq(#_G.Hook.patch_calls, 0)
end)

test("own tier: own suit allowed, unassigned and others' rejected, masks and vanilla rejections untouched", function()
    local _, hook = install_ai()
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_true(obj.EvaluateAllItems)
    assert_nil(check_item(hook, obj, s.own))
    assert_false(check_item(hook, obj, s.free))
    assert_false(check_item(hook, obj, s.other))
    assert_nil(check_item(hook, obj, s.mask))
    assert_nil(check_item(hook, obj, s.own, false), "a vanilla rejection stays as it is")
end)

test("a mask search (suits on the sub, no mask found) gives up as vanilla does: no restart", function()
    local _, hook = install_ai()
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    -- Vanilla's lightdiving tag check rejects every suit before the mod sees it; the mask was unreachable.
    finish_empty(hook, obj, function(item) return item == s.mask end)
    assert_eq(obj.currentSearchIndex, 99, "no restart")
    assert_true(obj.isDoneSeeking)
    assert_eq(obj.abandonDelayIfItemNotFound, 4.9, "the abandon delay keeps counting down")

    local suits = make_objective(make_bot(BOT_NAME, s.list))
    search_pass(hook, suits) -- this pass rejected the unassigned and other suits ...
    finish_empty(hook, suits, function() return false end) -- ... but a new pass that rejects nothing forgets that
    assert_eq(suits.currentSearchIndex, 99, "a new pass starts with no rejections")
end)

test("escalation: own unreachable -> unassigned -> other; no lower tier -> no change", function()
    local AS, hook = install_ai()
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", obj)

    finish_empty(hook, obj) -- the own suit was unreachable
    assert_eq(obj.currentSearchIndex, 0, "the search restarts")
    assert_false(obj.isDoneSeeking)
    assert_eq(obj.abandonDelayIfItemNotFound, 5, "the abandon delay is restored")
    assert_nil(check_item(hook, obj, s.free))
    assert_nil(check_item(hook, obj, s.own))
    assert_false(check_item(hook, obj, s.other))

    run_patch(hook, "FindTargetItemBefore", obj) -- the restarted search keeps its tier
    assert_nil(check_item(hook, obj, s.free))

    finish_empty(hook, obj) -- the unassigned suit was unreachable too
    assert_eq(obj.currentSearchIndex, 0)
    assert_nil(check_item(hook, obj, s.other))

    finish_empty(hook, obj) -- nothing left: vanilla abandons as usual
    assert_eq(obj.currentSearchIndex, 99)
    assert_true(obj.isDoneSeeking)
    assert_eq(obj.abandonDelayIfItemNotFound, 4.9)
    assert_eq(#AS.once, 0)
end)

test("escalation waits while candidates remain, a target is chosen, or the search is unfinished", function()
    local _, hook = install_ai()
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", obj)
    local cases = {
        function(o) o.itemCandidates.Count = 1 end,
        function(o) o.targetItem = s.own end,
        function(o) o.isDoneSeeking = false end,
    }
    search_pass(hook, obj) -- the gate rejected suits, so only the three conditions hold escalation back
    for index, mutate in ipairs(cases) do
        obj.isDoneSeeking = true
        obj.currentSearchIndex = 99
        obj.itemCandidates.Count = 0
        obj.targetItem = nil
        mutate(obj)
        run_patch(hook, "HandlePotentialItems", obj, {})
        assert_eq(obj.currentSearchIndex, 99, "case " .. index)
        assert_false(check_item(hook, obj, s.free), "case " .. index .. ": still the own tier")
    end
end)

test("start tier: other when only others' suits exist; no suits means no interference and one scan", function()
    local _, hook = install_ai()
    local other = make_suit("other", OTHER_NAME)
    local obj = make_objective(make_bot(BOT_NAME, { other }))
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_nil(check_item(hook, obj, other), "another crew member's suit is taken when it's the only one")

    local mask = make_item({ tags = MASK_TAGS, allowed_slots = { "Head" } })
    local bot = make_bot(BOT_NAME, { mask })
    local none = make_objective(bot)
    run_patch(hook, "FindTargetItemBefore", none)
    run_patch(hook, "FindTargetItemBefore", none)
    assert_eq(bot.get_items_calls, 1, "the sub is scanned once per search, not every frame")
    assert_nil(check_item(hook, none, make_suit("late", OTHER_NAME)))
    finish_empty(hook, none)
    assert_eq(none.currentSearchIndex, 99)
end)

test("state is replaced by the bot's next objective, and cleared on roundEnd", function()
    local _, hook = install_ai()
    local s = tier_items()
    local bot = make_bot(BOT_NAME, s.list)
    local first = make_objective(bot)
    run_patch(hook, "FindTargetItemBefore", first)
    finish_empty(hook, first)
    assert_nil(check_item(hook, first, s.free), "first search escalated to unassigned")

    local second = make_objective(bot)
    run_patch(hook, "FindTargetItemBefore", second)
    assert_eq(bot.get_items_calls, 2, "a new objective scans again")
    assert_false(check_item(hook, second, s.free), "the new search starts at the own tier")
    assert_nil(check_item(hook, first, s.other), "the old objective is no longer steered")

    hook.adds[1].fn() -- roundEnd
    assert_nil(check_item(hook, second, s.free), "roundEnd clears every state")
end)

test("non-qualifying searches are never steered", function()
    local AS, hook = install_ai()
    local s = tier_items()
    local cases = {
        { "player character", function(o) o.character.IsBot = false end },
        { "not a diving gear search", function(o) o.IsFindDivingGearSubObjective = false end },
        { "contain-target search", function(o) o.ContainTarget = {} end },
        { "dead bot", function(o) o.character.IsDead = true end },
        { "outpost NPC or enemy (not on the player team)", function(o) o.character.IsOnPlayerTeam = false end },
    }
    for _, case in ipairs(cases) do
        local bot = make_bot(BOT_NAME, s.list)
        local obj = make_objective(bot)
        case[2](obj)
        run_patch(hook, "FindTargetItemBefore", obj)
        assert_eq(bot.get_items_calls, 0, case[1])
        assert_false(obj.EvaluateAllItems, case[1])
        assert_nil(check_item(hook, obj, s.free), case[1])
    end
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", obj)
    AS.Config.enableBotAI = false
    assert_nil(check_item(hook, obj, s.free), "enableBotAI=false")
end)

test("a failing engine read is logged once and changes nothing", function()
    local AS, hook = install_ai()
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    search_pass(hook, obj)
    obj.isDoneSeeking = true
    obj.currentSearchIndex = 99
    obj.itemCandidates = setmetatable({}, { __index = function() error("cannot access Count") end })
    run_patch(hook, "HandlePotentialItems", obj, {})
    assert_eq(obj.currentSearchIndex, 99)
    assert_eq(#AS.once, 1)
    assert_contains(AS.once[1], "HandlePotentialItems")

    -- The gate turns off for good: vanilla suit choice from now on, shown in the status output.
    assert_nil(check_item(hook, obj, s.free), "the old search is no longer gated")
    local fresh = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", fresh)
    assert_false(fresh.EvaluateAllItems)
    assert_eq(fresh.character.get_items_calls, 0)
    assert_nil(check_item(hook, fresh, s.free))
    AS.logs = {}
    Commands.console({ "status" }, AS)
    assert_contains(table.concat(AS.logs, " | "), "CheckItem=OFF: disabled after an error")
    assert_eq(#AS.once, 1)
end)

test("an error in FindTargetItemBefore or CheckItem also turns the bot AI off", function()
    local AS, hook = install_ai()
    local s = tier_items()
    local bot = make_bot(BOT_NAME, s.list)
    bot.Submarine = { GetItems = function() error("cannot read the sub's items") end }
    local obj = make_objective(bot)
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_true(AI.disabled, "FindTargetItemBefore error")
    assert_contains(AS.once[1], "FindTargetItemBefore")
    assert_nil(check_item(hook, obj, s.free))
    assert_contains(AS.patches["CheckItem"], "OFF: disabled after an error in FindTargetItemBefore")

    local AS2, hook2 = install_ai()
    local s2 = tier_items()
    local obj2 = make_objective(make_bot(BOT_NAME, s2.list))
    search_pass(hook2, obj2)
    local real_check_item = AI.check_item
    AI.check_item = function() error("cannot read the item") end
    local ok, result = pcall(check_item, hook2, obj2, s2.free)
    AI.check_item = real_check_item
    assert_true(ok, "the CheckItem callback must not throw into the game")
    assert_nil(result)
    assert_true(AI.disabled, "CheckItem error")
    assert_contains(AS2.once[1], "CheckItem")
    assert_contains(AS2.patches["FindTargetItemBefore"], "OFF: disabled after an error in CheckItem")
end)

test("AI.disabled: check_item and escalate leave even an active search to vanilla", function()
    local _, hook = install_ai()
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    search_pass(hook, obj)
    AI.disabled = true -- state left in place, so only the flag stands between the search and the gate
    assert_nil(AI.check_item(obj, s.free, true, Ownership))
    obj.isDoneSeeking = true
    assert_nil(AI.escalate(obj))
    assert_true(obj.isDoneSeeking)
end)

test("enableBotAI=false: the search isn't widened, scanned or gated", function()
    local AS, hook = install_ai()
    AS.Config.enableBotAI = false
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_false(obj.EvaluateAllItems)
    assert_eq(obj.character.get_items_calls, 0)
    AS.Config.enableBotAI = true -- even switched back on, the search it never began isn't gated
    assert_nil(check_item(hook, obj, s.free))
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
    for _, expected in ipairs({ "FindTargetItem", "CheckItem", "HandlePotentialItems", "GetTooltip", "GetHUDTexts",
        "AddToGUIUpdateList", "SendChatMessage" }) do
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
