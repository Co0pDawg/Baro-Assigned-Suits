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
local SuitUp = load_module("suitup")
local Net = load_module("net")
local Commands = load_module("commands")
local UI = load_module("ui")
local HomeLocker = load_module("homelocker")
local Watch = load_module("watch")

local total, passed, failed = 0, 0, 0

-- Stub globals a test may set; cleared before every test so one test's stubs never leak into the next.
local STUB_GLOBALS = {
    "AssignedSuits", "Character", "Item", "Game", "Hook", "LuaUserData", "Descriptors", "CLIENT", "SERVER", "GUI",
    "Color", "ChatMessage", "ChatMessageType", "Networking", "DeliveryMethod", "ClientPermissions", "Entity",
    "Inventory", "Keys", "PlayerInput", "RichString", "ColoredText", "File", "json", "InvSlotType", "Client",
    "Submarine", "Level", "ConfigService", "SettingControl", "SettingBase", "ContentPackageManager",
    "AIObjectiveFindDivingGear", "Identifier", "CharacterTeamType",
}

local REAL_CLOCK = HomeLocker.clock
local SCAN_BUDGET = HomeLocker.SCAN_BUDGET_SECONDS
local REAL_WATCH_CLOCK = Watch.clock
local REAL_SUITUP_CLOCK = SuitUp.clock
local REAL_OWNERSHIP_CLOCK = Ownership.clock
local WATCH_LIMITS = { MAX_SECONDS = Watch.MAX_SECONDS, MAX_EVENTS = Watch.MAX_EVENTS }
local INDEX_LIMITS = {
    budget = Ownership.INDEX_BUDGET_SECONDS, chunk = Ownership.INDEX_CHUNK, max = Ownership.MAX_CREATED_ITEMS,
    step = HomeLocker.RESERVE_STEP, wait = HomeLocker.RESERVE_WAIT_SECONDS,
}

local function reset_globals()
    for _, name in ipairs(STUB_GLOBALS) do
        _G[name] = nil
    end
    Net.mp_client = false
    AI.disabled = false
    AI.pressure_gate_disabled = false
    AI.diving_gear_type = nil
    AI.clear_state()
    SuitUp.disabled = false
    SuitUp.strip_broken = false
    SuitUp.indoor_broken = false
    SuitUp.cancel_indoor_off()
    SuitUp.clock = REAL_SUITUP_CLOCK
    HomeLocker.disabled = false
    HomeLocker.authoritative = false
    HomeLocker.path_broken = false
    HomeLocker.reserve_off = false
    HomeLocker.auto_tidy_broken = false
    HomeLocker.cancel_tidy()
    HomeLocker.drop_scans()
    HomeLocker.SCAN_BUDGET_SECONDS = SCAN_BUDGET
    HomeLocker.clock = REAL_CLOCK
    HomeLocker.Ownership = Ownership
    HomeLocker.invalidate_locker_index()
    Ownership.clock = REAL_OWNERSHIP_CLOCK
    -- Tests run without the item.created and think hooks unless they turn them on, so the lists are read for their
    -- length; the game's once-a-second limit on that read would hide the in-place edits most tests make.
    Ownership.created_items_tracked = false
    Ownership.background = false
    Ownership.ENUMERATION_CHECK_SECONDS = 0
    Ownership.INDEX_BUDGET_SECONDS, Ownership.INDEX_CHUNK = INDEX_LIMITS.budget, INDEX_LIMITS.chunk
    Ownership.MAX_CREATED_ITEMS, HomeLocker.RESERVE_STEP = INDEX_LIMITS.max, INDEX_LIMITS.step
    HomeLocker.RESERVE_WAIT_SECONDS = INDEX_LIMITS.wait
    Ownership.stages_paused = false
    Ownership.reset_stages()
    Ownership.invalidate_suit_index()
    Watch.clock = REAL_WATCH_CLOCK
    Watch.MAX_SECONDS, Watch.MAX_EVENTS = WATCH_LIMITS.MAX_SECONDS, WATCH_LIMITS.MAX_EVENTS
    Watch.install({ patches = {} }, false) -- drops any recording and the broken flag
    UI.picker_frame = nil
    UI.picker_suit = nil
    UI.settings = nil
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
        SuitUp = SuitUp,
        Net = Net,
        Commands = Commands,
        UI = UI,
        HomeLocker = HomeLocker,
        Watch = Watch,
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
    SuitUp.Ownership = Ownership
    Net.Ownership = Ownership
    UI.Ownership = Ownership
    HomeLocker.Ownership = Ownership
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
        if method == hook.fail_method or id == hook.fail_id then error("no method " .. tostring(method)) end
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
-- fail_method = a method whose Hook.Patch fails, fail_id = a patch identifier whose Hook.Patch fails,
-- fail_reg = a type name whose RegisterType fails.
local function install_ai(fail_field, fail_method, fail_id, diving_gear_stub, fail_reg)
    local AS = make_env({}, {})
    local unlocked, registered = {}, {}
    _G.Descriptors = { ["Barotrauma.AIObjectiveGetItem"] = { name = "GetItem" } }
    _G.LuaUserData = {
        RegisterType = function(type_name)
            if type_name == fail_reg then error("cannot register " .. type_name) end
            if not sandbox_allows(type_name) then error("Type " .. type_name .. " can't be registered") end
            registered[#registered + 1] = type_name
            return {}
        end,
        MakeFieldAccessible = function(descriptor, field)
            if field == fail_field then error("field " .. field .. " not found") end
            unlocked[#unlocked + 1] = descriptor.name .. "." .. field
        end,
        CreateStatic = function(type_name)
            if type_name == "Barotrauma.AIObjectiveFindDivingGear" then
                if diving_gear_stub == false then error("cannot bind " .. type_name) end
                return diving_gear_stub or { IsSuitablePressureProtection = function() return true end }
            end
            return {}
        end,
        IsTargetType = function(obj, type_name)
            if obj == nil then error("userdata is nil") end
            if type_name == "Barotrauma.Character" then return obj._is_character == true end
            return false
        end,
    }
    _G.Hook = make_hook()
    _G.Hook.fail_method = fail_method
    _G.Hook.fail_id = fail_id
    AI.install(AS, true)
    return AS, _G.Hook, unlocked, registered
end

-- A submarine holding just `items`, as Submarine.IsEntityFoundOnThisSub(item, true) tells it.
local function sub_holding(items)
    return {
        scans = 0,
        IsEntityFoundOnThisSub = function(item, also_connected)
            if also_connected ~= true then error("the search must include connected subs") end
            for _, entry in ipairs(items) do
                if entry == item then return true end
            end
            return false
        end,
    }
end

-- A bot on a sub holding `items`, which are in the world too (Item.ItemList).
local function make_bot(name, items)
    local bot = make_char({ name = name })
    bot.items = items
    bot.Submarine = sub_holding(items)
    if _G.Item == nil then _G.Item = {} end
    local world, known = {}, {}
    for _, list in ipairs({ _G.Item.ItemList or {}, items }) do
        for _, item in ipairs(list) do
            if not known[item] then
                known[item] = true
                world[#world + 1] = item
            end
        end
    end
    _G.Item.ItemList = world
    return bot
end

-- Counts in sub.scans how often the mod looked over a sub for suits.
local real_deepdiving_on_sub = AI.deepdiving_on_sub
AI.deepdiving_on_sub = function(sub, ownership)
    if sub ~= nil then sub.scans = (sub.scans or 0) + 1 end
    return real_deepdiving_on_sub(sub, ownership)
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

test("AI.install: sandbox-allowed types only, the five fields used, patches, roundEnd hook", function()
    local AS, hook, unlocked, registered = install_ai()
    assert_list(registered, {
        "Barotrauma.AIObjectiveGetItem", AI.CANDIDATE_LIST_TYPE, "Barotrauma.AIObjectiveFindDivingGear",
    })
    assert_list(unlocked, {
        "GetItem.isDoneSeeking", "GetItem.currentSearchIndex", "GetItem.itemCandidates", "GetItem.targetItem",
        "GetItem.abandonDelayIfItemNotFound",
    })
    local before = hook.patches["AssignedSuits.FindTargetItemBefore"]
    assert_eq(before.class_name, "Barotrauma.AIObjectiveGetItem")
    assert_eq(before.method, "FindTargetItem")
    assert_eq(before.hook_type, "Before")
    assert_nil(before.params)
    local after = hook.patches["AssignedSuits.FindTargetItemAfter"]
    assert_eq(after.class_name, "Barotrauma.AIObjectiveGetItem")
    assert_eq(after.method, "FindTargetItem")
    assert_eq(after.hook_type, "After")
    assert_nil(after.params)
    local take_before = hook.patches["AssignedSuits.TakeItemBefore"]
    assert_eq(take_before.class_name, "Barotrauma.AIController")
    assert_eq(take_before.method, "TakeItem")
    assert_eq(take_before.hook_type, "Before")
    assert_nil(take_before.params)
    local take_after = hook.patches["AssignedSuits.TakeItemAfter"]
    assert_eq(take_after.class_name, "Barotrauma.AIController")
    assert_eq(take_after.method, "TakeItem")
    assert_eq(take_after.hook_type, "After")
    assert_nil(take_after.params)
    local gate = hook.patches["AssignedSuits.PressureGate"]
    assert_eq(gate.class_name, "Barotrauma.AIObjectiveFindDivingGear")
    assert_eq(gate.method, "IsSuitablePressureProtection")
    assert_eq(gate.hook_type, "After")
    assert_list(gate.params, { "Barotrauma.Item", "Barotrauma.Identifier", "Barotrauma.Character" })
    local check = hook.patches["AssignedSuits.CheckItem"]
    assert_eq(check.class_name, "Barotrauma.AIObjectiveGetItem")
    assert_eq(check.method, "CheckItem")
    assert_eq(check.hook_type, "After")
    assert_list(check.params, { "Barotrauma.Item" })
    local handle = hook.patches["AssignedSuits.HandlePotentialItems"]
    assert_eq(handle.class_name, "Barotrauma.AIObjectiveGetItem")
    assert_eq(handle.hook_type, "After")
    assert_list(handle.params, { "System.Single" })
    assert_eq(#hook.patch_calls, 7)
    assert_eq(hook.adds[1].event, "roundEnd")
    assert_eq(AS.patches["CheckItem"], "on")
    assert_eq(AS.patches["PressureGate"], "on")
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
    assert_eq(bot.Submarine.scans, 1, "the sub is scanned once per search, not every frame")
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
    assert_eq(bot.Submarine.scans, 2, "a new objective scans again")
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
        { "singleplayer: an AI submarine's crew (Team2)", function(o)
            o.character.TeamID = "Team2"
            _G.Game = { IsSingleplayer = true }
        end },
    }
    for _, case in ipairs(cases) do
        local bot = make_bot(BOT_NAME, s.list)
        local obj = make_objective(bot)
        case[2](obj)
        run_patch(hook, "FindTargetItemBefore", obj)
        assert_eq(bot.Submarine.scans, 0, case[1])
        assert_false(obj.EvaluateAllItems, case[1])
        assert_nil(check_item(hook, obj, s.free), case[1])
    end
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", obj)
    AS.Config.enableBotAI = false
    assert_nil(check_item(hook, obj, s.free), "enableBotAI=false")
end)

-- A station resident searching for a suit: friendly NPC, not on the crew's team, standing on the station.
local RESIDENT_NAME = "Jude Hebert"
local function resident_scene()
    local AS, hook = install_ai()
    _G.Level = { IsLoadedFriendlyOutpost = true }
    _G.Game = { IsSingleplayer = true }
    local resident = make_char({ name = RESIDENT_NAME, on_player_team = false })
    resident.TeamID = 3 -- as LuaCs gives it: the enum is not registered
    resident.IsEscorted = false
    local function suit(name, owner, holder)
        local s = make_suit(name, owner)
        s.GetRootInventoryOwner = function() return holder end
        return s
    end
    return AS, hook, make_objective(resident), resident, suit
end

local function end_resident_scene()
    _G.Level, _G.Game = nil, nil
end

test("residents: a search is refused the crew's assigned suits and nothing else", function()
    local AS, hook, obj, resident, suit = resident_scene()
    local assigned = suit("assigned", OTHER_NAME, { ID = 77 })
    assert_false(check_item(hook, obj, assigned), "in a locker")
    assert_false(check_item(hook, obj, suit("loose", OTHER_NAME, nil)), "lying loose")
    assert_eq(AS.AI.residents_blocked, 2)
    assert_nil(check_item(hook, obj, suit("free", nil, { ID = 77 })), "unassigned")
    assert_nil(check_item(hook, obj, assigned, false), "vanilla's own refusal stays as it is")
    assert_nil(check_item(hook, obj, suit("worn", OTHER_NAME, resident)), "already on the resident")
    assert_nil(check_item(hook, obj, suit("former crew", RESIDENT_NAME, { ID = 77 })), "the resident's own suit")
    assert_eq(AS.AI.residents_blocked, 2, "only refusals count")
    local crate = make_item({ name = "crate", tags = "crate" })
    Ownership.add_tag(crate, Ownership.make_tag(OTHER_NAME))
    crate.GetRootInventoryOwner = function() return nil end
    assert_nil(check_item(hook, obj, crate), "not a diving suit")
    AS.Config.enableBotAI = false
    assert_false(check_item(hook, obj, assigned), "independent of the bot tiers")
    AS.Config.protectFromResidents = false
    assert_nil(check_item(hook, obj, assigned), "setting off")
    end_resident_scene()
end)

test("residents: who counts as one", function()
    local cases = {
        { "resident on the station", true, function() end },
        { "team given as text", true, function(c) c.TeamID = "FriendlyNPC" end },
        { "team given as a registered enum", true, function(c) c.TeamID = identifier("FriendlyNPC") end },
        { "hostage at an abandoned outpost", false, function() _G.Level.IsLoadedFriendlyOutpost = false end },
        { "no level", false, function() _G.Level = nil end },
        { "escort passenger", false, function(c) c.IsEscorted = true end },
        { "bandit or pirate", false, function(c) c.TeamID = 0 end },
        { "crew member", false, function(c)
            c.TeamID = 1
            c.IsOnPlayerTeam = true
        end },
    }
    for _, case in ipairs(cases) do
        local _, hook, obj, resident, suit = resident_scene()
        case[3](resident)
        local result = check_item(hook, obj, suit("assigned", OTHER_NAME, { ID = 77 }))
        if case[2] then assert_false(result, case[1]) else assert_nil(result, case[1]) end
        end_resident_scene()
    end
end)

test("residents: an error lets the suit go, turns only the guard off, and shows in the status", function()
    local AS, hook, obj, _, suit = resident_scene()
    Commands.console({ "status" }, AS)
    assert_contains(table.concat(AS.logs, " | "), "protectFromResidents=true blocked=0")
    assert_eq(AS.patches["ResidentGuard"], "on")
    local broken = suit("broken", OTHER_NAME, nil)
    broken.GetRootInventoryOwner = function() error("cannot read the holder") end
    assert_nil(check_item(hook, obj, broken))
    assert_eq(#AS.once, 1)
    assert_contains(AS.once[1], "ResidentGuard")
    assert_contains(AS.patches["ResidentGuard"], "OFF")
    assert_false(AI.disabled, "the bot tiers stay on")
    AS.logs = {}
    Commands.console({ "status" }, AS)
    assert_contains(table.concat(AS.logs, " | "), "protectFromResidents=OFF")
    assert_nil(check_item(hook, obj, suit("assigned", OTHER_NAME, nil)), "guard stays off")
    end_resident_scene()
end)

test("residents: the status says OFF when the guard could not be installed", function()
    for _, method in ipairs({ "HandlePotentialItems", "CheckItem" }) do
        local AS = install_ai(nil, method)
        assert_contains(AS.patches["ResidentGuard"], "OFF", method)
    end
    local AS = install_ai("targetItem")
    assert_contains(AS.patches["ResidentGuard"], "OFF: setup failed")
    AS.logs = {}
    Commands.console({ "status" }, AS)
    assert_contains(table.concat(AS.logs, " | "), "protectFromResidents=OFF")
end)

test("teams come from the game as numbers: names, local_team and on_crew_team agree", function()
    for value, name in pairs({ [0] = "None", [1] = "Team1", [2] = "Team2", [3] = "FriendlyNPC" }) do
        assert_eq(Ownership.team_of({ TeamID = value }), name)
    end
    assert_nil(Ownership.team_of({}))
    _G.Character = nil
    _G.Game = { IsSingleplayer = true }
    local team = Ownership.local_team()
    assert_true(Ownership.on_crew_team({ IsOnPlayerTeam = true, TeamID = 1 }, team), "no controlled character")
    assert_false(Ownership.on_crew_team({ IsOnPlayerTeam = true, TeamID = 2 }, team))
    _G.Game = nil
end)

test("F8 picks its own team's bots when the game gives teams as numbers", function()
    local AS = install_ai()
    local crew, enemy = make_char({ name = "Crew" }), make_char({ name = "Enemy" })
    crew.TeamID, enemy.TeamID = 1, 2
    _G.Character = { CharacterList = { crew, enemy } }
    _G.Game = { IsSingleplayer = true }
    local bots = SuitUp.eligible_bots(AS, SuitUp.crew_team())
    assert_eq(#bots, 1)
    assert_eq(bots[1], crew)
    _G.Character, _G.Game = nil, nil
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
    assert_eq(fresh.character.Submarine.scans, 0)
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
    bot.Submarine = { IsEntityFoundOnThisSub = function() error("cannot read the sub's items") end }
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
    assert_eq(obj.character.Submarine.scans, 0)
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

test("one-suit cap: a non-privileged player can't claim a second suit; others unaffected", function()
    local bob = "Bob"
    local function check(privileged, current, requested, other_owned)
        return Net.check_permission(privileged, bob, current, requested, Ownership, other_owned)
    end
    assert_true(check(false, nil, bob, 0))
    assert_true(check(false, nil, bob, nil))
    local ok, reason = check(false, nil, bob, 1)
    assert_false(ok)
    assert_eq(reason, Net.REFUSE_LIMIT)
    assert_true(check(false, bob, bob, 1), "re-assigning a suit already theirs changes nothing")
    assert_true(check(false, bob, nil, 2), "unassigning is never capped")
    assert_true(check(true, nil, bob, 3), "captain or admin may give several")
end)

test("authorize counts the sender's other suits, not the requested suit or other owners' suits", function()
    stub_permissions()
    local bob = make_client(make_char({ name = "Bob", job_id = "mechanic" }))
    local mine, free, theirs = make_suit("mine", "Bob"), make_suit("free"), make_suit("theirs", OTHER_NAME)
    assert_eq(Net.count_other_suits("bob", free, Ownership, clr_enumerable({ mine, free, theirs })), 1)
    assert_eq(Net.count_other_suits("Bob", mine, Ownership, clr_enumerable({ mine, free, theirs })), 0)
    local ok, reason = Net.authorize(bob, free, "Bob", Ownership, clr_enumerable({ mine, free, theirs }))
    assert_false(ok)
    assert_eq(reason, Net.REFUSE_LIMIT)
    assert_true(Net.authorize(bob, free, "Bob", Ownership, clr_enumerable({ free, theirs })))
    assert_true(Net.authorize(bob, mine, "Bob", Ownership, clr_enumerable({ mine, free, theirs })))
    local cap = make_client(make_char({ name = "Cap", job_id = "captain" }))
    assert_true(Net.authorize(cap, free, "Bob", Ownership, clr_enumerable({ mine, free, theirs })))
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
    -- Bob holds one suit: a second unassigned one is refused (the handler counts every item; no items argument)
    local second_suit = make_suit("Second Suit")
    _G.Item.ItemList[#_G.Item.ItemList + 1] = second_suit
    assert_eq(Net.handle_assign_request(w.bob, second_suit, false, "Bob", AS), Net.REFUSE_LIMIT)
    assert_nil(Ownership.get_suit_owner(second_suit))
    -- Bob may clear his own suit
    assert_contains(Net.handle_assign_request(w.bob, w.free_suit, true, "", AS), "Unassigned Free Suit (was Bob)")
    -- ... and then claim the second one, and give it back
    assert_contains(Net.handle_assign_request(w.bob, second_suit, false, "Bob", AS), "Assigned Second Suit to Bob")
    assert_contains(Net.handle_assign_request(w.bob, second_suit, true, "", AS), "Unassigned Second Suit (was Bob)")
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

    -- Bob holds one suit: claiming a second through !assignsuit me is refused, until he unassigns the first
    local second_suit = make_suit("Second Suit")
    _G.Item.ItemList[#_G.Item.ItemList + 1] = second_suit
    w.bob_char.FocusedItem = second_suit
    chat("!assignsuit me", w.bob)
    assert_eq(replies[#replies].text, Net.REFUSE_LIMIT)
    assert_nil(Ownership.get_suit_owner(second_suit))
    w.bob_char.FocusedItem = w.free_suit
    chat("!unassignsuit", w.bob)
    assert_nil(Ownership.get_suit_owner(w.free_suit))
    w.bob_char.FocusedItem = second_suit
    chat("!assignsuit me", w.bob)
    assert_eq(Ownership.get_suit_owner(second_suit), "Bob")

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
    assert_eq(UI.parse_hotkey(cfg.suitUpHotkey).key, "F8")
    local hit_f8 = function(k) return k == "F8" end
    assert_true(UI.is_hotkey_triggered(cfg, hit_f8, down_none, false, "suitUpHotkey"))
    assert_false(UI.is_hotkey_triggered(cfg, hit_f8, down_none, true, "suitUpHotkey"), "not while typing")
    assert_false(UI.is_hotkey_triggered(cfg, hit_f8, down_none, false), "F8 is not the picker key")
    assert_false(UI.is_hotkey_triggered(cfg, hit_f7, down_none, false, "suitUpHotkey"), "F7 is not suit-up")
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
    SuitUp.install(AS, true)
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
    for _, expected in ipairs({ "FindTargetItem", "CheckItem", "HandlePotentialItems", "AIObjectiveGetItems.Act",
        "GetTooltip", "GetHUDTexts", "AddToGUIUpdateList", "SendChatMessage" }) do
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
                homeLockers = "yes",
            }
        end,
        serialize = function() return "{}" end,
    }
    assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT)
    local config = _G.AssignedSuits.Config
    assert_eq(config.hotkey, "F9")
    assert_eq(config.suitUpHotkey, "F8", "a config saved before suit-up gets the F8 default")
    assert_false(config.enableTooltip)
    assert_true(config.enableBotAI)
    assert_false(config.homeLockers, "a homeLockers value that isn't a boolean falls back to the default")
    assert_true(config.dismissIndoorSuits, "a config saved before the setting gets the true default")
    _G.json.parse = function() return { dismissIndoorSuits = "off" } end
    assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT)
    assert_true(_G.AssignedSuits.Config.dismissIndoorSuits, "a value that isn't a boolean falls back to true")
    _G.json.parse = function() return { dismissIndoorSuits = false } end
    assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT)
    assert_false(_G.AssignedSuits.Config.dismissIndoorSuits, "a saved false is kept")
    assert_eq(next(written), nil, "loading must not rewrite the config")
end)

-- Tests: E. suit-up (F8), F. picker labels, G. several suits per person ------------------------------------

-- A C# collection property: every read returns a fresh one-shot enumerable, as MoonSharp does for a game List.
local function clr_property(object, name, values_fn)
    local mt = getmetatable(object) or {}
    local getters = mt.getters or {}
    getters[name] = values_fn
    mt.getters = getters
    mt.__index = function(_, key)
        local getter = getters[key]
        if getter ~= nil then return clr_enumerable(getter()) end
        return nil
    end
    return setmetatable(object, mt)
end

local function make_order(id, giver, priority)
    local order = { Identifier = identifier(id), OrderGiver = giver, ManualPriority = priority or 3 }
    order.WithManualPriority = function(p) return make_order(id, giver, p) end
    order.GetDismissal = function() return { dismissal_of = order } end
    return order
end

-- A bot whose CurrentOrders is a game-like collection, and whose SetOrder records calls and updates the orders
-- the way Character.SetOrder does (a new order replaces one with the same identifier; a dismissal removes it).
local function make_order_bot(name, opts)
    opts = opts or {}
    local bot = make_char({ name = name, is_bot = opts.is_bot, is_dead = opts.is_dead,
        on_player_team = opts.on_player_team })
    bot.orders = opts.orders or {}
    bot.set_order_calls = {}
    bot.SetOrder = function(order, is_new, speak, force)
        if opts.set_order_error then error(opts.set_order_error) end
        bot.set_order_calls[#bot.set_order_calls + 1] = { order = order, is_new = is_new, speak = speak, force = force }
        local kept = {}
        for _, o in ipairs(bot.orders) do
            local replaced = order.dismissal_of == o
                or (order.Identifier ~= nil and tostring(o.Identifier) == tostring(order.Identifier))
            if not replaced then kept[#kept + 1] = o end
        end
        if order.dismissal_of == nil then kept[#kept + 1] = order end
        bot.orders = kept
    end
    return clr_property(bot, "CurrentOrders", function() return bot.orders end)
end

-- The world for a suit-up toggle: Character.CharacterList and OrderPrefab.Prefabs as game-like collections.
local function suitup_world(characters, controlled)
    local AS = make_env({}, {})
    local prefab = { Identifier = identifier("prepareforexpedition"), create_calls = {} }
    prefab.CreateInstance = function(target_type)
        prefab.create_calls[#prefab.create_calls + 1] = target_type
        return make_order("prepareforexpedition", nil, 0)
    end
    _G.Character = clr_property({ Controlled = controlled }, "CharacterList", function() return characters end)
    _G.OrderPrefab = clr_property({}, "Prefabs", function()
        return { { Identifier = identifier("dismissed") }, prefab }
    end)
    return AS, prefab
end

test("suit-up decision: any mod order dismisses those; otherwise issue to bots with no Prepare order", function()
    local a, b, c = {}, {}, {}
    local action, bots = SuitUp.decide({ { bot = a, state = "none" }, { bot = b, state = "vanilla" },
        { bot = c, state = "none" } })
    assert_eq(action, "issue")
    assert_eq(#bots, 2)
    assert_eq(bots[1], a)
    assert_eq(bots[2], c, "a bot with a vanilla Prepare order is left alone")

    action, bots = SuitUp.decide({
        { bot = a, state = "none" }, { bot = b, state = "mod" }, { bot = c, state = "vanilla" },
    })
    assert_eq(action, "dismiss")
    assert_eq(#bots, 1)
    assert_eq(bots[1], b)

    assert_eq(SuitUp.result_text("issue", 6), "6 bots suiting up.")
    assert_eq(SuitUp.result_text("issue", 1), "1 bot suiting up.")
    assert_eq(SuitUp.result_text("dismiss", 6), "Suit-up dismissed for 6 bots.")
    assert_eq(SuitUp.result_text("issue", 0), "No bots to suit up.")
end)

test("mod-order identification: prepareforexpedition with no order giver; vanilla always has a giver", function()
    local player = make_char({ name = "Cooper", is_bot = false })
    assert_true(SuitUp.is_mod_order(make_order("prepareforexpedition", nil, 1)))
    assert_true(SuitUp.is_mod_order(make_order("PrepareForExpedition", nil, 2)), "priority shifts keep it ours")
    assert_false(SuitUp.is_mod_order(make_order("prepareforexpedition", player, 1)), "vanilla: given by a player")
    assert_false(SuitUp.is_mod_order(make_order("fixleaks", nil, 1)))
    assert_false(SuitUp.is_mod_order(nil))

    local bot = make_order_bot(BOT_NAME, {
        orders = { make_order("fixleaks", player), make_order("prepareforexpedition") },
    })
    local state, order = SuitUp.order_state(bot, Ownership)
    assert_eq(state, "mod")
    assert_eq(tostring(order.Identifier), "prepareforexpedition")
    bot.orders = { make_order("prepareforexpedition", player) }
    assert_eq(SuitUp.order_state(bot, Ownership), "vanilla")
    bot.orders = {}
    assert_eq(SuitUp.order_state(bot, Ownership), "none")
end)

-- A Prepare order's optional-items fetch (AIObjectiveGetItems) with game-like collections.
local function make_get_items(bot, source_id, tag_lists)
    local subs = {}
    for _, tags in ipairs(tag_lists) do
        subs[#subs + 1] = clr_property({ Abandon = false }, "IdentifiersOrTags", function() return tags end)
    end
    local get_items = { character = bot, SourceObjective = { Identifier = identifier(source_id) } }
    clr_property(get_items, "SubObjectives", function() return subs end)
    return get_items, subs
end

test("suit only: the mod order's tank and scooter fetches are abandoned; suit and vanilla orders untouched", function()
    local tags = { { "oxygensource" }, { "scooter" }, { "deepdiving" } }
    local found = SuitUp.scooter_objectives(make_get_items(nil, "x", tags).SubObjectives, Ownership)
    assert_eq(#found, 2, "pure list rule: the tank and scooter fetches, not the suit")

    local bot = make_order_bot(BOT_NAME, { orders = { make_order("prepareforexpedition", nil, 1) } })
    local get_items, subs = make_get_items(bot, "prepareforexpedition", tags)
    assert_eq(SuitUp.strip_scooter(get_items, Ownership), 2)
    assert_true(subs[1].Abandon, "the spare tank fetch is abandoned, so the bot goes straight for its suit")
    assert_false(subs[3].Abandon, "the suit fetch stays")
    assert_true(subs[2].Abandon, "the scooter fetch is abandoned before the bot moves for it")

    local player = make_char({ name = "Cooper", is_bot = false })
    local vanilla_bot = make_order_bot(BOT_NAME, { orders = { make_order("prepareforexpedition", player) } })
    local vanilla_items, vanilla_subs = make_get_items(vanilla_bot, "prepareforexpedition", tags)
    assert_eq(SuitUp.strip_scooter(vanilla_items, Ownership), 0)
    assert_false(vanilla_subs[1].Abandon, "a vanilla Prepare order keeps its tanks")
    assert_false(vanilla_subs[2].Abandon, "a vanilla Prepare order keeps its scooter")

    local other_items, other_subs = make_get_items(bot, "findweapon", tags)
    assert_eq(SuitUp.strip_scooter(other_items, Ownership), 0)
    assert_false(other_subs[2].Abandon, "only fetches made for a Prepare for expedition order")
end)

test("F8 toggle: issues to eligible bots via Character.SetOrder; a second press dismisses only mod orders", function()
    local player = make_char({ name = "Cooper", is_bot = false })
    local controlled_bot = make_order_bot("Controlled")
    local vanilla_order = make_order("prepareforexpedition", player)
    local bots = {
        make_order_bot("A"), make_order_bot("B"),
        make_order_bot("Dead", { is_dead = true }),
        make_order_bot("Bandit", { on_player_team = false }),
        make_order_bot("Vanilla", { orders = { vanilla_order } }),
        controlled_bot,
    }
    local AS, prefab = suitup_world({ player, table.unpack(bots) }, controlled_bot)

    assert_eq(SuitUp.toggle(AS), "2 bots suiting up.")
    assert_list(prefab.create_calls, { 0, 0 }, "CreateInstance(OrderTargetType.Entity), one order per bot")
    for i = 1, 2 do
        local call = bots[i].set_order_calls[1]
        assert_eq(#bots[i].set_order_calls, 1)
        assert_eq(call.order.ManualPriority, 3, "vanilla's priority for a hand-given Prepare")
        assert_nil(call.order.OrderGiver)
        assert_true(call.is_new)
        assert_false(call.speak)
        assert_true(call.force)
    end
    for i = 3, 6 do assert_eq(#bots[i].set_order_calls, 0, bots[i].Name) end

    assert_eq(SuitUp.toggle(AS), "Suit-up dismissed for 2 bots.")
    for i = 1, 2 do
        local call = bots[i].set_order_calls[2]
        assert_true(call.order.dismissal_of ~= nil, "dismissal order")
        assert_false(call.is_new)
        assert_false(call.speak)
        assert_true(call.force)
        assert_eq(#bots[i].orders, 0)
    end
    assert_eq(bots[5].orders[1], vanilla_order, "the vanilla Prepare order is never touched")

    AS.logs = {}
    Commands.console({ "suitup" }, AS)
    assert_contains(table.concat(AS.logs, " | "), "2 bots suiting up.", "console subcommand toggles too")
end)

test("suit-up permission: captain, admin or server console toggles; a crewmate is refused; clients send", function()
    stub_permissions()
    local bot = make_order_bot("A")
    local AS = suitup_world({ bot }, nil)
    local crewmate = make_client(make_char({ name = "Bob", is_bot = false }))
    assert_eq(SuitUp.handle_request(crewmate, AS), SuitUp.REFUSE)
    assert_eq(#bot.set_order_calls, 0)
    local captain = make_client(make_char({ name = "Cap", is_bot = false, job_id = "captain" }))
    assert_eq(SuitUp.handle_request(captain, AS), "1 bot suiting up.")
    local admin = make_client(make_char({ name = "Ad", is_bot = false }), { "ManageCampaign" })
    assert_eq(SuitUp.handle_request(admin, AS), "Suit-up dismissed for 1 bot.")
    assert_eq(SuitUp.handle_request(nil, AS), "1 bot suiting up.", "server console")

    local sent = {}
    _G.DeliveryMethod = { Reliable = "Reliable" }
    _G.Networking = {
        Start = function(name) return { name = name } end,
        Send = function(msg) sent[#sent + 1] = msg.name end,
    }
    Net.mp_client = true
    local calls = #bot.set_order_calls
    assert_nil(SuitUp.request(AS), "the reply comes from the server")
    assert_list(sent, { SuitUp.NET_REQ })
    assert_eq(#bot.set_order_calls, calls, "a client never calls SetOrder")
end)

test("E failures switch off suit-up only: the tier gate keeps working, and the reverse", function()
    local AS, hook = install_ai(nil, "Act")
    SuitUp.install(AS, true)
    assert_contains(AS.patches["SuitUpNoScooter"], "FAILED")
    assert_contains(AS.patches["SuitUp"], "OFF")
    assert_eq(SuitUp.toggle(AS), SuitUp.OFF_TEXT, "never issues an order without the scooter strip")
    assert_false(AI.disabled)
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_false(check_item(hook, obj, s.free), "the tier gate still runs")

    SuitUp.disabled = false
    local broken = make_order_bot("A", { set_order_error = "SetOrder failed" })
    local world = suitup_world({ broken }, nil)
    world.patches["SuitUp"] = "on"
    assert_eq(SuitUp.toggle(world), SuitUp.OFF_TEXT)
    assert_true(SuitUp.disabled)
    assert_contains(world.patches["SuitUp"], "OFF: disabled after an error")
    assert_eq(#world.once, 1)
    assert_false(AI.disabled, "a SetOrder error doesn't touch the tier gate")

    SuitUp.disabled = false
    AI.disable(AS, "CheckItem", "boom")
    assert_false(SuitUp.disabled, "a tier-gate error doesn't touch suit-up")
end)

test("a broken scooter strip at runtime dismisses the mod's orders and stops suit-up", function()
    local AS, hook = install_ai()
    local bot = make_order_bot("A", { orders = { make_order("prepareforexpedition", nil, 1) } })
    local world = suitup_world({ bot }, nil)
    world.patches = AS.patches
    SuitUp.install(world, true)
    assert_eq(AS.patches["SuitUp"], "on")
    local get_items = make_get_items(bot, "prepareforexpedition", { { "scooter" } })
    getmetatable(get_items).getters.SubObjectives = function() error("cannot read SubObjectives") end
    hook.patches["AssignedSuits.SuitUpNoScooter"].fn(get_items, {})
    assert_true(SuitUp.strip_broken)
    assert_true(SuitUp.disabled)
    assert_eq(#bot.orders, 0, "the mod's order is dismissed, so the bot never goes for a scooter")

    -- Once broken, later Act calls return at once: no more strip attempts, no repeated dismissals each frame.
    local real_strip, calls = SuitUp.strip_scooter, 0
    SuitUp.strip_scooter = function(...)
        calls = calls + 1
        return real_strip(...)
    end
    hook.patches["AssignedSuits.SuitUpNoScooter"].fn(get_items, {})
    SuitUp.strip_scooter = real_strip
    assert_eq(calls, 0)
end)

test("server: the suit-up request receiver is installed even when suit-up is off, and replies OFF_TEXT", function()
    stub_permissions()
    local replies = {}
    local function server_env()
        local AS = suitup_world({ make_order_bot("A") }, nil)
        AS.Commands = { send_reply = function(_, text) replies[#replies + 1] = text end }
        local receivers = {}
        _G.SERVER = true
        _G.Networking = { Receive = function(name, fn) receivers[name] = fn end }
        _G.Hook = make_hook()
        return AS, receivers
    end
    local AS, receivers = server_env()
    _G.Hook.fail_method = "Act"
    SuitUp.install(AS, true)
    assert_true(SuitUp.disabled)
    assert_true(receivers[SuitUp.NET_REQ] ~= nil, "registered before the early return")
    local captain = make_client(make_char({ name = "Cap", is_bot = false, job_id = "captain" }))
    receivers[SuitUp.NET_REQ](nil, captain)
    assert_eq(replies[1], "[AssignedSuits] " .. SuitUp.OFF_TEXT)

    AS, receivers = server_env()
    SuitUp.install(AS, true)
    assert_eq(AS.patches["SuitUp"], "on", "no prefab lookup at install")
    receivers[SuitUp.NET_REQ](nil, captain)
    assert_eq(replies[2], "[AssignedSuits] 1 bot suiting up.")

    receivers[SuitUp.NET_REQ](nil, captain)
    assert_eq(replies[3], "[AssignedSuits] Suit-up dismissed for 1 bot.")
    _G.OrderPrefab = clr_property({}, "Prefabs", function() return {} end)
    receivers[SuitUp.NET_REQ](nil, captain)
    assert_eq(replies[4], "[AssignedSuits] " .. SuitUp.OFF_TEXT, "a missing prefab at toggle time")
    assert_true(SuitUp.disabled)
    assert_contains(AS.once[1], "prepareforexpedition not found")
end)

test("Prepare's suit fetch (deepdiving tag) is tier-gated; tanks and masks are not; non-matches read once", function()
    local _, hook = install_ai()
    local s = tier_items()
    local bot = make_bot(BOT_NAME, s.list)
    local reads = 0
    local function prepare_fetch(tags)
        local obj = make_objective(bot)
        obj.IsFindDivingGearSubObjective = false
        return clr_property(obj, "IdentifiersOrTags", function()
            reads = reads + 1
            return tags
        end)
    end
    local suit_fetch = prepare_fetch({ "deepdiving" })
    run_patch(hook, "FindTargetItemBefore", suit_fetch)
    assert_true(suit_fetch.EvaluateAllItems)
    assert_nil(check_item(hook, suit_fetch, s.own))
    assert_false(check_item(hook, suit_fetch, s.free), "own tier first, as in a vanilla diving gear search")
    finish_empty(hook, suit_fetch) -- the own suit was unreachable: escalate before Prepare's fetch abandons
    assert_eq(suit_fetch.currentSearchIndex, 0, "the search restarts")
    assert_false(suit_fetch.isDoneSeeking)
    assert_eq(suit_fetch.abandonDelayIfItemNotFound, 5, "the abandon delay is restored")
    assert_nil(check_item(hook, suit_fetch, s.free), "now the unassigned tier")

    for _, tags in ipairs({ { "oxygensource" }, { "lightdiving" }, { "scooter" } }) do
        local fetch = prepare_fetch(tags)
        reads = 0
        run_patch(hook, "FindTargetItemBefore", fetch)
        run_patch(hook, "FindTargetItemBefore", fetch)
        assert_false(fetch.EvaluateAllItems, tags[1])
        assert_eq(reads, 1, tags[1] .. ": tags read once, not every frame")
        assert_nil(check_item(hook, fetch, s.free), tags[1])
    end
end)

test("EK hardsuits (Workshop 3852995209, exact tags) are suits, pass the prefilter and are tier-gated", function()
    -- Items/ek_suits.xml: every suit is Wearable slots="OuterClothes"; the shearclaw outfit is not a suit.
    local ek_tags = {
        "divinggear_wearableindoors,diving,provocative,deepdiving,divingsuit,light,ekutility_utility_hardsuit,"
            .. "ek_nooutpoststock",
        "diving,provocative,deepdiving,divingsuit,light,ek_armored_hardsuit,ek_nooutpoststock",
        "divinggear_wearableindoors,diving,provocative,deepdiving,divingsuit,ek_armored_hardsuit2,ek_nooutpoststock",
    }
    for _, tags in ipairs(ek_tags) do
        local suit = make_item({ tags = tags })
        suit.AllowedSlots = clr_enumerable({ "OuterClothes" })
        assert_true(Ownership.is_diving_suit(suit), tags)
        assert_true(suit.HasTag("deepdiving"), tags)
    end
    local outfit = make_item({ tags = "smallitem,provocative,divinggear_wearableindoors" })
    assert_false(Ownership.is_diving_suit(outfit), "the shearclaw outfit")

    local _, hook = install_ai()
    local own = make_suit("EK Armored Hardsuit", BOT_NAME, ek_tags[2])
    local free = make_suit("EK Utility Hardsuit", nil, ek_tags[1])
    local obj = make_objective(make_bot(BOT_NAME, { free, own }))
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_nil(check_item(hook, obj, own))
    assert_false(check_item(hook, obj, free))
end)

test("several suits per person: one worn by someone else, the bot still takes its other own suit", function()
    local _, hook = install_ai()
    local other_char = make_char({ name = OTHER_NAME })
    local exosuit = make_suit("Exosuit", BOT_NAME)
    exosuit.ParentInventory = { Owner = other_char } -- Cooper wears Bob's exosuit
    local diving = make_suit("Diving Suit", BOT_NAME)
    local free = make_suit("free")
    local bot = make_bot(BOT_NAME, { exosuit, free, diving })
    local available = AI.scan_available(bot.items, bot, Ownership)
    assert_true(available.own, "the diving suit is still the bot's own and usable")
    local obj = make_objective(bot)
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_nil(check_item(hook, obj, diving), "takes its other own suit")
    assert_false(check_item(hook, obj, free), "stays on the own tier")
end)

test("assigning a suit keeps the person's other suits (no swap)", function()
    local AS = make_env({}, {})
    local first = make_suit("Exosuit", "Bob")
    local second = make_suit("Diving Suit")
    assert_true(Net.assign_suit(second, "Bob", AS))
    assert_eq(Ownership.get_suit_owner(first), "Bob")
    assert_eq(Ownership.get_suit_owner(second), "Bob")
end)

test("picker labels list each member's suits from one pass over the sub's suits", function()
    assert_eq(UI.format_suit_list({}), "no suit")
    assert_eq(UI.format_suit_list(nil), "no suit")
    assert_eq(UI.format_suit_list({ "Exosuit" }), "Exosuit")
    assert_eq(UI.format_suit_list({ "Exosuit", "Diving Suit" }), "Exosuit, Diving Suit")
    assert_eq(UI.format_suit_list({ "Exosuit", "Diving Suit", "PUCS" }), "Exosuit, Diving Suit +1")
    assert_eq(UI.format_suit_list({ "A", "B", "C", "D" }), "A, B +2")

    local exo = make_suit("Exosuit", "bob")
    local diving = make_suit("Diving Suit", "Bob")
    local ek = make_suit("EK Hardsuit", BOT_NAME, "diving,deepdiving,divingsuit,light,human")
    local free = make_suit("Free Suit")
    local by_owner = UI.suits_by_owner(Ownership.collect_suits(clr_enumerable({ exo, diving, ek, free })), Ownership)
    local crew = {
        { name = "Bob", job = "Mechanic", is_bot = true },
        { name = BOT_NAME, job = "Assistant", is_bot = true },
        { name = "Cooper", job = "Captain", is_bot = false },
    }
    local model = UI.build_picker_entries(ek, crew, Ownership, nil, by_owner)
    assert_eq(model.entries[1].label, "Bob (Mechanic) [Bot]" .. UI.SUIT_SEPARATOR .. "Exosuit, Diving Suit")
    assert_eq(model.entries[2].label, "* " .. BOT_NAME .. " (Assistant) [Bot]" .. UI.SUIT_SEPARATOR .. "EK Hardsuit")
    assert_eq(model.entries[3].label, "Cooper (Captain)" .. UI.SUIT_SEPARATOR .. "no suit")
    assert_eq(UI.SUIT_SEPARATOR, " — ", "an em dash")

    local restricted = UI.build_picker_entries(free, crew, Ownership, "Bob", by_owner)
    assert_eq(#restricted.entries, 1)
    assert_eq(restricted.entries[1].label, "Bob (Mechanic) [Bot]" .. UI.SUIT_SEPARATOR .. "Exosuit, Diving Suit")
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

-- Tests: H. home lockers ------------------------------------------------------------------------------

-- Real locker tags (Content/Items/Containers/containers.xml, 1.15.34.1). Both suit lockers hold "deepdiving" items
-- except "deepdivinglarge"; no vanilla locker takes an exosuit.
-- divingsuitlocker:
local SUIT_LOCKER_TAGS = "container,divingsuitcontainer,divingsuitcontainerwindow,oxygentankrefiller"
local LEGACY_LOCKER_TAGS = "container,divingsuitcontainer,divingsuitcontainerhorizontal" -- divingsuitlocker2
local WRECKED_LOCKER_TAGS = "divingsuitcontainerwindow,wreckdivingsuitcontainer" -- divingsuitlockerwrecked
local CABINET_TAGS = "container"

-- A submarine; linked lists the subs IsEntityFoundOnThisSub(entity, includingConnectedSubs) counts (itself first).
local function make_sub(name)
    local sub = { Name = name, linked = {} }
    sub.linked[sub] = true
    sub.IsEntityFoundOnThisSub = function(entity, including_connected)
        if including_connected ~= true then error("vanilla searches connected subs too") end
        return sub.linked[entity.Submarine] == true
    end
    return sub
end
local MAIN_SUB = make_sub("Main")

-- A locker that passes every vanilla container filter until a test flips one of its fields.
local function make_locker(name, tags, hull)
    local locker = make_item({ name = name, tags = tags or SUIT_LOCKER_TAGS, identifier = "divingsuitlocker" })
    locker.can_put = true
    locker.access = true
    locker.interactable = true
    locker.should = true
    locker.restricted = false
    locker.Submarine = MAIN_SUB
    locker.CurrentHull = { DisplayName = hull or "Airlock" }
    locker.Components = { { Name = "ItemContainer" } }
    locker.OwnInventory = {
        Owner = locker,
        CanBePut = function() return locker.can_put end,
        Container = {
            Item = locker,
            ShouldBeContained = function() return locker.should, locker.restricted end,
        },
    }
    locker.HasAccess = function() return locker.access end
    locker.IsInteractable = function() return locker.interactable end
    locker.GetRootInventoryOwner = function() return locker.root_owner or locker.RootContainer or locker end
    locker.WorldPosition = { X = 500, Y = 0 }
    return locker
end

-- A suit on the main sub that prefers suit lockers (vanilla suits list divingsuitcontainer as preferred).
local function home_suit(name, owner, tags)
    local suit = make_suit(name, owner, tags)
    suit.Submarine = MAIN_SUB
    suit.WorldPosition = { X = 0, Y = 0 }
    suit.preferred = true
    suit.preferences_defined = true
    -- A container may carry its own answer in pref = { preferred, preferencesDefined, isSecondary }.
    suit.IsContainerPreferred = function(container)
        local pref = container and container.Item and container.Item.pref
        if pref ~= nil then return pref[1], pref[2], pref[3] end
        return suit.preferred, suit.preferences_defined, false
    end
    return suit
end

local function home_bot()
    local bot = make_char({ name = BOT_NAME })
    bot.Submarine = MAIN_SUB
    -- Far from the suit: vanilla measures distance from the suit (positionalReference), not the bot.
    bot.WorldPosition = { X = 50000, Y = 0 }
    bot.SimPosition = { X = 500, Y = 0 }
    bot.CurrentHull = { DisplayName = "Engine" }
    bot.allowed_on_sub = true
    bot.taken = {}
    bot.IsAllowedToInteractWithItemsOnSub = function() return bot.allowed_on_sub end
    bot.IsItemTakenBySomeoneElse = function(item) return bot.taken[item] == true end
    return bot
end

local function home_tag_of(suit)
    return HomeLocker.LOCKER_PREFIX .. tostring(HomeLocker.get_token(suit))
end

-- A server world with home lockers on: Item.ContainerItems is a one-shot C# collection on every read.
local function home_world(containers, crew)
    local AS = make_env(crew or {}, {})
    AS.Config.homeLockers = true
    clr_property(_G.Item, "ContainerItems", function() return containers end)
    _G.Hook = make_hook()
    HomeLocker.install(AS, true)
    return AS, _G.Hook
end

local function put_hook(hook)
    for _, add in ipairs(hook.adds) do
        if add.event == "inventoryPutItem" then return add.fn end
    end
    return nil
end

local function make_player(name)
    local player = make_char({ name = name, is_bot = false })
    player.IsPlayer = true
    return player
end

-- FindSuitableContainer's parameter table; records every key the hook writes.
-- vanilla_pick: FindSuitableContainer's own result (returned true with that container), or nil for "still running".
local function find_ptable(character, suit, ignored, vanilla_pick)
    local values = {
        character = character, containableItem = suit, ignoredItems = ignored, itemIndex = 0,
        OriginalReturnValue = vanilla_pick ~= nil, suitableContainer = vanilla_pick,
    }
    local writes = {}
    local ptable = setmetatable({}, {
        __index = function(_, key) return values[key] end,
        __newindex = function(_, key, value)
            writes[#writes + 1] = key
            values[key] = value
        end,
    })
    return ptable, writes, values
end

local function run_find(hook, character, suit, ignored, vanilla_pick)
    local ptable, writes, values = find_ptable(character, suit, ignored, vanilla_pick)
    local result = hook.patches["AssignedSuits.HomeLockerContainer"].fn(nil, ptable)
    return writes, values, result
end

-- Gives a locker a game-like inventory of `capacity` slots holding the Item.ItemList items whose Container it is.
-- TryPutItem takes an item only into a free slot, and only with no user (tidy must never pass one).
local function slotted(locker, capacity)
    local inventory = locker.OwnInventory
    inventory.Capacity = capacity or 1
    local function held()
        local out = {}
        for _, item in ipairs(Ownership.to_array(_G.Item.ItemList)) do
            if item.Container == locker then out[#out + 1] = item end
        end
        return out
    end
    inventory.GetItemAt = function(index) return held()[index + 1] end
    inventory.TryPutItem = function(item, user)
        if user ~= nil then error("tidy must put with no user") end
        if #held() >= inventory.Capacity then return false end
        item.Container, item.ParentInventory = locker, inventory
        return true
    end
    return locker
end

-- A suit tidy can take out of a locker: Drop(nil) leaves it on the floor and counts in drops.n.
local function movable(suit, drops)
    suit.Drop = function(user)
        if user ~= nil then error("Drop takes no user here") end
        drops.n = drops.n + 1
        suit.Container, suit.ParentInventory = nil, nil
    end
    return suit
end

local function place(suit, locker)
    suit.Container, suit.ParentInventory = locker, locker and locker.OwnInventory or nil
end

local function auto_tidy_hook(hook, event)
    for _, add in ipairs(hook.adds) do
        if add.event == event then return add.fn end
    end
    return nil
end

test("home token: 8 lowercase hex chars, created once and kept", function()
    make_env({}, {})
    local suit = home_suit("suit", BOT_NAME)
    assert_nil(HomeLocker.get_token(suit))
    local token = HomeLocker.ensure_token(suit)
    assert_true(string.match(token, "^[0-9a-f]+$") ~= nil and #token == 8, "token " .. tostring(token))
    assert_eq(HomeLocker.ensure_token(suit), token, "kept")
    assert_eq(HomeLocker.get_token(suit), token)
    local count = 0
    for _, t in ipairs(Ownership.get_instance_tags(suit)) do
        if string.sub(t, 1, #HomeLocker.SUIT_PREFIX) == HomeLocker.SUIT_PREFIX then count = count + 1 end
    end
    assert_eq(count, 1, "one suithomeid tag")
    assert_eq(Ownership.get_suit_owner(suit), BOT_NAME, "the owner tag is untouched")
end)

test("set_home moves the token tag between lockers (real divingsuitlocker and divingsuitlocker2 tags)", function()
    local a = make_locker("Diving Suit Locker", SUIT_LOCKER_TAGS)
    local b = make_locker("Diving Suit Locker", LEGACY_LOCKER_TAGS)
    local cabinet = make_locker("Cabinet", CABINET_TAGS)
    home_world({ cabinet, a, b })
    local suit = home_suit("suit", BOT_NAME)
    local other = home_suit("other", OTHER_NAME)
    assert_true(HomeLocker.set_home(other, a))
    assert_true(HomeLocker.set_home(suit, a))
    local token = HomeLocker.get_token(suit)
    assert_true(a.HasTag(home_tag_of(suit)))
    assert_true(HomeLocker.set_home(suit, b))
    assert_eq(HomeLocker.get_token(suit), token, "the suit keeps its token")
    assert_true(b.HasTag(home_tag_of(suit)), "new home tagged")
    assert_false(a.HasTag(home_tag_of(suit)), "old home untagged")
    assert_true(a.HasTag(home_tag_of(other)), "another suit's home tag stays")
    assert_eq(HomeLocker.find_home(suit), b)
    assert_true(HomeLocker.set_home(suit, b))
    assert_eq(#Ownership.split_tags(b.Tags), 4, "setting the same home twice adds nothing")
end)

test("assigning a suit in a locker sets its home; worn, loose or wrecked-locker suits get none; unassign keeps it",
    function()
    local a = make_locker("Diving Suit Locker", SUIT_LOCKER_TAGS, "Airlock")
    local wrecked = make_locker("Wrecked Diving Suit Locker", WRECKED_LOCKER_TAGS)
    local actor = home_bot()
    local AS = home_world({ a, wrecked }, { actor })
    AS.Config.homeLockers = false -- assignment records the home whether or not the setting is on
    local in_locker = home_suit("in locker")
    in_locker.Container = a
    assert_true((Net.assign_suit(in_locker, BOT_NAME, AS)))
    assert_eq(HomeLocker.find_home(in_locker), a, "home set on assign")

    local worn = home_suit("worn")
    worn.ParentInventory = { Owner = actor }
    assert_true((Net.assign_suit(worn, BOT_NAME, AS)))
    assert_nil(HomeLocker.get_token(worn), "a worn suit gets no home")
    local loose = home_suit("loose")
    assert_true((Net.assign_suit(loose, BOT_NAME, AS)))
    assert_nil(HomeLocker.get_token(loose), "a loose suit gets no home")
    local wreck_suit = home_suit("wreck")
    wreck_suit.Container = wrecked
    assert_true((Net.assign_suit(wreck_suit, BOT_NAME, AS)))
    assert_nil(HomeLocker.get_token(wreck_suit), "wreckdivingsuitcontainer is not divingsuitcontainer")

    -- The chat command goes through the same path.
    local via_chat = home_suit("chat")
    via_chat.Container = a
    actor.FocusedItem = via_chat
    Commands.execute_chat(Commands.parse_chat_command("!assignsuit me"), actor, nil, nil, AS, function() end)
    assert_eq(Ownership.get_suit_owner(via_chat), BOT_NAME)
    assert_eq(HomeLocker.find_home(via_chat), a, "home set by !assignsuit")

    assert_true((Net.clear_suit(in_locker, AS)))
    assert_nil(Ownership.get_suit_owner(in_locker))
    assert_eq(HomeLocker.find_home(in_locker), a, "unassigning keeps the home tags")
    assert_false(HomeLocker.disabled)
end)

test("inventoryPutItem: only a player putting an assigned suit in a suit locker moves its home", function()
    local a = make_locker("Locker A")
    local c = make_locker("Locker C", LEGACY_LOCKER_TAGS)
    local cabinet = make_locker("Cabinet", CABINET_TAGS)
    local _, hook = home_world({ a, c, cabinet })
    local on_put = put_hook(hook)
    assert_true(on_put ~= nil, "hook added")
    local suit = home_suit("suit", BOT_NAME)
    HomeLocker.set_home(suit, a)
    local player = make_player("Player")
    local bot = make_char({ name = "Bot" })
    bot.IsPlayer = false

    assert_nil(on_put(c.OwnInventory, suit, bot, 0, false), "never cancels the put")
    assert_eq(HomeLocker.find_home(suit), a, "a bot doesn't move the home")
    on_put(c.OwnInventory, suit, nil, 0, false)
    assert_eq(HomeLocker.find_home(suit), a, "a spawn (no user) doesn't move the home")
    on_put(cabinet.OwnInventory, suit, player, 0, false)
    assert_eq(HomeLocker.find_home(suit), a, "a non-locker container isn't a home")
    local char_owner = setmetatable({}, { __index = function(_, key) error("no member " .. tostring(key)) end })
    on_put({ Owner = char_owner }, suit, player, 0, false)
    assert_eq(HomeLocker.find_home(suit), a, "a character inventory isn't a home")
    local mask = make_item({ name = "mask", tags = MASK_TAGS, allowed_slots = { "Any", "Head" } })
    Ownership.set_suit_owner(mask, BOT_NAME)
    on_put(c.OwnInventory, mask, player, 0, false)
    assert_nil(HomeLocker.get_token(mask), "not a suit")
    local unowned = home_suit("unowned")
    on_put(c.OwnInventory, unowned, player, 0, false)
    assert_nil(HomeLocker.get_token(unowned), "an unassigned suit gets no home")
    HomeLocker.disabled = true
    HomeLocker.on_put_item(c.OwnInventory, suit, player)
    assert_eq(HomeLocker.find_home(suit), a, "disabled: no home moves")
    HomeLocker.disabled = false

    assert_nil(on_put(c.OwnInventory, suit, player, 0, false), "never cancels the put")
    assert_eq(HomeLocker.find_home(suit), c, "a player's move sets the new home")
    assert_false(a.HasTag(home_tag_of(suit)))
    assert_false(HomeLocker.disabled, "ordinary non-matches never switch the feature off")

    -- Client side: nothing is registered, and a direct call changes nothing.
    local client_env = make_env({}, {})
    client_env.Config.homeLockers = true
    _G.Hook = make_hook()
    HomeLocker.install(client_env, false)
    assert_eq(#_G.Hook.adds, 0, "no inventoryPutItem hook on a client")
    assert_eq(#_G.Hook.patch_calls, 0, "no FindSuitableContainer patch on a client")
    HomeLocker.on_put_item(a.OwnInventory, suit, player, client_env)
    assert_false(a.HasTag(home_tag_of(suit)), "a client-side call doesn't move the home")
    assert_true(c.HasTag(home_tag_of(suit)))
end)

test("FindSuitableContainer override: static 5-param overload, writes only suitableContainer and ReturnValue",
    function()
    local near = make_locker("Near")
    local home = make_locker("Home", LEGACY_LOCKER_TAGS)
    local _, hook = home_world({ near, home })
    local call = hook.patches["AssignedSuits.HomeLockerContainer"]
    assert_eq(call.class_name, "Barotrauma.HumanAIController")
    assert_eq(call.method, "FindSuitableContainer")
    assert_nil(call.params, "no parameter list: the static 5-parameter overload is picked")
    assert_eq(call.hook_type, "After")
    local suit = home_suit("suit", BOT_NAME)
    HomeLocker.set_home(suit, home)
    local bot = home_bot()
    local writes, values, result = run_find(hook, bot, suit, clr_enumerable({ near }))
    assert_list(writes, { "suitableContainer", "ReturnValue" }, "only these two keys are written")
    assert_eq(values.suitableContainer, home)
    assert_true(values.ReturnValue)
    assert_eq(values.itemIndex, 0, "itemIndex never written")
    assert_nil(result)
end)

test("FindSuitableContainer override leaves vanilla's choice in every other case", function()
    local home = make_locker("Home")
    local AS, hook = home_world({ home })
    local bot = home_bot()
    local suit = home_suit("suit", BOT_NAME)
    HomeLocker.set_home(suit, home)
    local function assert_vanilla(label, item, ignored)
        local writes = run_find(hook, bot, item or suit, ignored)
        assert_eq(#writes, 0, label .. " wrote " .. table.concat(writes, ","))
    end
    assert_eq(#run_find(hook, bot, suit, nil), 2, "control: valid home accepted (nil ignored list)")

    AS.Config.homeLockers = false
    assert_vanilla("setting off")
    AS.Config.homeLockers = true
    local unassigned = home_suit("unassigned")
    HomeLocker.set_home(unassigned, home)
    assert_vanilla("unassigned suit", unassigned)
    assert_vanilla("no home", home_suit("no home", BOT_NAME))
    local mask = make_item({ name = "mask", tags = MASK_TAGS, allowed_slots = { "Any", "Head" } })
    assert_vanilla("not a suit", mask)
    home.can_put = false
    assert_vanilla("home full (CanBePut false)")
    home.can_put = true
    home.access = false
    assert_vanilla("no access")
    home.access = true
    assert_vanilla("home ignored", nil, clr_enumerable({ make_locker("x"), home }))
    assert_eq(#run_find(hook, nil, suit, nil), 0, "no character")
    home.Removed = true
    assert_vanilla("home removed")
    home.Removed = false
    assert_eq(#run_find(hook, bot, suit, nil), 2, "control: accepted again")
    assert_false(HomeLocker.disabled)
end)

test("home-locker failures switch off only home lockers; tier gate and suit-up failures leave them on", function()
    local AS, hook = install_ai()
    _G.Item = _G.Item or {}
    local home = make_locker("Home")
    clr_property(_G.Item, "ContainerItems", function() return { home } end)
    AS.Config.homeLockers = true
    SuitUp.install(AS, true)
    HomeLocker.install(AS, true)
    assert_eq(AS.patches["HomeLockers"], "on")
    local suit = home_suit("suit", BOT_NAME)
    HomeLocker.set_home(suit, home)
    local bot = home_bot()

    -- AI and suit-up failing doesn't touch home lockers.
    AI.disable(AS, "CheckItem", "boom")
    SuitUp.disable(AS, "SuitUpNoScooter", "boom")
    assert_false(HomeLocker.disabled)
    assert_eq(#run_find(hook, bot, suit, nil), 2, "the override still works")
    AI.disabled = false
    SuitUp.disabled = false
    AS.patches["SuitUp"] = "on"
    AS.patches["CheckItem"] = "on"

    -- A runtime error switches home lockers off, logged once, and nothing else.
    home.OwnInventory.CanBePut = function() error("CanBePut failed") end
    assert_eq(#run_find(hook, bot, suit, nil), 0)
    assert_true(HomeLocker.disabled)
    assert_contains(AS.patches["HomeLockers"], "OFF: disabled after an error in HomeLockerContainer")
    assert_eq(#AS.once, 3)
    assert_false(AI.disabled, "the tier gate stays on")
    assert_false(SuitUp.disabled, "suit-up stays on")
    assert_eq(AS.patches["CheckItem"], "on")
    assert_eq(AS.patches["SuitUp"], "on")
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_false(check_item(hook, obj, s.free), "the tier gate still runs")
    -- Now inert: no override, no home moves, no home on assign.
    home.OwnInventory.CanBePut = function() return true end
    assert_eq(#run_find(hook, bot, suit, nil), 0, "override inert")
    local c = make_locker("C")
    put_hook(hook)(c.OwnInventory, suit, make_player("Player"), 0, false)
    assert_eq(HomeLocker.find_home(suit), home, "put hook inert")
    local fresh = home_suit("fresh")
    fresh.Container = c
    assert_true((Net.assign_suit(fresh, BOT_NAME, AS)), "assigning still works")
    assert_nil(HomeLocker.get_token(fresh), "on-assign inert")

    -- A failed patch install leaves home lockers off and adds no put hook.
    local AS2 = make_env({}, {})
    _G.Hook = make_hook()
    _G.Hook.fail_method = "FindSuitableContainer"
    HomeLocker.install(AS2, true)
    assert_true(HomeLocker.disabled)
    assert_contains(AS2.patches["HomeLockerContainer"], "FAILED")
    assert_contains(AS2.patches["HomeLockers"], "OFF: FindSuitableContainer patch failed")
    assert_eq(#_G.Hook.adds, 0)
    assert_false(AI.disabled)
    assert_false(SuitUp.disabled)
end)

test("status shows homeLockers and the patch state; list and !suits show each assigned suit's home", function()
    local home = make_locker("Diving Suit Locker", SUIT_LOCKER_TAGS, "Airlock")
    local actor = home_bot()
    local AS = home_world({ home }, { actor })
    local suit = home_suit("Diving Suit", BOT_NAME)
    local homeless = home_suit("Combat Suit", BOT_NAME)
    _G.Item.ItemList = { suit, homeless }
    HomeLocker.set_home(suit, home)
    Commands.console({ "status" }, AS)
    assert_contains(AS.logs[1], " | homeLockers=true | dismissIndoorSuits=true")
    assert_contains(AS.logs[2], "HomeLockerContainer=on")
    assert_contains(AS.logs[2], "HomeLockerPutItem=on")
    assert_contains(AS.logs[2], "HomeLockers=on")
    assert_contains(AS.logs[2], "HomeLockerReserve=on")
    local all = table.concat(AS.logs, "\n")
    assert_contains(all, "Diving Suit -> " .. BOT_NAME .. " [on floor] home: Diving Suit Locker (Airlock)")
    assert_contains(all, "Combat Suit -> " .. BOT_NAME .. " [on floor]\n", "no home, no label")

    local replies = {}
    Commands.execute_chat(Commands.parse_chat_command("!suits"), actor, nil, nil, AS, function(m)
        replies[#replies + 1] = m
    end)
    assert_contains(table.concat(replies, "\n"), "home: Diving Suit Locker (Airlock)")

    -- Where the data doesn't exist (an MP client), no home is listed.
    HomeLocker.authoritative = false
    assert_nil(HomeLocker.home_label(suit))
    local lines = Commands.format_suits_list(Ownership.collect_suits(), HomeLocker.home_label)
    assert_true(string.find(table.concat(lines, "\n"), "home:", 1, true) == nil)
end)

test("console: assignedsuits homes numbers the lockers and marks shared homes, misplaced and homeless suits", function()
    local a = slotted(make_locker("Diving Suit Locker", SUIT_LOCKER_TAGS, "Mid aft side"), 1)
    local b = slotted(make_locker("Diving Suit Locker", SUIT_LOCKER_TAGS, "Mid aft side"), 1)
    a.ID, b.ID = 10, 20
    local AS = home_world({ b, a }, { home_bot() })
    local first = home_suit("Combat Diving Suit", BOT_NAME)
    local second = home_suit("Diving Suit", OTHER_NAME)
    local third = home_suit("PUCS", "Avril")
    local spare = home_suit("Spare Suit")
    _G.Item.ItemList = { first, second, third, spare }
    HomeLocker.set_home(first, a)
    Ownership.add_tag(a, HomeLocker.LOCKER_PREFIX .. HomeLocker.ensure_token(second))
    first.Container = b
    spare.Container = a
    Commands.console({ "homes" }, AS)
    local all = table.concat(AS.logs, "\n")
    assert_contains(all, "Locker 1: Diving Suit Locker (Mid aft side), 1 slot\n")
    assert_contains(all, "Locker 2: Diving Suit Locker (Mid aft side), 1 slot\n")
    assert_contains(all, "PROBLEM: 2 assigned suits share 1 slot")
    assert_contains(all, "holds now: Combat Diving Suit -> " .. BOT_NAME .. "  <-- its home is Locker 1")
    assert_contains(all, "holds now: Spare Suit -> unassigned  <-- in the way: this locker's own suits need the slot")
    assert_contains(all, "No home yet: PUCS -> Avril")
    assert_contains(all, "4 things to sort out")

    -- Everything at home: nothing is marked.
    AS.logs = {}
    Ownership.remove_tag(a, HomeLocker.LOCKER_PREFIX .. HomeLocker.get_token(second))
    HomeLocker.set_home(second, b)
    HomeLocker.set_home(third, b)
    Ownership.remove_tag(b, HomeLocker.LOCKER_PREFIX .. HomeLocker.get_token(third))
    first.Container, spare.Container, third.Container = a, nil, nil
    _G.Item.ItemList = { first, second, spare }
    Commands.console({ "homes" }, AS)
    all = table.concat(AS.logs, "\n")
    assert_contains(all, "No mix-ups found.")
    assert_true(string.find(all, "<--", 1, true) == nil)

    HomeLocker.authoritative = false
    assert_contains(HomeLocker.report()[1], "only known on the server")
    assert_contains(Commands.USAGE, "| homes |")
end)

test("console: assignedsuits tidy sends misplaced suits home, swaps, and evicts suits in the way", function()
    local a = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Mid"), 1)
    local b = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Mid"), 1)
    local c = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Aft"), 1)
    a.ID, b.ID, c.ID = 10, 20, 30
    local AS, hook = home_world({ a, b, c }, { home_bot() })
    local drops = { n = 0 }
    local first = movable(home_suit("Suit One", BOT_NAME), drops)
    local second = movable(home_suit("Suit Two", OTHER_NAME), drops)
    local spare = movable(home_suit("Spare"), drops)
    local worn = movable(home_suit("Worn", "Avril"), drops)
    _G.Item.ItemList = { first, second, spare, worn }
    HomeLocker.set_home(first, a)
    HomeLocker.set_home(second, b)
    HomeLocker.set_home(worn, c)
    -- One and Two sit in each other's one-slot homes; Worn is on its owner, and the spare fills Worn's home.
    place(first, b)
    place(second, a)
    place(spare, c)
    worn.ParentInventory = { Owner = "a character" }
    Commands.console({ "tidy" }, AS)
    assert_eq(first.Container, a, "swapped home")
    assert_eq(second.Container, b, "swapped home")
    assert_nil(spare.Container, "no locker without a claim is left, so the spare stays on the floor")
    assert_eq(worn.ParentInventory.Owner, "a character", "worn suits are left alone")
    assert_eq(drops.n, 3)
    local all = table.concat(AS.logs, "\n")
    assert_contains(all, "Suit One -> " .. BOT_NAME .. ": Locker 2 to its home, Locker 1")
    assert_contains(all, "Spare -> unassigned: Locker 3 to the floor")
    assert_contains(all, "Tidied 3 suits.")

    -- A loose assigned suit on the same sub goes home; a second run has nothing to do.
    AS.logs = {}
    place(first, nil)
    Commands.console({ "tidy" }, AS)
    assert_eq(first.Container, a)
    assert_contains(AS.logs[1], "Suit One -> " .. BOT_NAME .. ": the floor to its home, Locker 1")
    AS.logs = {}
    Commands.console({ "tidy" }, AS)
    assert_contains(AS.logs[1], "Nothing to tidy")

    -- Two assigned suits sharing a one-slot home: the second can't go home, so it is not touched, and says why.
    AS.logs = {}
    drops.n = 0
    Ownership.add_tag(a, HomeLocker.LOCKER_PREFIX .. HomeLocker.get_token(second))
    Ownership.remove_tag(b, HomeLocker.LOCKER_PREFIX .. HomeLocker.get_token(second))
    Commands.console({ "tidy" }, AS)
    assert_eq(drops.n, 0, "a suit that can't go home is not taken out")
    assert_eq(second.Container, b, "and stays where it is")
    all = table.concat(AS.logs, "\n")
    assert_contains(all, "Suit Two -> " .. OTHER_NAME .. ": stays in Locker 2 (its home, Locker 1, is full)")
    assert_contains(all, "Tidied 0 suits; 1 could not go home (run assignedsuits homes).")
    assert_true(string.find(all, "Locker 2 to Locker 2", 1, true) == nil, "never a move to where it is")
    local _, moved = HomeLocker.tidy()
    assert_eq(moved, 0, "tidy reports no suit moved")
    -- Auto-tidy on the same mix-up: no print, run after run.
    local now = 0
    HomeLocker.clock = function() return now end
    HomeLocker.schedule_tidy(AS)
    AS.logs = {}
    for _ = 1, 2 do
        now = now + HomeLocker.AUTO_TIDY_INTERVAL
        auto_tidy_hook(hook, "think")()
    end
    assert_eq(#AS.logs, 0, "auto-tidy prints nothing when nothing moved")
    assert_eq(drops.n, 0)

    HomeLocker.authoritative = false
    assert_contains(HomeLocker.tidy()[1], "only works on the server")
    assert_contains(Commands.USAGE, "| tidy |")
end)

test("tidy plans to a fixed point: a suit whose home won't empty blocks the suit waiting for its locker", function()
    -- P (home A) sits in B; Q (home C) sits in A; C is a one-slot home shared with R, which is in it. Q can't go,
    -- so A never empties, so P can't go either: nothing is taken out.
    local a = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Mid"), 1)
    local b = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Mid"), 1)
    local c = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Aft"), 1)
    a.ID, b.ID, c.ID = 10, 20, 30
    local AS = home_world({ a, b, c }, { home_bot() })
    local drops = { n = 0 }
    local p = movable(home_suit("Suit P", BOT_NAME), drops)
    local q = movable(home_suit("Suit Q", OTHER_NAME), drops)
    local r = movable(home_suit("Suit R", "Avril"), drops)
    _G.Item.ItemList = { p, q, r }
    HomeLocker.set_home(p, a)
    HomeLocker.set_home(q, c)
    HomeLocker.set_home(r, c)
    place(p, b)
    place(q, a)
    place(r, c)
    Commands.console({ "tidy" }, AS)
    assert_eq(drops.n, 0, "no suit is taken out")
    assert_eq(p.Container, b)
    assert_eq(q.Container, a)
    local all = table.concat(AS.logs, "\n")
    assert_contains(all, "Suit P -> " .. BOT_NAME .. ": stays in Locker 2 (its home, Locker 1, is full)")
    assert_contains(all, "Suit Q -> " .. OTHER_NAME .. ": stays in Locker 1 (its home, Locker 3, is full)")
    assert_contains(all, "Tidied 0 suits; 2 could not go home")
end)

-- A five-slot legacy home (D) of two assigned suits, a one-slot home (E) of an assigned suit that also kept the home
-- of a since-unassigned suit, a claim-free locker (F), and a locker on another sub with no homes (Far).
local function mixed_world()
    local d = slotted(make_locker("Diving Suit Locker", LEGACY_LOCKER_TAGS, "Cargo"), 5)
    local e = slotted(make_locker("Diving Suit Locker", SUIT_LOCKER_TAGS, "Airlock"), 1)
    local f = slotted(make_locker("Spare Locker", SUIT_LOCKER_TAGS, "Engine"), 1)
    local far = slotted(make_locker("Far Locker", SUIT_LOCKER_TAGS, "Shuttle"), 1)
    far.Submarine = make_sub("Shuttle")
    far.ID, d.ID, e.ID, f.ID = 20, 30, 40, 50
    local AS, hook = home_world({ far, d, e, f }, { home_bot() })
    local w = { AS = AS, hook = hook, d = d, e = e, f = f, far = far, drops = { n = 0 } }
    w.one = movable(home_suit("Suit One", BOT_NAME), w.drops)
    w.two = movable(home_suit("Suit Two", OTHER_NAME), w.drops)
    w.old = movable(home_suit("Old Suit", "Avril"), w.drops)
    w.three = movable(home_suit("Suit Three", "Avril"), w.drops)
    w.spares = {}
    for i = 1, 4 do w.spares[i] = movable(home_suit("Spare " .. i), w.drops) end
    _G.Item.ItemList = { w.one, w.two, w.old, w.three, w.spares[1], w.spares[2], w.spares[3], w.spares[4] }
    HomeLocker.set_home(w.one, d)
    HomeLocker.set_home(w.two, d)
    HomeLocker.set_home(w.old, e)
    HomeLocker.set_home(w.three, e)
    Ownership.clear_suit_owner(w.old) -- unassigned since, but it kept its home tags
    w.one.ParentInventory = { Owner = "a character" } -- worn: away from D
    place(w.two, d)
    for i = 1, 3 do place(w.spares[i], d) end -- D: Two and three spares, one slot free for One
    place(w.three, e)
    place(w.old, f) -- the stale-home suit sits outside its old home
    return w
end

test("homes: five-slot home, the held-slots rule, the claim rule, and only lockers on a home's sub", function()
    local w = mixed_world()
    Commands.console({ "homes" }, w.AS)
    local all = table.concat(w.AS.logs, "\n")
    assert_contains(all, "Locker 1: Diving Suit Locker (Cargo), 5 slots\n")
    assert_contains(all, "Locker 2: Diving Suit Locker (Airlock), 1 slot\n")
    assert_contains(all, "Locker 3: Spare Locker (Engine), 1 slot\n", "a claim-free locker on a home's sub is listed")
    assert_true(string.find(all, "Far Locker", 1, true) == nil, "a locker on a sub with no home is not listed")
    assert_true(string.find(all, "PROBLEM", 1, true) == nil, "two assigned suits in five slots are no problem")
    assert_contains(all, "holds now: Spare 1 -> unassigned\n", "spares in a free slot's presence stay unmarked")
    assert_contains(all, "holds now: Old Suit -> unassigned\n", "no claim: no 'its home is' mark")
    assert_contains(all, "No mix-ups found.")

    -- A fourth spare fills D's last slot, which One needs: the lowest-ID spare is in the way, the others aren't.
    w.AS.logs = {}
    place(w.spares[4], w.d)
    Commands.console({ "homes" }, w.AS)
    all = table.concat(w.AS.logs, "\n")
    assert_contains(all, "holds now: Spare 1 -> unassigned  <-- in the way: this locker's own suits need the slot")
    assert_contains(all, "holds now: Spare 2 -> unassigned\n")
    assert_contains(all, "1 things to sort out")

    -- The stale-home suit in its old home, which Three (away) needs: marked like any no-claim suit.
    w.AS.logs = {}
    place(w.spares[4], nil)
    w.three.ParentInventory, w.three.Container = { Owner = "a character" }, nil
    place(w.old, w.e)
    Commands.console({ "homes" }, w.AS)
    all = table.concat(w.AS.logs, "\n")
    assert_contains(all, "holds now: Old Suit -> unassigned  <-- in the way: this locker's own suits need the slot")
    assert_contains(all, "1 things to sort out")
end)

test("tidy: spares in a multi-slot home's free slots stay; only the excess, and a stale-home suit in the way, go",
    function()
    local w = mixed_world()
    Commands.console({ "tidy" }, w.AS)
    assert_contains(w.AS.logs[1], "Nothing to tidy", "one free slot for one suit away: the spares stay")
    assert_eq(w.old.Container, w.f, "an unassigned suit outside its old home is left alone")

    w.AS.logs = {}
    place(w.spares[4], w.d)
    Commands.console({ "tidy" }, w.AS)
    assert_nil(w.spares[1].Container, "the lowest-ID spare leaves D ...")
    assert_eq(w.drops.n, 1, "... and only it")
    assert_eq(w.spares[2].Container, w.d)
    assert_eq(w.spares[4].Container, w.d)
    assert_contains(table.concat(w.AS.logs, "\n"), "Spare 1 -> unassigned: Locker 1 to the floor")

    -- The stale-home suit in its old one-slot home while Three, its owner now, is away: evicted to F.
    w.AS.logs = {}
    w.three.ParentInventory, w.three.Container = { Owner = "a character" }, nil
    place(w.old, w.e)
    Commands.console({ "tidy" }, w.AS)
    assert_eq(w.old.Container, w.f)
    local all = table.concat(w.AS.logs, "\n")
    assert_contains(all, "Old Suit -> unassigned: Locker 2 to Locker 3")
    assert_contains(all, "Tidied 1 suit.")
end)

test("tidy never moves a suit between subs; an eviction picks a claim-free locker on the same sub only", function()
    local other_sub = make_sub("Shuttle")
    local home = slotted(make_locker("Home", SUIT_LOCKER_TAGS, "Mid"), 1)
    local home2 = slotted(make_locker("Home Two", SUIT_LOCKER_TAGS, "Mid"), 1)
    local over_there = slotted(make_locker("Free", SUIT_LOCKER_TAGS, "Shuttle bay"), 1)
    local far_home = slotted(make_locker("Far Home", SUIT_LOCKER_TAGS, "Shuttle bay"), 1)
    local lone = slotted(make_locker("Lone", SUIT_LOCKER_TAGS, "Wreck"), 1)
    over_there.Submarine, far_home.Submarine = other_sub, other_sub
    lone.Submarine = make_sub("Wreck")
    lone.ID, home.ID, home2.ID, over_there.ID, far_home.ID = 10, 20, 25, 30, 40
    local containers = { lone, home, home2, over_there, far_home }
    local AS = home_world(containers, { home_bot() })
    local drops = { n = 0 }
    local worn = movable(home_suit("Worn", BOT_NAME), drops)
    local far_suit = movable(home_suit("Far Suit", "Avril"), drops)
    local loose_other = movable(home_suit("Loose Other", OTHER_NAME), drops)
    local loose_nil = movable(home_suit("Loose Nil", OTHER_NAME), drops)
    local spare = movable(home_suit("Spare"), drops)
    _G.Item.ItemList = { worn, far_suit, loose_other, loose_nil, spare }
    HomeLocker.set_home(worn, home)
    HomeLocker.set_home(far_suit, far_home)
    HomeLocker.set_home(loose_other, home2)
    HomeLocker.set_home(loose_nil, home2)
    worn.ParentInventory = { Owner = "a character" }
    far_suit.ParentInventory = { Owner = "another character" }
    loose_other.Submarine = other_sub -- loose, on another sub than its home
    loose_nil.Submarine = nil -- loose, outside any sub
    place(spare, home)
    Commands.console({ "tidy" }, AS)
    assert_nil(spare.Container, "the claim-free locker is on another sub, so the spare is dropped where it is")
    assert_nil(loose_other.Container, "a claimed suit on another sub stays put")
    assert_nil(loose_nil.Container, "a claimed suit with no sub stays put")
    assert_eq(drops.n, 1)
    local tidy_lines = table.concat(AS.logs, "\n")
    assert_contains(tidy_lines, "Spare -> unassigned: Locker 1 to the floor")
    assert_contains(tidy_lines, "Tidied 1 suit.")
    -- homes numbers the lockers the same way (Lone, on a sub with no home, is not listed by either).
    AS.logs = {}
    Commands.console({ "homes" }, AS)
    local report = table.concat(AS.logs, "\n")
    assert_contains(report, "Locker 1: Home (Mid), 1 slot")
    assert_contains(report, "Locker 3: Free (Shuttle bay), 1 slot")
    assert_true(string.find(report, "Lone", 1, true) == nil)

    -- A claim-free locker on the home's own sub takes the evicted spare.
    local spare_locker = slotted(make_locker("Spare Locker", SUIT_LOCKER_TAGS, "Aft"), 1)
    spare_locker.ID = 50
    containers[#containers + 1] = spare_locker
    place(spare, home)
    AS.logs = {}
    Commands.console({ "tidy" }, AS)
    assert_eq(spare.Container, spare_locker)
    assert_contains(table.concat(AS.logs, "\n"), "Spare -> unassigned: Locker 1 to Locker 5")
end)

test("tidy: a failed put never strands the other suits; the suit goes back, or its line says it is on the floor",
    function()
    local a = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Mid"), 1)
    local b = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Mid"), 1)
    local c = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Aft"), 1)
    local d = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Aft"), 1)
    a.ID, b.ID, c.ID, d.ID = 10, 20, 30, 40
    local AS = home_world({ a, b, c, d }, { home_bot() })
    local drops = { n = 0 }
    local first = movable(home_suit("Suit One", BOT_NAME), drops)
    local second = movable(home_suit("Suit Two", OTHER_NAME), drops)
    _G.Item.ItemList = { first, second }
    HomeLocker.set_home(first, a)
    HomeLocker.set_home(second, b)
    place(first, c)
    place(second, d)
    local function throws_for(locker, item)
        local real = locker.OwnInventory.TryPutItem
        locker.OwnInventory.TryPutItem = function(put_item, user)
            if put_item == item then error("put exploded") end
            return real(put_item, user)
        end
    end
    throws_for(b, second)
    Commands.console({ "tidy" }, AS)
    assert_eq(first.Container, a, "the first suit still goes home")
    assert_eq(second.Container, d, "the second is back in the locker it came from")
    local all = table.concat(AS.logs, "\n")
    assert_contains(all, "Suit One -> " .. BOT_NAME .. ": Locker 3 to its home, Locker 1")
    assert_contains(all, "Suit Two -> " .. OTHER_NAME .. ": could not go to its home, Locker 2 (")
    assert_contains(all, "put exploded")
    assert_contains(all, "; put back in Locker 4")
    assert_contains(all, "Tidied 1 suit.")

    -- When it can't go back either, it stays on the floor and its line says so.
    AS.logs = {}
    place(first, c)
    throws_for(d, second)
    local lines, moved = HomeLocker.tidy()
    all = table.concat(lines, "\n")
    assert_eq(first.Container, a)
    assert_nil(second.Container)
    assert_contains(all, "Suit One -> " .. BOT_NAME .. ": Locker 3 to its home, Locker 1")
    assert_contains(all, "Suit Two -> " .. OTHER_NAME .. ": could not go to its home, Locker 2 (")
    assert_contains(all, "; left on the floor (it did not go back in Locker 4)")
    assert_contains(all, "Tidied 1 suit; 1 left on the floor.")
    assert_eq(moved, 2, "both suits changed place")
end)

test("tidy: a claimed suit in a locker on another sub stays, says so and counts; loose ones there stay silent",
    function()
    local h = slotted(make_locker("Home", SUIT_LOCKER_TAGS, "Mid"), 1)
    local o = slotted(make_locker("Outpost", SUIT_LOCKER_TAGS, "Outpost"), 1)
    o.Submarine = make_sub("Outpost")
    h.ID, o.ID = 10, 20
    local AS, hook = home_world({ h, o }, { home_bot() })
    local drops = { n = 0 }
    local x = movable(home_suit("Suit X", BOT_NAME), drops)
    local y = movable(home_suit("Suit Y", OTHER_NAME), drops)
    _G.Item.ItemList = { x, y }
    HomeLocker.set_home(x, h)
    HomeLocker.set_home(y, o) -- O is listed: it is Y's home
    y.ParentInventory = { Owner = "a character" }
    place(x, o)
    Commands.console({ "homes" }, AS)
    assert_contains(table.concat(AS.logs, "\n"), "<-- its home is Locker 1")
    AS.logs = {}
    Commands.console({ "tidy" }, AS)
    local all = table.concat(AS.logs, "\n")
    assert_eq(drops.n, 0, "nothing crosses subs")
    assert_eq(x.Container, o)
    assert_contains(all, "Suit X -> " .. BOT_NAME .. ": stays in Locker 2 (its home, Locker 1, is on another sub)")
    assert_contains(all, "Tidied 0 suits; 1 could not go home (run assignedsuits homes).")
    local _, moved = HomeLocker.tidy()
    assert_eq(moved, 0)
    -- Auto-tidy prints nothing for it.
    local now = 0
    HomeLocker.clock = function() return now end
    HomeLocker.schedule_tidy(AS)
    AS.logs = {}
    now = HomeLocker.AUTO_TIDY_INTERVAL
    auto_tidy_hook(hook, "think")()
    assert_eq(#AS.logs, 0, "auto-tidy prints only moves")
    -- Loose on another sub, or on none: no line, as before.
    place(x, nil)
    x.Submarine = o.Submarine
    assert_contains(HomeLocker.tidy()[1], "Nothing to tidy")
    x.Submarine = nil
    assert_contains(HomeLocker.tidy()[1], "Nothing to tidy")
end)

test("tidy: an eviction frees a one-slot home for its loose suit in the same run", function()
    local a = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Mid"), 1)
    local d = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Aft"), 1)
    a.ID, d.ID = 10, 40
    local AS = home_world({ a, d }, { home_bot() })
    local drops = { n = 0 }
    local one = movable(home_suit("Suit One", BOT_NAME), drops)
    local spare = movable(home_suit("Spare"), drops)
    _G.Item.ItemList = { one, spare }
    HomeLocker.set_home(one, a)
    place(spare, a)
    Commands.console({ "tidy" }, AS)
    assert_eq(one.Container, a, "the loose suit goes home into the slot the spare left")
    assert_eq(spare.Container, d, "the spare goes to the claim-free locker")
    assert_contains(table.concat(AS.logs, "\n"), "Tidied 2 suits.")
end)

test("tidy: a spare is in the way of a home whose suit sits in another locker, and both move", function()
    local h = slotted(make_locker("Home", SUIT_LOCKER_TAGS, "Mid"), 1)
    local f = slotted(make_locker("Free", SUIT_LOCKER_TAGS, "Aft"), 1)
    h.ID, f.ID = 10, 20
    local AS = home_world({ h, f }, { home_bot() })
    local drops = { n = 0 }
    local x = movable(home_suit("Suit X", BOT_NAME), drops)
    local spare = movable(home_suit("Spare"), drops)
    _G.Item.ItemList = { x, spare }
    HomeLocker.set_home(x, h)
    place(x, f)
    place(spare, h)
    Commands.console({ "tidy" }, AS)
    assert_eq(x.Container, h)
    assert_eq(spare.Container, f)
    assert_contains(table.concat(AS.logs, "\n"), "Tidied 2 suits.")
end)

test("tidy: a Drop that throws leaves that suit where it is, with one line and no other move or claim", function()
    local a = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Mid"), 1)
    local b = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Mid"), 1)
    local c = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Aft"), 1)
    local f = slotted(make_locker("Locker", SUIT_LOCKER_TAGS, "Aft"), 1)
    a.ID, b.ID, c.ID, f.ID = 10, 20, 30, 40
    local AS = home_world({ a, b, c, f }, { home_bot() })
    local drops = { n = 0 }
    local x = movable(home_suit("Suit X", BOT_NAME), drops)
    local worn = movable(home_suit("Worn", OTHER_NAME), drops)
    local spare = movable(home_suit("Spare"), drops)
    _G.Item.ItemList = { x, worn, spare }
    HomeLocker.set_home(x, a)
    HomeLocker.set_home(worn, c)
    worn.ParentInventory = { Owner = "a character" }
    place(x, b) -- X belongs in the empty A
    place(spare, c) -- the spare is in Worn's home
    x.Drop = function() error("drop exploded") end
    spare.Drop = function() error("drop exploded") end
    Commands.console({ "tidy" }, AS)
    assert_eq(x.Container, b, "X stays in B")
    assert_eq(spare.Container, c, "the spare stays in C")
    local all = table.concat(AS.logs, "\n")
    assert_contains(all, "Suit X -> " .. BOT_NAME .. ": could not take it out of Locker 2 (")
    assert_contains(all, "Spare -> unassigned: could not take it out of Locker 3 (")
    assert_true(string.find(all, "is full", 1, true) == nil, "no 'its home is full' line for a failed drop")
    assert_true(string.find(all, "Locker 3 to", 1, true) == nil, "no eviction of a suit still in its locker")
    assert_contains(all, "Tidied 0 suits.")
end)

test("status: disabling home lockers also marks HomeLockerAutoTidy OFF", function()
    local AS = home_world({}, { home_bot() })
    assert_eq(AS.patches["HomeLockerAutoTidy"], "on")
    HomeLocker.disable(AS, "HomeLockerContainer", "boom")
    assert_contains(AS.patches["HomeLockerAutoTidy"], "OFF: disabled after an error in HomeLockerContainer")
end)

test("auto-tidy: an F8 dismiss schedules it, it runs each interval for the window, a suit-up cancels it", function()
    -- F8 wiring: dismiss schedules, issue cancels; a HomeLocker that throws never breaks F8.
    local bots = { make_order_bot("A") }
    local AS = suitup_world(bots, nil)
    local calls = {}
    AS.HomeLocker = {
        schedule_tidy = function() calls[#calls + 1] = "schedule" end,
        cancel_tidy = function() calls[#calls + 1] = "cancel" end,
    }
    assert_eq(SuitUp.toggle(AS), "1 bot suiting up.")
    assert_eq(SuitUp.toggle(AS), "Suit-up dismissed for 1 bot.")
    assert_list(calls, { "cancel", "schedule" })
    AS.HomeLocker.cancel_tidy = function() error("boom") end
    assert_eq(SuitUp.toggle(AS), "1 bot suiting up.")
    assert_false(SuitUp.disabled)

    -- The schedule itself.
    local a = make_locker("Locker", SUIT_LOCKER_TAGS, "Mid")
    local b = make_locker("Locker", SUIT_LOCKER_TAGS, "Mid")
    a.ID, b.ID = 10, 20
    local world, hook = home_world({ a, b }, { home_bot() })
    local now = 100
    HomeLocker.clock = function() return now end
    local suit = home_suit("Suit One", BOT_NAME)
    suit.Submarine = MAIN_SUB
    suit.Drop = function() suit.Container, suit.ParentInventory = nil, nil end
    for _, locker in ipairs({ a, b }) do
        locker.OwnInventory.TryPutItem = function(item)
            item.Container, item.ParentInventory = locker, locker.OwnInventory
            return true
        end
    end
    _G.Item.ItemList = { suit }
    HomeLocker.set_home(suit, a)
    local function misplace() suit.Container, suit.ParentInventory = b, b.OwnInventory end
    local think
    for _, add in ipairs(hook.adds) do
        if add.id == "AssignedSuits.AutoTidy" then think = add.fn end
    end
    assert_true(think ~= nil, "the think hook is installed")
    assert_eq(world.patches["HomeLockerAutoTidy"], "on")

    misplace()
    world.Config.homeLockers = false
    HomeLocker.schedule_tidy(world)
    assert_false(HomeLocker.tidy_pending(), "nothing is scheduled while the setting is off")
    world.Config.homeLockers = true
    think()
    assert_eq(suit.Container, b, "nothing happens unless a dismiss scheduled it")
    HomeLocker.schedule_tidy(world)
    now = 100 + HomeLocker.AUTO_TIDY_INTERVAL - 1
    think()
    assert_eq(suit.Container, b, "not before the interval")
    now = 100 + HomeLocker.AUTO_TIDY_INTERVAL
    world.logs = {}
    think()
    assert_eq(suit.Container, a, "tidied at the interval")
    assert_contains(world.logs[1], "auto-tidy: Suit One")
    world.logs = {}
    think()
    now = now + HomeLocker.AUTO_TIDY_INTERVAL
    think()
    assert_eq(#world.logs, 0, "a run that moves nothing prints nothing")

    misplace()
    HomeLocker.cancel_tidy()
    now = now + HomeLocker.AUTO_TIDY_INTERVAL
    think()
    assert_eq(suit.Container, b, "cancelled by a new suit-up")

    HomeLocker.schedule_tidy(world)
    now = now + HomeLocker.AUTO_TIDY_WINDOW
    think()
    assert_eq(suit.Container, a, "the last run at the end of the window")
    assert_false(HomeLocker.tidy_pending(), "then it stops")

    -- Turning the setting off ends a pending tidy at its next tick, without a run.
    misplace()
    HomeLocker.schedule_tidy(world)
    world.Config.homeLockers = false
    now = now + HomeLocker.AUTO_TIDY_INTERVAL
    think()
    assert_eq(suit.Container, b, "nothing moved with the setting off")
    assert_false(HomeLocker.tidy_pending(), "and nothing is pending")
    world.Config.homeLockers = true

    -- A round end cancels a pending tidy.
    HomeLocker.schedule_tidy(world)
    assert_true(HomeLocker.tidy_pending())
    local round_end = nil
    for _, add in ipairs(hook.adds) do
        if add.id == "AssignedSuits.AutoTidyRoundEnd" then round_end = add end
    end
    assert_eq(round_end.event, "roundEnd")
    round_end.fn()
    assert_false(HomeLocker.tidy_pending(), "cancelled at round end")

    -- An error stops only the automatic tidy, until the next install: its status says OFF, and a second dismiss
    -- schedules nothing.
    HomeLocker.schedule_tidy(world)
    local real_tidy = HomeLocker.tidy
    HomeLocker.tidy = function() error("tidy exploded") end
    now = now + HomeLocker.AUTO_TIDY_INTERVAL
    think()
    HomeLocker.tidy = real_tidy
    assert_false(HomeLocker.tidy_pending())
    assert_false(HomeLocker.disabled)
    assert_eq(world.patches["HomeLockers"], "on")
    assert_contains(world.patches["HomeLockerAutoTidy"], "OFF: ")
    assert_contains(world.patches["HomeLockerAutoTidy"], "tidy exploded")
    assert_contains(world.once[#world.once], "AutoTidy: ")
    HomeLocker.schedule_tidy(world)
    assert_false(HomeLocker.tidy_pending(), "a second dismiss after the error schedules nothing")
    now = now + HomeLocker.AUTO_TIDY_INTERVAL
    think()
    assert_eq(suit.Container, b, "and tidy does not run")
    HomeLocker.install(world, true)
    assert_eq(world.patches["HomeLockerAutoTidy"], "on", "the next install switches it back on")
    HomeLocker.schedule_tidy(world)
    assert_true(HomeLocker.tidy_pending())
    HomeLocker.clock = os.clock
end)

test("auto-tidy: a failed hook install shows FAILED, logs it, and leaves the rest of home lockers on", function()
    local AS = make_env({}, {})
    AS.Config.homeLockers = true
    clr_property(_G.Item, "ContainerItems", function() return {} end)
    _G.Hook = make_hook()
    local add = _G.Hook.Add
    _G.Hook.Add = function(event, id, fn)
        if id == "AssignedSuits.AutoTidy" then error("no think") end
        return add(event, id, fn)
    end
    HomeLocker.install(AS, true)
    assert_contains(AS.patches["HomeLockerAutoTidy"], "FAILED: ")
    assert_contains(AS.patches["HomeLockerAutoTidy"], "no think")
    assert_contains(AS.logs[#AS.logs], "automatic tidy is off")
    assert_eq(AS.patches["HomeLockers"], "on")
    assert_eq(AS.patches["HomeLockerReserve"], "on")
    assert_false(HomeLocker.disabled)
    HomeLocker.schedule_tidy(AS)
    assert_false(HomeLocker.tidy_pending(), "nothing is scheduled without its hook")
end)

test("console: homes and tidy say when home lockers are not loaded, or when the run fails", function()
    local AS = make_env({}, {})
    AS.HomeLocker = nil
    Commands.console({ "homes" }, AS)
    Commands.console({ "tidy" }, AS)
    assert_eq(AS.logs[1], "Home lockers are not loaded.")
    assert_eq(AS.logs[2], "Home lockers are not loaded.")
    AS.HomeLocker = {
        tidy = function() error("tidy broke") end,
        report = function() error("report broke") end,
    }
    Commands.console({ "tidy" }, AS)
    assert_contains(AS.logs[3], "Could not run assignedsuits tidy: ")
    assert_contains(AS.logs[3], "tidy broke")
    Commands.console({ "homes" }, AS)
    assert_contains(AS.logs[4], "Could not run assignedsuits homes: ")
    assert_contains(AS.logs[4], "report broke")
end)

test("console: assignedsuits homelockers on|off saves the config; anything else only reports it", function()
    local AS = make_env({}, {})
    local saves = 0
    AS.save_config = function() saves = saves + 1 end
    assert_false(AS.Config.homeLockers, "off by default")
    Commands.console({ "homelockers", "on" }, AS)
    assert_true(AS.Config.homeLockers)
    assert_eq(saves, 1)
    assert_contains(AS.logs[#AS.logs], "server's config decides")
    Commands.console({ "homelockers", "maybe" }, AS)
    assert_true(AS.Config.homeLockers)
    assert_eq(saves, 1)
    Commands.console({ "homelockers", "off" }, AS)
    assert_false(AS.Config.homeLockers)
    assert_eq(saves, 2)
    assert_contains(Commands.USAGE, "homelockers <on|off>")

    -- indoorsuits: the same for dismissIndoorSuits (on unless the config says false).
    AS.logs = {}
    Commands.console({ "indoorsuits" }, AS)
    assert_eq(AS.logs[1], "dismissIndoorSuits = true (usage: assignedsuits indoorsuits on|off)")
    Commands.console({ "indoorsuits", "off" }, AS)
    assert_false(AS.Config.dismissIndoorSuits)
    assert_eq(saves, 3)
    assert_eq(AS.logs[2], "dismissIndoorSuits = false (saved). In multiplayer the server's config decides.")
    Commands.console({ "status" }, AS)
    assert_contains(AS.logs[3], " | dismissIndoorSuits=false")
    Commands.console({ "indoorsuits", "ON" }, AS)
    assert_true(AS.Config.dismissIndoorSuits)
    assert_eq(saves, 4)
    assert_contains(Commands.USAGE, "indoorsuits <on|off>")
end)

test("homes are recorded while the setting is off and used once it's on (assign in A, player moves to C)", function()
    local a = make_locker("Locker A")
    local c = make_locker("Locker C", LEGACY_LOCKER_TAGS)
    local actor = home_bot()
    local AS, hook = home_world({ a, c }, { actor })
    AS.Config.homeLockers = false
    local suit = home_suit("suit")
    suit.Container = a
    assert_true((Net.assign_suit(suit, BOT_NAME, AS)))
    assert_eq(HomeLocker.find_home(suit), a)
    put_hook(hook)(c.OwnInventory, suit, make_player("Player"), 0, false)
    assert_eq(HomeLocker.find_home(suit), c, "the player's move is recorded with the setting off")
    assert_eq(#run_find(hook, actor, suit, nil), 0, "setting off: vanilla's choice")
    AS.Config.homeLockers = true
    local writes, values = run_find(hook, actor, suit, nil)
    assert_eq(#writes, 2)
    assert_eq(values.suitableContainer, c, "the bot uses C, not the stale A")
end)

test("FindSuitableContainer override mirrors vanilla's container filters (FindItem and the priority function)",
    function()
    local home = make_locker("Home")
    local _, hook = home_world({ home })
    local bot = home_bot()
    local suit = home_suit("suit", BOT_NAME)
    HomeLocker.set_home(suit, home)
    local function picks(label)
        local writes, values = run_find(hook, bot, suit, nil)
        assert_false(HomeLocker.disabled, label .. ": no error")
        return #writes == 2 and values.suitableContainer == home
    end
    local function vanilla(label, set, reset)
        set()
        assert_false(picks(label), label .. " must leave vanilla's choice")
        reset()
        assert_true(picks(label .. " (reset)"), label .. ": accepted again after reset")
    end
    assert_true(picks("control"), "a valid home is accepted")

    -- Character.FindItem filters.
    vanilla("not interactable", function() home.interactable = false end, function() home.interactable = true end)
    vanilla("no submarine", function() home.Submarine = nil end, function() home.Submarine = MAIN_SUB end)
    vanilla("not allowed on that sub", function() bot.allowed_on_sub = false end,
        function() bot.allowed_on_sub = true end)
    vanilla("no hull", function() home.CurrentHull = nil end,
        function() home.CurrentHull = { DisplayName = "Airlock" } end)
    vanilla("broken (Condition 0)", function() home.Condition = 0 end, function() home.Condition = 100 end)
    local other_sub = make_sub("Wreck")
    vanilla("on a sub not connected to the suit's", function() home.Submarine = other_sub end,
        function() home.Submarine = MAIN_SUB end)
    MAIN_SUB.linked[other_sub] = true
    home.Submarine = other_sub
    assert_true(picks("connected sub"), "a home on a connected sub is fine")
    MAIN_SUB.linked[other_sub] = nil
    home.Submarine = MAIN_SUB
    suit.Submarine = nil
    assert_true(picks("suit not on a sub"), "the bot's sub is searched when the suit has none")
    bot.Submarine = make_sub("Elsewhere")
    assert_false(picks("bot elsewhere"), "the bot's sub decides when the suit has none")
    bot.Submarine = nil
    assert_true(picks("no search sub"), "with no sub to search, any sub the bot may use is fine")
    home.Submarine = nil
    assert_false(picks("home on no sub"), "an item on no submarine is never picked")
    home.Submarine = MAIN_SUB
    bot.Submarine = MAIN_SUB
    suit.Submarine = MAIN_SUB
    vanilla("taken by someone else", function() bot.taken[home] = true end, function() bot.taken[home] = nil end)
    local crate = make_locker("Crate", CABINET_TAGS)
    vanilla("inside a container that isn't interactable", function()
        home.RootContainer = crate
        crate.interactable = false
    end, function() crate.interactable = true end)
    vanilla("not interactable inside an interactable container", function() home.interactable = false end,
        function() home.interactable = true end)
    home.RootContainer = nil
    local carrier = home_bot()
    carrier.WorldPosition = { X = 0, Y = 0 }
    home.root_owner = carrier
    assert_true(picks("carried"), "a character root owner isn't checked for interactability")
    home.root_owner = nil

    -- The priority function.
    local item_container = home.OwnInventory.Container
    vanilla("no ItemContainer", function() home.OwnInventory.Container = nil end, function()
        home.OwnInventory.Container = item_container
    end)
    vanilla("in a fabricator", function() home.Components = { { Name = "ItemContainer" }, { Name = "Fabricator" } } end,
        function() home.Components = { { Name = "ItemContainer" } } end)
    vanilla("root container is a deconstructor", function()
        home.RootContainer = crate
        crate.Components = { { Name = "Deconstructor" } }
    end, function() home.RootContainer = nil end)
    vanilla("ShouldBeContained false", function() home.should = false end, function() home.should = true end)
    suit.preferred = false
    home.restricted = true
    assert_true(picks("restrictions defined"), "defined containable restrictions accept the container outright")
    home.restricted = false
    assert_false(picks("not preferred"), "preferences defined, not preferred, no fallback tag")
    home.AddTag("locker")
    assert_true(picks("fallback locker"), "a fallback locker (Tags.FallbackLocker = locker) is accepted")
    home.RemoveTag("locker")
    suit.preferences_defined = false
    assert_true(picks("no preferences"), "a suit with no preferences takes any container that should hold it")
end)

test("an inventoryPutItem error switches off home lockers only", function()
    local a = make_locker("A")
    local AS, hook = home_world({ a })
    SuitUp.install(AS, true)
    local suit = home_suit("suit", BOT_NAME)
    clr_property(_G.Item, "ContainerItems", function() error("ContainerItems failed") end)
    assert_nil(put_hook(hook)(a.OwnInventory, suit, make_player("Player"), 0, false), "never cancels the put")
    assert_true(HomeLocker.disabled)
    assert_contains(AS.patches["HomeLockers"], "OFF: disabled after an error in HomeLockerPutItem")
    assert_contains(AS.patches["HomeLockerContainer"], "OFF")
    assert_contains(AS.patches["HomeLockerReserve"], "OFF")
    assert_eq(#AS.once, 1)
    assert_false(AI.disabled)
    assert_false(SuitUp.disabled)
    assert_eq(AS.patches["SuitUp"], "on")
end)

test("a failed inventoryPutItem hook switches home lockers off, override included", function()
    local home = make_locker("Home")
    local AS = make_env({}, {})
    AS.Config.homeLockers = true
    clr_property(_G.Item, "ContainerItems", function() return { home } end)
    _G.Hook = make_hook()
    _G.Hook.Add = function(event) error("no event " .. event) end
    HomeLocker.install(AS, true)
    assert_true(HomeLocker.disabled)
    assert_contains(AS.patches["HomeLockerPutItem"], "FAILED")
    assert_contains(AS.patches["HomeLockers"], "OFF: inventoryPutItem hook failed")
    local suit = home_suit("suit", BOT_NAME)
    HomeLocker.set_home(suit, home)
    assert_eq(#run_find(_G.Hook, home_bot(), suit, nil), 0, "the installed override stays inert")
    assert_false(AI.disabled)
    assert_false(SuitUp.disabled)
end)

test("init.lua: a HomeLocker.install error leaves home lockers off and the rest of the mod loaded", function()
    _G.SERVER = false
    _G.CLIENT = false
    _G.Game = { SaveFolder = "C:/Saves", IsSingleplayer = false, AddCommand = function() end }
    _G.File = { Exists = function() return false end, Write = function() end }
    _G.json = { serialize = function() return "{}" end }
    local real_dofile, real_print = dofile, print
    local printed = {}
    _G.dofile = function(path)
        local module = real_dofile(path)
        if string.find(path, "homelocker.lua", 1, true) then
            module.install = function() error("install exploded") end
        end
        return module
    end
    _G.print = function(text) printed[#printed + 1] = tostring(text) end
    local ok, err = pcall(function() assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT) end)
    _G.dofile, _G.print = real_dofile, real_print
    assert_true(ok, tostring(err))
    local AS = _G.AssignedSuits
    assert_true(AS.HomeLocker.disabled)
    assert_contains(AS.patches["HomeLockers"], "OFF: install failed")
    assert_false(AS.AI.disabled)
    assert_false(AS.SuitUp.disabled)
    local all = table.concat(printed, "\n")
    assert_contains(all, "home lockers are off: ")
    assert_contains(all, "loaded (v")
end)

test("home_label: nil for a removed home or a suit without one", function()
    local home = make_locker("Diving Suit Locker", SUIT_LOCKER_TAGS, "Airlock")
    home_world({ home })
    local suit = home_suit("suit", BOT_NAME)
    assert_nil(HomeLocker.home_label(suit))
    HomeLocker.set_home(suit, home)
    assert_eq(HomeLocker.home_label(suit), "Diving Suit Locker (Airlock)")
    home.Removed = true
    assert_nil(HomeLocker.home_label(suit), "a removed home isn't listed")
end)

test("override: vanilla's distance cutoff (GetDistanceFactor from the suit, 0 at v >= 10000, vertical x5 past 100)",
    function()
    local home = make_locker("Home")
    local _, hook = home_world({ home })
    local bot = home_bot()
    local suit = home_suit("suit", BOT_NAME)
    HomeLocker.set_home(suit, home)
    local function picks_at(x, y)
        home.WorldPosition = { X = x, Y = y }
        local writes = run_find(hook, bot, suit, nil)
        assert_false(HomeLocker.disabled)
        return #writes == 2
    end
    suit.WorldPosition = { X = 1000, Y = 2000 }
    assert_true(picks_at(1000 + 9999, 2000), "v = 9999")
    assert_false(picks_at(1000 + 10000, 2000), "v = 10000 is never picked")
    assert_false(picks_at(1000 - 10000, 2000), "either side")
    assert_true(picks_at(1000 + 9999, 2000 + 100), "a 100 rise costs nothing")
    assert_true(picks_at(1000 + 9494, 2000 - 101), "9494 + 5 * 101 = 9999")
    assert_false(picks_at(1000 + 9495, 2000 - 101), "9495 + 5 * 101 = 10000")
    -- The target is the root inventory owner when the home sits inside another container.
    home.WorldPosition = { X = 1000, Y = 2000 }
    local crate = make_locker("Crate", CABINET_TAGS)
    crate.WorldPosition = { X = 1000 + 20000, Y = 2000 }
    home.RootContainer = crate
    assert_false(#run_find(hook, bot, suit, nil) == 2, "measured to the root owner, not the home")
    home.RootContainer = nil
    assert_eq(#run_find(hook, bot, suit, nil), 2, "control")
end)

-- A HumanAIController whose path finder answers `unreachable` (or raises `fail`); records each FindPath call.
local function path_ai(opts)
    local calls = {}
    local ai = { is_human = opts.is_human ~= false, calls = calls }
    ai.PathSteering = {
        PathFinder = {
            FindPath = function(...)
                calls[#calls + 1] = table.pack and table.pack(...) or { n = select("#", ...), ... }
                if opts.fail then error(opts.fail) end
                return { Unreachable = opts.unreachable == true }
            end,
        },
    }
    return ai
end

local function path_world()
    local home = make_locker("Home")
    local AS, hook = home_world({ home })
    _G.LuaUserData = {
        IsTargetType = function(obj, type_name)
            if obj == nil then error("userdata is nil") end
            return type_name == "Barotrauma.HumanAIController" and obj.is_human == true
        end,
    }
    _G.Submarine = {
        GetRelativeSimPosition = function(from, to) return { relative_from = from, relative_to = to } end,
    }
    local bot = home_bot()
    local suit = home_suit("suit", BOT_NAME)
    HomeLocker.set_home(suit, home)
    return AS, hook, bot, suit, home
end

test("override: vanilla's path check; an unreachable home leaves vanilla's choice and touches nothing else", function()
    local AS, hook, bot, suit, home = path_world()
    bot.AIController = path_ai({})
    local writes, values = run_find(hook, bot, suit, nil)
    assert_eq(#writes, 2, "reachable home accepted")
    assert_eq(values.suitableContainer, home)
    local call = bot.AIController.calls[1]
    assert_eq(call[1], bot.SimPosition, "start: the bot's SimPosition")
    assert_eq(call[2].relative_from, bot)
    assert_eq(call[2].relative_to, home, "end: Submarine.GetRelativeSimPosition(character, home)")
    assert_eq(call[3], bot.Submarine, "hostSub")
    assert_eq(type(call[4]), "string")
    assert_eq(call[5], 0)
    assert_true(call[6] == nil and call[7] == nil and call[8] == nil, "the node filters are nil")
    assert_true(call[9], "checkVisibility")
    assert_eq(call[10], 0)
    assert_eq(call[13], bot.CurrentHull, "startHull")
    assert_eq(call.n, 13)

    bot.AIController = path_ai({ unreachable = true })
    local ignored = { make_locker("x") }
    writes, values = run_find(hook, bot, suit, ignored)
    assert_eq(#writes, 0, "unreachable: vanilla's result stands")
    assert_eq(#ignored, 1, "ignoredItems untouched")
    assert_eq(values.itemIndex, 0, "itemIndex untouched")
    assert_false(HomeLocker.disabled)
    assert_eq(AS.patches["HomeLockerPath"], "on")
end)

test("override: the path check runs only for a HumanAIController", function()
    local _, hook, bot, suit = path_world()
    bot.AIController = path_ai({ is_human = false, unreachable = true })
    assert_eq(#run_find(hook, bot, suit, nil), 2, "another AI controller: no path check")
    assert_eq(#bot.AIController.calls, 0)
    bot.AIController = nil
    assert_eq(#run_find(hook, bot, suit, nil), 2, "no AI controller: no path check")
    assert_false(HomeLocker.disabled)
end)

test("override: a failing path call switches off only the path check; home lockers stay on", function()
    local AS, hook, bot, suit, home = path_world()
    SuitUp.install(AS, true)
    bot.AIController = path_ai({ fail = "FindPath exploded" })
    local writes, values = run_find(hook, bot, suit, nil)
    assert_eq(#writes, 2, "the home is still used")
    assert_eq(values.suitableContainer, home)
    assert_false(HomeLocker.disabled, "home lockers stay on")
    assert_eq(AS.patches["HomeLockers"], "on")
    assert_contains(AS.patches["HomeLockerPath"], "OFF: ")
    assert_contains(AS.patches["HomeLockerPath"], "FindPath exploded")
    assert_eq(#AS.once, 1)
    assert_true(HomeLocker.path_broken)
    assert_eq(#run_find(hook, bot, suit, nil), 2)
    assert_eq(#bot.AIController.calls, 1, "the path check is skipped from then on")
    assert_false(AI.disabled)
    assert_false(SuitUp.disabled)
end)

-- A vanilla suit locker's rule (containers.xml): capacity 1 (can_put = has room), deepdiving, not deepdivinglarge.
local function suit_locker_rule(locker)
    locker.OwnInventory.CanBePut = function(item)
        return locker.can_put and item.HasTag("deepdiving") and not item.HasTag("deepdivinglarge")
    end
end

-- A mechanic's assigned suit with its home in locker A (real divingsuitlocker tags), a second suit locker B, and a
-- spare unassigned suit; Item.ItemList holds the suits (and counts how often it is read). The reserved-locker cache
-- runs on a test clock: w.tick() moves it on by one cache period.
local function reserved_world(extra_containers)
    local a = make_locker("Locker A")
    local b = make_locker("Locker B", LEGACY_LOCKER_TAGS)
    b.WorldPosition = { X = 3000, Y = 0 }
    suit_locker_rule(a)
    suit_locker_rule(b)
    local containers = { a, b }
    for _, c in ipairs(extra_containers or {}) do containers[#containers + 1] = c end
    local AS, hook = home_world(containers)
    local mechanic_suit = home_suit("mechanic's suit", BOT_NAME)
    HomeLocker.set_home(mechanic_suit, a)
    local spare = home_suit("spare")
    local world = { AS = AS, hook = hook, a = a, b = b, mechanic_suit = mechanic_suit, spare = spare,
        containers = containers, bot = home_bot(), items = { mechanic_suit, spare }, item_list_reads = 0, now = 0 }
    HomeLocker.clock = function() return world.now end
    world.tick = function() world.now = world.now + HomeLocker.RESERVE_CACHE_SECONDS end
    _G.Item.ItemList = nil
    clr_property(_G.Item, "ItemList", function()
        world.item_list_reads = world.item_list_reads + 1
        return world.items
    end)
    return world
end

-- The Before patch alone: its writes and the parameter values after it.
local function run_before(w, item, ignored)
    local ptable, writes, values = find_ptable(w.bot, item, ignored, nil)
    w.hook.patches["AssignedSuits.HomeLockerReserve"].fn(nil, ptable)
    return writes, values
end

-- One FindSuitableContainer call as Harmony runs it: the Before patch; vanilla (returning vanilla_pick) unless that
-- prevented it; then the After hook, which sees the caller's slot and the return value as they are by then.
local function run_chain(w, item, ignored, vanilla_pick)
    local before_writes, before = run_before(w, item, ignored)
    local result, slot = vanilla_pick ~= nil, vanilla_pick
    if before.PreventExecution == true then result, slot = before.ReturnValue, before.suitableContainer end
    local after, after_writes, values = find_ptable(w.bot, item, ignored, slot)
    values.OriginalReturnValue = result
    w.hook.patches["AssignedSuits.HomeLockerContainer"].fn(nil, after)
    if values.ReturnValue ~= nil then result = values.ReturnValue end
    return { before = before_writes, prevented = before.PreventExecution == true, after = after_writes,
        result = result, slot = values.suitableContainer }
end

test("reserved home: no reserved locker could take the item, so vanilla runs untouched", function()
    local w = reserved_world()
    assert_eq(#run_before(w, w.spare), 3, "control: A is free, so it is reserved and could take the spare")
    w = reserved_world()
    w.a.can_put = false
    local writes, values = run_before(w, w.spare)
    assert_eq(#writes, 0, "A is full: nothing written")
    assert_nil(values.PreventExecution, "not prevented")
    assert_nil(values.ReturnValue)
    -- Items a suit locker never takes: an oxygen tank, an exosuit (deepdivinglarge).
    w.a.can_put = true
    assert_eq(#run_before(w, home_suit("tank", nil, TANK_TAGS)), 0, "a tank: vanilla")
    assert_eq(#run_before(w, home_suit("exosuit", nil, "diving,deepdiving,deepdivinglarge,human")), 0, "an exosuit")
    -- A removed locker still in the cache could take nothing.
    w.a.Removed = true
    assert_eq(#run_before(w, w.spare), 0, "A was removed")
    assert_false(HomeLocker.disabled)
end)

test("reserved home: a multi-slot home holds one slot per suit that is away, the rest stay open", function()
    local function five_slot(w, filled)
        w.a.OwnInventory.Capacity = 5
        w.a.OwnInventory.GetItemAt = function(index) return filled[index + 1] end
    end
    local w = reserved_world()
    five_slot(w, { "x", "x" })
    assert_eq(#run_before(w, w.spare), 0, "3 free, 1 suit away: a spare may go in")
    w = reserved_world()
    five_slot(w, { "x", "x", "x", "x" })
    assert_eq(#run_before(w, w.spare), 3, "1 free, 1 suit away: held")
    w = reserved_world()
    five_slot(w, { "x", "x", "x" })
    local second = home_suit("engineer's suit", OTHER_NAME)
    Ownership.add_tag(w.a, HomeLocker.LOCKER_PREFIX .. HomeLocker.ensure_token(second))
    w.items[#w.items + 1] = second
    assert_eq(#run_before(w, w.spare), 3, "2 free, 2 suits away: held")
    w = reserved_world()
    five_slot(w, { "x", "x", "x", "x" })
    w.mechanic_suit.Container = w.a
    assert_eq(#run_before(w, w.spare), 0, "the home suit is in its locker: nothing to hold")
    assert_false(HomeLocker.disabled)
end)

test("reserved home: a reserved locker could take the item, so the next best is chosen and vanilla skipped",
    function()
    -- C would outscore B, but vanilla's ignored list (a one-shot C# collection, read once) excludes it.
    local c = make_locker("Locker C", CABINET_TAGS)
    c.restricted = true
    local w = reserved_world({ c })
    local ignored = { c }
    local writes, values = run_before(w, w.spare, clr_enumerable(ignored))
    assert_list(writes, { "suitableContainer", "ReturnValue", "PreventExecution" }, "no other parameter")
    assert_eq(values.suitableContainer, w.b, "the spare goes to B, not the mechanic's home A")
    assert_true(values.ReturnValue)
    assert_true(values.PreventExecution)
    assert_eq(values.itemIndex, 0, "itemIndex untouched")
    assert_eq(#ignored, 1, "ignoredItems untouched")
    -- Through Harmony: the caller gets (true, B); the After hook leaves a spare alone.
    local chain = run_chain(w, w.spare, { c }, w.a)
    assert_true(chain.prevented)
    assert_true(chain.result)
    assert_eq(chain.slot, w.b)
    assert_eq(#chain.after, 0)
    assert_false(HomeLocker.disabled)
end)

test("reserved home: with no other container the call returns true with an empty slot (drop or abandon)", function()
    local w = reserved_world()
    w.b.can_put = false
    local writes, values = run_before(w, w.spare)
    assert_list(writes, { "ReturnValue", "PreventExecution" }, "no parameter written")
    assert_true(values.ReturnValue)
    assert_nil(values.suitableContainer, "the caller's null slot stands")
    local chain = run_chain(w, w.spare, nil, w.a)
    assert_true(chain.prevented)
    assert_true(chain.result)
    assert_nil(chain.slot, "the unequip paths drop the spare, cleanup abandons it; A stays empty")
    assert_eq(#chain.after, 0)
    -- Another suit's home is not an alternative either.
    w.b.can_put = true
    local other_suit = home_suit("other", OTHER_NAME)
    HomeLocker.set_home(other_suit, w.b)
    w.items[#w.items + 1] = other_suit
    w.tick()
    writes = run_before(w, w.spare)
    assert_list(writes, { "ReturnValue", "PreventExecution" }, "B is reserved too")
    assert_false(HomeLocker.disabled)
end)

test("reserved home: the home's own suit is exempt and still goes home through the After hook", function()
    local w = reserved_world()
    local chain = run_chain(w, w.mechanic_suit, nil, w.b)
    assert_eq(#chain.before, 0, "A is not reserved against its own suit")
    assert_eq(chain.slot, w.a, "the After hook sends it home")
    -- With another suit's home that could take it, an assigned suit still starts no scan: vanilla runs, and the After
    -- hook sends it home.
    local other_suit = home_suit("other", OTHER_NAME)
    HomeLocker.set_home(other_suit, w.b)
    w.items[#w.items + 1] = other_suit
    w.tick()
    chain = run_chain(w, w.mechanic_suit, nil, w.b)
    assert_eq(#chain.before, 0, "an assigned suit never starts a scan")
    assert_false(chain.prevented)
    assert_eq(HomeLocker.open_scans(), 0)
    assert_eq(chain.slot, w.a)
    assert_true(chain.result)
end)

test("reserved home: an assigned suit that can't use its home gets vanilla's pick, even another suit's home",
    function()
    local function setup()
        local w = reserved_world()
        local other_suit = home_suit("other", OTHER_NAME)
        HomeLocker.set_home(other_suit, w.b)
        w.items[#w.items + 1] = other_suit
        return w
    end
    local function assert_vanilla(w, label)
        local chain = run_chain(w, w.mechanic_suit, clr_enumerable({}), w.b)
        assert_eq(#chain.before, 0, label .. ": the Before patch writes nothing")
        assert_false(chain.prevented, label .. ": vanilla runs")
        assert_eq(chain.slot, w.b, label .. ": vanilla's pick, B, stands")
        assert_true(chain.result)
        assert_false(HomeLocker.disabled)
    end
    local w = setup()
    w.a.can_put = false
    assert_vanilla(w, "home full")
    w = setup()
    Ownership.remove_tag(w.a, home_tag_of(w.mechanic_suit))
    assert_vanilla(w, "home gone")
    w = setup()
    w.a.WorldPosition = { X = HomeLocker.MAX_ITEM_DISTANCE + 1, Y = 0 }
    assert_vanilla(w, "home too far")
    -- Unchanged: an assigned suit with no home yet, and an unassigned suit, are still kept out of B.
    w = setup()
    w.a.can_put = false
    assert_true(run_chain(w, home_suit("new", "Avril"), nil, w.b).prevented, "no home yet: B stays reserved")
    assert_true(run_chain(w, w.spare, nil, w.b).prevented, "unassigned: B stays reserved")
    -- An unassigned suit that kept a home token whose locker is gone is still kept out of B.
    local stale = home_suit("stale")
    HomeLocker.ensure_token(stale)
    assert_true(HomeLocker.get_token(stale) ~= nil)
    assert_nil(HomeLocker.find_home(stale))
    assert_true(run_chain(w, stale, nil, w.b).prevented, "stale-home unassigned: B stays reserved")
end)

test("reserved home: stale tags, the setting off and untagged containers leave vanilla alone", function()
    local w = reserved_world()
    w.mechanic_suit.Removed = true
    w.tick()
    assert_eq(#run_before(w, w.spare), 0, "the home's suit was removed: A is free")
    w.mechanic_suit.Removed = false
    Ownership.clear_suit_owner(w.mechanic_suit)
    w.tick()
    assert_eq(#run_before(w, w.spare), 0, "the home's suit is unassigned: A is free")
    Ownership.set_suit_owner(w.mechanic_suit, BOT_NAME)
    w.items = { w.spare }
    w.tick()
    assert_eq(#run_before(w, w.spare), 0, "no suit carries the token: A is free")
    w.items = { w.mechanic_suit, w.spare }
    w.AS.Config.homeLockers = false
    w.tick()
    assert_eq(#run_before(w, w.spare), 0, "setting off: vanilla")
    w.AS.Config.homeLockers = true
    HomeLocker.disabled = true
    assert_eq(#run_before(w, w.spare), 0, "home lockers disabled: vanilla")
    HomeLocker.disabled = false
    assert_eq(#run_before(w, w.spare), 3, "control: reserved again")
    -- No container carries a suithome tag: Item.ItemList is never read.
    table.remove(w.containers, 1)
    w.item_list_reads = 0
    w.tick()
    assert_eq(#run_before(w, w.spare), 0)
    assert_eq(w.item_list_reads, 0, "the suit lookup runs only when a container carries a suithome tag")
end)

test("reserved home: reserved lockers are cached for a second, then a newly assigned suit counts; set_home counts at "
    .. "once", function()
    local w = reserved_world()
    w.a.can_put = false
    local other_suit = home_suit("other")
    HomeLocker.set_home(other_suit, w.b)
    w.items[#w.items + 1] = other_suit
    assert_eq(#run_before(w, w.spare), 0)
    assert_eq(w.item_list_reads, 1)
    assert_eq(#run_before(w, w.spare), 0)
    assert_eq(w.item_list_reads, 1, "cached: Item.ItemList is not read again within the second")
    Ownership.set_suit_owner(other_suit, OTHER_NAME)
    w.now = HomeLocker.RESERVE_CACHE_SECONDS / 2
    assert_eq(#run_before(w, w.spare), 0, "B's new reservation is not seen yet")
    w.now = HomeLocker.RESERVE_CACHE_SECONDS
    local writes = run_before(w, w.spare)
    assert_list(writes, { "ReturnValue", "PreventExecution" }, "after a second B is reserved (and A is full)")
    assert_eq(w.item_list_reads, 2)
    HomeLocker.drop_scans()
    HomeLocker.set_home(other_suit, w.a)
    assert_eq(#run_before(w, w.spare), 0, "set_home drops the set: B is free at once")
end)

test("reserved home: the choice follows vanilla's score (10 > 5 > 2 > 1 > 0.5) times distance, then the path",
    function()
    local restricted = make_locker("restricted", CABINET_TAGS)
    restricted.restricted = true
    restricted.pref = { false, true, false }
    local primary = make_locker("primary", CABINET_TAGS)
    primary.pref = { true, true, false }
    local secondary = make_locker("secondary", CABINET_TAGS)
    secondary.pref = { true, true, true }
    local no_prefs = make_locker("no prefs", CABINET_TAGS)
    no_prefs.pref = { false, false, false }
    local preferred_undefined = make_locker("preferred, none defined", CABINET_TAGS)
    preferred_undefined.pref = { true, false, false }
    local fallback = make_locker("fallback", "container,locker")
    fallback.pref = { false, true, false }
    local unwanted = make_locker("unwanted", CABINET_TAGS)
    unwanted.pref = { false, true, false }
    local w = reserved_world({ unwanted, fallback, no_prefs, preferred_undefined, secondary, primary, restricted })
    w.b.can_put = false
    local function pick()
        local writes, values = run_before(w, w.spare)
        assert_false(HomeLocker.disabled)
        assert_true(values.PreventExecution, "always prevented while A could take the spare")
        if #writes == 2 then return nil end
        return values.suitableContainer
    end
    assert_eq(pick(), restricted, "10: containable restrictions defined")
    restricted.can_put = false
    assert_eq(pick(), primary, "5: preferred")
    primary.can_put = false
    assert_eq(pick(), secondary, "2: secondary")
    secondary.can_put = false
    assert_eq(pick(), no_prefs, "1: no preferences defined (ties go to the earlier container)")
    no_prefs.can_put = false
    assert_eq(pick(), preferred_undefined, "1: preferred, with no preferences defined")
    preferred_undefined.can_put = false
    assert_eq(pick(), fallback, "0.5: fallback locker")
    fallback.can_put = false
    assert_nil(pick(), "a preference-defined container that isn't preferred scores 0")

    -- Distance: 5 at v = 9000 (0.5) loses to 2 nearby (2); equal scores go to the nearer one.
    primary.can_put = true
    secondary.can_put = true
    primary.WorldPosition = { X = 9000, Y = 0 }
    secondary.WorldPosition = { X = 100, Y = 0 }
    assert_eq(pick(), secondary, "score times distance factor")
    secondary.pref = { true, true, false }
    secondary.WorldPosition = { X = 8000, Y = 0 }
    assert_eq(pick(), secondary, "same score: the nearer one")

    -- An unreachable best goes to the next best.
    _G.LuaUserData = { IsTargetType = function(obj) return obj.is_human == true end }
    _G.Submarine = { GetRelativeSimPosition = function(_, to) return to end }
    w.bot.AIController = { is_human = true, PathSteering = { PathFinder = {
        FindPath = function(_, target) return { Unreachable = target == secondary } end,
    } } }
    assert_eq(pick(), primary, "the best is unreachable: the next best")
end)

test("reserved home: an error in the Before patch switches off only the reservation", function()
    local w = reserved_world()
    SuitUp.install(w.AS, true)
    clr_property(_G.Item, "ItemList", function() error("ItemList failed") end)
    local writes, values = run_before(w, w.spare)
    assert_eq(#writes, 0, "nothing written")
    assert_nil(values.PreventExecution)
    assert_contains(w.AS.patches["HomeLockerReserve"], "OFF: disabled after an error")
    assert_eq(#w.AS.once, 1)
    assert_false(HomeLocker.disabled)
    assert_eq(w.AS.patches["HomeLockers"], "on")
    assert_eq(w.AS.patches["HomeLockerContainer"], "on")
    -- It stays off, even once the error is gone; the After hook's home override keeps working.
    clr_property(_G.Item, "ItemList", function() return w.items end)
    w.tick()
    assert_eq(#run_before(w, w.spare), 0, "reservation stays off")
    local chain = run_chain(w, w.mechanic_suit, nil, w.b)
    assert_eq(chain.slot, w.a, "the home override still works")
    assert_false(AI.disabled)
    assert_false(SuitUp.disabled)
    -- The next install (a new round) switches it back on.
    HomeLocker.install(w.AS, true)
    assert_eq(w.AS.patches["HomeLockerReserve"], "on")
    assert_eq(#run_before(w, w.spare), 3, "reserving again")
end)

test("reserved home: a failed Before patch install switches off only the reservation", function()
    local AS = make_env({}, {})
    AS.Config.homeLockers = true
    local a = make_locker("Locker A")
    clr_property(_G.Item, "ContainerItems", function() return { a } end)
    _G.Hook = make_hook()
    local patch = _G.Hook.Patch
    _G.Hook.Patch = function(id, class_name, method, fn, hook_type)
        if hook_type == "Before" then error("no prefix") end
        return patch(id, class_name, method, fn, hook_type)
    end
    HomeLocker.install(AS, true)
    assert_contains(AS.patches["HomeLockerReserve"], "FAILED: ")
    assert_eq(AS.patches["HomeLockers"], "on")
    assert_eq(AS.patches["HomeLockerContainer"], "on")
    assert_eq(AS.patches["HomeLockerPutItem"], "on")
    assert_false(HomeLocker.disabled)
    assert_true(_G.Hook.patches["AssignedSuits.HomeLockerContainer"] ~= nil, "the After hook is installed")
    assert_contains(AS.logs[#AS.logs], "home locker reservation is off")

    -- The scan's think hook failing to install leaves the Before patch out too: it never runs without its scans.
    AS = make_env({}, {})
    AS.Config.homeLockers = true
    _G.Hook = make_hook()
    local add = _G.Hook.Add
    _G.Hook.Add = function(event, id, fn)
        if id == "AssignedSuits.HomeLockerScan" then error("no scan hook") end
        return add(event, id, fn)
    end
    HomeLocker.install(AS, true)
    assert_contains(AS.patches["HomeLockerReserve"], "FAILED: ")
    assert_contains(AS.patches["HomeLockerReserve"], "no scan hook")
    assert_nil(_G.Hook.patches["AssignedSuits.HomeLockerReserve"], "no Before patch without the scan hook")
    assert_eq(AS.patches["HomeLockers"], "on")
    assert_eq(AS.patches["HomeLockerAutoTidy"], "on")
end)

-- Tests: G2. the reservation's scan, spread over frames -------------------------------------------------------------

-- The world's scan think hook (one frame of it).
local function scan_think(w)
    for _, add in ipairs(w.hook.adds) do
        if add.id == "AssignedSuits.HomeLockerScan" then return add.fn() end
    end
    error("no scan think hook")
end

-- reserved_world with `count` more cabinets of mixed scores, distances and a few unreachable ones, all on the same
-- layout for the same count; B is full, so only the cabinets compete. Paths are checked (a HumanAIController).
local function crowded_world(count)
    local extra, unreachable = {}, {}
    for i = 1, count do
        local c = make_locker("Cabinet " .. i, CABINET_TAGS)
        local kind = i % 5
        if kind == 0 then
            c.restricted = true
        elseif kind == 1 then
            c.pref = { true, true, false }
        elseif kind == 2 then
            c.pref = { true, true, true }
        elseif kind == 3 then
            c.pref = { false, false, false }
        else
            c.pref = { false, true, false } -- scores 0
        end
        c.WorldPosition = { X = (i * 7919) % 9500, Y = 0 }
        if i % 7 == 0 then c.can_put = false end
        if i % 11 == 0 or i % 30 == 0 then unreachable[c] = true end -- 30, 60, 90 and 120 are the nearest 10s
        extra[#extra + 1] = c
    end
    local w = reserved_world(extra)
    w.b.can_put = false
    w.extra = extra
    w.path_checks = 0
    _G.LuaUserData = { IsTargetType = function(obj) return obj.is_human == true end }
    _G.Submarine = { GetRelativeSimPosition = function(_, to) return to end }
    w.bot.AIController = { is_human = true, PathSteering = { PathFinder = {
        FindPath = function(_, target)
            w.path_checks = w.path_checks + 1
            return { Unreachable = unreachable[target] == true }
        end,
    } } }
    return w
end

-- Calls the Before patch, with one think frame after each "still searching", until it answers; returns the answer's
-- writes and values and the number of calls.
local function search_until_done(w, item, ignored)
    for calls = 1, 1000 do
        local writes, values = run_before(w, item, ignored)
        assert_true(values.PreventExecution, "prevented while a reserved locker could take the item")
        if values.ReturnValue == true then return writes, values, calls end
        assert_false(values.ReturnValue, "still searching")
        assert_list(writes, { "ReturnValue", "PreventExecution" }, "still searching writes no slot")
        assert_nil(values.suitableContainer, "still searching leaves the out slot null")
        scan_think(w)
    end
    error("the scan never finished")
end

test("reserved scan: spread over frames, it picks what one call picks, then answers once and drops the job",
    function()
    -- One call (the clock stands still, so the first slice finishes the job).
    local w = crowded_world(120)
    local writes, values = run_before(w, w.spare)
    assert_list(writes, { "suitableContainer", "ReturnValue", "PreventExecution" })
    local one_call = values.suitableContainer
    local index_of = {}
    for i, c in ipairs(w.extra) do index_of[c] = i end
    assert_true(index_of[one_call] ~= nil, "control: a cabinet wins")
    assert_eq(HomeLocker.open_scans(), 0, "an answered job is dropped")
    assert_eq(w.path_checks, 5, "control: the four best cabinets are unreachable")
    assert_eq(one_call, w.extra[5], "control: so the fifth best wins")

    -- Over frames: no budget, so each frame's think takes one step and the Before calls none.
    w = crowded_world(120)
    HomeLocker.SCAN_BUDGET_SECONDS = 0
    local spread, calls
    writes, spread, calls = search_until_done(w, w.spare)
    assert_list(writes, { "suitableContainer", "ReturnValue", "PreventExecution" })
    assert_eq(w.extra[index_of[one_call]], spread.suitableContainer, "the same cabinet as the one call")
    assert_true(calls > 120 / HomeLocker.SCAN_CHUNK, "it took one call per step: " .. calls)
    assert_eq(HomeLocker.open_scans(), 0, "answered once, then dropped")
    assert_eq(spread.itemIndex, 0, "itemIndex untouched")
    -- The next call starts a new search.
    local _, again = run_before(w, w.spare)
    assert_false(again.ReturnValue, "a new job: still searching")
    assert_eq(HomeLocker.open_scans(), 1)
end)

test("reserved scan: still searching is false with a null slot, through Harmony and the After hook", function()
    local w = reserved_world()
    HomeLocker.SCAN_BUDGET_SECONDS = 0
    local chain = run_chain(w, w.spare, nil, w.a)
    assert_true(chain.prevented)
    assert_false(chain.result, "vanilla's own still-searching answer")
    assert_nil(chain.slot, "the caller's slot stays null (cleanup reads it even on false)")
    assert_eq(#chain.after, 0, "the After hook leaves a spare alone")
    assert_eq(HomeLocker.open_scans(), 1)
    for _ = 1, 10 do scan_think(w) end
    chain = run_chain(w, w.spare, nil, w.a)
    assert_true(chain.result)
    assert_eq(chain.slot, w.b)
    assert_eq(HomeLocker.open_scans(), 0)
end)

test("reserved scan: a winner that fills, is removed, becomes ignored or reserved gives way to the next", function()
    local changes = {
        fills = function(_, c) c.can_put = false end,
        removed = function(_, c) c.Removed = true end,
        ignored = function() end,
        reserved = function(w, c)
            local other = home_suit("other", OTHER_NAME)
            HomeLocker.set_home(other, c)
            w.items[#w.items + 1] = other
            w.tick()
        end,
    }
    for _, name in ipairs({ "fills", "removed", "ignored", "reserved" }) do
        for _, when in ipairs({ "after the list was read", "after the scan finished" }) do
            local label = name .. ", " .. when
            local c = make_locker("Locker C", CABINET_TAGS)
            c.restricted = true -- outscores B
            local w = reserved_world({ c })
            HomeLocker.SCAN_BUDGET_SECONDS = 0
            local _, first = run_before(w, w.spare)
            assert_false(first.ReturnValue, label .. ": still searching")
            scan_think(w)
            if when == "after the scan finished" then
                for _ = 1, 4 do scan_think(w) end
            end
            changes[name](w, c)
            for _ = 1, 10 do
                local ignored = name == "ignored" and clr_enumerable({ c }) or nil -- a fresh one-shot list per call
                local _, values = run_before(w, w.spare, ignored)
                if values.ReturnValue == true then
                    assert_eq(values.suitableContainer, w.b, label .. ": the next best")
                    break
                end
                scan_think(w)
            end
            assert_eq(HomeLocker.open_scans(), 0, label .. ": answered")
            assert_false(HomeLocker.reserve_off, label)
        end
    end
    -- Control: unchanged, C wins.
    local c = make_locker("Locker C", CABINET_TAGS)
    c.restricted = true
    local w = reserved_world({ c })
    HomeLocker.SCAN_BUDGET_SECONDS = 0
    local _, values = search_until_done(w, w.spare)
    assert_eq(values.suitableContainer, c)
end)

test("reserved scan: two bots share one frame budget, and each gets its turn", function()
    local extra = {}
    for i = 1, 200 do extra[i] = make_locker("Cabinet " .. i, CABINET_TAGS) end
    local w = reserved_world(extra)
    local bot2 = home_bot()
    local spare2 = home_suit("spare 2")
    local filtered = {}
    -- Each container a bot filters costs 0.1 ms of the test clock, so one step of SCAN_CHUNK costs up to `step`.
    for _, bot in ipairs({ w.bot, bot2 }) do
        filtered[bot] = 0
        bot.IsAllowedToInteractWithItemsOnSub = function()
            filtered[bot] = filtered[bot] + 1
            w.now = w.now + 0.0001
            return true
        end
    end
    local budget = HomeLocker.SCAN_BUDGET_SECONDS
    local step = HomeLocker.SCAN_CHUNK * 0.0001 + 1e-9
    -- Frame 1: bot 1 asks, then bot 2.
    local _, one = run_before(w, w.spare)
    assert_false(one.ReturnValue)
    assert_true(w.now >= budget and w.now < budget + step, "bot 1's slice fills the frame budget: " .. w.now)
    local pt, _, two = find_ptable(bot2, spare2, nil, nil)
    local t = w.now
    w.hook.patches["AssignedSuits.HomeLockerReserve"].fn(nil, pt)
    assert_false(two.ReturnValue)
    assert_eq(filtered[bot2], 0, "nothing left for bot 2 this frame")
    assert_eq(w.now, t)
    assert_eq(HomeLocker.open_scans(), 2)
    local before = filtered[w.bot] + filtered[bot2]
    scan_think(w)
    assert_eq(filtered[w.bot] + filtered[bot2] - before, HomeLocker.SCAN_CHUNK,
        "a spent frame still takes one step, for both bots together")
    -- Later frames: one budget for both bots, and the job that goes first changes each frame.
    local gained = { [w.bot] = 0, [bot2] = 0 }
    for _ = 1, 4 do
        local was = { [w.bot] = filtered[w.bot], [bot2] = filtered[bot2] }
        t = w.now
        scan_think(w)
        assert_true(w.now - t >= budget - 1e-9 and w.now - t < budget + step, "one budget per frame for both: "
            .. (w.now - t))
        for bot, n in pairs(was) do
            if filtered[bot] > n then gained[bot] = gained[bot] + 1 end
        end
    end
    assert_eq(gained[w.bot], 2, "bot 1's job goes first every other frame")
    assert_eq(gained[bot2], 2, "and so does bot 2's")
end)

test("reserved scan: one job per bot and item, each with its own answer", function()
    local w = reserved_world()
    local second, bot2 = home_suit("second spare"), home_bot()
    -- B takes the second spare only.
    w.b.OwnInventory.CanBePut = function(item) return item == second end
    HomeLocker.SCAN_BUDGET_SECONDS = 0
    local function ask(bot, item)
        local pt, _, values = find_ptable(bot, item, nil, nil)
        w.hook.patches["AssignedSuits.HomeLockerReserve"].fn(nil, pt)
        return values
    end
    ask(w.bot, w.spare)
    ask(w.bot, second)
    assert_eq(HomeLocker.open_scans(), 2, "one bot, two items")
    ask(bot2, w.spare)
    assert_eq(HomeLocker.open_scans(), 3, "two bots, one item")
    for _ = 1, 20 do scan_think(w) end
    local first = ask(w.bot, w.spare)
    assert_true(first.ReturnValue)
    assert_nil(first.suitableContainer, "nothing takes the first spare")
    assert_eq(ask(w.bot, second).suitableContainer, w.b, "the second goes to B")
    assert_eq(HomeLocker.open_scans(), 1, "the other bot's job is still there")
end)

test("reserved scan: no container is not answered from a list of ignored containers that no longer holds", function()
    local w = reserved_world()
    HomeLocker.SCAN_BUDGET_SECONDS = 0
    run_before(w, w.spare, { w.b })
    for _ = 1, 10 do scan_think(w) end
    local _, values = run_before(w, w.spare, {})
    assert_false(values.ReturnValue, "B is not ignored any more: the scan starts over instead of dropping the item")
    _, values = search_until_done(w, w.spare, {})
    assert_eq(values.suitableContainer, w.b)
    -- Only once: a list that keeps changing still gets an answer.
    run_before(w, w.spare, { w.b })
    for _ = 1, 10 do scan_think(w) end
    run_before(w, w.spare, { w.a })
    w.b.can_put = false
    for _ = 1, 10 do scan_think(w) end
    _, values = run_before(w, w.spare, {})
    assert_true(values.ReturnValue, "the second answer stands")
    assert_nil(values.suitableContainer)
end)

test("reserved scan: a container removed after it was scored gets no path check", function()
    local c = make_locker("Locker C", CABINET_TAGS)
    c.restricted = true
    local w = reserved_world({ c })
    local checked = {}
    _G.LuaUserData = { IsTargetType = function(obj) return obj.is_human == true end }
    _G.Submarine = { GetRelativeSimPosition = function(_, to) return to end }
    w.bot.AIController = { is_human = true, PathSteering = { PathFinder = {
        FindPath = function(_, target)
            checked[target] = true
            return { Unreachable = false }
        end,
    } } }
    HomeLocker.SCAN_BUDGET_SECONDS = 0
    run_before(w, w.spare)
    scan_think(w) -- reads the list
    scan_think(w) -- scores every container
    assert_nil(next(checked), "control: no path check yet")
    c.Removed = true
    local _, values = search_until_done(w, w.spare)
    assert_eq(values.suitableContainer, w.b)
    assert_nil(checked[c], "C was the best, but is gone")
    assert_true(checked[w.b], "control: B was checked")
end)

test("reserved scan: a long scan is kept for as long as the bot keeps asking", function()
    local w = crowded_world(600)
    HomeLocker.SCAN_BUDGET_SECONDS = 0
    run_before(w, w.spare)
    while w.now < HomeLocker.SCAN_IDLE_SECONDS + 2 do
        w.now = w.now + 1
        local _, values = run_before(w, w.spare)
        assert_false(values.ReturnValue, "control: still searching")
        scan_think(w)
        assert_eq(HomeLocker.open_scans(), 1, "asked about every second, so it is not abandoned")
    end
end)

test("reserved scan: jobs are dropped when abandoned, removed, out of reach of the round, or switched off", function()
    local function open(w)
        HomeLocker.SCAN_BUDGET_SECONDS = 0
        run_before(w, w.spare)
        assert_eq(HomeLocker.open_scans(), 1, "control: a job is open")
    end
    -- Nobody asks for SCAN_IDLE_SECONDS.
    local w = reserved_world()
    open(w)
    w.now = HomeLocker.SCAN_IDLE_SECONDS - 0.1
    scan_think(w)
    assert_eq(HomeLocker.open_scans(), 1, "asked recently enough")
    run_before(w, w.spare)
    w.now = w.now + HomeLocker.SCAN_IDLE_SECONDS
    scan_think(w)
    assert_eq(HomeLocker.open_scans(), 0, "abandoned")
    -- The bot or the item is removed.
    for _, case in ipairs({ { "bot", "Removed" }, { "spare", "Removed" }, { "bot", "IsDead" } }) do
        w = reserved_world()
        open(w)
        w[case[1]][case[2]] = true
        scan_think(w)
        assert_eq(HomeLocker.open_scans(), 0, case[1] .. " " .. case[2])
    end
    -- No reserved locker could take the item any more: the job goes and vanilla runs.
    w = reserved_world()
    open(w)
    w.a.can_put = false
    local writes = run_before(w, w.spare)
    assert_eq(#writes, 0, "vanilla runs")
    assert_eq(HomeLocker.open_scans(), 0, "not wanted any more")
    -- Round end, install, clear_homes.
    w = reserved_world()
    open(w)
    for _, add in ipairs(w.hook.adds) do
        if add.event == "roundEnd" and add.id == "AssignedSuits.HomeLockerScanRoundEnd" then add.fn() end
    end
    assert_eq(HomeLocker.open_scans(), 0, "round end")
    open(w)
    HomeLocker.install(w.AS, true)
    assert_eq(HomeLocker.open_scans(), 0, "install")
    w = reserved_world()
    open(w)
    HomeLocker.clear_homes()
    assert_eq(HomeLocker.open_scans(), 0, "clear_homes")
    -- The setting off, home lockers disabled, the reservation off.
    w = reserved_world()
    open(w)
    w.AS.Config.homeLockers = false
    scan_think(w)
    assert_eq(HomeLocker.open_scans(), 0, "setting off (think)")
    w.AS.Config.homeLockers = true
    open(w)
    w.AS.Config.homeLockers = false
    run_before(w, w.spare)
    assert_eq(HomeLocker.open_scans(), 0, "setting off (Before)")
    w.AS.Config.homeLockers = true
    open(w)
    HomeLocker.disable(w.AS, "test", "boom")
    assert_eq(HomeLocker.open_scans(), 0, "home lockers disabled")
    HomeLocker.disabled = false
    open(w)
    HomeLocker.reserve_off = true
    scan_think(w)
    assert_eq(HomeLocker.open_scans(), 0, "reservation off")
end)

test("reserved scan: with no job the think hook reads nothing", function()
    local w = reserved_world()
    HomeLocker.clock = function() error("clock read") end
    clr_property(_G.Item, "ContainerItems", function() error("containers read") end)
    w.AS.Config = setmetatable({}, { __index = function() error("config read") end })
    scan_think(w)
    assert_false(HomeLocker.reserve_off)
    assert_eq(w.AS.patches["HomeLockerReserve"], "on")
end)

test("reserved scan: an error in a job or the think hook switches off only the reservation", function()
    for _, where in ipairs({ "think", "Before" }) do
        local c = make_locker("Locker C", CABINET_TAGS)
        local w = reserved_world({ c })
        SuitUp.install(w.AS, true)
        HomeLocker.SCAN_BUDGET_SECONDS = 0
        run_before(w, w.spare)
        scan_think(w) -- reads the list
        c.IsInteractable = function() error("container broke") end
        local writes
        if where == "think" then
            scan_think(w)
        else
            HomeLocker.SCAN_BUDGET_SECONDS = 1
            writes = run_before(w, w.spare)
            assert_eq(#writes, 0, where .. ": nothing written")
        end
        assert_true(HomeLocker.reserve_off, where)
        assert_contains(w.AS.patches["HomeLockerReserve"], "OFF: disabled after an error")
        assert_contains(w.AS.patches["HomeLockerReserve"], "container broke")
        assert_eq(#w.AS.once, 1, where .. ": logged once")
        assert_eq(HomeLocker.open_scans(), 0, where .. ": every job dropped")
        assert_false(HomeLocker.disabled, where .. ": home lockers stay on")
        assert_eq(w.AS.patches["HomeLockers"], "on")
        assert_false(SuitUp.disabled)
        -- Vanilla runs from then on; the After hook's home override still works.
        assert_eq(#run_before(w, w.spare), 0, where .. ": vanilla")
        local chain = run_chain(w, w.mechanic_suit, nil, w.b)
        assert_eq(chain.slot, w.a, where .. ": the home override still works")
        HomeLocker.reserve_off = false
    end
end)

-- Tests: H. reset and help ---------------------------------------------------------------------------------------

local RESET_HINT = "Suits get a home again when you assign them in a locker or put them in one by hand."

-- A campaign sub for reset: ten assigned suits with homes (one worn, one carried, one whose home is a plain cabinet),
-- two assigned suits with no home, two unassigned spares, two suits unassigned since that kept their homes, and a
-- cabinet carrying a stale suithome tag that no suit has.
local function reset_world()
    local lockers = {}
    for i = 1, 6 do lockers[i] = make_locker("Locker " .. i) end
    local cabinet = make_locker("Cabinet", CABINET_TAGS)
    local stale = make_locker("Toolbox Cabinet", CABINET_TAGS)
    Ownership.add_tag(stale, HomeLocker.LOCKER_PREFIX .. "0badf00d")
    local containers = { cabinet, stale }
    for i = 1, 6 do containers[#containers + 1] = lockers[i] end
    local AS, hook = home_world(containers, { home_bot() })
    local w = { AS = AS, hook = hook, lockers = lockers, cabinet = cabinet, stale = stale, containers = containers,
        homed = {}, homeless = {}, spares = {}, kept = {}, all = {}, broadcasts = 0 }
    for i = 1, 10 do
        w.homed[i] = home_suit("Homed " .. i, "Crew " .. i)
        HomeLocker.set_home(w.homed[i], i == 10 and cabinet or lockers[(i - 1) % 6 + 1])
        place(w.homed[i], i > 2 and lockers[(i - 1) % 6 + 1] or nil)
    end
    w.homed[1].ParentInventory = { Owner = make_char({ name = "Crew 1" }) } -- worn by its owner
    w.homed[2].ParentInventory = { Owner = make_char({ name = "Crew 5", is_bot = false }) } -- carried by another
    for i = 1, 2 do
        w.homeless[i] = home_suit("Homeless " .. i, "Crew " .. (10 + i))
        w.spares[i] = home_suit("Spare " .. i)
        w.kept[i] = home_suit("Kept " .. i, "Old " .. i)
        HomeLocker.set_home(w.kept[i], lockers[i])
        Ownership.clear_suit_owner(w.kept[i])
    end
    -- Tags as a save or another tool may spell them: the game matches tags case-insensitively.
    local token = HomeLocker.get_token(w.kept[2])
    Ownership.remove_tag(w.kept[2], HomeLocker.SUIT_PREFIX .. token)
    Ownership.add_tag(w.kept[2], "SUITHOMEID:" .. string.upper(token))
    Ownership.remove_tag(stale, HomeLocker.LOCKER_PREFIX .. "0badf00d")
    Ownership.add_tag(stale, "SuitHome:0BADF00D")
    for _, list in ipairs({ w.homed, w.homeless, w.spares, w.kept }) do
        for _, suit in ipairs(list) do w.all[#w.all + 1] = suit end
    end
    _G.Item.ItemList = w.all
    w.refreshed = {}
    AS.Net = {
        broadcast_all = function(env)
            assert_eq(env, AS, "broadcast with the mod's table")
            w.broadcasts = w.broadcasts + 1
        end,
        invalidate_item_ui = function(item) w.refreshed[#w.refreshed + 1] = item end,
    }
    return w
end

local function home_tags_left(w)
    local n = 0
    for _, item in ipairs(w.containers) do
        if string.find(string.lower(item.Tags), "suithome", 1, true) then n = n + 1 end
    end
    for _, item in ipairs(w.all) do
        if string.find(string.lower(item.Tags), "suithome", 1, true) then n = n + 1 end
    end
    return n
end

local function owners_left(w)
    local n = 0
    for _, suit in ipairs(w.all) do
        if Ownership.get_suit_owner(suit) ~= nil then n = n + 1 end
    end
    return n
end

test("reset: unassigns every suit (worn and carried too) and clears every home, the cabinet's and stale ones too",
    function()
    local w = reset_world()
    assert_eq(owners_left(w), 12, "control: twelve assigned suits")
    assert_eq(home_tags_left(w), 20, "control: twelve suits, six lockers and two cabinets carry home tags")
    assert_eq(HomeLocker.find_home(w.homed[10]), w.cabinet, "control: a plain cabinet is a home")
    local held = {}
    for _, entry in ipairs(Ownership.collect_suits()) do
        if entry.item == w.homed[1] or entry.item == w.homed[2] then held[#held + 1] = entry.location end
    end
    table.sort(held)
    assert_list(held, { "carried by Crew 1", "carried by Crew 5" }, "control: one suit worn, one carried")
    Commands.console({ "reset" }, w.AS)
    assert_list(w.AS.logs, { "Reset: unassigned 12 suits, cleared 12 homes.", RESET_HINT })
    assert_eq(owners_left(w), 0, "no owner left, worn and carried suits included")
    assert_nil(Ownership.get_suit_owner(w.homed[1]), "the worn suit")
    assert_nil(Ownership.get_suit_owner(w.homed[2]), "the carried suit")
    assert_eq(#w.refreshed, 12, "each unassigned suit's tooltip is refreshed, as a single unassign does")
    assert_eq(home_tags_left(w), 0, "no suithome or suithomeid tag left on any container or item")
    assert_nil(HomeLocker.get_token(w.kept[1]), "an unassigned suit that kept a home loses it")
    assert_eq(w.broadcasts, 1, "clients get the new list once")
    assert_eq(w.AS.Config.homeLockers, true, "the setting is untouched")
    assert_eq(w.AS.patches["HomeLockers"], "on", "the status is untouched")

    w.AS.logs = {}
    Commands.console({}, w.AS)
    local all = table.concat(w.AS.logs, "\n")
    assert_contains(all, "No assigned diving suits.")
    assert_contains(all, "Unassigned diving suits: 16")
    assert_true(string.find(all, "home:", 1, true) == nil, "no home listed")
    w.AS.logs = {}
    Commands.console({ "homes" }, w.AS)
    assert_list(w.AS.logs, { "No mix-ups found." }, "homes lists no home")

    -- Assigning a suit while it is in a locker gives it a home again.
    place(w.spares[1], w.lockers[4])
    assert_true(Net.assign_suit(w.spares[1], "Crew 1", w.AS))
    assert_eq(HomeLocker.find_home(w.spares[1]), w.lockers[4])
end)

test("reset homes keeps the owners; reset assignments keeps the homes; singular counts; a bad argument does nothing",
    function()
    local w = reset_world()
    Commands.console({ "reset", "assignments" }, w.AS)
    assert_list(w.AS.logs, { "Reset: unassigned 12 suits." })
    assert_eq(owners_left(w), 0)
    assert_eq(home_tags_left(w), 20, "every home kept")
    assert_eq(w.broadcasts, 1)

    w = reset_world()
    Commands.console({ "reset", "HOMES" }, w.AS)
    assert_list(w.AS.logs, { "Reset: cleared 12 homes.", RESET_HINT })
    assert_eq(home_tags_left(w), 0)
    assert_eq(owners_left(w), 12, "every owner kept")
    assert_eq(Ownership.get_suit_owner(w.homed[1]), "Crew 1")
    assert_eq(w.broadcasts, 0, "no owner changed: nothing to send")

    w = reset_world()
    for _, arg in ipairs({ "everything", "home", "assignment" }) do
        w.AS.logs = {}
        Commands.console({ "reset", arg }, w.AS)
        assert_list(w.AS.logs, { Commands.RESET_USAGE }, arg)
    end
    assert_eq(owners_left(w), 12)
    assert_eq(home_tags_left(w), 20)
    assert_eq(w.broadcasts, 0)
    assert_contains(Commands.USAGE, "| tidy | perf | reset [homes|assignments] | watch [stop|report] | reload |")

    -- One suit with a home: singular forms.
    local locker = make_locker("Only Locker")
    local AS = home_world({ locker }, {})
    local suit = home_suit("Only Suit", BOT_NAME)
    HomeLocker.set_home(suit, locker)
    _G.Item.ItemList = { suit }
    Commands.console({ "reset" }, AS)
    assert_eq(AS.logs[1], "Reset: unassigned 1 suit, cleared 1 home.")
    -- Nothing to clear: zero counts still read as plural.
    AS.logs = {}
    Commands.console({ "reset" }, AS)
    assert_eq(AS.logs[1], "Reset: unassigned 0 suits, cleared 0 homes.")
end)

test("reset: refused off the server and singleplayer; without home lockers only the assignments go", function()
    local w = reset_world()
    HomeLocker.authoritative = false
    for _, arg in ipairs({ "", "homes", "assignments" }) do
        w.AS.logs = {}
        Commands.console({ "reset", arg }, w.AS)
        assert_list(w.AS.logs, { "Reset only works on the server or in singleplayer." }, arg)
    end
    assert_eq(owners_left(w), 12, "nothing changed")
    assert_eq(home_tags_left(w), 20, "nothing changed")
    assert_eq(w.broadcasts, 0)

    -- No home lockers module: init.lua's test (singleplayer or server) decides.
    w = reset_world()
    w.AS.HomeLocker = nil
    _G.Game.IsSingleplayer = false
    Commands.console({ "reset" }, w.AS)
    assert_list(w.AS.logs, { "Reset only works on the server or in singleplayer." }, "an MP client")
    assert_eq(owners_left(w), 12)
    _G.Game.IsSingleplayer = true
    w.AS.logs = {}
    Commands.console({ "reset", "homes" }, w.AS)
    assert_list(w.AS.logs, { "Home lockers are not loaded." })
    assert_eq(owners_left(w), 12)
    w.AS.logs = {}
    Commands.console({ "reset" }, w.AS)
    assert_list(w.AS.logs, { "Reset: unassigned 12 suits.", "Home lockers are not loaded, so homes were not cleared." })
    assert_eq(owners_left(w), 0)
    assert_eq(home_tags_left(w), 20, "homes stay")
    assert_eq(w.broadcasts, 1)
    w = reset_world()
    w.AS.HomeLocker = nil
    _G.SERVER = true
    Commands.console({ "reset", "assignments" }, w.AS)
    assert_list(w.AS.logs, { "Reset: unassigned 12 suits." }, "a server")
end)

test("reset: a failing part is reported on its own line and the other part still runs", function()
    local w = reset_world()
    local real_clear = HomeLocker.clear_homes
    HomeLocker.clear_homes = function() error("clear exploded") end
    local ok, err = pcall(Commands.console, { "reset" }, w.AS)
    HomeLocker.clear_homes = real_clear
    assert_true(ok, tostring(err))
    assert_eq(#w.AS.logs, 2)
    assert_eq(w.AS.logs[1], "Reset: unassigned 12 suits.")
    assert_contains(w.AS.logs[2], "Could not clear the homes: ")
    assert_contains(w.AS.logs[2], "clear exploded")
    assert_eq(owners_left(w), 0)
    assert_eq(home_tags_left(w), 20)

    w = reset_world()
    w.AS.Ownership = setmetatable({ collect_suits = function() error("list exploded") end }, { __index = Ownership })
    Commands.console({ "reset" }, w.AS)
    assert_eq(#w.AS.logs, 3)
    assert_eq(w.AS.logs[1], "Reset: cleared 12 homes.")
    assert_contains(w.AS.logs[2], "Could not unassign the suits: ")
    assert_contains(w.AS.logs[2], "list exploded")
    assert_eq(w.AS.logs[3], RESET_HINT)
    assert_eq(owners_left(w), 12)
    assert_eq(home_tags_left(w), 0)

    -- A broadcast that throws changes nothing else.
    w = reset_world()
    w.AS.Net = { broadcast_all = function() error("no network") end }
    Commands.console({ "reset" }, w.AS)
    assert_list(w.AS.logs, { "Reset: unassigned 12 suits, cleared 12 homes.", RESET_HINT })
end)

test("reset: suits whose owner could not be cleared are counted on their own line, not as unassigned", function()
    -- A world where clear_suit_owner fails for the suits pick(w) names.
    local function stuck_world(pick)
        local w = reset_world()
        local stuck = {}
        for _, suit in ipairs(pick(w)) do stuck[suit] = true end
        w.AS.Ownership = setmetatable({ clear_suit_owner = function(item)
            if stuck[item] then return false, "could not remove ownership tag" end
            return Ownership.clear_suit_owner(item)
        end }, { __index = Ownership })
        return w
    end
    local w = stuck_world(function(world) return { world.homed[3] } end)
    Commands.console({ "reset" }, w.AS)
    assert_list(w.AS.logs,
        { "Reset: unassigned 11 suits, cleared 12 homes.", "Could not unassign 1 suit.", RESET_HINT })
    assert_eq(owners_left(w), 1)
    assert_eq(Ownership.get_suit_owner(w.homed[3]), "Crew 3")
    assert_eq(#w.refreshed, 11, "only the cleared suits are refreshed")
    assert_eq(w.broadcasts, 1)

    w = stuck_world(function(world) return { world.homed[4], world.homeless[1] } end)
    Commands.console({ "reset", "assignments" }, w.AS)
    assert_list(w.AS.logs, { "Reset: unassigned 10 suits.", "Could not unassign 2 suits." })
    assert_eq(owners_left(w), 2)
end)

test("reset homes: the reserved-home cache and a pending auto-tidy are dropped at once", function()
    local w = reserved_world()
    assert_eq(#run_before(w, w.spare), 3, "control: A is reserved for the mechanic's suit")
    HomeLocker.schedule_tidy(w.AS)
    assert_true(HomeLocker.tidy_pending(), "control: an auto-tidy is pending")
    Commands.console({ "reset", "homes" }, w.AS)
    assert_eq(w.AS.logs[1], "Reset: cleared 1 home.")
    assert_false(HomeLocker.tidy_pending(), "the pending auto-tidy is cancelled")
    assert_eq(#run_before(w, w.spare), 0, "no tick: A is not reserved any more")
    assert_eq(Ownership.get_suit_owner(w.mechanic_suit), BOT_NAME)
    assert_false(HomeLocker.disabled)
end)

-- The subcommand names in USAGE, read from the text itself ("[homes|assignments]" has a bare | inside).
local function usage_names()
    local body = string.match(Commands.USAGE, "^assignedsuits %[(.*)%]$")
    local names = {}
    for part in string.gmatch(body .. " | ", "(.-) | ") do names[#names + 1] = string.match(part, "^%S+") end
    return names
end

test("help: every subcommand in USAGE has a description line; the game's help and tab completion match", function()
    local names = usage_names()
    assert_eq(#names, 16)
    assert_eq(#Commands.DESCRIPTIONS, #names, "one description per subcommand")
    local AS = make_env({}, {})
    Commands.console({ "help" }, AS)
    assert_eq(AS.logs[1], Commands.USAGE)
    for i, name in ipairs(names) do
        local line = AS.logs[i + 1]
        assert_eq(string.match(line or "", "^  (%S+)"), name, "help line " .. i)
        assert_true(string.match(line, "^  .- %- %S") ~= nil, "a description after ' - ' for " .. name)
    end
    assert_contains(table.concat(AS.logs, "\n"), "  reset [homes|assignments] - ")
    assert_contains(table.concat(AS.logs, "\n"), "  watch [stop|report] - ")
    assert_eq(AS.logs[#names + 2], "Chat commands: !assignsuit <name|me>, !unassignsuit, !suits")
    assert_eq(#AS.logs, #names + 2)

    -- The game's own `help assignedsuits` text, and the tab-completion lists.
    local calls = {}
    _G.Game.AddCommand = function(...) calls[#calls + 1] = { n = select("#", ...), ... } end
    Commands.install(AS, false, false)
    assert_eq(#calls, 1)
    assert_eq(calls[1][1], "assignedsuits")
    assert_eq(calls[1][2], table.concat(AS.logs, "\n"), "the same text as assignedsuits help")
    local valid = calls[1][4]()
    assert_list(valid[1], names, "first word: every subcommand")
    assert_list(valid[2], { "on", "off", "homes", "assignments", "stop", "report" })
    assert_eq(#valid, 2)
    AS.logs = {}
    calls[1][3]({ "reset", "bogus" })
    assert_list(AS.logs, { Commands.RESET_USAGE }, "the registered callback runs the console command")

    -- A LuaCs without the getValidArgs parameter: registered without tab completion, logged once.
    calls, AS.logs = {}, {}
    _G.Game.AddCommand = function(...)
        if select("#", ...) > 3 then error("no overload takes 4 arguments") end
        calls[#calls + 1] = { ... }
    end
    Commands.install(AS, false, false)
    assert_eq(#calls, 1, "registered once, with three arguments")
    assert_eq(#AS.logs, 1)
    assert_contains(AS.logs[1], "tab completion is off")
end)

-- Tests: I. watch ------------------------------------------------------------------------------------------------

local function hook_by_id(hook, id)
    for _, add in ipairs(hook.adds) do
        if add.id == id then return add.fn end
    end
    return nil
end

-- One game frame: every think hook once (the watch's sampler, the automatic tidy).
local function frame(hook)
    for _, add in ipairs(hook.adds) do
        if add.event == "think" then add.fn() end
    end
end

-- The lines of a report section, from the line after its title to the next title.
local function section(lines, title)
    local out, inside = {}, false
    for _, line in ipairs(lines) do
        if line == "Abnormal:" or line == "Timeline:" then
            inside = line == title
        elseif inside then
            out[#out + 1] = line
        end
    end
    return out
end

local function has_line(lines, fragment)
    for _, line in ipairs(lines) do
        if string.find(line, fragment, 1, true) then return true end
    end
    return false
end

-- A crew bot the watch can sample: game-like orders (make_order_bot), an outer-clothes slot it wears `worn` in, and
-- the reads the home-locker filters make. Every item is on its sub.
local function crew_bot(name, opts)
    local bot = make_order_bot(name, opts)
    bot.IsPlayer = false
    bot.Submarine = { IsEntityFoundOnThisSub = function() return true end }
    bot.WorldPosition = { X = 50000, Y = 0 }
    bot.SimPosition = { X = 500, Y = 0 }
    bot.CurrentHull = { DisplayName = "Engine" }
    bot.IsAllowedToInteractWithItemsOnSub = function() return true end
    bot.IsItemTakenBySomeoneElse = function() return false end
    -- The worn slot holds the suit only while the suit's inventory is the bot's: a put elsewhere empties it.
    bot.Inventory = {
        GetItemInLimbSlot = function(slot)
            local worn = bot.worn
            if tostring(slot) == "OuterClothes" and worn ~= nil and worn.ParentInventory ~= nil
                and worn.ParentInventory.Owner == bot then
                return worn
            end
            return nil
        end,
    }
    return bot
end

local function wear(bot, suit)
    bot.worn = suit
    suit.Container, suit.ParentInventory = nil, { Owner = bot }
end

local function take_off(bot)
    local suit = bot.worn
    bot.worn = nil
    suit.ParentInventory = nil
    return suit
end

-- A one-slot suit locker whose CanBePut follows what it holds (slotted), as the vanilla suit locker's does.
local function one_slot(locker)
    slotted(locker, 1)
    locker.OwnInventory.CanBePut = function(item)
        return locker.OwnInventory.GetItemAt(0) == nil and item.HasTag("deepdiving")
            and not item.HasTag("deepdivinglarge")
    end
    return locker
end

-- One FindSuitableContainer call through both home-locker patches, as Harmony runs them (run_chain for any bot).
-- Returns the container the caller gets.
local function find_call(hook, character, item, vanilla_pick)
    local before_pt, _, before = find_ptable(character, item, nil, nil)
    hook.patches["AssignedSuits.HomeLockerReserve"].fn(nil, before_pt)
    local slot = vanilla_pick
    if before.PreventExecution == true then slot = before.suitableContainer end
    local after_pt, _, values = find_ptable(character, item, nil, slot)
    hook.patches["AssignedSuits.HomeLockerContainer"].fn(nil, after_pt)
    return values.suitableContainer
end

-- A campaign crew for the watch: the player-controlled captain, ten bots (Bot 10 holds a Prepare order the captain
-- gave by hand) and a dead one; ten one-slot suit lockers, each the home of its bot's suit, and an eleventh that is
-- nobody's home; two assigned suits with no home and two unassigned spares on the floor; a toolbox. Home lockers on;
-- home lockers, suit-up and the watch installed on one hook recorder; every clock reads w.now. w.run_to(t) runs one
-- frame per second up to t.
local function watch_world()
    local w = { now = 0, lockers = {}, bots = {}, suits = {}, files = {} }
    for i = 1, 11 do
        local locker = one_slot(make_locker(i <= 10 and ("Locker " .. i) or "Spare Locker"))
        locker.ID = 1000 + i
        w.lockers[i] = locker
    end
    w.captain = make_player("Captain")
    local crew = { w.captain }
    for i = 1, 10 do
        w.bots[i] = crew_bot("Bot " .. i)
        crew[#crew + 1] = w.bots[i]
    end
    w.bots[10].orders = { make_order("prepareforexpedition", w.captain) }
    w.dead = crew_bot("Dead Bot", { is_dead = true })
    crew[#crew + 1] = w.dead
    local AS, hook = home_world(w.lockers, crew)
    w.AS, w.hook = AS, hook
    HomeLocker.clock = function() return w.now end
    Watch.clock = function() return w.now end
    local all = {}
    for i = 1, 10 do
        local suit = home_suit("Suit " .. i, "Bot " .. i)
        suit.ID = 2000 + i
        HomeLocker.set_home(suit, w.lockers[i])
        place(suit, w.lockers[i])
        w.suits[i] = suit
        all[#all + 1] = suit
    end
    w.homeless = { home_suit("Homeless A", "Bot 1"), home_suit("Homeless B", "Captain") }
    w.spares = { home_suit("Spare A"), home_suit("Spare B") }
    for i, suit in ipairs({ w.homeless[1], w.homeless[2], w.spares[1], w.spares[2] }) do
        suit.ID = 2010 + i
        all[#all + 1] = suit
    end
    w.junk = make_item({ name = "Toolbox", tags = "mechanical" })
    w.junk.ID = 3001
    all[#all + 1] = w.junk
    _G.Item.ItemList = all
    local prefab = { Identifier = identifier("prepareforexpedition") }
    prefab.CreateInstance = function() return make_order("prepareforexpedition", nil, 0) end
    _G.OrderPrefab = clr_property({}, "Prefabs", function() return { prefab } end)
    SuitUp.install(AS, true)
    Watch.install(AS, true)
    _G.Game.SaveFolder = "C:/Saves"
    _G.File = { Write = function(path, text) w.files[path] = text end }
    w.put = put_hook(hook)
    w.console = function(...)
        AS.logs = {}
        Commands.console({ ... }, AS)
        return AS.logs
    end
    w.run_to = function(t)
        while w.now < t do
            w.now = w.now + 1
            frame(hook)
        end
    end
    return w
end

local WATCH_FILE = "C:/Saves/AssignedSuits-watch.txt"

test("watch: an F8 cycle over a campaign crew; abnormal lines first, then the timeline, and the file", function()
    local w = watch_world()
    local AS, bots, suits, lockers = w.AS, w.bots, w.suits, w.lockers
    assert_eq(AS.patches["Watch"], "on")
    assert_eq(w.console("watch")[1], "Watch started.")
    w.run_to(1)
    assert_eq(SuitUp.toggle(AS), "9 bots suiting up.")
    w.run_to(12)
    for i = 1, 8 do wear(bots[i], suits[i]) end -- Bot 9 never suits up; Bot 10 keeps its hand-given order
    w.run_to(50)
    w.junk.Container = lockers[2] -- a toolbox fills Bot 2's home while its suit is out
    w.run_to(80)
    assert_eq(SuitUp.toggle(AS), "Suit-up dismissed for 9 bots.")
    w.run_to(88)
    for i = 2, 8 do take_off(bots[i]) end -- Bot 1 keeps its suit on
    for t = 88, 90 do
        w.run_to(t)
        for i = 2, 8 do
            local target = find_call(w.hook, bots[i], suits[i], lockers[11]) -- asked every frame while walking
            if t == 90 then
                assert_eq(target, i == 2 and lockers[11] or lockers[i], "the features decide as before: " .. i)
                place(suits[i], target)
                w.put(target.OwnInventory, suits[i], bots[i])
            end
        end
    end
    w.run_to(100)
    assert_nil(find_call(w.hook, bots[3], w.spares[1], lockers[1]), "control: nowhere else, so the spare stays out")
    w.run_to(210)
    local lines = w.console("watch", "stop")

    assert_eq(lines[1], "Assigned Suits watch: 03:30 recorded, " .. string.match(lines[1], "(%d+) events")
        .. " events.")
    assert_eq(lines[2], "Stopped with assignedsuits watch stop.")
    assert_eq(lines[3], "homeLockers=true")
    assert_eq(lines[4], "Every feature is on.")
    assert_eq(lines[5], "Container search hooks: before 22, after 22, for suits 22.")
    assert_eq(lines[6], "Abnormal:", "every bot put went through the container search: no bypass line")
    assert_list(section(lines, "Abnormal:"), {
        "Bot 9 got the suit-up order at [00:01] and was not wearing a suit 60 seconds later.",
        "Bot 1 still suited: lost the suit-up order at [01:20] and still wore Suit 1 #2001 120 seconds later"
            .. " (it may be in a wet or unsafe room).",
        "Suit 2 #2002 went to Spare Locker #1011 (Airlock), not its home Locker 2 #1002 (Airlock) (put by Bot 2 at"
            .. " [01:30]); last decision: vanilla pick: home unusable (full).",
        "auto tidy at [01:35]: Suit 2 -> Bot 2: stays in Locker 11 (its home, Locker 2, is full) (x8)",
        "auto tidy at [01:35]: Tidied 0 suits; 1 could not go home (run assignedsuits homes). (x8)",
        "Spare A #2013 was dropped by a reservation at [01:40] (Bot 3).",
        "Mix-up now: holds now: Suit 2 -> Bot 2  <-- its home is Locker 2",
        "Mix-up now: No home yet: Homeless A -> Bot 1 (put it in its locker by hand once)",
        "Mix-up now: No home yet: Homeless B -> Captain (put it in its locker by hand once)",
    })
    local timeline = section(lines, "Timeline:")
    for _, expected in ipairs({
        "[00:01] F8: issue: 9 bots suiting up.",
        "[00:01] Bot 1: got the suit-up order",
        "[00:01] Bot 9: got the suit-up order",
        "[00:01] Bot 10: skipped: has a hand-given order",
        "[00:01] Captain: skipped: player-controlled",
        "[00:01] Dead Bot: skipped: not eligible: dead",
        "[00:15] Bot 4: now wears Suit 4 #2004 (Bot 4's)",
        "[01:20] F8: dismiss: Suit-up dismissed for 9 bots.",
        "[01:20] Bot 1: lost the suit-up order",
        "[01:28] Bot 2: Suit 2 #2002: vanilla pick: home unusable (full) (x3)",
        "[01:28] Bot 3: Suit 3 #2003: home: Locker 3 #1003 (Airlock) (x3)",
        "[01:30] Bot 3: took its suit off",
        "[01:30] Bot 3: put Suit 3 #2003 (Bot 3's) in Locker 3 #1003 (Airlock), its home",
        "[01:30] Bot 2: put Suit 2 #2002 (Bot 2's) in Spare Locker #1011 (Airlock), not its home"
            .. " (Locker 2 #1002 (Airlock))",
        "[01:35] auto tidy: Suit 2 -> Bot 2: stays in Locker 11 (its home, Locker 2, is full)",
        "[01:40] Bot 3: Spare A #2013: no container: left out of a reserved home",
    }) do
        assert_true(has_line(timeline, expected), "timeline: " .. expected)
    end
    assert_false(has_line(timeline, "Bot 10: got"), "a hand-given order is never the mod's")
    assert_false(has_line(timeline, "Bot 1: took its suit off"))
    assert_eq(lines[#lines], "Watch report written to " .. WATCH_FILE)
    local report = {}
    for i = 1, #lines - 1 do report[i] = lines[i] end
    assert_eq(w.files[WATCH_FILE], table.concat(report, "\n") .. "\n", "the file holds the printed report")

    -- With the recording stopped the mod runs as before and nothing more is recorded.
    assert_eq(SuitUp.toggle(AS), "9 bots suiting up.")
    w.run_to(230)
    assert_eq(w.console("watch", "report")[1], lines[1])
end)

-- The crew of the first in-game watch report (AssignedSuits-watch.txt, 2026-12-12): the player-controlled captain
-- and ten bots; eleven assigned suits with homes in nine lockers (the Large locker, five slots, is the home of three);
-- a tenth locker in Storage that is nobody's home; Avril Gould and Marcellus Craig wear suits the game lets them keep
-- on indoors (a PUCS and a mod hardsuit). Every suit can be dropped (tidy). Home lockers on; every clock reads w.now;
-- w.run_to(t) runs one frame per second up to t.
local REPORT_BOTS = {
    "Avril Gould", "Marcellus Craig", "Williams Tate", "Artie Dolittle", "Pamela Carey", "Aunt Doris", "Ignatius May",
    "Reed Baumgardner", "Cuck Jack", "Rosina Little",
}
local INDOOR_TAGS = "diving,deepdiving,divinggear_wearableindoors,human"

-- opts.singleplayer: a singleplayer game whose controlled captain can take orders (a crew_bot that is no bot).
local function report_world(opts)
    opts = opts or {}
    local w = { now = 0, bots = {}, by_name = {}, suits = {}, lockers = {}, drops = { n = 0 } }
    local function locker(id, hull, capacity)
        local name = capacity == 5 and "Large Diving Suit Locker (Descendants)" or "Diving Suit Locker (Descendants)"
        local l = make_locker(name, SUIT_LOCKER_TAGS, hull)
        l.ID = id
        if capacity == 5 then
            slotted(l, 5)
            l.OwnInventory.CanBePut = function() return l.OwnInventory.GetItemAt(4) == nil end
        else
            one_slot(l)
        end
        w.lockers[id] = l
        return l
    end
    local list = {
        locker(1870, "Forward access shaft"), locker(1873, "Airlock Access"), locker(1875, "Airlock Access"),
        locker(1877, "Airlock Access"), locker(2536, "Airlock Access"), locker(2640, "Armory"),
        locker(2649, "Armory"), locker(3092, "Cargo", 5), locker(3101, "Storage"), locker(3095, "Storage"),
    }
    if opts.singleplayer then
        w.captain = crew_bot("Captain Hognose", { is_bot = false })
        w.captain.IsPlayer = true
    else
        w.captain = make_player("Captain Hognose")
    end
    local crew = { w.captain }
    for _, name in ipairs(REPORT_BOTS) do
        local bot = crew_bot(name)
        w.bots[#w.bots + 1] = bot
        w.by_name[name] = bot
        crew[#crew + 1] = bot
    end
    local AS, hook = home_world(list, crew)
    w.AS, w.hook = AS, hook
    HomeLocker.clock = function() return w.now end
    Watch.clock = function() return w.now end
    SuitUp.clock = function() return w.now end
    local items = {}
    local function suit(owner, name, id, home, tags)
        local s = movable(home_suit(name, owner, tags), w.drops)
        s.ID = id
        HomeLocker.set_home(s, w.lockers[home])
        place(s, w.lockers[home])
        w.suits[owner] = s
        items[#items + 1] = s
        return s
    end
    suit("Avril Gould", "PUCS", 2701, 3092, INDOOR_TAGS)
    suit("Marcellus Craig", "Military Mk-II Hardsuit", 2702, 3092, INDOOR_TAGS)
    suit("Williams Tate", "Military Mk-I Hardsuit", 610, 2649)
    suit("Artie Dolittle", "Combat Diving Suit", 180, 2536)
    suit("Pamela Carey", "Military Mk-I Hardsuit", 84, 1870)
    suit("Aunt Doris", "Combat Diving Suit", 69, 1873)
    suit("Ignatius May", "Military Mk-I Hardsuit", 136, 2640)
    suit("Reed Baumgardner", "Combat Diving Suit", 2643, 1875)
    suit("Cuck Jack", "Combat Diving Suit", 2650, 3092)
    suit("Rosina Little", "Combat Diving Suit", 143, 1877)
    suit("Captain Hognose", "Combat Diving Suit", 488, 3101)
    wear(w.by_name["Avril Gould"], w.suits["Avril Gould"])
    wear(w.by_name["Marcellus Craig"], w.suits["Marcellus Craig"])
    w.junk = make_item({ name = "Toolbox", tags = "mechanical" })
    w.junk.ID = 3001
    items[#items + 1] = w.junk
    _G.Item.ItemList = items
    local prefab = { Identifier = identifier("prepareforexpedition") }
    prefab.CreateInstance = function() return make_order("prepareforexpedition", nil, 0) end
    _G.OrderPrefab = clr_property({}, "Prefabs", function() return { prefab } end)
    SuitUp.install(AS, true)
    Watch.install(AS, true)
    _G.Game.SaveFolder = "C:/Saves"
    _G.Game.IsSingleplayer = opts.singleplayer == true
    _G.File = { Write = function() end }
    w.put = put_hook(hook)
    w.console = function(...)
        AS.logs = {}
        Commands.console({ ... }, AS)
        return AS.logs
    end
    w.run_to = function(t)
        while w.now < t do
            w.now = w.now + 1
            frame(hook)
        end
    end
    -- A bot takes its suit off and puts it in `locker` its own way (another AI mod: no container search).
    w.stow = function(name, locker_id)
        w.run_to(w.now)
        local bot = w.by_name[name]
        local s = take_off(bot)
        place(s, w.lockers[locker_id])
        w.put(w.lockers[locker_id].OwnInventory, s, bot)
    end
    return w
end

test("watch: the first in-game report's run; suits taken off under the order, puts that bypass the search, hooks",
    function()
    local w = report_world()
    local AS, by_name, suits = w.AS, w.by_name, w.suits
    assert_eq(w.console("watch")[1], "Watch started.")
    w.run_to(12)
    assert_eq(SuitUp.toggle(AS), "10 bots suiting up.")
    w.run_to(19)
    for _, name in ipairs(REPORT_BOTS) do
        if not string.find(name, "Avril") and not string.find(name, "Marcellus") and name ~= "Pamela Carey" then
            wear(by_name[name], suits[name])
        end
    end
    w.run_to(24)
    wear(by_name["Pamela Carey"], suits["Pamela Carey"])
    for _, put in ipairs({
        { 38, "Cuck Jack", 3092 }, { 39, "Ignatius May", 1870 }, { 48, "Williams Tate", 1873 },
        { 54, "Reed Baumgardner", 1875 }, { 63, "Rosina Little", 3095 }, { 72, "Pamela Carey", 1877 },
    }) do
        w.run_to(put[1])
        w.stow(put[2], put[3])
    end
    w.run_to(76)
    -- The two indoor suits go on the list; the crew stubs have no hull or team, so neither is ever safe here.
    assert_eq(SuitUp.toggle(AS), "Suit-up dismissed for 10 bots; 2 indoor suits will come off.")
    w.run_to(77)
    w.stow("Artie Dolittle", 2536)
    w.stow("Aunt Doris", 2640)
    w.run_to(100)
    -- Container searches: one for a suit, two for a toolbox, and a Before hook whose After never came.
    find_call(w.hook, by_name["Artie Dolittle"], suits["Captain Hognose"], nil)
    find_call(w.hook, by_name["Artie Dolittle"], w.junk, nil)
    find_call(w.hook, by_name["Artie Dolittle"], w.junk, nil)
    w.hook.patches["AssignedSuits.HomeLockerReserve"].fn(nil, find_ptable(by_name["Artie Dolittle"], w.junk))
    w.run_to(162)
    local lines = w.console("watch", "stop")

    assert_eq(lines[1], "Assigned Suits watch: 02:42 recorded, " .. string.match(lines[1], "(%d+) events")
        .. " events.")
    assert_eq(lines[4], "Every feature is on.")
    assert_eq(lines[5], "Container search hooks: before 4, after 3, for suits 1.")
    assert_eq(lines[6], "8 put-aways bypassed the game's container search, so home lockers and reservations could"
        .. " not act on them.")
    assert_eq(lines[7], "Abnormal:")
    local placed = "; placed by another mod, not through the game's container search."
    local still = " while it still had the suit-up order (another mod or the game removed it)."
    assert_list(section(lines, "Abnormal:"), {
        "Williams Tate took its suit off at [00:50]" .. still,
        "Pamela Carey took its suit off at [01:15]" .. still,
        "Ignatius May took its suit off at [00:40]" .. still,
        "Reed Baumgardner took its suit off at [00:55]" .. still,
        "Cuck Jack took its suit off at [00:40]" .. still,
        "Rosina Little took its suit off at [01:05]" .. still,
        "Military Mk-I Hardsuit #136 went to Diving Suit Locker (Descendants) #1870 (Forward access shaft), not its"
            .. " home Diving Suit Locker (Descendants) #2640 (Armory) (put by Ignatius May at [00:39])" .. placed,
        "Military Mk-I Hardsuit #610 went to Diving Suit Locker (Descendants) #1873 (Airlock Access), not its home"
            .. " Diving Suit Locker (Descendants) #2649 (Armory) (put by Williams Tate at [00:48])" .. placed,
        "Combat Diving Suit #143 went to Diving Suit Locker (Descendants) #3095 (Storage), not its home Diving Suit"
            .. " Locker (Descendants) #1877 (Airlock Access) (put by Rosina Little at [01:03])" .. placed,
        "Military Mk-I Hardsuit #84 went to Diving Suit Locker (Descendants) #1877 (Airlock Access), not its home"
            .. " Diving Suit Locker (Descendants) #1870 (Forward access shaft) (put by Pamela Carey at [01:12])"
            .. placed,
        "Combat Diving Suit #69 went to Diving Suit Locker (Descendants) #2640 (Armory), not its home Diving Suit"
            .. " Locker (Descendants) #1873 (Airlock Access) (put by Aunt Doris at [01:17])" .. placed,
    })
    local timeline = section(lines, "Timeline:")
    for _, expected in ipairs({
        "[00:00] Avril Gould: already wears PUCS #2701 (Avril Gould's); wearable indoors",
        "[00:00] Marcellus Craig: already wears Military Mk-II Hardsuit #2702 (Marcellus Craig's); wearable indoors",
        "[00:12] Avril Gould: got the suit-up order",
        "[00:12] Captain Hognose: skipped: player-controlled",
        "[00:20] Williams Tate: now wears Military Mk-I Hardsuit #610 (Williams Tate's)",
        "[00:38] Cuck Jack: put Combat Diving Suit #2650 (Cuck Jack's) in Large Diving Suit Locker (Descendants)"
            .. " #3092 (Cargo), its home; not through the game's container search (another mod placed it)",
        "[00:40] Cuck Jack: took its suit off",
        "[01:16] F8: dismiss: Suit-up dismissed for 10 bots; 2 indoor suits will come off.",
        "[01:31] auto tidy: Tidied 5 suits.",
        "[01:40] Artie Dolittle: Combat Diving Suit #488: vanilla pick: home unusable (full)",
    }) do
        assert_true(has_line(timeline, expected), "timeline: " .. expected)
    end
    -- The tidy event prints six lines, and the last line says where the file went.
    assert_eq(#timeline, tonumber(string.match(lines[1], "(%d+) events")) + 6, "one line per event otherwise")
    for _, name in ipairs({ "Williams Tate", "Pamela Carey", "Aunt Doris", "Ignatius May", "Rosina Little" }) do
        assert_eq(suits[name].Container, HomeLocker.find_home(suits[name]), "the automatic tidy put it home: " .. name)
    end
end)

test("watch: a suit taken off under the order is reported once, as taken off, even inside the first 60 seconds",
    function()
    local w = report_world()
    w.console("watch")
    w.run_to(1)
    SuitUp.toggle(w.AS)
    w.run_to(9)
    wear(w.by_name["Reed Baumgardner"], w.suits["Reed Baumgardner"])
    w.run_to(14)
    take_off(w.by_name["Reed Baumgardner"]) -- inside the first 60 seconds
    w.run_to(90)
    local abnormal = section(w.console("watch", "stop"), "Abnormal:")
    assert_true(has_line(abnormal, "Reed Baumgardner took its suit off at [00:15] while it still had the suit-up"
        .. " order (another mod or the game removed it)."))
    assert_false(has_line(abnormal, "Reed Baumgardner got the suit-up order"), "not also as never suited")
    assert_true(has_line(abnormal, "Williams Tate got the suit-up order at [00:01] and was not wearing a suit 60"
        .. " seconds later."), "a bot that never had a suit on keeps the 60-second line")
    assert_false(has_line(abnormal, "Avril Gould"), "an already suited bot counts as suited")
end)

-- Tests: J. indoor suits after a dismiss, K. the controlled character in singleplayer -----------------------------

-- Makes every character of a report_world safe to undress: alive and awake, dry, on the main sub of its own team, in a
-- dry hull with full oxygen. Each test then breaks one thing.
local function make_safe(w)
    MAIN_SUB.TeamID = "Team1"
    MAIN_SUB.Info = { IsPlayer = true }
    _G.Submarine = { MainSubs = { MAIN_SUB } }
    local crew = { w.captain }
    for _, bot in ipairs(w.bots) do crew[#crew + 1] = bot end
    for _, character in ipairs(crew) do
        character.IsDead = false
        character.IsUnconscious = false
        character.TeamID = "Team1"
        character.AnimController = { InWater = false, HeadInWater = false }
        character.Submarine = MAIN_SUB
        character.CurrentHull = { DisplayName = "Crew Quarters", OxygenPercentage = 100, IsWetRoom = false,
            LethalPressure = 0, WaterPercentage = 0, ConnectedGaps = {} }
        character.IsClimbing = false
    end
    for _, name in ipairs({ "Avril Gould", "Marcellus Craig" }) do
        w.suits[name].Drop = function() error("an indoor suit is never dropped") end
    end
end

-- Report world, made safe, with the bots ordered at 00:01 and dismissed at 00:10. Returns the world and F8's text.
local function dismissed_world(opts)
    local w = report_world(opts)
    make_safe(w)
    w.run_to(1)
    SuitUp.toggle(w.AS)
    w.run_to(10)
    return w, SuitUp.toggle(w.AS)
end

local function worn_by(bot)
    return bot.Inventory.GetItemInLimbSlot("OuterClothes")
end

test("indoor suits: a dismiss lists the bots in suits wearable indoors; 5 seconds later each goes in its home",
    function()
    local w = report_world()
    make_safe(w)
    assert_eq(w.AS.patches["SuitUpIndoorOff"], "on")
    w.console("watch")
    w.run_to(1)
    assert_eq(SuitUp.toggle(w.AS), "10 bots suiting up.")
    w.run_to(10)
    assert_eq(SuitUp.toggle(w.AS), "Suit-up dismissed for 10 bots; 2 indoor suits will come off.")
    assert_eq(SuitUp.indoor_pending(), 2)
    local avril, marcellus = w.by_name["Avril Gould"], w.by_name["Marcellus Craig"]
    w.AS.logs = {}
    w.run_to(14)
    assert_eq(worn_by(avril), w.suits["Avril Gould"], "not before the interval")
    w.run_to(15)
    local large = w.lockers[3092]
    assert_nil(worn_by(avril), "taken off")
    assert_nil(worn_by(marcellus))
    assert_eq(w.suits["Avril Gould"].Container, large, "its home: the Large locker, Marcellus's slot still held")
    assert_eq(w.suits["Marcellus Craig"].Container, large)
    assert_eq(HomeLocker.find_home(w.suits["Avril Gould"]), large, "no user on the put: the home stays")
    assert_eq(SuitUp.indoor_pending(), 0, "both left the list")
    assert_list(w.AS.logs, {
        "Avril Gould's PUCS put in Large Diving Suit Locker (Descendants) after the dismiss.",
        "Marcellus Craig's Military Mk-II Hardsuit put in Large Diving Suit Locker (Descendants) after the dismiss.",
    })
    assert_eq(w.drops.n, 0, "nothing dropped")
    local lines = w.console("watch", "stop")
    assert_true(has_line(section(lines, "Timeline:"), "[00:15] Avril Gould: indoor suit PUCS #2701 put in Large Diving"
        .. " Suit Locker (Descendants) #3092 (Cargo) after the dismiss"))
    assert_true(has_line(section(lines, "Timeline:"),
        "[00:10] F8: dismiss: Suit-up dismissed for 10 bots; 2 indoor suits will come off."))
end)

test("indoor suits: each safe condition blocks the removal on its own, and an unreadable value means not safe",
    function()
    local w = report_world()
    make_safe(w)
    local bot = w.by_name["Avril Gould"]
    local hull = bot.CurrentHull
    assert_true(SuitUp.is_safe_to_undress(bot, Ownership), "the safe baseline")
    local broken = setmetatable({}, { __index = function() error("cannot read") end })
    local cases = {
        { "dead", function() bot.IsDead = true end, function() bot.IsDead = false end },
        { "dead unreadable", function() bot.IsDead = nil end, function() bot.IsDead = false end },
        { "unconscious", function() bot.IsUnconscious = true end, function() bot.IsUnconscious = false end },
        { "in water", function() bot.AnimController.InWater = true end,
            function() bot.AnimController.InWater = false end },
        { "head in water", function() bot.AnimController.HeadInWater = true end,
            function() bot.AnimController.HeadInWater = false end },
        { "water unreadable", function() bot.AnimController = broken end,
            function() bot.AnimController = { InWater = false, HeadInWater = false } end },
        { "no sub", function() bot.Submarine = nil end, function() bot.Submarine = MAIN_SUB end },
        { "another team's sub", function() bot.TeamID = "Team2" end, function() bot.TeamID = "Team1" end },
        { "outpost, wreck or ruin", function() MAIN_SUB.Info = { IsPlayer = false } end,
            function() MAIN_SUB.Info = { IsPlayer = true } end },
        { "shuttle (no main sub)", function() _G.Submarine = { MainSubs = {} } end,
            function() _G.Submarine = { MainSubs = { MAIN_SUB } } end },
        { "no hull", function() bot.CurrentHull = nil end,
            function() bot.CurrentHull = hull end },
        { "lethal pressure", function() hull.LethalPressure = 1 end, function() hull.LethalPressure = 0 end },
        { "pressure unreadable", function() hull.LethalPressure = nil end, function() hull.LethalPressure = 0 end },
        { "over 60 percent flooded", function() hull.WaterPercentage = 61 end,
            function() hull.WaterPercentage = 0 end },
        { "water level unreadable", function() hull.WaterPercentage = nil end,
            function() hull.WaterPercentage = 0 end },
        { "an open breach to the outside", function() hull.ConnectedGaps = { { IsRoomToRoom = false, Open = 1 } } end,
            function() hull.ConnectedGaps = {} end },
        { "a gap that can't be read", function() hull.ConnectedGaps = { {} } end,
            function() hull.ConnectedGaps = {} end },
        { "gaps unreadable", function() hull.ConnectedGaps = nil end, function() hull.ConnectedGaps = {} end },
        { "climbing", function() bot.IsClimbing = true end, function() bot.IsClimbing = false end },
        { "team unreadable on both", function() bot.TeamID = nil; MAIN_SUB.TeamID = nil end,
            function() bot.TeamID = "Team1"; MAIN_SUB.TeamID = "Team1" end },
        { "oxygen 39", function() bot.CurrentHull.OxygenPercentage = 39 end,
            function() bot.CurrentHull.OxygenPercentage = 100 end },
        { "oxygen unreadable", function() bot.CurrentHull.OxygenPercentage = nil end,
            function() bot.CurrentHull.OxygenPercentage = 100 end },
        { "wet room", function() bot.CurrentHull.IsWetRoom = true end,
            function() bot.CurrentHull.IsWetRoom = false end },
        { "the mod's order again", function() bot.orders = { make_order("prepareforexpedition", nil) } end,
            function() bot.orders = {} end },
    }
    for _, case in ipairs(cases) do
        case[2]()
        assert_false(SuitUp.is_safe_to_undress(bot, Ownership), case[1])
        case[3]()
        assert_true(SuitUp.is_safe_to_undress(bot, Ownership), "allowed again after " .. case[1])
    end
    bot.CurrentHull.OxygenPercentage = 40
    assert_true(SuitUp.is_safe_to_undress(bot, Ownership), "40 percent is enough")
    _G.Submarine = { MainSub = MAIN_SUB }
    assert_true(SuitUp.is_safe_to_undress(bot, Ownership), "Submarine.MainSub when MainSubs can't be read")
    bot.orders = { make_order("prepareforexpedition", w.captain) }
    assert_false(SuitUp.is_safe_to_undress(bot, Ownership), "a hand-given Prepare order keeps the suit on too")
    hull.ConnectedGaps = { { IsRoomToRoom = true, Open = 1 }, { IsRoomToRoom = false, Open = 0.9 } }
    bot.orders = {}
    assert_true(SuitUp.is_safe_to_undress(bot, Ownership), "an open door and a sealed outer gap are fine")
    hull.WaterPercentage = 60
    assert_true(SuitUp.is_safe_to_undress(bot, Ownership), "60 percent water is the limit")

    -- Through the checks: a flooded room keeps the suit on until the room is safe.
    bot.orders = {}
    w = dismissed_world()
    bot = w.by_name["Avril Gould"]
    bot.CurrentHull.IsWetRoom = true
    w.run_to(30)
    assert_eq(worn_by(bot), w.suits["Avril Gould"], "kept on in the wet room")
    assert_nil(worn_by(w.by_name["Marcellus Craig"]), "the other one came off")
    assert_eq(SuitUp.indoor_pending(), 1)
    bot.CurrentHull.IsWetRoom = false
    w.run_to(35)
    assert_nil(worn_by(bot), "taken off at the first check once the room is dry")
    assert_eq(SuitUp.indoor_pending(), 0)
end)

test("indoor suits: home with a slot, the held-slots rule, home full or on another sub, no free locker (stays on)",
    function()
    local w = report_world()
    make_safe(w)
    local large, storage = w.lockers[3092], w.lockers[3095]
    local avril = w.suits["Avril Gould"]
    local function spare(id, locker)
        local s = home_suit("Spare", nil)
        s.ID = id
        place(s, locker)
        local list = Ownership.to_array(_G.Item.ItemList)
        list[#list + 1] = s
        _G.Item.ItemList = list
        return s
    end
    -- The Large locker holds Cuck Jack's suit and two spares: two free slots, one held for Marcellus's suit.
    local s1, s2 = spare(2801, large), spare(2802, large)
    assert_eq(HomeLocker.stow_worn_suit(avril, MAIN_SUB), large, "a slot beyond the held one: home")
    wear(w.by_name["Avril Gould"], avril)
    local s3 = spare(2803, large)
    assert_eq(HomeLocker.stow_worn_suit(avril, MAIN_SUB), storage,
        "the last free slot is held for Marcellus's suit: a locker that is nobody's home")
    wear(w.by_name["Avril Gould"], avril)
    place(s3, nil)
    large.Submarine = make_sub("Shuttle")
    assert_eq(HomeLocker.stow_worn_suit(avril, MAIN_SUB), storage, "its home on another sub")
    wear(w.by_name["Avril Gould"], avril)
    large.Submarine = MAIN_SUB
    place(s1, nil)
    place(s2, nil)
    spare(2804, storage)
    for i = 1, 4 do spare(2810 + i, large) end
    assert_nil(HomeLocker.stow_worn_suit(avril, MAIN_SUB), "no locker takes it")
    assert_eq(avril.ParentInventory.Owner, w.by_name["Avril Gould"], "still worn")

    -- Through the checks: it stays on and pending until the window ends, and is never dropped.
    local w2 = dismissed_world()
    for i = 1, 4 do spare(2820 + i, w2.lockers[3092]) end
    spare(2830, w2.lockers[3095])
    w2.run_to(10 + SuitUp.INDOOR_OFF_WINDOW - 1)
    assert_eq(SuitUp.indoor_pending(), 2, "pending while nothing takes them")
    w2.run_to(10 + SuitUp.INDOOR_OFF_WINDOW)
    assert_eq(SuitUp.indoor_pending(), 0, "the window ended")
    assert_eq(worn_by(w2.by_name["Avril Gould"]), w2.suits["Avril Gould"], "still on")
    assert_eq(w2.drops.n, 0)
end)

test("indoor suits: only bots that held the mod's order; the setting; issue, round end, window end, death clear",
    function()
    local w = report_world()
    make_safe(w)
    local marcellus = w.by_name["Marcellus Craig"]
    marcellus.orders = { make_order("prepareforexpedition", w.captain) } -- given by hand: F8 leaves it alone
    w.run_to(1)
    assert_eq(SuitUp.toggle(w.AS), "9 bots suiting up.")
    w.run_to(10)
    assert_eq(SuitUp.toggle(w.AS), "Suit-up dismissed for 9 bots; 1 indoor suit will come off.")
    w.run_to(30)
    assert_nil(worn_by(w.by_name["Avril Gould"]))
    assert_eq(worn_by(marcellus), w.suits["Marcellus Craig"], "a bot without the mod's order keeps its suit")

    w = dismissed_world()
    assert_eq(SuitUp.indoor_pending(), 2)
    assert_eq(SuitUp.toggle(w.AS), "10 bots suiting up.")
    assert_eq(SuitUp.indoor_pending(), 0, "a new suit-up clears the list")
    w.run_to(20)
    assert_eq(worn_by(w.by_name["Avril Gould"]), w.suits["Avril Gould"])
    SuitUp.toggle(w.AS)
    assert_eq(SuitUp.indoor_pending(), 2)
    hook_by_id(w.hook, "AssignedSuits.SuitUpIndoorOffRoundEnd")()
    assert_eq(SuitUp.indoor_pending(), 0, "round end clears it")

    w = dismissed_world()
    w.AS.Config.dismissIndoorSuits = false
    SuitUp.toggle(w.AS)
    assert_eq(SuitUp.toggle(w.AS), "Suit-up dismissed for 10 bots.", "setting off: no list, no text")
    assert_eq(SuitUp.indoor_pending(), 0)
    w.run_to(40)
    assert_eq(worn_by(w.by_name["Avril Gould"]), w.suits["Avril Gould"])

    w = dismissed_world()
    for _, bot in ipairs(w.bots) do bot.CurrentHull.IsWetRoom = true end
    w.by_name["Avril Gould"].IsDead = true
    take_off(w.by_name["Marcellus Craig"])
    w.run_to(15)
    assert_eq(SuitUp.indoor_pending(), 0, "a dead bot and a bot no longer wearing the suit leave the list")
    w = dismissed_world()
    for _, bot in ipairs(w.bots) do bot.CurrentHull.IsWetRoom = true end
    w.run_to(10 + SuitUp.INDOOR_OFF_WINDOW - 1)
    assert_eq(SuitUp.indoor_pending(), 2)
    w.run_to(10 + SuitUp.INDOOR_OFF_WINDOW)
    assert_eq(SuitUp.indoor_pending(), 0, "the window ends")
    for _, bot in ipairs(w.bots) do bot.CurrentHull.IsWetRoom = false end
    w.run_to(150)
    assert_eq(worn_by(w.by_name["Avril Gould"]), w.suits["Avril Gould"], "nothing after the window")
end)

test("indoor suits: one bot's failure leaves the others; a throw switches only this off; idle frames read no clock",
    function()
    local w = report_world()
    make_safe(w)
    local reads = 0
    SuitUp.clock = function() reads = reads + 1 return w.now end
    w.run_to(9)
    assert_eq(reads, 0, "nothing pending: one comparison per frame, no clock read")
    reads = 0
    SuitUp.toggle(w.AS)
    w.run_to(10)
    SuitUp.toggle(w.AS)
    w.by_name["Avril Gould"].AnimController = setmetatable({}, { __index = function() error("anim broke") end })
    w.lockers[3092].OwnInventory.TryPutItem = function() error("put broke") end
    w.run_to(15)
    assert_eq(worn_by(w.by_name["Avril Gould"]), w.suits["Avril Gould"], "unreadable: stays on")
    assert_eq(w.suits["Marcellus Craig"].Container, w.lockers[3095], "its home's put threw: the next locker")
    assert_eq(SuitUp.indoor_pending(), 1)
    assert_eq(w.AS.patches["SuitUpIndoorOff"], "on", "per-bot failures switch nothing off")

    -- A throw while listing: the toggle's result and suit-up are unchanged; the feature is OFF and logs once.
    w = dismissed_world()
    SuitUp.toggle(w.AS)
    SuitUp.clock = function() error("clock broke") end
    assert_eq(SuitUp.toggle(w.AS), "Suit-up dismissed for 10 bots.")
    assert_contains(w.AS.patches["SuitUpIndoorOff"], "OFF: ")
    assert_contains(w.AS.patches["SuitUpIndoorOff"], "clock broke")
    assert_eq(w.AS.patches["SuitUp"], "on")
    assert_false(SuitUp.disabled)
    assert_eq(#w.AS.once, 1)
    assert_contains(w.AS.once[1], "SuitUpIndoorOff: ")
    SuitUp.clock = function() return w.now end
    SuitUp.toggle(w.AS)
    assert_eq(SuitUp.toggle(w.AS), "Suit-up dismissed for 10 bots.", "off until the next install")
    assert_eq(#w.AS.once, 1, "logged once")

    -- A throw during a check: the list is cleared; F8 goes on working.
    w = dismissed_world()
    local stow = HomeLocker.stow_worn_suit
    HomeLocker.stow_worn_suit = function() error("stow broke") end
    w.run_to(15)
    HomeLocker.stow_worn_suit = stow
    assert_eq(SuitUp.indoor_pending(), 0)
    assert_contains(w.AS.patches["SuitUpIndoorOff"], "stow broke")
    assert_eq(SuitUp.toggle(w.AS), "10 bots suiting up.")
    SuitUp.install(w.AS, true)
    assert_eq(w.AS.patches["SuitUpIndoorOff"], "on", "the next install switches it back on")

    -- Without home lockers (not loaded, or failed): any suit locker on the sub that takes it, homes or not.
    w = dismissed_world()
    place(w.suits["Rosina Little"], nil) -- Rosina's home is free now
    w.AS.HomeLocker = nil
    w.run_to(15)
    assert_eq(w.suits["Avril Gould"].Container, w.lockers[1877], "the first suit locker with room")
    local w2 = dismissed_world()
    HomeLocker.disabled = true
    place(w2.suits["Rosina Little"], nil)
    w2.run_to(15)
    assert_eq(w2.suits["Avril Gould"].Container, w2.lockers[1877])

    -- A failed hook install: FAILED, logged, and nothing is listed.
    local AS = make_env({}, {})
    _G.Hook = make_hook()
    local add = _G.Hook.Add
    _G.Hook.Add = function(event, id, fn)
        if id == "AssignedSuits.SuitUpIndoorOff" then error("no think") end
        return add(event, id, fn)
    end
    SuitUp.install(AS, true)
    assert_contains(AS.patches["SuitUpIndoorOff"], "FAILED: ")
    assert_eq(AS.patches["SuitUp"], "on")
    assert_true(SuitUp.indoor_broken)
end)

test("singleplayer F8: the controlled character gets the same order and dismissal; multiplayer skips it", function()
    local me = make_order_bot("Me", { is_bot = false })
    local bots = { make_order_bot("A"), make_order_bot("B") }
    local AS = suitup_world({ me, bots[1], bots[2] }, me)
    _G.Game = { IsSingleplayer = true }
    assert_eq(SuitUp.toggle(AS), "2 bots and your character suiting up.")
    assert_eq(#me.set_order_calls, 1)
    assert_nil(me.set_order_calls[1].order.OrderGiver, "the same giver-less order")
    assert_eq(SuitUp.toggle(AS), "Suit-up dismissed for 2 bots and your character.")
    assert_true(me.set_order_calls[2].order.dismissal_of ~= nil)
    assert_eq(#me.orders, 0)

    _G.Game = { IsSingleplayer = false }
    assert_eq(SuitUp.toggle(AS), "2 bots suiting up.", "multiplayer: a player's character is skipped")
    assert_eq(#me.set_order_calls, 2)
    SuitUp.toggle(AS)
    _G.Game = setmetatable({}, { __index = function() error("no game") end })
    assert_eq(SuitUp.toggle(AS), "2 bots suiting up.", "singleplayer unreadable: skipped")
    SuitUp.toggle(AS)
    _G.Game = { IsSingleplayer = true }
    me.IsDead = true
    assert_eq(SuitUp.toggle(AS), "2 bots suiting up.", "a dead controlled character is skipped")
    me.IsDead = false
    SuitUp.toggle(AS)
    local alone = make_order_bot("Alone", { is_bot = false })
    AS = suitup_world({ alone }, alone)
    _G.Game = { IsSingleplayer = true }
    assert_eq(SuitUp.toggle(AS), "Your character suiting up.")
    assert_eq(SuitUp.toggle(AS), "Suit-up dismissed for your character.")
    assert_eq(SuitUp.result_text("dismiss", 1, true), "Suit-up dismissed for 1 bot and your character.")
    assert_eq(SuitUp.result_text("issue", 0, false), "No bots to suit up.")
end)

test("indoor suits: a bot a remote player took over inside the window keeps its suit on", function()
    local w = dismissed_world()
    local bot = w.by_name["Avril Gould"]
    bot.IsBot = false
    w.run_to(30)
    assert_eq(worn_by(bot), w.suits["Avril Gould"], "never off a player's character")
    assert_nil(worn_by(w.by_name["Marcellus Craig"]), "the other bot's came off")
    bot.IsBot = true
    w.run_to(40)
    assert_nil(worn_by(bot), "handled like a bot again once the player left it")
end)

test("crew list and bot tiers keep to the crew's own team; a server counts both player teams", function()
    local me = make_char({ name = "Me", is_bot = false })
    local mate = make_char({ name = "Mate" })
    local enemy = make_char({ name = "Enemy" })
    local unknown = make_char({ name = "NoTeam" })
    me.TeamID, mate.TeamID, enemy.TeamID = "Team1", "Team1", "Team2"
    local old_character, old_game = _G.Character, _G.Game
    _G.Character = { Controlled = me, CharacterList = { me, mate, enemy, unknown } }
    _G.Game = { IsSingleplayer = true }
    local function names()
        local out = {}
        for _, entry in ipairs(Ownership.get_crew_list()) do out[#out + 1] = entry.name end
        table.sort(out)
        return table.concat(out, ",")
    end
    assert_eq(names(), "Mate,Me,NoTeam", "the other submarine's crew is not listed")
    assert_eq(Ownership.local_team(), "Team1")
    _G.Character.Controlled = nil
    assert_eq(Ownership.local_team(), "Team1", "singleplayer with no character: Team1")
    assert_eq(names(), "Mate,Me,NoTeam")
    _G.Game = { IsSingleplayer = false }
    assert_nil(Ownership.local_team(), "a server: no single team")
    assert_eq(names(), "Enemy,Mate,Me,NoTeam", "both player teams count on a server")
    _G.Character.Controlled = enemy
    assert_eq(names(), "Enemy,NoTeam", "a client sees its own team")
    assert_true(Ownership.on_crew_team(enemy, nil))
    assert_false(Ownership.on_crew_team(enemy, "Team1"))
    enemy.IsOnPlayerTeam = false
    assert_false(Ownership.on_crew_team(enemy, "Team2"), "not on a player team at all")
    _G.Character, _G.Game = old_character, old_game
end)

test("perf: times each whole-sub scan without changing anything; server or singleplayer only", function()
    local w = report_world()
    local ticks = 0
    local clock = HomeLocker.clock
    HomeLocker.clock = function()
        ticks = ticks + 1
        return ticks * 0.002
    end
    local before = {}
    for name, suit in pairs(w.suits) do before[name] = suit.Container end
    Commands.console({ "perf" }, w.AS)
    HomeLocker.clock = clock
    local logs = table.concat(w.AS.logs, "\n")
    assert_contains(logs, "diving suits: 11")
    assert_contains(logs, "Suit list (reads every item): ")
    assert_contains(logs, "Locker and suit survey")
    assert_contains(logs, "Home reservation rebuild")
    assert_contains(logs, " ms")
    for name, suit in pairs(w.suits) do assert_eq(suit.Container, before[name], name .. "'s suit did not move") end
    HomeLocker.authoritative = false
    w.AS.logs = {}
    Commands.console({ "perf" }, w.AS)
    HomeLocker.authoritative = true
    assert_list(w.AS.logs, { "assignedsuits perf only works on the server or in singleplayer." })
end)

test("F8 orders only the pressing player's team: an AI submarine's crew (Team2) gets no order", function()
    local me = make_order_bot("Me", { is_bot = false })
    local mine = { make_order_bot("A"), make_order_bot("B") }
    local enemy = { make_order_bot("E1"), make_order_bot("E2"), make_order_bot("E3") }
    me.TeamID = "Team1"
    for _, bot in ipairs(mine) do bot.TeamID = "Team1" end
    for _, bot in ipairs(enemy) do bot.TeamID = "Team2" end
    local unknown = make_order_bot("NoTeam") -- team unreadable: kept, as before
    local AS = suitup_world({ me, mine[1], enemy[1], mine[2], enemy[2], enemy[3], unknown }, me)
    _G.Game = { IsSingleplayer = true }
    assert_eq(SuitUp.toggle(AS), "3 bots and your character suiting up.")
    for _, bot in ipairs(enemy) do assert_eq(#bot.set_order_calls, 0, "the other sub's crew gets no order") end
    assert_eq(SuitUp.toggle(AS), "Suit-up dismissed for 3 bots and your character.")

    -- Multiplayer: the requesting client's character decides the team; with no sender it is Team1.
    _G.Game = { IsSingleplayer = false }
    assert_eq(SuitUp.crew_team({ Character = { TeamID = "Team2" } }), "Team2")
    assert_eq(SuitUp.crew_team({ TeamID = "Team2" }), "Team2", "a client with no character: its own team")
    _G.Character.Controlled = nil
    assert_eq(SuitUp.crew_team(nil), "Team1")
    assert_eq(SuitUp.crew_team({ TeamID = 2 }), "Team2", "a number, as the game gives it")
    assert_eq(SuitUp.toggle(AS, { Character = { TeamID = "Team2" } }), "4 bots suiting up.")
    for _, bot in ipairs(mine) do assert_eq(#bot.set_order_calls, 2, "Team1 bots untouched by a Team2 press") end
    assert_eq(#enemy[1].set_order_calls, 1)
    assert_eq(#SuitUp.eligible_bots(AS), 6, "no team given: every player-team bot, for dismiss_all")
end)

test("singleplayer watch: the controlled character's order lines, and the three rules skip it while controlled",
    function()
    local w = report_world({ singleplayer = true })
    local captain = w.captain
    w.console("watch")
    w.run_to(1)
    assert_eq(SuitUp.toggle(w.AS), "10 bots and your character suiting up.")
    w.run_to(80)
    local lines = w.console("watch", "stop")
    local abnormal = section(lines, "Abnormal:")
    assert_true(has_line(section(lines, "Timeline:"),
        "[00:01] Captain Hognose: got the suit-up order (player-controlled)"))
    assert_false(has_line(section(lines, "Timeline:"), "Captain Hognose: skipped"))
    assert_false(has_line(abnormal, "Captain Hognose"), "never suited while controlled: no 60-second line")
    assert_true(has_line(abnormal, "Williams Tate got the suit-up order at [00:01]"), "a bot still gets it")

    w.console("watch")
    w.run_to(81)
    SuitUp.toggle(w.AS) -- dismiss
    w.run_to(82)
    SuitUp.toggle(w.AS) -- the order again, inside this recording
    w.run_to(84)
    wear(captain, w.suits["Captain Hognose"])
    w.run_to(89)
    take_off(captain) -- while controlled: sampled at [00:10]
    wear(w.by_name["Williams Tate"], w.suits["Williams Tate"])
    w.run_to(91)
    _G.Character.Controlled = w.by_name["Artie Dolittle"] -- the player switches away; the captain is a bot now
    captain.IsBot = true
    w.run_to(92)
    wear(captain, w.suits["Captain Hognose"])
    w.run_to(94)
    take_off(w.by_name["Williams Tate"])
    w.run_to(96)
    take_off(captain) -- as a bot, still holding the order: sampled at [00:20]
    w.run_to(100)
    lines = w.console("watch", "stop")
    abnormal = section(lines, "Abnormal:")
    assert_false(has_line(abnormal, "Captain Hognose took its suit off at [00:10]"), "taken off while controlled")
    assert_true(has_line(abnormal, "Captain Hognose took its suit off at [00:20]"), "taken off as a bot")
    assert_true(has_line(abnormal, "Williams Tate took its suit off at [00:15]"), "control: a bot is reported")
    _G.Character.Controlled = captain
    captain.IsBot = false

    w.console("watch")
    wear(captain, w.suits["Captain Hognose"])
    w.run_to(105)
    assert_eq(SuitUp.toggle(w.AS), "Suit-up dismissed for 10 bots and your character; 2 indoor suits will come off.")
    w.run_to(230)
    lines = w.console("watch", "stop")
    abnormal = section(lines, "Abnormal:")
    assert_true(has_line(section(lines, "Timeline:"), "Captain Hognose: lost the suit-up order (player-controlled)"))
    assert_false(has_line(abnormal, "Captain Hognose still suited"), "still suited while controlled")
    assert_true(has_line(abnormal, "Avril Gould still suited"), "control: an unsafe indoor-suited bot is reported")
end)

test("indoor suits: never off a character the player controls; once the player switches away it is handled", function()
    local w = report_world({ singleplayer = true })
    make_safe(w)
    local captain = w.captain
    local pucs = home_suit("PUCS", "Captain Hognose", INDOOR_TAGS)
    pucs.ID = 2703
    HomeLocker.set_home(pucs, w.lockers[3092])
    local list = Ownership.to_array(_G.Item.ItemList)
    list[#list + 1] = pucs
    _G.Item.ItemList = list
    wear(captain, pucs)
    w.run_to(1)
    SuitUp.toggle(w.AS)
    w.run_to(10)
    assert_eq(SuitUp.toggle(w.AS), "Suit-up dismissed for 10 bots and your character; 3 indoor suits will come off.")
    w.run_to(20)
    assert_eq(worn_by(captain), pucs, "the player's own character keeps it")
    assert_eq(SuitUp.indoor_pending(), 1)
    captain.IsBot = true
    _G.Character.Controlled = w.by_name["Williams Tate"] -- the player switches away
    w.run_to(25)
    assert_eq(pucs.Container, w.lockers[3092], "handled like any bot")
    assert_eq(SuitUp.indoor_pending(), 0)
end)

test("watch commands: start, restart, report, stop, usage, server only; the status key", function()
    local AS = make_env({}, {})
    Commands.console({ "watch" }, AS)
    Commands.console({ "watch", "bogus" }, AS)
    assert_list(AS.logs, { "Watch only works on the server or in singleplayer.", Commands.WATCH_USAGE })
    _G.Hook = make_hook()
    Watch.install(AS, false)
    assert_nil(AS.patches["Watch"], "a client has no watch")
    assert_eq(#_G.Hook.adds, 0)

    local w = watch_world()
    assert_true(hook_by_id(w.hook, "AssignedSuits.WatchSample") ~= nil, "the sampler is a think hook")
    assert_list(w.console("watch", "report"), { Watch.NO_RECORDING })
    assert_list(w.console("watch", "stop"), { Watch.NO_RECORDING })
    assert_nil(next(w.files), "no recording, no file")
    local started = w.console("watch")
    assert_eq(#started, 2)
    assert_contains(started[2], "then type assignedsuits watch stop. It stops by itself after 10 minutes, 2000 events")
    w.run_to(3)
    SuitUp.toggle(w.AS)
    assert_eq(w.console("watch")[1], "Watch restarted; the earlier recording is dropped.")
    w.run_to(4)
    local report = w.console("watch", "REPORT")
    assert_eq(report[2], "Still recording.")
    assert_false(has_line(report, "issue: 9 bots"), "the restart dropped the earlier recording")
    assert_nil(next(w.files), "watch report writes nothing")
    assert_true(Watch.active, "and does not stop the recording")
    SuitUp.toggle(w.AS)
    local stopped = w.console("watch", " Stop ")
    assert_true(has_line(stopped, "[00:01] F8: dismiss: Suit-up dismissed for 9 bots."))
    assert_eq(stopped[#stopped], "Watch report written to " .. WATCH_FILE)
    assert_false(Watch.active)
    assert_list(w.console("watch", "start"), { Commands.WATCH_USAGE })
end)

test("watch report: zero events, and a file that cannot be written", function()
    local AS = home_world({}, {})
    Watch.install(AS, true)
    _G.Game.SaveFolder = "C:/Saves"
    _G.File = { Write = function() error("disk full", 0) end }
    Commands.console({ "watch" }, AS)
    AS.logs = {}
    Commands.console({ "watch", "stop" }, AS)
    assert_list(AS.logs, {
        "Assigned Suits watch: 00:00 recorded, 0 events.", "Stopped with assignedsuits watch stop.", "homeLockers=true",
        "Every feature is on.", "Container search hooks: before 0, after 0, for suits 0.", "Abnormal:",
        "Nothing abnormal.", "Timeline:", "No events.",
        "Could not write the watch report: disk full",
    })
    _G.Game.SaveFolder = nil
    AS.logs = {}
    Commands.console({ "watch", "stop" }, AS)
    assert_contains(AS.logs[#AS.logs], "Could not write the watch report: ")
end)

test("watch off: each recording call returns after one comparison, reading no argument and no clock", function()
    local AS = make_env({}, {})
    _G.Hook = make_hook()
    Watch.install(AS, true)
    local reads, clock_reads = 0, 0
    -- Lazy details: these functions run only if the watch looks at its arguments.
    local probe = setmetatable({}, {
        __index = function() reads = reads + 1 end,
        __len = function() reads = reads + 1 return 0 end,
        __tostring = function() reads = reads + 1 return "probe" end,
    })
    Watch.clock = function() clock_reads = clock_reads + 1 return 0 end
    Watch.f8("issue", probe, probe)
    Watch.f8_text(probe, probe)
    Watch.suit_choice(probe, "own")
    Watch.find_before(probe)
    Watch.find_after(probe)
    Watch.put(probe, probe, probe)
    Watch.tidy("auto", probe)
    Watch.error(probe, probe)
    Watch.indoor_off(probe, probe, probe)
    Watch.round_end()
    assert_eq(reads, 0, "no argument read")
    assert_eq(clock_reads, 0, "no clock read")
    AS.SuitUp = probe
    hook_by_id(_G.Hook, "AssignedSuits.WatchSample")()
    assert_eq(clock_reads, 0, "the idle sampler does not even read the clock")
    assert_eq(reads, 0, "and samples nothing")
    AS.log_once("Ctx", "err")
    assert_list(AS.once, { "Ctx: err" }, "log_once still logs")
    assert_list(Watch.report(), { Watch.NO_RECORDING })
end)

test("watch limits: it stops itself at MAX_SECONDS, at MAX_EVENTS and at round end, logs one line, says why",
    function()
    local w = watch_world()
    w.console("watch")
    w.run_to(Watch.MAX_SECONDS - 1)
    assert_true(Watch.active)
    w.AS.logs = {}
    w.run_to(Watch.MAX_SECONDS)
    assert_false(Watch.active, "the sampler stops it at the time limit")
    assert_list(w.AS.logs, {
        "watch stopped at the time limit (600 seconds); type assignedsuits watch stop for the report.",
    })
    SuitUp.toggle(w.AS)
    local lines = w.console("watch", "report")
    assert_eq(lines[1], "Assigned Suits watch: 10:00 recorded, 0 events.")
    assert_eq(lines[2], "Stopped at the time limit (600 seconds).")

    -- An event past the limit is not added, even before the sampler's next turn.
    w.console("watch")
    w.now = w.now + Watch.MAX_SECONDS
    w.AS.logs = {}
    SuitUp.toggle(w.AS)
    assert_false(Watch.active)
    assert_eq(#w.AS.logs, 1)
    assert_eq(w.console("watch", "report")[1], "Assigned Suits watch: 10:00 recorded, 0 events.")

    Watch.MAX_EVENTS = 5
    w.console("watch")
    w.AS.logs = {}
    SuitUp.toggle(w.AS)
    assert_false(Watch.active, "stopped at the event limit")
    assert_list(w.AS.logs, {
        "watch stopped at the event limit (5 events); type assignedsuits watch stop for the report.",
    })
    lines = w.console("watch", "stop")
    assert_eq(lines[1], "Assigned Suits watch: 00:00 recorded, 5 events.")
    assert_eq(lines[2], "Stopped at the event limit (5 events).")
    Watch.MAX_EVENTS = WATCH_LIMITS.MAX_EVENTS

    w.console("watch")
    local round_end = nil
    for _, add in ipairs(w.hook.adds) do
        if add.id == "AssignedSuits.WatchRoundEnd" then round_end = add end
    end
    assert_eq(round_end.event, "roundEnd")
    w.AS.logs = {}
    round_end.fn()
    assert_false(Watch.active)
    assert_list(w.AS.logs, { "watch stopped at round end; type assignedsuits watch stop for the report." })
    assert_eq(w.console("watch", "report")[2], "Stopped at round end.")
    round_end.fn()
    assert_eq(#w.AS.logs, #w.console("watch", "report"), "a second round end logs nothing")
end)

test("watch: identical put-away decisions within 5 seconds of the first count on it; from 5 seconds a new event",
    function()
    local w = watch_world()
    w.console("watch")
    local bot, suit = w.bots[3], w.suits[3]
    place(suit, nil)
    for _, t in ipairs({ 10, 14.9, 15, 19.5 }) do
        w.now = t
        find_call(w.hook, bot, suit, w.lockers[11])
    end
    find_call(w.hook, w.bots[4], suit, w.lockers[11]) -- another bot asking: its own event
    local timeline = section(w.console("watch", "report"), "Timeline:")
    assert_list(timeline, {
        "[00:10] Bot 3: Suit 3 #2003: home: Locker 3 #1003 (Airlock) (x2)",
        "[00:15] Bot 3: Suit 3 #2003: home: Locker 3 #1003 (Airlock) (x2)",
        "[00:19] Bot 4: Suit 3 #2003: home: Locker 3 #1003 (Airlock)",
    })
end)

test("watch: every put-away outcome and the first filter an unusable home fails, without a second path check",
    function()
    local AS, hook, bot, suit, home = path_world()
    local other = make_locker("Other")
    local now = 0
    Watch.clock = function() return now end
    Watch.install(AS, true)
    Watch.start(AS)
    local function ask(pick, ignored)
        now = now + 10
        return run_find(hook, bot, suit, ignored, pick)
    end
    ask(other)
    home.interactable = false
    ask(other)
    home.interactable = true
    home.can_put = false
    ask(other)
    home.can_put = true
    home.WorldPosition = { X = 20000, Y = 0 }
    ask(other)
    home.WorldPosition = { X = 500, Y = 0 }
    home.Submarine = make_sub("Shuttle")
    ask(other)
    home.Submarine = MAIN_SUB
    home.should = false
    ask(other)
    home.should = true
    ask(other, { home })
    bot.AIController = path_ai({ unreachable = true })
    _G.LuaUserData.IsTargetType = function(obj) return obj.is_human == true end
    ask(other)
    assert_eq(#bot.AIController.calls, 1, "the After hook's path check only; the watch runs none")
    HomeLocker.path_broken = true
    home.access = false
    ask(other)
    home.access = true
    home.Removed = true
    ask(other)
    home.Removed = false
    local homeless = home_suit("homeless", BOT_NAME)
    now = now + 10
    run_find(hook, bot, homeless, nil, other)
    local spare = home_suit("spare")
    run_find(hook, bot, spare, nil, other)
    run_find(hook, bot, make_item({ name = "tank", tags = TANK_TAGS }), nil, other)
    AS.Config.homeLockers = false
    now = now + 10
    run_find(hook, bot, suit, nil, other)
    local id = "#" .. suit.ID
    assert_list(section(Watch.report(), "Timeline:"), {
        "[00:10] " .. BOT_NAME .. ": suit " .. id .. ": home: Home #" .. home.ID .. " (Airlock)",
        "[00:20] " .. BOT_NAME .. ": suit " .. id .. ": vanilla pick: home unusable (not interactable)",
        "[00:30] " .. BOT_NAME .. ": suit " .. id .. ": vanilla pick: home unusable (full)",
        "[00:40] " .. BOT_NAME .. ": suit " .. id .. ": vanilla pick: home unusable (too far)",
        "[00:50] " .. BOT_NAME .. ": suit " .. id .. ": vanilla pick: home unusable (not on this sub)",
        "[01:00] " .. BOT_NAME .. ": suit " .. id .. ": vanilla pick: home unusable (priority 0)",
        "[01:10] " .. BOT_NAME .. ": suit " .. id .. ": vanilla pick: home unusable (unknown)",
        "[01:20] " .. BOT_NAME .. ": suit " .. id .. ": vanilla pick: home unusable (no path)",
        "[01:30] " .. BOT_NAME .. ": suit " .. id .. ": vanilla pick: home unusable (not interactable)",
        "[01:40] " .. BOT_NAME .. ": suit " .. id .. ": vanilla pick: home unusable (gone)",
        "[01:50] " .. BOT_NAME .. ": homeless #" .. homeless.ID .. ": no home yet",
        "[01:50] " .. BOT_NAME .. ": spare #" .. spare.ID .. ": vanilla pick: unassigned",
        "[02:00] " .. BOT_NAME .. ": suit " .. id .. ": setting off",
    })

    -- The reservation: a spare diverted to another locker, or left out with nowhere to go (only that is abnormal).
    local w = reserved_world()
    Watch.install(w.AS, true)
    Watch.start(w.AS)
    run_chain(w, w.spare, nil, w.a)
    w.b.can_put = false
    w.now = 2
    run_chain(w, w.spare, nil, w.a)
    run_chain(w, make_item({ name = "tank", tags = TANK_TAGS }), nil, w.a)
    local lines = Watch.report()
    assert_list(section(lines, "Timeline:"), {
        "[00:00] " .. BOT_NAME .. ": spare #" .. w.spare.ID .. ": diverted from a reserved home to Locker B #"
            .. w.b.ID .. " (Airlock)",
        "[00:00] " .. BOT_NAME .. ": spare #" .. w.spare.ID .. ": no container: left out of a reserved home",
    })
    assert_true(has_line(section(lines, "Abnormal:"), "spare #" .. w.spare.ID .. " was dropped by a reservation"))
    assert_false(has_line(section(lines, "Abnormal:"), "diverted"))
end)

test("watch: while the reservation's scan is still searching nothing is recorded as its answer; the answer once",
    function()
    local w = reserved_world()
    Watch.install(w.AS, true)
    Watch.start(w.AS)
    HomeLocker.SCAN_BUDGET_SECONDS = 0
    local searching = 0
    for _ = 1, 20 do
        local chain = run_chain(w, w.spare, nil, w.a)
        if chain.result == true then break end
        searching = searching + 1
        scan_think(w)
    end
    assert_true(searching > 1, "control: several still-searching calls")
    local lines = Watch.report()
    local timeline = section(lines, "Timeline:")
    assert_false(has_line(timeline, "no container"), "still searching is not \"no container\"")
    assert_false(has_line(timeline, "vanilla pick"), "nor a pick of vanilla's, which never ran")
    assert_false(has_line(section(lines, "Abnormal:"), "dropped by a reservation"))
    local diverted = 0
    for _, line in ipairs(timeline) do
        if string.find(line, "diverted from a reserved home to Locker B", 1, true) then diverted = diverted + 1 end
    end
    assert_eq(diverted, 1, "the answer, once")
end)

test("watch: each suit put in a container, who put it there, and whether it is the suit's home", function()
    local w = watch_world()
    local bots, suits, lockers = w.bots, w.suits, w.lockers
    w.console("watch")
    w.now = 7
    place(suits[4], nil)
    w.put(lockers[4].OwnInventory, suits[4], bots[4])
    w.put(lockers[11].OwnInventory, suits[5], nil)
    w.put(lockers[11].OwnInventory, suits[6], w.captain)
    w.put(lockers[1].OwnInventory, w.spares[2], bots[1])
    w.put(lockers[9].OwnInventory, w.homeless[1], bots[1])
    w.put({ Owner = bots[7] }, suits[7], bots[7]) -- picked up or worn: not a container
    w.put(lockers[1].OwnInventory, w.junk, bots[1]) -- not a suit
    local lines = w.console("watch", "report")
    local bypass = "; not through the game's container search (another mod placed it)"
    assert_list(section(lines, "Timeline:"), {
        "[00:07] Bot 4: put Suit 4 #2004 (Bot 4's) in Locker 4 #1004 (Airlock), its home" .. bypass,
        "[00:07] tidy: put Suit 5 #2005 (Bot 5's) in Spare Locker #1011 (Airlock), not its home"
            .. " (Locker 5 #1005 (Airlock))",
        "[00:07] player: put Suit 6 #2006 (Bot 6's) in Spare Locker #1011 (Airlock), its home",
        "[00:07] Bot 1: put Spare B #2014 (unassigned) in Locker 1 #1001 (Airlock); it has no home" .. bypass,
        "[00:07] Bot 1: put Homeless A #2011 (Bot 1's) in Locker 9 #1009 (Airlock); it has no home" .. bypass,
    })
    assert_eq(lines[6], "3 put-aways bypassed the game's container search, so home lockers and reservations could"
        .. " not act on them.", "bot puts only: tidy and player puts never count")
    local abnormal = section(lines, "Abnormal:")
    assert_true(has_line(abnormal, "Suit 5 #2005 went to Spare Locker #1011 (Airlock), not its home Locker 5 #1005"
        .. " (Airlock) (put by tidy at [00:07]); last decision: no put-away decision recorded."))
    assert_false(has_line(abnormal, " went to Locker"), "a suit put in its home, or one with no home, is fine")
    assert_false(has_line(abnormal, "Suit 6 #2006 went"), "a player's put moves the home first")
end)

test("watch: the bot suit preference's choice (suit, owner, tier) and each tier escalation", function()
    local AS, hook = install_ai()
    Watch.install(AS, true)
    Watch.start(AS)
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    finish_empty(hook, obj) -- own suit unreachable: escalates to unassigned
    obj.targetItem = s.free
    run_patch(hook, "HandlePotentialItems", obj, { deltaTime = 0.1 })
    run_patch(hook, "HandlePotentialItems", obj, { deltaTime = 0.1 })
    local other_bot = make_objective(make_bot(OTHER_NAME, s.list))
    run_patch(hook, "FindTargetItemBefore", other_bot)
    other_bot.targetItem = s.other
    run_patch(hook, "HandlePotentialItems", other_bot, { deltaTime = 0.1 })
    local third = make_objective(make_bot("Third Bot", { s.other })) -- only another's suit on its sub
    run_patch(hook, "FindTargetItemBefore", third)
    third.targetItem = s.other
    run_patch(hook, "HandlePotentialItems", third, { deltaTime = 0.1 })
    local unsteered = make_objective(make_bot("Mask Seeker", s.list))
    unsteered.targetItem = s.own
    run_patch(hook, "HandlePotentialItems", unsteered, { deltaTime = 0.1 }) -- not a search the mod steers
    local timeline = section(Watch.report(), "Timeline:")
    assert_list(timeline, {
        "[00:00] " .. BOT_NAME .. ": found no reachable suit in its tier; now trying unassigned suits",
        "[00:00] " .. BOT_NAME .. ": chose free #" .. s.free.ID .. " (unassigned, tier unassigned) (x2)",
        "[00:00] " .. OTHER_NAME .. ": chose other #" .. s.other.ID .. " (" .. OTHER_NAME .. "'s, tier own)",
        "[00:00] Third Bot: chose other #" .. s.other.ID .. " (" .. OTHER_NAME .. "'s, tier another's)",
    })
    assert_eq(obj.targetItem, s.free, "the choice is untouched")
end)

test("watch: a bot in another crew member's suit is abnormal only while its own or an unassigned one was usable",
    function()
    local w = watch_world()
    local bots, suits = w.bots, w.suits
    w.console("watch")
    w.run_to(4)
    wear(bots[9], suits[10]) -- its own suit sits in Locker 9
    suits[6].Removed = true
    wear(bots[6], suits[5]) -- its own is gone, the spares are on the floor
    w.run_to(9)
    w.spares[1].Removed, w.spares[2].Removed = true, true
    suits[8].Removed = true
    wear(bots[8], suits[7]) -- no own suit and no unassigned one left
    w.run_to(10)
    local lines = w.console("watch", "stop")
    local abnormal = section(lines, "Abnormal:")
    assert_true(has_line(abnormal, "Bot 9 took another crew member's suit at [00:05]: now wears Suit 10 #2010"
        .. " (Bot 10's); its own suit was on the sub."))
    assert_true(has_line(abnormal, "Bot 6 took another crew member's suit at [00:05]: now wears Suit 5 #2005"
        .. " (Bot 5's); an unassigned suit was on the sub."))
    assert_false(has_line(abnormal, "Bot 8 took"))
    assert_true(has_line(section(lines, "Timeline:"), "[00:10] Bot 8: now wears Suit 7 #2007 (Bot 7's)"))
end)

test("watch: not flagged when the recording ends first, the order is dismissed first, or the suit comes off",
    function()
    local w = watch_world()
    local AS, bots, suits = w.AS, w.bots, w.suits
    w.console("watch")
    w.run_to(1)
    SuitUp.toggle(AS)
    w.run_to(30)
    local abnormal = section(w.console("watch", "stop"), "Abnormal:")
    assert_false(has_line(abnormal, "got the suit-up order"), "stopped before 60 seconds")

    w.console("watch")
    w.run_to(31)
    wear(bots[1], suits[1])
    w.run_to(40)
    SuitUp.toggle(AS) -- dismiss, Bot 1 suited
    w.run_to(150)
    abnormal = section(w.console("watch", "stop"), "Abnormal:")
    assert_false(has_line(abnormal, "still suited"), "stopped before 120 seconds")

    w.console("watch")
    w.run_to(151)
    SuitUp.toggle(AS) -- issue
    w.run_to(180)
    SuitUp.toggle(AS) -- dismissed before 60 seconds
    w.run_to(190)
    take_off(bots[1])
    w.run_to(400)
    local lines = w.console("watch", "stop")
    abnormal = section(lines, "Abnormal:")
    assert_false(has_line(abnormal, "got the suit-up order"), "dismissed before 60 seconds")
    assert_false(has_line(abnormal, "still suited"), "took its suit off")
    assert_true(has_line(section(lines, "Timeline:"), "Bot 1: took its suit off"))
end)

test("watch: tidy runs that moved or could not move something, F8 presses refused or failed, and errors", function()
    stub_permissions()
    local w = watch_world()
    local AS, suits, lockers = w.AS, w.suits, w.lockers
    w.console("watch")
    w.console("tidy") -- nothing to tidy: no event
    AS.Watch.tidy("auto", { "Suit -> Bob: not aboard (at Colony), left alone", "Tidied 0 suits; 1 not aboard." })
    movable(suits[3], { n = 0 })
    place(suits[3], lockers[11])
    w.console("tidy")
    w.junk.Container = lockers[2]
    place(suits[2], lockers[11])
    w.now = 3
    w.console("tidy")
    w.now = 4
    local crewmate = make_client(make_char({ name = "Bob", is_bot = false }))
    assert_eq(SuitUp.handle_request(crewmate, AS), SuitUp.REFUSE)
    _G.OrderPrefab = clr_property({}, "Prefabs", function() return {} end)
    assert_eq(SuitUp.toggle(AS), SuitUp.OFF_TEXT)
    assert_eq(SuitUp.toggle(AS), SuitUp.OFF_TEXT)
    HomeLocker.disable(AS, "HomeLockerContainer", "boom\nstack line")
    HomeLocker.disable(AS, "HomeLockerContainer", "boom\nstack line")
    local lines = w.console("watch", "report")
    assert_contains(lines[4], "HomeLockers=OFF: disabled after an error in HomeLockerContainer")
    assert_contains(lines[4], "SuitUp=OFF: disabled after an error in SuitUp")
    local timeline = section(lines, "Timeline:")
    -- The prefab error carries the file position Lua adds; compare up to it.
    assert_true(string.find(timeline[6], "^%[00:04%] error: SuitUp: .*order prefab prepareforexpedition not found$")
        ~= nil, timeline[6])
    timeline[6] = "error: SuitUp"
    assert_list(timeline, {
        "[00:00] manual tidy: Suit 3 -> Bot 3: Locker 11 to its home, Locker 3",
        "[00:00] manual tidy: Tidied 1 suit.",
        "[00:03] manual tidy: Suit 2 -> Bot 2: stays in Locker 11 (its home, Locker 2, is full)",
        "[00:03] manual tidy: Tidied 0 suits; 1 could not go home (run assignedsuits homes).",
        "[00:04] F8 by Bob: " .. SuitUp.REFUSE,
        "error: SuitUp",
        "[00:04] F8: " .. SuitUp.OFF_TEXT,
        "[00:04] F8: " .. SuitUp.OFF_TEXT,
        "[00:04] error: HomeLockerContainer: boom",
    })
    local abnormal = section(lines, "Abnormal:")
    assert_eq(#abnormal, 4, "home lockers are off now, so no mix-up lines")
    assert_eq(abnormal[1], "manual tidy at [00:03]: Suit 2 -> Bot 2: stays in Locker 11 (its home, Locker 2, is full)")
    assert_eq(abnormal[2], "manual tidy at [00:03]: Tidied 0 suits; 1 could not go home (run assignedsuits homes).")
    assert_contains(abnormal[3], "Error at [00:04]: SuitUp: ")
    assert_eq(abnormal[4], "Error at [00:04]: HomeLockerContainer: boom")
    assert_eq(#AS.once, 3, "each log_once still logs")
end)

test("watch fail-safe: a throw inside the watch never reaches F8; it stops, logs once, OFF until the next install",
    function()
    local player = make_char({ name = "Cooper", is_bot = false })
    local controlled_bot = make_order_bot("Controlled")
    local bots = {
        make_order_bot("A"), make_order_bot("B"),
        make_order_bot("Vanilla", { orders = { make_order("prepareforexpedition", player) } }),
        controlled_bot,
    }
    local AS, prefab = suitup_world({ player, table.unpack(bots) }, controlled_bot)
    _G.Hook = make_hook()
    AS.patches["SuitUp"] = "on"
    Watch.install(AS, true)
    Watch.start(AS)
    Watch.clock = function() error("clock broke") end
    assert_eq(SuitUp.toggle(AS), "2 bots suiting up.")
    assert_list(prefab.create_calls, { 0, 0 })
    for i = 1, 2 do
        assert_eq(#bots[i].set_order_calls, 1)
        assert_eq(bots[i].set_order_calls[1].order.ManualPriority, 3)
    end
    assert_eq(#bots[3].set_order_calls, 0)
    assert_false(SuitUp.disabled)
    assert_eq(AS.patches["SuitUp"], "on")
    assert_false(Watch.active)
    assert_contains(AS.patches["Watch"], "OFF: ")
    assert_contains(AS.patches["Watch"], "clock broke")
    assert_eq(#AS.once, 1)
    assert_contains(AS.once[1], "Watch: ")
    assert_eq(SuitUp.toggle(AS), "Suit-up dismissed for 2 bots.")
    assert_eq(#AS.once, 1, "logged once")
    assert_list(Watch.start(AS), { Watch.BROKEN_TEXT })
    Watch.clock = function() return 0 end
    assert_contains(Watch.report()[2], "Stopped after an error: ")

    -- The sampler and the report: the same.
    Watch.install(AS, true)
    assert_eq(AS.patches["Watch"], "on", "the next install switches it back on")
    assert_false(Watch.broken)
    Watch.start(AS)
    AS.SuitUp = { eligible_bots = function() error("crew list broke") end }
    Watch.clock = function() return 5 end
    hook_by_id(_G.Hook, "AssignedSuits.WatchSample")()
    assert_false(Watch.active)
    assert_contains(AS.patches["Watch"], "crew list broke")
    AS.SuitUp = SuitUp
    Watch.install(AS, true)
    Watch.start(AS)
    local config = AS.Config
    AS.Config = setmetatable({}, { __index = function() error("config broke") end })
    local lines = Watch.report()
    AS.Config = config
    assert_eq(#lines, 1)
    assert_contains(lines[1], "Could not build the watch report: ")
    assert_contains(AS.patches["Watch"], "config broke")
    assert_false(Watch.active)
end)

test("watch fail-safe: a throw while the reservation and the home override run changes none of their writes",
    function()
    -- The reservation scenario: C would outscore B but is on vanilla's ignored list.
    local c = make_locker("Locker C", CABINET_TAGS)
    c.restricted = true
    local w = reserved_world({ c })
    Watch.install(w.AS, true)
    Watch.start(w.AS)
    local broken = setmetatable({}, { __index = function(_, key) error("ownership broke: " .. tostring(key)) end })
    w.AS.Ownership = broken -- the watch's view only; home lockers keep their own
    local writes, values = run_before(w, w.spare, clr_enumerable({ c }))
    assert_list(writes, { "suitableContainer", "ReturnValue", "PreventExecution" })
    assert_eq(values.suitableContainer, w.b)
    assert_true(values.ReturnValue)
    assert_true(values.PreventExecution)
    assert_eq(values.itemIndex, 0)
    assert_false(HomeLocker.reserve_off)
    assert_eq(w.AS.patches["HomeLockerReserve"], "on")
    assert_contains(w.AS.patches["Watch"], "ownership broke")
    assert_false(Watch.active)

    w.AS.Ownership = Ownership
    Watch.install(w.AS, true)
    Watch.start(w.AS)
    w.AS.Ownership = broken
    local chain = run_chain(w, w.mechanic_suit, nil, w.b)
    assert_eq(chain.slot, w.a, "the home override still wins")
    assert_true(chain.result)
    assert_list(chain.after, { "suitableContainer", "ReturnValue" })
    assert_eq(w.AS.patches["HomeLockerContainer"], "on")
    assert_false(HomeLocker.disabled)
    assert_contains(w.AS.patches["Watch"], "ownership broke")
    assert_false(Watch.active)
    w.AS.Ownership = Ownership
end)

test("init.lua loads the watch and installs it on the server", function()
    _G.SERVER = true
    _G.CLIENT = false
    _G.Game = { SaveFolder = "C:/Saves", IsSingleplayer = false, AddCommand = function() end }
    _G.File = { Exists = function() return false end, Write = function() end }
    _G.json = { serialize = function() return "{}" end }
    _G.Hook = make_hook()
    _G.LuaUserData = { RegisterType = function() return {} end, MakeFieldAccessible = function() end }
    _G.Descriptors = { ["Barotrauma.AIObjectiveGetItem"] = {} }
    _G.Networking = { Receive = function() end }
    local real_print = print
    _G.print = function() end
    local ok, err = pcall(function() assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT) end)
    _G.print = real_print
    assert_true(ok, tostring(err))
    local AS = _G.AssignedSuits
    assert_eq(AS.patches["Watch"], "on")
    assert_eq(AS.patches["SuitUpIndoorOff"], "on")
    assert_true(AS.Config.dismissIndoorSuits, "a new config: on")
    assert_true(hook_by_id(_G.Hook, "AssignedSuits.WatchSample") ~= nil)
    assert_true(AS.log_once_unwatched ~= nil, "log_once records while watching")
end)

-- Tests: K. the Mod Settings page (the two keys and the indoor-suits checkbox) -------------------------------------

-- A LuaCs SettingControl. IsHit and GetStringValue are called with a colon, so they get the setting as self.
local function key_setting(name)
    local setting = { name = name, hit = false, polls = 0, throws = nil, no_name = false }
    function setting:IsHit()
        self.polls = self.polls + 1
        if self.throws ~= nil then error(self.throws, 0) end
        return self.hit
    end
    function setting:GetStringValue()
        if self.no_name then error("no member GetStringValue", 0) end
        return self.name
    end
    return setting
end

-- The page as LuaCs serves it: the package among the enabled ones (found by name), the kind tables LuaCs puts in
-- the globals, and ConfigService.TryGetConfig(kind, package, name) returning found, setting.
local function stub_settings_page()
    local package = { Name = "Assigned Suits" }
    local page = {
        settings = {
            PickerKey = key_setting("F6"),
            SuitUpKey = key_setting("F9"),
            DismissIndoorSuits = { Value = true },
        },
        lookups = {},
    }
    _G.SettingControl = { kind = "control" }
    _G.SettingBase = { Boolean = { kind = "bool" } }
    local kinds = { PickerKey = _G.SettingControl, SuitUpKey = _G.SettingControl,
        DismissIndoorSuits = _G.SettingBase.Boolean }
    _G.ContentPackageManager = { EnabledPackages = { All = { { Name = "LuaCsForBarotrauma" }, package } } }
    _G.ConfigService = {
        TryGetConfig = function(kind, pkg, name)
            page.lookups[#page.lookups + 1] = name
            local setting = page.settings[name]
            if pkg ~= package or setting == nil or kind ~= kinds[name] then return false, nil end
            return true, setting
        end,
    }
    return page
end

-- PlayerInput for the JSON keys: `hit` is the key hit this frame, `held` the keys held down.
local function stub_json_input(hit, held)
    held = held or {}
    _G.Keys = setmetatable({}, { __index = function(_, key) return key end })
    _G.PlayerInput = {
        KeyHit = function(key) return key == hit end,
        KeyDown = function(key) return held[key] == true end,
    }
end

local function install_ui(AS)
    _G.CLIENT = true
    _G.Hook = make_hook()
    _G.LuaUserData = { RegisterType = function() end, CreateStatic = function() return function() return {} end end }
    UI.install(AS)
    return _G.Hook
end

local function fallback_line(why, hotkey)
    return "key settings unavailable (" .. why .. "); using hotkey=" .. (hotkey or "F7")
        .. ", suitUpHotkey=F8 from AssignedSuits.json"
end

test("key settings: both keys and the checkbox read once at install by package name; the think hook polls the keys",
    function()
    local AS = make_env({}, {})
    local page = stub_settings_page()
    stub_json_input("F7") -- the JSON picker key is hit every frame: it does nothing while the page is in force
    local hook = install_ui(AS)
    assert_list(page.lookups, { "PickerKey", "SuitUpKey", "DismissIndoorSuits" })
    assert_eq(AS.patches["KeySettings"], "on")
    assert_eq(#AS.logs, 0, "no fallback line")
    assert_eq(page.settings.PickerKey.polls, 1, "probed once at install")
    assert_eq(page.settings.SuitUpKey.polls, 1, "probed once at install")
    local requests, notes = 0, {}
    AS.SuitUp = { request = function() requests = requests + 1 return "suiting up" end }
    _G.Game.RoundStarted = true
    _G.GUI = { KeyboardDispatcher = {}, AddMessage = function(text) notes[#notes + 1] = text end }
    _G.Color = function() return {} end
    local think = hook_by_id(hook, "AssignedSuits.UIThink")
    think()
    assert_eq(requests, 0, "the JSON key does nothing while the page is in force")
    assert_eq(#notes, 0)
    page.settings.SuitUpKey.hit = true
    think()
    assert_eq(requests, 1, "the page's suit-up key")
    assert_eq(notes[1], "suiting up")
    page.settings.SuitUpKey.hit = false
    page.settings.PickerKey.hit = true
    think()
    assert_eq(requests, 1)
    assert_eq(notes[2], "Hover a diving suit slot, focus a suit, or wear one to assign it.", "the picker path")
    assert_eq(page.settings.PickerKey.polls, 4, "the probe, then once per frame")
end)

test("key settings: no press while typing in chat or with an input-blocking menu open", function()
    local AS = make_env({}, {})
    local page = stub_settings_page()
    local hook = install_ui(AS)
    local requests = 0
    AS.SuitUp = { request = function() requests = requests + 1 end }
    _G.Game.RoundStarted = true
    page.settings.SuitUpKey.hit = true
    local think = hook_by_id(hook, "AssignedSuits.UIThink")
    _G.GUI = { KeyboardDispatcher = { Subscriber = {} } }
    think()
    assert_eq(requests, 0, "typing in chat")
    _G.GUI = { KeyboardDispatcher = {}, InputBlockingMenuOpen = true }
    think()
    assert_eq(requests, 0, "an input-blocking menu")
    _G.GUI.InputBlockingMenuOpen = false
    think()
    assert_eq(requests, 1, "the same press with nothing blocking")
end)

test("key settings fallback: each cause gives one log line, KeySettings=OFF and the JSON keys, modifiers included",
    function()
    local cases = {
        { why = "no ConfigService in this LuaCs", setup = function() _G.ConfigService = nil end },
        { why = "package Assigned Suits not found",
            setup = function() _G.ContentPackageManager.EnabledPackages.All = { { Name = "Other" } } end },
        { why = "setting SuitUpKey not found", setup = function(page) page.settings.SuitUpKey = nil end },
        { why = "boom", setup = function(page) page.settings.PickerKey.throws = "boom\nstack line" end },
    }
    for _, case in ipairs(cases) do
        UI.settings = nil
        local AS = make_env({}, {})
        AS.Config.hotkey = "Ctrl+U"
        local page = stub_settings_page()
        case.setup(page)
        install_ui(AS)
        assert_list(AS.logs, { fallback_line(case.why, "Ctrl+U") }, case.why)
        assert_eq(AS.patches["KeySettings"], "OFF: " .. case.why)
        assert_nil(UI.settings, case.why)
        stub_json_input("U", { LeftControl = true })
        assert_true(UI.is_key_pressed(AS, "picker", false), case.why .. ": Ctrl+U")
        assert_false(UI.is_key_pressed(AS, "picker", true), case.why .. ": not while typing")
        stub_json_input("U")
        assert_false(UI.is_key_pressed(AS, "picker", false), case.why .. ": U without Ctrl")
        stub_json_input("F8")
        assert_true(UI.is_key_pressed(AS, "suit_up", false), case.why .. ": F8")
        assert_eq(#AS.logs, 1, case.why .. ": still one line")
    end
end)

test("key settings: a throw from IsHit at run time switches to the JSON keys once, never per frame", function()
    local AS = make_env({}, {})
    local page = stub_settings_page()
    install_ui(AS)
    assert_eq(AS.patches["KeySettings"], "on")
    page.settings.PickerKey.throws = "input gone"
    stub_json_input("F7")
    assert_true(UI.is_key_pressed(AS, "picker", false), "frame 1: the JSON key answers at once")
    assert_list(AS.logs, { fallback_line("IsHit failed: input gone") })
    assert_eq(AS.patches["KeySettings"], "OFF: IsHit failed: input gone")
    local polls = page.settings.PickerKey.polls
    assert_true(UI.is_key_pressed(AS, "picker", false), "frame 2: the JSON key")
    assert_false(UI.is_key_pressed(AS, "suit_up", false), "F8 is not hit")
    stub_json_input("F8")
    assert_true(UI.is_key_pressed(AS, "suit_up", false), "the JSON suit-up key")
    assert_eq(page.settings.PickerKey.polls, polls, "the page's key is not polled again")
    assert_eq(page.settings.SuitUpKey.polls, 1, "nor the other one")
    assert_eq(#AS.logs, 1, "one line, not one per frame")
end)

test("hotkey and suithotkey: with the page in force they change nothing; in the fallback they save as before",
    function()
    local AS = make_env({}, {})
    local saves = 0
    AS.save_config = function() saves = saves + 1 end
    stub_settings_page()
    install_ui(AS)
    AS.logs = {}
    Commands.console({ "hotkey", "F5" }, AS)
    Commands.console({ "suithotkey", "F6" }, AS)
    Commands.console({ "hotkey" }, AS)
    for i = 1, 3 do
        assert_eq(AS.logs[i], "Change the keys in Settings > Mod Settings > Assigned Suits.")
    end
    assert_eq(AS.Config.hotkey, "F7")
    assert_eq(AS.Config.suitUpHotkey, "F8")
    assert_eq(saves, 0)
    UI.use_json_keys(AS, "test")
    AS.logs = {}
    Commands.console({ "hotkey", "F5" }, AS)
    Commands.console({ "suithotkey", "Ctrl+F6" }, AS)
    assert_eq(AS.Config.hotkey, "F5")
    assert_eq(AS.Config.suitUpHotkey, "Ctrl+F6")
    assert_eq(saves, 2)
    assert_list(AS.logs, { "Hotkey set to F5 and saved.", "Suit-up hotkey set to Ctrl+F6 and saved." })
    local described = 0
    for _, entry in ipairs(Commands.DESCRIPTIONS) do
        if entry[1] == "hotkey <key>" or entry[1] == "suithotkey <key>" then
            assert_contains(entry[2], "(older LuaCs only; otherwise use Mod Settings)")
            described = described + 1
        end
    end
    assert_eq(described, 2)
    assert_contains(Commands.USAGE, "hotkey <key> | suithotkey <key>")
end)

test("status line: the keys in use, from the page (words when unreadable) or from the JSON", function()
    local AS = make_env({}, {})
    local page = stub_settings_page()
    install_ui(AS)
    AS.logs = {}
    Commands.console({ "status" }, AS)
    assert_contains(AS.logs[1], "v0.1.0 | hotkey=F6 | suitUpHotkey=F9 | ")
    assert_true(has_line(AS.logs, "KeySettings=on"))
    page.settings.PickerKey.no_name = true
    page.settings.SuitUpKey.name = 42
    AS.logs = {}
    Commands.console({ "status" }, AS)
    assert_contains(AS.logs[1], " | hotkey=the picker key | suitUpHotkey=the suit-up key | ")
    UI.use_json_keys(AS, "test")
    AS.logs = {}
    Commands.console({ "status" }, AS)
    assert_contains(AS.logs[1], " | hotkey=F7 | suitUpHotkey=F8 | ")
    assert_true(has_line(AS.logs, "KeySettings=OFF: test"))
end)

-- Runs init.lua as a singleplayer client, or as a dedicated server. Returns the mod table and the printed lines.
local function run_init(is_server)
    _G.SERVER = is_server
    _G.CLIENT = not is_server
    _G.Game = { SaveFolder = "C:/Saves", IsSingleplayer = not is_server, AddCommand = function() end }
    _G.File = { Exists = function() return false end, Write = function() end }
    _G.json = { serialize = function() return "{}" end }
    _G.Hook = make_hook()
    _G.LuaUserData = { RegisterType = function() return {} end, MakeFieldAccessible = function() end,
        CreateStatic = function() return function() return {} end end }
    _G.Descriptors = { ["Barotrauma.AIObjectiveGetItem"] = {} }
    _G.Networking = { Receive = function() end }
    local printed = {}
    local real_print = print
    _G.print = function(line) printed[#printed + 1] = tostring(line) end
    local ok, err = pcall(function() assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT) end)
    _G.print = real_print
    assert_true(ok, tostring(err))
    return _G.AssignedSuits, printed
end

test("load line: the page's keys in singleplayer, the JSON keys without it; a dedicated server reads no settings",
    function()
    stub_settings_page()
    local AS, printed = run_init(false)
    assert_eq(AS.patches["KeySettings"], "on")
    assert_true(has_line(printed, "loaded (v1.0.2, singleplayer). Type assignedsuits in console or press F6; F9 suits"
        .. " up the bots."), table.concat(printed, " / "))

    _G.ConfigService = nil
    AS, printed = run_init(false)
    assert_eq(AS.patches["KeySettings"], "OFF: no ConfigService in this LuaCs")
    assert_true(has_line(printed, fallback_line("no ConfigService in this LuaCs")))
    assert_true(has_line(printed, "or press F7; F8 suits up the bots."), table.concat(printed, " / "))

    stub_settings_page()
    _G.ConfigService = { TryGetConfig = function() error("a dedicated server must not read the settings") end }
    _G.ContentPackageManager = nil
    AS, printed = run_init(true)
    assert_nil(AS.UI, "no UI on a dedicated server")
    assert_nil(AS.patches["KeySettings"])
    assert_true(has_line(printed, "loaded (v1.0.2, server). Type assignedsuits in console or press F7; F8 suits up"),
        table.concat(printed, " / "))
    assert_false(has_line(printed, "key settings"))
    assert_false(has_line(printed, "error"), table.concat(printed, " / "))
    assert_true(SuitUp.indoor_enabled(AS), "a dedicated server: the JSON decides")
end)

test("indoor suits checkbox: decides each dismiss in singleplayer; a change between two dismisses counts", function()
    local w = report_world({ singleplayer = true })
    make_safe(w)
    local page = stub_settings_page()
    UI.settings = UI.load_settings(w.AS)
    w.AS.Config.dismissIndoorSuits = true
    page.settings.DismissIndoorSuits.Value = false
    w.run_to(1)
    SuitUp.toggle(w.AS)
    w.run_to(10)
    local text = SuitUp.toggle(w.AS)
    assert_nil(string.find(text, "indoor", 1, true), "checkbox off beats the JSON's true: " .. text)
    assert_eq(SuitUp.indoor_pending(), 0)
    page.settings.DismissIndoorSuits.Value = true
    w.AS.Config.dismissIndoorSuits = false
    SuitUp.toggle(w.AS)
    text = SuitUp.toggle(w.AS)
    assert_contains(text, "; 2 indoor suits will come off.", "checkbox on since the last dismiss")
    assert_eq(SuitUp.indoor_pending(), 2)
    w.AS.logs = {}
    Commands.console({ "status" }, w.AS)
    assert_contains(w.AS.logs[1], " | dismissIndoorSuits=true", "the status shows the checkbox")
    local saves = 0
    w.AS.save_config = function() saves = saves + 1 end
    Commands.console({ "indoorsuits", "on" }, w.AS)
    Commands.console({ "indoorsuits" }, w.AS)
    assert_eq(w.AS.logs[#w.AS.logs - 1], "Change this in Settings > Mod Settings > Assigned Suits.")
    assert_eq(w.AS.logs[#w.AS.logs], "Change this in Settings > Mod Settings > Assigned Suits.")
    assert_false(w.AS.Config.dismissIndoorSuits, "the JSON is not written")
    assert_eq(saves, 0)
end)

test("indoor suits checkbox fallback: older LuaCs, multiplayer, a dedicated server or a failed read use the JSON",
    function()
    local AS = make_env({}, {})
    local page = stub_settings_page()
    _G.Game.IsSingleplayer = true
    UI.settings = UI.load_settings(AS)
    page.settings.DismissIndoorSuits.Value = false
    AS.Config.dismissIndoorSuits = true
    assert_false(SuitUp.indoor_enabled(AS), "singleplayer with the page: the checkbox")
    UI.settings = nil
    assert_true(SuitUp.indoor_enabled(AS), "no page (older LuaCs, or the fallback): the JSON")
    AS.Config.dismissIndoorSuits = false
    assert_false(SuitUp.indoor_enabled(AS), "no page: the JSON's false")
    AS.Config.dismissIndoorSuits = true
    UI.settings = UI.load_settings(AS)
    _G.Game.IsSingleplayer = false
    assert_true(SuitUp.indoor_enabled(AS), "multiplayer: the server's JSON")
    _G.Game.IsSingleplayer = true
    AS.UI = nil
    assert_true(SuitUp.indoor_enabled(AS), "a dedicated server (no UI): the JSON")
    AS.UI = UI
    UI.settings.indoor = setmetatable({}, { __index = function() error("setting disposed", 0) end })
    assert_true(SuitUp.indoor_enabled(AS), "a failed read: the JSON")
    assert_eq(AS.once[1], "DismissIndoorSuits setting: setting disposed")
    UI.settings.indoor = { Value = "yes" }
    assert_true(SuitUp.indoor_enabled(AS), "not a boolean: the JSON")
    -- Where the checkbox does not decide, the command writes the JSON as before.
    _G.Game.IsSingleplayer = false
    UI.settings.indoor = { Value = false }
    local saves = 0
    AS.save_config = function() saves = saves + 1 end
    Commands.console({ "indoorsuits", "off" }, AS)
    assert_false(AS.Config.dismissIndoorSuits)
    assert_eq(saves, 1)
    assert_eq(AS.logs[#AS.logs], "dismissIndoorSuits = false (saved). In multiplayer the server's config decides.")
    UI.settings = nil
    _G.Game.IsSingleplayer = true
    Commands.console({ "indoorsuits", "on" }, AS)
    assert_true(AS.Config.dismissIndoorSuits)
    assert_eq(saves, 2)
end)

-- Tests: J. suit and locker indexes ------------------------------------------------------------------------------

-- Item.ItemList and Item.ContainerItems as the game hands them to Lua: every read of the property makes MoonSharp copy
-- the C# list into a new table, which has no Count. stats.reads counts the reads (each one a copy of every entry).
-- values may change between reads.
local function copied_list(object, name, values)
    local stats = { reads = 0 }
    local mt = getmetatable(object) or {}
    local copies = mt.copies or {}
    mt.copies = copies
    copies[name] = function()
        stats.reads = stats.reads + 1
        local copy = {}
        for i = 1, #values do copy[i] = values[i] end
        return copy
    end
    mt.__index = function(_, key)
        local read = copies[key]
        if read ~= nil then return read() end
        return nil
    end
    rawset(object, name, nil)
    setmetatable(object, mt)
    return stats
end

-- Suit lockers A and B on the main sub, each the home of an assigned suit that sits in it; a crate (no suit locker),
-- a loose spare suit and a toolbox. Item.ItemList and Item.ContainerItems are copied_lists; both index clocks and the
-- reservation cache run on w.now. Created-item tracking is on, as in the game (opts.fallback: off), with no think
-- hook unless a test turns Ownership.background on; the indexes start empty. w.walks() returns the item and
-- container list reads since its last call.
-- w.passes counts the per-item reads: items (one per suit-index classification pass, from the toolbox's first HasTag
-- call) and crate (each read of the crate's tags, which no lookup over the locker index makes).
-- w.create(item, is_container) is the game making an item: it joins the lists and item.created fires.
-- w.think() is one frame of init.lua's think hook.
local function indexed_world(opts)
    opts = opts or {}
    local AS = make_env({}, {})
    AS.Config.homeLockers = true
    _G.Hook = make_hook()
    HomeLocker.install(AS, true)
    local w = { AS = AS, hook = _G.Hook, now = 0, bot = home_bot() }
    HomeLocker.clock = function() return w.now end
    Ownership.clock = function() return w.now end
    Ownership.created_items_tracked = opts.fallback ~= true
    w.a, w.b = make_locker("Locker A"), make_locker("Locker B")
    w.a.ID, w.b.ID = 9001, 9002
    w.crate = make_locker("Crate", CABINET_TAGS)
    w.containers = { w.crate, w.a, w.b }
    w.container_stats = copied_list(_G.Item, "ContainerItems", w.containers)
    w.one, w.two, w.spare = home_suit("one", BOT_NAME), home_suit("two", OTHER_NAME), home_suit("spare")
    w.toolbox = make_item({ name = "Toolbox", tags = "mechanical" })
    w.items = { w.toolbox, w.one, w.two, w.spare, w.crate, w.a, w.b }
    w.item_stats = copied_list(_G.Item, "ItemList", w.items)
    w.passes = { items = 0, crate = 0 }
    local has_tag, get_tags = w.toolbox.HasTag, w.crate.GetTags
    w.toolbox.HasTag = function(t)
        if t == "deepdiving" then w.passes.items = w.passes.items + 1 end
        return has_tag(t)
    end
    w.crate.GetTags = function()
        w.passes.crate = w.passes.crate + 1
        return get_tags()
    end
    HomeLocker.set_home(w.one, w.a)
    HomeLocker.set_home(w.two, w.b)
    place(w.one, w.a)
    place(w.two, w.b)
    Ownership.invalidate_suit_index()
    HomeLocker.invalidate_locker_index()
    Ownership.reset_stages()
    local seen = { items = 0, containers = 0 }
    w.walks = function()
        local items = w.item_stats.reads - seen.items
        local containers = w.container_stats.reads - seen.containers
        seen.items, seen.containers = w.item_stats.reads, w.container_stats.reads
        return items, containers
    end
    w.walks()
    w.passes.items, w.passes.crate = 0, 0
    w.homes = function() return table.concat(HomeLocker.report(), "\n") end
    -- One reservation rebuild: a FindSuitableContainer call once the one-second cache has run out.
    w.reserve = function()
        w.now = w.now + HomeLocker.RESERVE_CACHE_SECONDS
        w.hook.patches["AssignedSuits.HomeLockerReserve"].fn(nil, (find_ptable(w.bot, w.spare, nil, nil)))
    end
    w.create = function(item, is_container)
        w.items[#w.items + 1] = item
        if is_container then w.containers[#w.containers + 1] = item end
        Ownership.note_created_item(item)
        HomeLocker.note_created_item(item)
    end
    w.think = function() Ownership.background_tick() end
    return w
end

local function suit_names()
    local names = {}
    for _, row in ipairs(Ownership.collect_suits()) do names[#names + 1] = row.name end
    table.sort(names)
    return table.concat(names, ",")
end

-- The names in an index list ({ n = ... }), in its order.
local function index_names(list)
    local out = {}
    for i = 1, list.n do out[#out + 1] = list[i].Name end
    return table.concat(out, ",")
end

test("indexes: several tidies, homes reports and reservation rebuilds read each item list once", function()
    local w = indexed_world()
    local first = w.homes()
    assert_contains(first, "home of: one -> " .. BOT_NAME)
    assert_contains(first, "No mix-ups found.")
    for _ = 1, 3 do
        assert_eq(w.homes(), first, "the same report")
        assert_list(HomeLocker.tidy(), { "Nothing to tidy: every suit in a locker is where it belongs." })
    end
    for _ = 1, 20 do w.reserve() end
    local items, containers = w.walks()
    assert_eq(items, 1, "Item.ItemList read once")
    assert_eq(containers, 1, "Item.ContainerItems read once")
    assert_eq(w.passes.items, 1)
    assert_eq(w.passes.crate, 1)
end)

test("indexes without item.created: each list is read at most once a second, and a change shows at the next read",
    function()
    local w = indexed_world({ fallback = true })
    Ownership.ENUMERATION_CHECK_SECONDS = 1 -- as in the game
    local first = w.homes()
    assert_contains(first, "home of: one -> " .. BOT_NAME)
    for _ = 1, 50 do
        assert_eq(w.homes(), first, "the same report")
        assert_eq(HomeLocker.find_home(w.one), w.a)
        Ownership.suit_index()
    end
    assert_list({ w.walks() }, { 1, 1 }, "inside one second: each list read once")
    assert_list({ w.passes.items, w.passes.crate }, { 1, 1 })
    local c = make_locker("Locker C")
    c.ID = 9003
    w.items[#w.items + 1] = home_suit("new")
    w.containers[#w.containers + 1] = c
    assert_eq(suit_names(), "one,spare,two", "not seen inside the second")
    assert_list({ w.walks() }, { 0, 0 })
    w.now = w.now + Ownership.ENUMERATION_CHECK_SECONDS
    assert_eq(suit_names(), "new,one,spare,two", "a longer list at the next read: rebuilt from that read")
    assert_contains(w.homes(), "Locker C")
    assert_list({ w.walks() }, { 1, 1 })
    assert_eq(w.passes.items, 2)
    w.now = w.now + Ownership.ENUMERATION_CHECK_SECONDS
    suit_names()
    w.homes()
    assert_list({ w.walks() }, { 1, 1 })
    assert_list({ w.passes.items, w.passes.crate }, { 2, 2 }, "the same length: read, not rebuilt")
    Ownership.invalidate_suit_index()
    suit_names()
    assert_list({ w.walks() }, { 1, 0 }, "an invalidation reads at once")
    local swapped = home_suit("swapped")
    w.items[2] = swapped -- one made, one used up: the same length
    w.now = w.now + Ownership.ENUMERATION_CHECK_SECONDS
    assert_eq(suit_names(), "new,one,spare,two", "the length does not show it")
    w.now = w.now + Ownership.SUIT_INDEX_SECONDS
    assert_eq(suit_names(), "new,spare,swapped,two", "the age limit does")
    w.walks()
    w.now = 0
    suit_names()
    assert_list({ w.walks() }, { 1, 0 }, "a clock that goes back: read again")
end)

test("suit index: a new suit is seen at once, a removed one drops out at once, owner and home are read fresh",
    function()
    local w = indexed_world()
    assert_eq(suit_names(), "one,spare,two")
    local new = home_suit("new")
    w.create(new, false)
    Ownership.set_suit_owner(new, "Newcomer")
    assert_contains(w.homes(), "No home yet: new -> Newcomer", "item.created: seen at once")
    assert_eq(suit_names(), "new,one,spare,two")
    assert_list({ w.walks() }, { 1, 1 }, "each list read once, by its first build")
    w.two.Removed = true
    assert_eq(suit_names(), "new,one,spare")
    assert_nil(string.find(w.homes(), "two ->", 1, true), "a removed suit drops out at once")
    w.two.Removed = false
    Ownership.set_suit_owner(w.one, "Someone Else")
    assert_contains(w.homes(), "home of: one -> Someone Else", "the owner is read fresh")
    HomeLocker.set_home(w.one, w.b)
    assert_contains(w.homes(), "holds now: one -> Someone Else  <-- its home is Locker 2", "the home is read fresh")
    assert_list({ w.walks() }, { 0, 0 }, "none of these read a list again")
end)

test("indexes: rebuilt after SUIT_INDEX_SECONDS and LOCKER_INDEX_SECONDS, or when the clock goes back", function()
    local w = indexed_world()
    assert_eq(suit_names(), "one,spare,two")
    w.homes()
    w.walks()
    -- A suit and a suit locker swapped in without an item.created event: seen only once the index is old.
    w.items[4] = home_suit("swapped") -- unassigned: assigning it would drop the index (see below)
    local c = make_locker("Locker C")
    c.ID = 9003
    w.containers[1] = c
    w.now = Ownership.SUIT_INDEX_SECONDS - 1
    assert_eq(suit_names(), "one,spare,two", "younger than the limit: the index stands")
    assert_nil(string.find(w.homes(), "Locker C", 1, true))
    assert_list({ w.walks() }, { 0, 0 })
    w.now = Ownership.SUIT_INDEX_SECONDS
    assert_eq(Ownership.SUIT_INDEX_SECONDS, 300, "five minutes: the eight tidies after a dismiss rebuild nothing")
    assert_eq(HomeLocker.LOCKER_INDEX_SECONDS, 300)
    assert_eq(suit_names(), "one,swapped,two", "at the age limit, with no think hook: rebuilt in the call")
    assert_contains(w.homes(), "Locker C")
    assert_list({ w.walks() }, { 1, 1 })
    w.now = 0
    suit_names()
    w.homes()
    assert_list({ w.walks() }, { 1, 1 }, "the clock went back: rebuilt")
end)

test("indexes: each invalidation reads its list again; set_home keeps the locker index and lists a new home at once",
    function()
    local w = indexed_world()
    w.AS.load_config = function() end
    w.AS.config_path = function() return "C:/Saves/AssignedSuits.json" end
    w.homes()
    w.walks()
    Ownership.invalidate_suit_index()
    w.homes()
    assert_list({ w.walks() }, { 1, 0 }, "invalidate_suit_index")
    HomeLocker.invalidate_locker_index()
    w.homes()
    assert_list({ w.walks() }, { 0, 1 }, "invalidate_locker_index")
    -- The crate is no suit locker, so it is in the locker index only once it carries a suithome tag.
    assert_nil(string.find(w.homes(), "Crate", 1, true))
    HomeLocker.set_home(w.spare, w.crate)
    assert_contains(w.homes(), "Crate (Airlock), 1 slot\n   home of: spare -> unassigned", "set_home: listed at once")
    assert_eq(HomeLocker.find_home(w.spare), w.crate)
    HomeLocker.set_home(w.spare, w.b)
    assert_eq(HomeLocker.find_home(w.spare), w.b, "moved: the crate's tag is gone")
    assert_list({ w.walks() }, { 0, 0 }, "set_home reads no list")
    HomeLocker.clear_homes()
    w.walks()
    w.homes()
    assert_list({ w.walks() }, { 0, 1 }, "clear_homes")
    Commands.console({ "reload" }, w.AS)
    assert_eq(w.AS.logs[#w.AS.logs], "Reloaded config from C:/Saves/AssignedSuits.json")
    w.homes()
    assert_list({ w.walks() }, { 1, 1 }, "assignedsuits reload")
end)

test("suit index: HasTag is the prefilter; an item it can't be read for gets the full check", function()
    local w = indexed_world()
    local odd = home_suit("odd", "Odd Owner")
    odd.HasTag = function() error("HasTag failed") end
    local bin = make_item({ name = "bin", tags = "mechanical" })
    bin.HasTag = function() error("HasTag failed") end
    local mask = make_item({ name = "mask", tags = MASK_TAGS })
    local hidden = home_suit("hidden", "Hidden")
    hidden.HasTag = function() return false end -- HasTag says no suit tag: never checked further
    local half = home_suit("half", "Half")
    half.HasTag = function(t)
        if t == "deepdiving" then return false end
        error("HasTag failed")
    end
    for _, item in ipairs({ odd, bin, mask, hidden, half }) do w.items[#w.items + 1] = item end
    local checked = {}
    local full_check = Ownership.is_diving_suit
    Ownership.is_diving_suit = function(item)
        checked[#checked + 1] = item.Name
        return full_check(item)
    end
    local ok, names = pcall(suit_names)
    Ownership.is_diving_suit = full_check
    assert_true(ok, tostring(names))
    assert_eq(names, "half,odd,one,spare,two")
    table.sort(checked)
    assert_list(checked, { "bin", "half", "mask", "odd", "one", "spare", "two" },
        "the full check runs only on a HasTag hit or a failed read")
end)

test("perf: the stage timers first, then the index rebuilds and cached reads, the survey and reservation rebuild",
    function()
    local w = indexed_world()
    local before = w.homes()
    Commands.console({ "perf" }, w.AS)
    assert_eq(w.AS.logs[1], "Since the round started, worst single call first:")
    local labels = {}
    for _, line in ipairs(w.AS.logs) do labels[#labels + 1] = string.match(line, "^(.-): [%d.]+ ms$") end
    assert_list(labels, {
        "Suit list (reads every item)", "Suit list, cached", "Locker list (reads every container)",
        "Locker list, cached", "Locker and suit survey (each tidy, each homes report, each indoor suit put away)",
        "Home reservation rebuild (when bots start putting things away)",
        "Home lookup for an assigned suit (each container search by a bot holding one)",
    })
    assert_true(has_line(w.AS.logs, "Items: 7, containers: 3, diving suits: 3, suit lockers listed: 2. Average of 5 "
        .. "runs."))
    assert_true(has_line(w.AS.logs, "New items: added as they are made; background upkeep: off."))
    assert_eq(w.homes(), before, "perf changes nothing")
    assert_eq(suit_names(), "one,spare,two")
    -- HomeLocker.perf on its own returns only HomeLocker lines (no pressure gate lines).
    local hl_only = table.concat(HomeLocker.perf(), "\n")
    assert_nil(string.find(hl_only, "Pressure gate", 1, true), "HomeLocker.perf has no gate lines")
    w = indexed_world({ fallback = true })
    Ownership.ENUMERATION_CHECK_SECONDS = 1
    Commands.console({ "perf" }, w.AS)
    assert_true(has_line(w.AS.logs, "New items: found by reading the lists at most once every 1 s; background upkeep: "
        .. "off."))
    assert_eq(suit_names(), "one,spare,two")
    w = indexed_world()
    Ownership.clear_suit_owner(w.one)
    Ownership.clear_suit_owner(w.two)
    Commands.console({ "perf" }, w.AS)
    assert_true(has_line(w.AS.logs, "Home lookup for an assigned suit: no assigned suit with a home."))
end)

test("perf: stage timers since round start, worst first and printed first, at two clock reads a stage; perf's own "
    .. "runs do not count", function()
    local w = indexed_world()
    local reads = 0
    local function clock()
        reads = reads + 1
        return w.now + reads * 0.001
    end
    Ownership.clock, HomeLocker.clock = clock, clock
    Ownership.suit_index()
    assert_eq(reads, 2, "a synchronous suit build reads the clock twice")
    reads = 0
    HomeLocker.find_home(w.one)
    assert_eq(reads, 2, "a synchronous locker build too")
    local suit = Ownership.stage("synchronous suit build")
    assert_eq(suit.count, 1)
    assert_eq(string.format("%.2f", suit.worst), "1.00", "timed from its own two reads")
    Ownership.stage_add("settle", 0.004)
    Ownership.stage_add("settle", 0.001)
    Ownership.stage_add("scan path", 0.003)
    local lines = Ownership.stage_lines()
    assert_list(lines, {
        "Since the round started, worst single call first:",
        "  settle: worst 4.00 ms, 2 calls, 5.0 ms in all",
        "  scan path: worst 3.00 ms, 1 call, 3.0 ms in all",
        "  synchronous locker build: worst 1.00 ms, 1 call, 1.0 ms in all",
        "  synchronous suit build: worst 1.00 ms, 1 call, 1.0 ms in all",
        "  Not run: suit list copy, suit list chunk, locker list copy, locker list chunk, suit queue drain, "
            .. "locker queue drain, reservation sync build, "
            .. "reservation step, scan list, scan filter, pressure suit facts, pressure scan.",
    })
    Commands.console({ "perf" }, w.AS)
    assert_list(Ownership.stage_lines(), lines, "perf's own rebuilds and timings are not counted")
    for i = 1, #lines do assert_eq(w.AS.logs[i], lines[i], "printed first") end
    assert_false(Ownership.stages_paused)
end)

test("suit index: assigning a suit the index lacks drops it, so the suit is listed at once", function()
    local w = indexed_world()
    assert_eq(suit_names(), "one,spare,two")
    w.walks()
    local swapped = home_suit("swapped")
    w.items[4] = swapped -- no item.created: the index still has the spare
    assert_eq(suit_names(), "one,spare,two")
    assert_true((Net.assign_suit(swapped, BOT_NAME, w.AS)), "assigned through the mod's assign path")
    assert_eq(suit_names(), "one,swapped,two", "listed at once")
    assert_eq(w.walks(), 1)
    assert_true((Net.assign_suit(w.two, BOT_NAME, w.AS)), "a suit already in the index")
    assert_true((Ownership.set_suit_owner(w.two, BOT_NAME)), "already its owner")
    suit_names()
    assert_eq(w.walks(), 0, "an assign of a suit the index has drops nothing")
end)

-- The home lookup before the locker index: every container in order, read with get_all_tags.
local function find_home_by_scan(suit)
    local token = HomeLocker.get_token(suit)
    if token == nil then return nil end
    local home_tag = HomeLocker.LOCKER_PREFIX .. token
    for _, container in ipairs(Ownership.to_array(_G.Item.ContainerItems)) do
        for _, t in ipairs(Ownership.get_all_tags(container)) do
            if string.lower(t) == home_tag then return container end
        end
    end
    return nil
end

test("find_home: searches only the locker index, a non-locker home included, and never reads another container",
    function()
    local w = indexed_world()
    assert_eq(HomeLocker.find_home(w.one), w.a)
    w.walks()
    w.passes.crate = 0
    for _ = 1, 50 do
        assert_eq(HomeLocker.find_home(w.one), w.a)
        assert_eq(HomeLocker.find_home(w.two), w.b)
    end
    assert_list({ w.walks() }, { 0, 0 }, "warm index: no list read")
    assert_eq(w.passes.crate, 0, "the crate (first in Item.ContainerItems, no candidate) is never read")
    HomeLocker.set_home(w.spare, w.crate) -- a legacy home on a container that is no suit locker
    assert_eq(HomeLocker.find_home(w.spare), w.crate, "the non-locker home is found")
    assert_eq(HomeLocker.find_home(w.one), w.a)
    local cabinet = make_locker("Cabinet", CABINET_TAGS)
    local cabinet_tags = cabinet.GetTags
    local cabinet_reads = 0
    cabinet.GetTags = function()
        cabinet_reads = cabinet_reads + 1
        return cabinet_tags()
    end
    w.create(cabinet, true)
    assert_eq(HomeLocker.find_home(w.two), w.b)
    assert_eq(cabinet_reads, 1, "read once, from the queue (is_locker), not by the lookup")
    for _ = 1, 10 do HomeLocker.find_home(w.two) end
    assert_eq(cabinet_reads, 1, "a container outside the candidates is never read by find_home")
    assert_nil(HomeLocker.find_home(w.toolbox))
    assert_list({ w.walks() }, { 0, 0 })
end)

test("find_home: the same home as the full scan for every suit in the report world, a non-locker home included",
    function()
    local w = report_world()
    local containers = Ownership.to_array(_G.Item.ContainerItems)
    local cabinet = make_locker("Old Cabinet", CABINET_TAGS)
    containers[#containers + 1] = cabinet
    clr_property(_G.Item, "ContainerItems", function() return containers end)
    local legacy = home_suit("Legacy Suit", "Reed Baumgardner")
    HomeLocker.set_home(legacy, cabinet)
    local suits = { legacy, home_suit("No Home", "Aunt Doris") }
    for _, suit in pairs(w.suits) do suits[#suits + 1] = suit end
    local found = 0
    for _, suit in ipairs(suits) do
        local expected = find_home_by_scan(suit)
        assert_eq(HomeLocker.find_home(suit), expected, suit.Name)
        if expected ~= nil then found = found + 1 end
    end
    assert_eq(found, 12, "11 homes in lockers and the cabinet")
    assert_eq(HomeLocker.find_home(legacy), cabinet)
    assert_false(HomeLocker.is_locker(cabinet))
end)

test("indexes: a round end drops both; a round start drops both and builds them in its hook, so a new round's list of "
    .. "the same length is read there", function()
    local AS = run_init(false)
    assert_true(hook_by_id(_G.Hook, "AssignedSuits.IndexRoundStart") ~= nil)
    AS.Ownership.clock = function() return 0 end
    AS.HomeLocker.clock = function() return 0 end
    _G.Item = {}
    local item_stats = copied_list(_G.Item, "ItemList", { make_suit("old round") })
    local container_stats = copied_list(_G.Item, "ContainerItems", { make_locker("Old") })
    local function names()
        local out = {}
        for _, row in ipairs(AS.Ownership.collect_suits()) do out[#out + 1] = row.name end
        return table.concat(out, ",")
    end
    assert_eq(names(), "old round")
    assert_eq(item_stats.reads, 1)
    AS.HomeLocker.report()
    local current = "old round"
    for _, event in ipairs({ "IndexRoundEnd", "IndexRoundStart" }) do
        local old_container_reads = container_stats.reads
        item_stats = copied_list(_G.Item, "ItemList", { make_suit(event) })
        assert_eq(names(), current, "control: same count, so without the hook the old index stands")
        AS.HomeLocker.report()
        assert_eq(container_stats.reads, old_container_reads, "control: the locker index stands")
        AS.Ownership.stage_add("settle", 0.5)
        hook_by_id(_G.Hook, "AssignedSuits." .. event)()
        local built = event == "IndexRoundStart" and 1 or 0
        assert_eq(item_stats.reads, built, event .. ": items read in the hook")
        assert_eq(container_stats.reads, old_container_reads + built, event .. ": containers read in the hook")
        assert_eq(AS.Ownership.stage("settle") == nil, event == "IndexRoundStart", "a round start resets the timers")
        assert_eq(names(), event, event .. ": the new round's suit")
        assert_eq(item_stats.reads, 1)
        AS.HomeLocker.report()
        assert_eq(container_stats.reads, old_container_reads + 1, event .. ": the locker index too")
        current = event
    end
end)

test("round start: a list that can't be read is logged and stops neither the other list nor the timers' reset; a "
    .. "client or disabled home lockers read no containers", function()
    local AS = run_init(false)
    local start = hook_by_id(_G.Hook, "AssignedSuits.IndexRoundStart")
    local logs = {}
    AS.log = function(message) logs[#logs + 1] = tostring(message) end
    _G.Item = {}
    copied_list(_G.Item, "ItemList", {})
    local containers = copied_list(_G.Item, "ContainerItems", { make_locker("A") })
    getmetatable(_G.Item).copies.ItemList = function() error("items broke") end
    AS.Ownership.stage_add("settle", 0.5)
    start()
    assert_eq(#logs, 1)
    assert_contains(logs[1], "items broke")
    assert_eq(containers.reads, 1, "the locker list is built")
    assert_nil(AS.Ownership.stage("settle"))
    copied_list(_G.Item, "ItemList", {})
    AS.HomeLocker.disabled = true
    start()
    AS.HomeLocker.disabled, AS.HomeLocker.authoritative = false, false
    start()
    assert_eq(containers.reads, 1, "no container read")
    AS.HomeLocker.authoritative = true
    getmetatable(_G.Item).copies.ContainerItems = function() error("containers broke") end
    start()
    assert_eq(#logs, 2)
    assert_contains(logs[2], "containers broke")
end)

test("without the think hook the status says FAILED and the calls do the work themselves", function()
    local real = make_hook
    make_hook = function(...)
        local hook = real(...)
        local add = hook.Add
        hook.Add = function(event, id, fn)
            if id == "AssignedSuits.IndexUpkeep" then error("no think") end
            return add(event, id, fn)
        end
        return hook
    end
    local ok, AS = pcall(run_init, false)
    make_hook = real
    assert_true(ok, tostring(AS))
    assert_false(AS.Ownership.background)
    assert_contains(AS.patches["IndexUpkeep"], "FAILED: ")
end)

test("perf: an error inside it reaches the caller and the stage timers count again", function()
    local w = indexed_world()
    w.homes()
    local real = Ownership.index_drop
    local calls = 0
    Ownership.index_drop = function(ix)
        calls = calls + 1
        if calls > 1 then error("drop broke") end -- the warm-up works, the timed run fails
        real(ix)
    end
    local ok, err = pcall(HomeLocker.perf)
    Ownership.index_drop = real
    assert_false(ok)
    assert_contains(tostring(err), "drop broke")
    assert_false(Ownership.stages_paused)
end)

-- indexed_world, built once (both lists read), with the reads and passes counted from here.
local function tracked_world(fn, opts)
    return function()
        local w = indexed_world(opts)
        w.homes()
        w.walks()
        w.passes.items, w.passes.crate = 0, 0
        fn(w)
    end
end

test("tracked indexes: items made and used up never walk the lists again", tracked_world(function(w)
    for i = 1, 20 do
        w.create(make_item({ name = "Bar " .. i, tags = "smallitem" }), i % 2 == 0)
        if i % 3 == 0 then
            table.remove(w.items, 1)
            table.remove(w.containers, 1)
        end
        w.reserve()
        w.homes()
    end
    assert_list({ w.walks() }, { 0, 0 }, "no list is walked")
    assert_list({ w.passes.items, w.passes.crate }, { 0, 0 }, "no old item is read")
    assert_eq(suit_names(), "one,spare,two")
end))

test("game lists: warm suit_index, deepdiving_index, find_home and before_find read no list, with or without the "
    .. "think hook", tracked_world(function(w)
    for round = 1, 2 do
        Ownership.background = round == 2
        for i = 1, 30 do
            local tags = i % 5 == 0 and SUIT_TAGS or "smallitem"
            local bar = make_item({ name = "Bar " .. round .. "." .. i, tags = tags })
            w.create(bar, i % 2 == 0)
            assert_true(Ownership.suit_index().n >= 3)
            assert_true(Ownership.deepdiving_index().n >= 3)
            assert_eq(HomeLocker.find_home(w.one), w.a)
            w.reserve()
            if i % 3 == 0 then bar.Removed = true end
            w.think()
        end
    end
    assert_list({ w.walks() }, { 0, 0 }, "no list read")
end))

test("tracked indexes: a new suit and a new locker are seen at once, tags read after the event", tracked_world(
    function(w)
    local suit, locker = home_suit("new"), make_locker("Locker C")
    locker.ID = 9003
    local get_tags, loaded = locker.GetTags, false
    locker.GetTags = function()
        assert_true(loaded, "tags are not read while the item is being created")
        return get_tags()
    end
    w.create(suit, false)
    w.create(locker, true)
    loaded = true
    assert_eq(suit_names(), "new,one,spare,two")
    assert_contains(w.homes(), "Locker 3: Locker C")
    assert_eq(suit_names(), "new,one,spare,two", "listed once")
    assert_list({ w.walks() }, { 0, 0 })
end))

test("tracked indexes: a change the event did not report waits for the age rebuild; a full queue drops the index "
    .. "only without the think hook", tracked_world(function(w)
    w.items[#w.items + 1] = home_suit("missed")
    assert_eq(suit_names(), "one,spare,two", "no read of the list to notice it")
    assert_list({ w.walks() }, { 0, 0 })
    w.now = w.now + Ownership.SUIT_INDEX_SECONDS
    assert_eq(suit_names(), "missed,one,spare,two", "the time limit")
    assert_list({ w.walks() }, { 1, 0 })
    Ownership.MAX_CREATED_ITEMS = 3
    Ownership.background = true
    for i = 1, 5 do w.create(make_item({ name = "Box " .. i, tags = "smallitem" }), false) end
    assert_eq(suit_names(), "missed,one,spare,two")
    assert_list({ w.walks() }, { 0, 0 }, "kept while the think hook drains the queue")
    Ownership.background = false
    for i = 1, 5 do w.create(make_item({ name = "Crate " .. i, tags = "smallitem" }), false) end
    assert_eq(suit_names(), "missed,one,spare,two", "nothing listed twice")
    assert_list({ w.walks() }, { 1, 0 }, "without it a full queue drops the index")
end))

test("tracked indexes: init turns tracking and the think hook on", function()
    local AS = run_init(false)
    assert_true(AS.Ownership.created_items_tracked)
    assert_true(AS.Ownership.background)
    assert_eq(AS.patches["NewItems"], "on")
    assert_eq(AS.patches["IndexUpkeep"], "on")
    _G.Item = { ItemList = {}, ContainerItems = {} }
    assert_eq(#AS.Ownership.suit_index(), 0)
    local suit = make_suit("made later")
    _G.Item.ItemList[1] = suit
    hook_by_id(_G.Hook, "AssignedSuits.IndexItemCreated")(suit)
    assert_eq(AS.Ownership.suit_index()[1], suit)
end)

test("tracked indexes: init's hook feeds the locker list too", tracked_world(function(w)
    run_init(false)
    local hook = hook_by_id(_G.Hook, "AssignedSuits.IndexItemCreated")
    local stats = copied_list(_G.Item, "ContainerItems", w.containers)
    AssignedSuits.HomeLocker.authoritative = true
    AssignedSuits.HomeLocker.report()
    local reads = stats.reads
    local locker = make_locker("Locker C")
    locker.ID = 9003
    w.items[#w.items + 1], w.containers[#w.containers + 1] = locker, locker
    hook(locker)
    assert_contains(table.concat(AssignedSuits.HomeLocker.report(), "\n"), "Locker C")
    assert_eq(stats.reads, reads, "the container list is not read again")
end))

test("tracked indexes: a new container that got a removed home locker's ID still takes other items", tracked_world(
    function(w)
    -- Both suits are out of their homes, so A and B are held for them.
    w.one.Container, w.two.Container = nil, nil
    w.reserve()
    table.remove(w.containers, 2)
    table.remove(w.items, 6)
    w.a.Removed = true
    local cabinet = make_locker("Cabinet C", CABINET_TAGS)
    cabinet.ID = w.a.ID -- the game gives out the lowest free ID
    cabinet.pref = { true, true, false }
    w.crate.can_put = false
    w.create(cabinet, true)
    w.now = w.now + HomeLocker.RESERVE_CACHE_SECONDS
    local ptable, _, values = find_ptable(w.bot, w.spare, nil, nil)
    w.hook.patches["AssignedSuits.HomeLockerReserve"].fn(nil, ptable)
    assert_true(values.ReturnValue, "control: B is held, so the mod chooses")
    assert_eq(values.suitableContainer, cabinet)
end))

test("tracked indexes: assigning a suit that is still queued does not rebuild the list", tracked_world(function(w)
    local suit = make_suit("fresh")
    w.create(suit, false)
    Ownership.set_suit_owner(suit, BOT_NAME)
    Ownership.keep_in_suit_index(suit)
    assert_eq(suit_names(), "fresh,one,spare,two")
    assert_list({ w.walks() }, { 0, 0 })
end))

test("tracked indexes: removed items are pruned at each drain and otherwise once a second; a new item that got a "
    .. "removed one's ID", tracked_world(function(w)
    local old = home_suit("old")
    w.create(old, false)
    assert_eq(index_names(Ownership.suit_index()), "one,two,spare,old")
    old.Removed = true
    assert_eq(index_names(Ownership.suit_index()), "one,two,spare,old", "inside the second it may stay (callers check)")
    w.now = w.now + Ownership.PRUNE_SECONDS
    assert_eq(index_names(Ownership.suit_index()), "one,two,spare", "pruned once a second has passed")
    local gone = home_suit("gone")
    w.create(gone, false)
    assert_eq(index_names(Ownership.deepdiving_index()), "one,two,spare,gone")
    gone.Removed = true
    local heir = home_suit("heir")
    heir.ID = gone.ID -- the game gives a removed item's ID to the next new one
    w.create(heir, false)
    assert_eq(index_names(Ownership.suit_index()), "one,two,spare,heir", "the drain prunes before it adds")
    assert_eq(index_names(Ownership.deepdiving_index()), "one,two,spare,heir")
    assert_list({ w.walks() }, { 0, 0 })
end))

test("tracked indexes: a suit removed before its first read is never listed; an unreadable item is kept for safety",
    tracked_world(function(w)
    local gone = home_suit("gone")
    w.create(gone, false)
    gone.Removed = true
    table.remove(w.items)
    assert_eq(Ownership.suit_index().n, 3)
    local odd = make_item({ name = "odd" })
    odd.HasTag = function() error("cannot read") end
    w.create(odd, false)
    local found = false
    for _, item in ipairs(Ownership.deepdiving_index()) do found = found or item == odd end
    assert_true(found, "the pressure gate still sees it")
end))

test("background rebuild: an old index is served while the think hook reads the list once and walks it over frames; "
    .. "suits made and removed before, during and after are in it once, as a rebuild in one call has them",
    tracked_world(function(w)
    Ownership.background = true
    Ownership.INDEX_BUDGET_SECONDS = 0 -- one chunk a frame
    Ownership.INDEX_CHUNK = 2
    local before = home_suit("before")
    w.create(before, false)
    assert_eq(index_names(Ownership.suit_index()), "one,two,spare,before")
    local missed = home_suit("missed") -- no item.created: only a read of the list finds it
    w.items[#w.items + 1] = missed
    w.now = w.now + Ownership.SUIT_INDEX_SECONDS
    assert_eq(index_names(Ownership.suit_index()), "one,two,spare,before", "the old index is served")
    assert_list({ w.walks() }, { 0, 0 }, "and the list is not read in the call")
    local passes = w.passes.items
    w.think()
    assert_list({ w.walks() }, { 1, 0 }, "frame 1: the list is read")
    assert_eq(w.passes.items, passes, "and nothing else is done in that frame")
    w.think()
    assert_eq(w.passes.items, passes + 1, "frame 2: the walk starts with the toolbox")
    local during = home_suit("during")
    w.create(during, false)
    w.two.Removed = true
    table.remove(w.items, 3)
    local frames = 2
    while frames < 20 and not string.find(index_names(Ownership.suit_index()), "missed", 1, true) do
        assert_true(string.find(index_names(Ownership.suit_index()), "during", 1, true) ~= nil,
            "the old index takes new suits meanwhile")
        w.think()
        frames = frames + 1
    end
    assert_eq(frames, 6, "nine items, two a frame")
    assert_list({ w.walks() }, { 0, 0 }, "read once")
    local after = home_suit("after")
    w.create(after, false)
    local suits, dd = index_names(Ownership.suit_index()), index_names(Ownership.deepdiving_index())
    assert_eq(suits, "one,spare,before,missed,during,after", "each once, oldest first, the removed one gone")
    assert_eq(dd, suits)
    for _ = 1, 5 do
        w.think()
        Ownership.suit_index()
    end
    assert_list({ w.walks() }, { 0, 0 }, "a finished rebuild is new: no other follows it")
    Ownership.invalidate_suit_index()
    assert_eq(index_names(Ownership.suit_index()), suits, "the same as a rebuild in one call")
    assert_eq(index_names(Ownership.deepdiving_index()), dd)
end))

test("background rebuild: one list read a frame and nothing else in it; an invalidation drops the rebuild",
    tracked_world(function(w)
    Ownership.background = true
    Ownership.INDEX_BUDGET_SECONDS = 0
    Ownership.INDEX_CHUNK = 2
    w.now = w.now + Ownership.SUIT_INDEX_SECONDS
    w.homes() -- both indexes are old: both rebuilds are asked for
    assert_list({ w.walks() }, { 0, 0 })
    w.think()
    assert_list({ w.walks() }, { 1, 0 }, "frame 1: the item list only")
    local crate = w.passes.crate
    w.think()
    assert_list({ w.walks() }, { 0, 1 }, "frame 2: the container list only")
    assert_eq(w.passes.crate, crate, "no walk in a frame that read a list")
    w.think()
    w.think()
    Ownership.invalidate_suit_index()
    HomeLocker.invalidate_locker_index()
    for _ = 1, 10 do w.think() end
    assert_list({ w.walks() }, { 0, 0 }, "the rebuilds were dropped")
    assert_eq(suit_names(), "one,spare,two")
    assert_list({ w.walks() }, { 1, 0 }, "a call that finds no index builds it at once")
    assert_eq(Ownership.stage("suit list copy").count, 1)
    assert_eq(Ownership.stage("locker list copy").count, 1)
    assert_true(Ownership.stage("suit list chunk").count >= 1)
end))

test("background rebuild: a container that becomes a home behind the walk is listed after the swap", tracked_world(
    function(w)
    Ownership.background = true
    Ownership.INDEX_BUDGET_SECONDS = 0
    Ownership.INDEX_CHUNK = 1
    local cabinet = make_locker("Cabinet", CABINET_TAGS) -- no suit locker: only a home tag lists it
    table.insert(w.containers, 1, cabinet)
    table.insert(w.items, 1, cabinet)
    HomeLocker.invalidate_locker_index()
    HomeLocker.locker_list()
    w.now = w.now + HomeLocker.LOCKER_INDEX_SECONDS
    HomeLocker.locker_list() -- old: a rebuild is asked for
    w.think()
    w.think() -- the walk passes the cabinet
    assert_true(HomeLocker.set_home(w.one, cabinet))
    for _ = 1, 40 do
        HomeLocker.locker_list()
        w.think()
    end
    assert_true(HomeLocker.find_home(w.one) == cabinet, "the new home is found")
end))

test("think hook: drains a waiting queue a chunk a frame; a caller that asks drains the rest", tracked_world(
    function(w)
    Ownership.background = true
    Ownership.INDEX_BUDGET_SECONDS = 0
    Ownership.INDEX_CHUNK = 2
    local read = 0
    for i = 1, 7 do
        local bar = make_item({ name = "Bar " .. i, tags = "smallitem" })
        local has_tag = bar.HasTag
        bar.HasTag = function(t)
            if t == "deepdiving" then read = read + 1 end
            return has_tag(t)
        end
        w.create(bar, false)
    end
    w.think()
    assert_eq(read, 2, "one chunk in a frame")
    w.think()
    assert_eq(read, 4)
    assert_eq(suit_names(), "one,spare,two")
    assert_eq(read, 7, "the caller drained the rest, so its answer is complete")
    w.think()
    assert_eq(read, 7)
    assert_list({ w.walks() }, { 0, 0 })
end))

test("think hook: idle, it reads neither clock nor list; it stops refreshing the reserved homes once nobody asks",
    tracked_world(function(w)
    Ownership.background = true
    local function broken_clocks()
        Ownership.clock = function() error("clock read") end
        HomeLocker.clock = function() error("clock read") end
        getmetatable(_G.Item).__index = function() error("list read") end
    end
    local clock, hl_clock, index = Ownership.clock, HomeLocker.clock, getmetatable(_G.Item).__index
    broken_clocks()
    for _ = 1, 5 do w.think() end
    Ownership.clock, HomeLocker.clock, getmetatable(_G.Item).__index = clock, hl_clock, index
    HomeLocker.reserved_homes()
    w.think()
    w.now = w.now + HomeLocker.RESERVE_IDLE_SECONDS
    w.think() -- nobody asked: the set is dropped
    broken_clocks()
    for _ = 1, 5 do w.think() end
    Ownership.clock, HomeLocker.clock, getmetatable(_G.Item).__index = clock, hl_clock, index
    local builds = Ownership.stage("reservation sync build").count
    HomeLocker.reserved_homes()
    assert_eq(Ownership.stage("reservation sync build").count, builds + 1, "dropped: the next ask builds it")
end))

-- The reserved homes as "container=suit+suit;...".
local function described(homes)
    local out = {}
    for _, home in ipairs(homes) do
        local names = {}
        for _, suit in ipairs(home.suits) do names[#names + 1] = suit.Name end
        out[#out + 1] = home.container.Name .. "=" .. table.concat(names, "+")
    end
    return table.concat(out, ";")
end

test("reserved homes: refreshed in steps by the think hook while asked for, the last set served meanwhile, the same "
    .. "as a one-call build; built in the call only when there is none or it is too old", tracked_world(function(w)
    local three = home_suit("three")
    w.create(three, false)
    Ownership.set_suit_owner(three, "Third")
    HomeLocker.set_home(three, w.crate)
    Ownership.background = true
    Ownership.INDEX_BUDGET_SECONDS = 0
    HomeLocker.RESERVE_STEP = 1
    local function builds() return Ownership.stage("reservation sync build").count end
    -- set_home added the crate to the locker index, after A and B.
    assert_eq(described(HomeLocker.reserved_homes()), "Locker A=one;Locker B=two;Crate=three")
    assert_eq(builds(), 1, "none yet: built in the call")
    w.now = w.now + HomeLocker.RESERVE_CACHE_SECONDS
    Ownership.clear_suit_owner(w.two)
    assert_eq(described(HomeLocker.reserved_homes()), "Locker A=one;Locker B=two;Crate=three",
        "the old set is served while it is refreshed")
    local frames = 0
    while frames < 30 and described(HomeLocker.reserved_homes()) ~= "Locker A=one;Crate=three" do
        w.think()
        frames = frames + 1
    end
    assert_eq(frames, 7, "a step a frame: three lockers, then the four suits")
    assert_eq(builds(), 1, "no build in a call")
    assert_eq(Ownership.stage("reservation step").count, 7)
    local stepped = described(HomeLocker.reserved_homes())
    Ownership.background = false
    w.now = w.now + HomeLocker.RESERVE_CACHE_SECONDS
    assert_eq(described(HomeLocker.reserved_homes()), stepped, "a one-call build gives the same set")
    assert_eq(builds(), 2, "without the think hook: built in the call once a second old")
    Ownership.background = true
    w.now = w.now + HomeLocker.RESERVE_MAX_SECONDS
    HomeLocker.reserved_homes()
    assert_eq(builds(), 3, "older than RESERVE_MAX_SECONDS: built in the call")
    HomeLocker.set_home(w.spare, w.b)
    assert_eq(described(HomeLocker.reserved_homes()), "Locker A=one;Crate=three", "set_home: built again")
    assert_eq(builds(), 4)
    assert_list({ w.walks() }, { 0, 0 })
end))

-- One FindSuitableContainer Before call (the reservation, then the watch) for the spare at w.now.
local function ask_find(w)
    local ptable, writes, values = find_ptable(w.bot, w.spare, nil, nil)
    w.hook.patches["AssignedSuits.HomeLockerReserve"].fn(nil, ptable)
    return writes, values
end

-- Asks until the answer is not "still searching", with next_frame() (one frame of think hooks) after each wait, which
-- must be false with the out slot null. Returns the answer's writes and values and the number of waits.
local function wait_for_answer(w, next_frame)
    for waits = 0, 50 do
        local writes, values = ask_find(w)
        if values.ReturnValue ~= false then return writes, values, waits end
        assert_true(values.PreventExecution, "vanilla is held off while it waits")
        assert_list(writes, { "ReturnValue", "PreventExecution" }, "a wait writes no slot")
        assert_nil(values.suitableContainer, "a wait leaves the out slot null")
        next_frame()
    end
    error("the search never got an answer")
end

-- tracked_world with the think hook on and both homed suits out of their lockers, so A and B are held and the spare
-- goes to the crate.
local function waiting_world(fn)
    return tracked_world(function(w)
        w.one.Container, w.two.Container = nil, nil
        Ownership.background = true
        fn(w)
    end)
end

test("reserved homes, think hook on: a search with no set waits (false, the slot null) while the think hook builds "
    .. "it, then gets what a one-call build gives; the set is never built in the call", waiting_world(function(w)
    Ownership.INDEX_BUDGET_SECONDS = 0
    HomeLocker.RESERVE_STEP = 1
    local _, values, waits = wait_for_answer(w, function() w.think() end)
    assert_eq(waits, 5, "a step a frame: two lockers, then three suits")
    assert_true(values.ReturnValue)
    assert_eq(values.suitableContainer, w.crate)
    assert_nil(Ownership.stage("reservation sync build"), "never built in the call")
    assert_eq(Ownership.stage("reservation step").count, 5)
    Ownership.background = false
    w.now = w.now + HomeLocker.RESERVE_CACHE_SECONDS
    local _, one_call = ask_find(w)
    assert_eq(Ownership.stage("reservation sync build").count, 1, "control: built in the call")
    assert_true(one_call.ReturnValue)
    assert_eq(one_call.suitableContainer, values.suitableContainer, "the same container")
end))

test("reserved homes: a waiting search gets its step first every frame, through a new item every frame, both list "
    .. "copies and the rebuilds' walks", waiting_world(function(w)
    Ownership.INDEX_BUDGET_SECONDS = 0
    HomeLocker.RESERVE_STEP = 1
    w.now = w.now + Ownership.SUIT_INDEX_SECONDS -- both indexes are old: their rebuilds start
    local made = 0
    local _, values, waits = wait_for_answer(w, function()
        made = made + 1
        w.create(make_item({ name = "Bar " .. made, tags = "smallitem" }), false)
        w.think()
    end)
    assert_eq(waits, 5, "the same five frames as with nothing else to do")
    assert_eq(values.suitableContainer, w.crate)
    assert_nil(Ownership.stage("reservation sync build"))
    assert_eq(Ownership.stage("suit list copy").count, 1, "control: the item list was copied meanwhile")
    assert_eq(Ownership.stage("locker list copy").count, 1, "and the container list")
end))

test("reserved homes: a search waits at most RESERVE_WAIT_SECONDS, then the set is built in its call; at once when "
    .. "the background work stops mid-wait", waiting_world(function(w)
    local _, values = ask_find(w)
    assert_false(values.ReturnValue, "no think frame: it waits")
    w.now = w.now + HomeLocker.RESERVE_WAIT_SECONDS / 2
    _, values = ask_find(w)
    assert_false(values.ReturnValue, "still inside the wait")
    w.now = w.now + HomeLocker.RESERVE_WAIT_SECONDS / 2
    _, values = ask_find(w)
    assert_true(values.ReturnValue, "a second: built in the call")
    assert_eq(values.suitableContainer, w.crate)
    assert_eq(Ownership.stage("reservation sync build").count, 1)
    HomeLocker.set_home(w.one, w.a)
    _, values = ask_find(w)
    assert_false(values.ReturnValue, "the set is gone: it waits again")
    Ownership.stop_background()
    _, values = ask_find(w)
    assert_true(values.ReturnValue, "the background work stopped: built in the call")
    assert_eq(values.suitableContainer, w.crate)
    assert_eq(Ownership.stage("reservation sync build").count, 2)
end))

test("reserved homes: set_home mid-wait starts the build again and an open scan job is kept; set_home every frame "
    .. "cannot hold a search past RESERVE_WAIT_SECONDS", waiting_world(function(w)
    Ownership.INDEX_BUDGET_SECONDS = 0
    HomeLocker.RESERVE_STEP = 1
    HomeLocker.SCAN_BUDGET_SECONDS = 0 -- the scan runs a step a frame, in its think hook
    ask_find(w)
    for _ = 1, 5 do w.think() end
    local _, values = ask_find(w)
    assert_false(values.ReturnValue, "the scan runs on")
    assert_eq(HomeLocker.open_scans(), 1, "control: a scan job is open")
    HomeLocker.set_home(w.one, w.a)
    _, values = ask_find(w)
    assert_false(values.ReturnValue)
    assert_eq(HomeLocker.open_scans(), 1, "the set is gone; the scan job is kept")
    _, values = wait_for_answer(w, function()
        w.think()
        scan_think(w)
    end)
    assert_eq(values.suitableContainer, w.crate)
    assert_eq(HomeLocker.open_scans(), 0, "answered once, the job dropped")
    assert_nil(Ownership.stage("reservation sync build"))
    HomeLocker.SCAN_BUDGET_SECONDS = SCAN_BUDGET
    HomeLocker.set_home(w.one, w.a)
    local held
    _, values, held = wait_for_answer(w, function()
        HomeLocker.set_home(w.one, w.a)
        w.think()
        w.now = w.now + HomeLocker.RESERVE_WAIT_SECONDS / 4
    end)
    assert_eq(held, 4, "the wait still ends after RESERVE_WAIT_SECONDS")
    assert_eq(values.suitableContainer, w.crate)
    assert_eq(Ownership.stage("reservation sync build").count, 1)
end))

test("reserved homes: reserve_off, home lockers disabled and a round end mid-wait leave no wait behind; the next "
    .. "search waits afresh", waiting_world(function(w)
    local function check(label, stop, restart)
        local _, values = ask_find(w)
        assert_false(values.ReturnValue, label .. ": control, it waits")
        stop()
        w.think()
        restart()
        w.now = w.now + HomeLocker.RESERVE_WAIT_SECONDS -- long after that wait began
        _, values = ask_find(w)
        assert_false(values.ReturnValue, label .. ": a new search waits afresh")
        for _ = 1, 20 do w.think() end
        _, values = ask_find(w)
        assert_eq(values.suitableContainer, w.crate, label)
        HomeLocker.set_home(w.one, w.a) -- no set for the next check
    end
    check("reserve_off", function() HomeLocker.reserve_off = true end,
        function() HomeLocker.reserve_off = false end)
    check("disabled", function() HomeLocker.disabled = true end, function() HomeLocker.disabled = false end)
    check("round end", function()
        Ownership.invalidate_suit_index()
        HomeLocker.invalidate_locker_index()
    end, function() end)
    assert_nil(Ownership.stage("reservation sync build"), "never built in a call")
end))

test("reserved homes, think hook on: 20 s of searches, a quiet spell among them, never build the set in a call",
    waiting_world(function(w)
    local waits = 0
    for at = 1, 1200 do
        w.now = w.now + 1 / 60
        if at <= 300 or at > 720 then -- 7 s with no search: the set is dropped
            local _, values = ask_find(w)
            if values.ReturnValue == false then waits = waits + 1 end
        end
        w.think()
    end
    assert_nil(Ownership.stage("reservation sync build"), "never built in a call")
    assert_eq(waits, 2, "one frame at the start and one after the quiet spell")
    local steps = Ownership.stage("reservation step").count
    assert_true(steps > 15, "refreshed while asked for")
    assert_true(steps < 60, "and about once a second, not every frame: " .. steps)
end))

test("reserved homes: a clock that goes back restarts a wait and drops an idle set", waiting_world(function(w)
    Ownership.INDEX_BUDGET_SECONDS = 0
    w.now = 100
    local _, first = ask_find(w)
    assert_false(first.ReturnValue, "control: waits")
    w.now = 10
    local _, second = ask_find(w)
    assert_false(second.ReturnValue)
    w.now = 10 + HomeLocker.RESERVE_WAIT_SECONDS
    ask_find(w)
    assert_eq(Ownership.stage("reservation sync build").count, 1, "one second from the new time")
    w.now = 5
    w.think()
    local _, third = ask_find(w)
    assert_false(third.ReturnValue, "the set from a later time was dropped")
end))

test("reserved homes: an error in the refresh switches off only the reservation; the lists' upkeep goes on",
    waiting_world(function(w)
    Ownership.INDEX_BUDGET_SECONDS = 0
    local _, values = ask_find(w)
    assert_false(values.ReturnValue, "control: waits")
    local real = Ownership.suit_index
    Ownership.suit_index = function() error("refresh broke") end
    local ok, err = pcall(function() for _ = 1, 6 do w.think() end end)
    Ownership.suit_index = real
    assert_true(ok, tostring(err))
    assert_true(Ownership.background)
    assert_contains(w.AS.patches["HomeLockerReserve"], "refresh broke")
    assert_eq(#w.AS.once, 1)
    local _, after = ask_find(w)
    assert_nil(after.PreventExecution, "vanilla runs untouched")
end))

test("reserved homes: with no home tag anywhere the wait is as short as the pass over 30 suit lockers; then vanilla "
    .. "runs untouched", waiting_world(function(w)
    HomeLocker.clear_homes()
    for i = 1, 28 do w.create(make_locker("Locker " .. i), true) end
    assert_eq(HomeLocker.locker_list().n, 30, "control: 30 suit lockers")
    local writes, values, waits = wait_for_answer(w, function() w.think() end)
    assert_eq(waits, 1, "the whole pass in one frame's budget")
    assert_eq(#writes, 0, "nothing reserved: vanilla runs")
    assert_nil(values.PreventExecution)
    Ownership.INDEX_BUDGET_SECONDS = 0
    w.now = w.now + HomeLocker.RESERVE_IDLE_SECONDS
    w.think() -- nobody asked: the set is dropped
    local _, _, slow = wait_for_answer(w, function() w.think() end)
    assert_eq(slow, 30, "a budget used up by each step: RESERVE_STEP lockers a frame")
end))

test("watch: a search waiting for the reserved homes is not recorded as an answer; the answer once", waiting_world(
    function(w)
    Watch.install(w.AS, true)
    Watch.start(w.AS)
    Ownership.INDEX_BUDGET_SECONDS = 0
    HomeLocker.RESERVE_STEP = 1
    local waits = 0
    for _ = 1, 20 do
        local chain = run_chain(w, w.spare, nil, w.a)
        if chain.result == true then break end
        waits = waits + 1
        w.think()
    end
    assert_eq(waits, 5, "control: five waits")
    local timeline = section(Watch.report(), "Timeline:")
    assert_false(has_line(timeline, "vanilla pick"), "a wait is not vanilla's pick, which never ran")
    assert_false(has_line(timeline, "no container"), "nor \"no container\"")
    local diverted = 0
    for _, line in ipairs(timeline) do
        if string.find(line, "diverted from a reserved home to Crate", 1, true) then diverted = diverted + 1 end
    end
    assert_eq(diverted, 1, "the answer, once")
end))

test("a bot outside every sub: no error, no tier, vanilla's search as it is", function()
    local AS, hook = install_ai()
    local s = tier_items()
    local bot = make_bot(BOT_NAME, s.list)
    bot.Submarine = nil
    local obj = make_objective(bot)
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_false(AI.disabled, table.concat(AS.once, " / "))
    assert_nil(check_item(hook, obj, s.other))
end)

test("a suit on another sub, or removed, does not count for the bot's search", function()
    local _, hook = install_ai()
    local s = tier_items()
    local bot = make_bot(BOT_NAME, { s.free })
    local elsewhere = make_suit("away", BOT_NAME)
    local gone = make_suit("gone", BOT_NAME)
    gone.Removed = true
    _G.Item.ItemList = { elsewhere, gone, s.free }
    bot.Submarine = sub_holding({ gone, s.free })
    local found = AI.deepdiving_on_sub(bot.Submarine, Ownership)
    assert_eq(#found, 1)
    assert_true(found[1] == s.free)
    local obj = make_objective(bot)
    run_patch(hook, "FindTargetItemBefore", obj)
    assert_nil(check_item(hook, obj, s.free), "its own suit is not on this sub: an unassigned one is the best tier")
end)

test("FindTargetItemBefore reads neither Item.ItemList nor Item.ContainerItems, on a new search or later frames",
    function()
    local _, hook = install_ai()
    _G.Item = {}
    local s = tier_items()
    local bot = make_bot(BOT_NAME, s.list)
    _G.Item = {}
    local items = copied_list(_G.Item, "ItemList", s.list)
    local containers = copied_list(_G.Item, "ContainerItems", {})
    Ownership.created_items_tracked = true
    Ownership.suit_index() -- round start builds it
    items.reads = 0
    local obj = make_objective(bot)
    for _ = 1, 3 do run_patch(hook, "FindTargetItemBefore", obj) end
    assert_false(AI.disabled)
    assert_true(obj.EvaluateAllItems, "control: the search is steered")
    assert_list({ items.reads, containers.reads }, { 0, 0 })
    assert_eq(bot.Submarine.scans, 1, "the sub is looked over once, for the new search")
end)

test("think hook: an error stops the background work, logged once; the calls then do the work themselves", function()
    local AS = run_init(false)
    local think = hook_by_id(_G.Hook, "AssignedSuits.IndexUpkeep")
    local logs = {}
    AS.log = function(message) logs[#logs + 1] = tostring(message) end
    local now = 0
    AS.Ownership.clock = function() return now end
    _G.Item = {}
    local items = { make_suit("first") }
    copied_list(_G.Item, "ItemList", items)
    assert_eq(AS.Ownership.suit_index().n, 1)
    now = AS.Ownership.SUIT_INDEX_SECONDS
    assert_eq(AS.Ownership.suit_index().n, 1, "old: served, a rebuild asked for")
    getmetatable(_G.Item).copies.ItemList = function() error("list broke") end
    think()
    think()
    assert_false(AS.Ownership.background)
    assert_contains(AS.patches["IndexUpkeep"], "OFF: ")
    assert_contains(AS.patches["IndexUpkeep"], "list broke")
    assert_eq(#logs, 1, "logged once")
    items[2] = make_suit("second")
    local stats = copied_list(_G.Item, "ItemList", items)
    assert_eq(AS.Ownership.suit_index().n, 2, "the old index is rebuilt in the call")
    assert_eq(stats.reads, 1)
    think()
    assert_eq(stats.reads, 1, "the think hook does nothing more")
end)

-- Tests: PressureGate (ranking diving suits for other AI mods such as Crew Initiative) ----------------------

local function make_pressure_world(opts)
    opts = opts or {}
    local sub1 = { ID = 1, Name = "MainSub" }
    local sub2 = { ID = 2, Name = "Shuttle" }
    local locker = setmetatable({ ID = 50, Name = "Diving Suit Locker" }, {
        __index = function(_, key)
            if key == "Info" then error("must not read Info on an Item userdata") end
            return nil
        end,
    })

    local function make_pg_char(copts)
        local ch = make_char(copts)
        ch._is_character = true
        ch.Submarine = copts and copts.sub_set and copts.sub or sub1
        ch.TeamID = (copts and copts.team) or "Team1"
        ch.WorldPosition = copts and copts.world_pos ~= nil and copts.world_pos
            or { Y = (copts and copts.world_y) or 0 }
        return ch
    end

    local function make_pg_suit(name, owner, sopts)
        sopts = sopts or {}
        local suit = make_suit(name, owner, sopts.tags)
        if sopts.allowed_slots ~= nil then suit.AllowedSlots = sopts.allowed_slots end
        if sopts.identifier ~= nil then suit.Prefab.Identifier = sopts.identifier end
        if sopts.prefab_name ~= nil then suit.Prefab.Name = sopts.prefab_name end
        suit.ConditionPercentage = sopts.cond ~= nil and sopts.cond or 100
        suit.Removed = sopts.removed == true
        suit.OrderedToBeIgnored = sopts.ordered_ignored == true
        suit.Submarine = sopts.sub_set and sopts.sub or sub1
        suit.Container = sopts.container
        local rating = sopts.rating
        if rating == nil then rating = 4000 end
        if sopts.get_component ~= nil then
            suit.GetComponentString = sopts.get_component
        elseif sopts.no_get_component ~= true then
            suit.GetComponentString = function(comp_name)
                if comp_name == "Wearable" and rating ~= false then
                    return { PressureProtection = rating }
                end
                return nil
            end
        end
        local root = sopts.root_owner
        suit.GetRootInventoryOwner = function()
            if root ~= nil then return root end
            if sopts.loose then return suit end
            return locker
        end
        return suit
    end

    local now = 100
    local suit_rule = opts.suitable or function() return true end
    local dg_calls = 0
    local hook_ref = nil
    local dg_stub
    dg_stub = {
        IsSuitablePressureProtection = function(item, tag, character)
            dg_calls = dg_calls + 1
            local orig = suit_rule(item, tag, character)
            if opts.wired_harmony and hook_ref ~= nil and hook_ref.patches["AssignedSuits.PressureGate"] then
                local ptable = { item = item, tag = tag, character = character, OriginalReturnValue = orig }
                local ret = hook_ref.patches["AssignedSuits.PressureGate"].fn(nil, ptable)
                if ret ~= nil then return ret end
            end
            return orig
        end,
    }

    local AS, hook = install_ai(nil, nil, opts.fail_id, dg_stub)
    hook_ref = hook
    Ownership.clock = function() return now end

    local depth = opts.depth ~= nil and opts.depth or 1000
    if opts.level == false then
        _G.Level = { Loaded = nil }
    elseif opts.level ~= nil then
        _G.Level = opts.level
    else
        _G.Level = {
            Loaded = {
                GetRealWorldDepth = function(y)
                    return depth - (y or 0)
                end,
            },
        }
    end
    local bot = make_pg_char({ name = BOT_NAME })
    local player = make_pg_char({ name = "Captain", is_bot = false })
    _G.Submarine = { MainSub = sub1 }
    _G.CharacterTeamType = { Team1 = "Team1" }
    _G.Game = { IsSingleplayer = true }

    local suits = opts.suits
    if suits == nil then
        suits = {
            own = make_pg_suit("Own Suit", BOT_NAME),
            free = make_pg_suit("Free Suit", nil),
            other = make_pg_suit("Other Suit", OTHER_NAME),
        }
    end
    local world_items = opts.world_items or { suits.own, suits.free, suits.other }
    _G.Item = { ItemList = world_items, ContainerItems = { locker } }
    _G.Character = { CharacterList = { player, bot }, Controlled = player }
    Ownership.invalidate_suit_index()

    local function call_gate(item, tag, character, orig)
        if tag == nil then tag = identifier("deepdiving") end
        if character == nil then character = bot end
        if orig == nil then orig = true end
        local ptable = { item = item, tag = tag, character = character, OriginalReturnValue = orig }
        return run_patch(hook, "PressureGate", nil, ptable)
    end

    return {
        AS = AS, hook = hook, bot = bot, player = player, sub1 = sub1, sub2 = sub2, locker = locker,
        suits = suits, world_items = world_items, dg_stub = dg_stub,
        make_pg_char = make_pg_char, make_pg_suit = make_pg_suit,
        call_gate = call_gate,
        calls = function() return dg_calls end,
        set_calls = function(n) dg_calls = n end,
        set_now = function(t) now = t end,
        set_depth = function(d) depth = d end,
        set_rule = function(fn) suit_rule = fn end,
    }
end

-- Counts every read of a field or method of `suit` from now on, by name, in the table it returns.
local function count_reads(suit)
    local reads, fields = {}, {}
    for key, value in pairs(suit) do fields[key] = value end
    for key in pairs(fields) do suit[key] = nil end
    setmetatable(suit, {
        __index = function(_, key)
            reads[key] = (reads[key] or 0) + 1
            return fields[key]
        end,
        __newindex = function(_, key, value) fields[key] = value end,
    })
    return reads
end

-- "<table number>.<name>=<count>" for every read in count_reads' tables, sorted; empties the tables.
local function take_reads(...)
    local out = {}
    for i, reads in ipairs({ ... }) do
        local keys = {}
        for key, count in pairs(reads) do
            keys[#keys + 1] = key
            out[#out + 1] = i .. "." .. key .. "=" .. count
        end
        for _, key in ipairs(keys) do reads[key] = nil end
    end
    table.sort(out)
    return table.concat(out, ",")
end

test("pressure gate: gate conditions, one at a time", function()
    local w = make_pressure_world()
    -- Baseline: all conditions hold -> unassigned suit demoted below own suit.
    assert_false(w.call_gate(w.suits.free), "baseline demotes below best tier")

    -- Gate disabled, AI.disabled, enableBotAI=false, rankForOtherMods=false
    AI.pressure_gate_disabled = true
    assert_nil(w.call_gate(w.suits.free), "gate disabled")
    AI.pressure_gate_disabled = false
    AI.disabled = true
    assert_nil(w.call_gate(w.suits.free), "AI.disabled")
    AI.disabled = false
    w.AS.Config.enableBotAI = false
    assert_nil(w.call_gate(w.suits.free), "enableBotAI=false")
    w.AS.Config.enableBotAI = true
    w.AS.Config.rankForOtherMods = false
    assert_nil(w.call_gate(w.suits.free), "rankForOtherMods=false")
    w.AS.Config.rankForOtherMods = true
    assert_false(w.call_gate(w.suits.free), "toggle back on")

    -- OriginalReturnValue ~= true
    assert_nil(w.call_gate(w.suits.free, nil, nil, false), "OriginalReturnValue=false")

    -- Brackets and re-entrancy guard
    AI._in_find_target = true
    assert_nil(w.call_gate(w.suits.free), "FindTargetItem bracket")
    AI._in_find_target = false
    AI._in_take_item = true
    assert_nil(w.call_gate(w.suits.free), "TakeItem bracket")
    AI._in_take_item = false
    AI._in_pressure_scan = true
    assert_nil(w.call_gate(w.suits.free), "re-entrancy guard")
    AI._in_pressure_scan = false

    -- Tag must be deepdiving (case-insensitive)
    assert_nil(w.call_gate(w.suits.free, identifier("lightdiving")), "lightdiving ignored")
    assert_nil(w.call_gate(w.suits.free, "oxygensource"), "other tag ignored")
    assert_false(w.call_gate(w.suits.free, identifier("DeepDiving")), "case-insensitive deepdiving")

    -- Suit in a character's inventory (worn, carried, or inside carried bag) keeps game's answer
    local worn = w.make_pg_suit("Worn Free", nil, { root_owner = w.bot })
    local carried_other = w.make_pg_suit("Carried Free", nil, { root_owner = w.player })
    local loose = w.make_pg_suit("Loose Free", nil, { loose = true })
    assert_nil(w.call_gate(worn), "worn suit never demoted")
    assert_nil(w.call_gate(carried_other), "carried/bagged suit never demoted")
    assert_false(w.call_gate(loose), "loose suit on floor is gated")

    -- Living human bot on crew's own team
    local dead_bot = w.make_pg_char({ name = BOT_NAME, is_dead = true })
    local pet_bot = w.make_pg_char({ name = BOT_NAME, is_human = false })
    local npc_bot = w.make_pg_char({ name = BOT_NAME, on_player_team = false })
    local enemy_sub_bot = w.make_pg_char({ name = BOT_NAME, team = "Team2" })
    assert_nil(w.call_gate(w.suits.free, nil, w.player), "human player untouched")
    assert_nil(w.call_gate(w.suits.free, nil, dead_bot), "dead bot untouched")
    assert_nil(w.call_gate(w.suits.free, nil, pet_bot), "non-human bot untouched")
    assert_nil(w.call_gate(w.suits.free, nil, npc_bot), "non-player-team NPC untouched")
    assert_nil(w.call_gate(w.suits.free, nil, enemy_sub_bot), "other team sub bot untouched in SP")

    -- Non-diving-suit item untouched
    local mask = make_item({ name = "Diving Mask", tags = MASK_TAGS })
    mask.GetRootInventoryOwner = function() return w.locker end
    assert_nil(w.call_gate(mask), "mask is not a diving suit")

    -- After hook must return nothing (0 values, not nil) when keeping the original result.
    local pass_ptable = { item = w.suits.own, tag = identifier("deepdiving"), character = w.bot,
        OriginalReturnValue = true }
    assert_eq(select("#", run_patch(w.hook, "PressureGate", nil, pass_ptable)), 0, "pass-through returns void")
    local demote_ptable = { item = w.suits.free, tag = identifier("deepdiving"), character = w.bot,
        OriginalReturnValue = true }
    assert_eq(select("#", run_patch(w.hook, "PressureGate", nil, demote_ptable)), 1, "demote returns 1 value")
end)

test("pressure gate: tier ranking (own never demoted, unassigned vs own, other vs unassigned)", function()
    local w = make_pressure_world()
    -- Own, unassigned, and other all qualify -> best is own: own kept, unassigned and other demoted.
    assert_nil(w.call_gate(w.suits.own), "own suit never demoted")
    assert_false(w.call_gate(w.suits.free), "unassigned demoted when own qualifies")
    assert_false(w.call_gate(w.suits.other), "other demoted when own qualifies")

    -- Only unassigned and other exist -> best is unassigned: unassigned kept, other demoted.
    _G.Item.ItemList = { w.suits.free, w.suits.other }
    Ownership.invalidate_suit_index()
    AI.clear_state()
    assert_nil(w.call_gate(w.suits.own), "own suit still never demoted even if queried")
    assert_nil(w.call_gate(w.suits.free), "unassigned not demoted when no own suit qualifies")
    assert_false(w.call_gate(w.suits.other), "other demoted when unassigned qualifies")

    -- Only others' suits exist -> best is other: nothing demoted.
    _G.Item.ItemList = { w.suits.other }
    Ownership.invalidate_suit_index()
    AI.clear_state()
    assert_nil(w.call_gate(w.suits.other), "other not demoted when others' suits are all there is")

    -- No qualifying suit at all -> best is nil with reason "none" -> gate does nothing and depth stays 0.
    _G.Item.ItemList = {}
    Ownership.invalidate_suit_index()
    AI.clear_state()
    local tier, reason = AI.best_pressure_tier(w.bot, identifier("deepdiving"), Ownership)
    assert_nil(tier, "no candidates -> nil tier")
    assert_eq(reason, "none", "no candidates -> none reason")
    assert_nil(w.call_gate(w.suits.other), "nil best tier leaves game's answer")
    assert_eq(AI.gate_stats.depth, 0, "none reason must not count as depth")
end)

test("pressure gate: safe-at-depth rule silences gate when any candidate fails pressure check", function()
    local w = make_pressure_world()
    -- Own comes first in ItemList and IS suitable; other comes last and is UNSUITABLE (distinct prefab so the
    -- per-scan (prefab, rating) dedupe checks it independently).
    -- The scan must not early-exit on own: any unsuitable candidate silences the gate for every suit.
    w.suits.other.Prefab.Identifier = "shallowsuit"
    w.set_rule(function(item) return item ~= w.suits.other end)
    assert_nil(w.call_gate(w.suits.free), "unassigned suit not demoted when another candidate is unsafe")
    assert_nil(w.call_gate(w.suits.other), "other suit not demoted while depth-silenced (cached)")
    assert_nil(w.call_gate(w.suits.own), "own suit not demoted while depth-silenced (cached)")
    assert_eq(AI.gate_stats.asked, 3)
    assert_eq(AI.gate_stats.demoted, 0)
    assert_eq(AI.gate_stats.depth, 3, "both cold and cached depth-silenced calls increment depth")
    local tier, reason = AI.best_pressure_tier(w.bot, identifier("deepdiving"), Ownership)
    assert_nil(tier)
    assert_eq(reason, "depth")

    -- Once every candidate holds the depth, ranking applies as before.
    w.set_rule(function() return true end)
    AI.clear_state()
    assert_false(w.call_gate(w.suits.free), "all suitable -> unassigned demoted")
    assert_false(w.call_gate(w.suits.other), "all suitable -> other demoted")
    assert_nil(w.call_gate(w.suits.own), "all suitable -> own kept")
    assert_eq(AI.gate_stats.asked, 3)
    assert_eq(AI.gate_stats.demoted, 2)
    assert_eq(AI.gate_stats.depth, 0)
end)

test("pressure gate: each best-tier scan exclusion, deepdiving tag, disposable forms and sub rules", function()
    local cases = {
        { label = "Removed", opts = { removed = true } },
        { label = "ConditionPercentage == 10 (boundary)", opts = { cond = 10 } },
        { label = "held by a character", opts = { held = true } },
        { label = "tagged ignorebyai", opts = { tags = SUIT_TAGS .. ",ignorebyai" } },
        { label = "OrderedToBeIgnored", opts = { ordered_ignored = true } },
        { label = "on another submarine", opts = { other_sub = true } },
        { label = "unsuitable by game rule", opts = { unsuitable = true } },
        { label = "without deepdiving tag", opts = { tags = "diving,divingsuit,human" } },
        { label = "disposable prefab identifier (brokendivingsuit)", opts = { identifier = "BrokenDivingSuit" } },
        { label = "disposable prefab identifier (disposable)", opts = { identifier = "mod_DisposableSuit" } },
        { label = "disposable prefab name", opts = { prefab_name = "Disposable Diving Suit" } },
        { label = "disposable item name", opts = { name = "Disposable Suit", prefab_name = "Diving Suit" } },
    }
    for _, c in ipairs(cases) do
        reset_globals()
        local w = make_pressure_world({ suits = {}, world_items = {} })
        local sopts = {}
        for k, v in pairs(c.opts) do sopts[k] = v end
        if sopts.held then sopts.root_owner = w.player end
        if sopts.other_sub then sopts.sub_set, sopts.sub = true, w.sub2 end
        local bad_own = w.make_pg_suit(sopts.name or "Bad Own", BOT_NAME, sopts)
        local free = w.make_pg_suit("Free", nil)
        if sopts.unsuitable then
            w.set_rule(function(item) return item ~= bad_own end)
        end
        _G.Item.ItemList = { bad_own, free }
        Ownership.invalidate_suit_index()
        assert_nil(w.call_gate(free), c.label .. " must exclude own suit so free is not demoted")
    end

    -- Items outside the safety set (no deepdiving tag, removed, held, other sub) do not trigger depth silence.
    for _, c in ipairs({
        { label = "no deepdiving", opts = { tags = "diving,divingsuit,human" } },
        { label = "removed", opts = { removed = true } },
        { label = "held by a character", opts = { held = true } },
        { label = "other submarine", opts = { other_sub = true } },
        { label = "no submarine (loose in the water)", opts = { no_sub = true } },
        { label = "other team's submarine", opts = { other_sub = true, sub_fields = { TeamID = "Team2" } } },
        { label = "crew-team outpost", opts = { other_sub = true,
            sub_fields = { TeamID = "Team1", Info = { IsOutpost = true } } } },
        { label = "tagged ignorebyai", opts = { tags = SUIT_TAGS .. ",ignorebyai" } },
        { label = "OrderedToBeIgnored", opts = { ordered_ignored = true } },
        { label = "disposable prefab identifier (brokendivingsuit)", opts = { identifier = "BrokenDivingSuit" } },
        { label = "disposable prefab identifier (disposable)", opts = { identifier = "mod_DisposableSuit" } },
        { label = "disposable prefab name", opts = { prefab_name = "Disposable Diving Suit" } },
        { label = "disposable item name", opts = { name = "Disposable Suit", prefab_name = "Diving Suit" } },
    }) do
        reset_globals()
        local w = make_pressure_world({ suits = {}, world_items = {} })
        local sopts = {}
        for k, v in pairs(c.opts) do sopts[k] = v end
        if sopts.held then sopts.root_owner = w.player end
        if sopts.other_sub then sopts.sub_set, sopts.sub = true, w.sub2 end
        for k, v in pairs(sopts.sub_fields or {}) do w.sub2[k] = v end
        local own = w.make_pg_suit("Own", BOT_NAME)
        local free = w.make_pg_suit("Free", nil)
        -- A prefab of its own, or the (prefab, rating) dedupe would skip its check after Own's.
        sopts.identifier = sopts.identifier or "outsidesuit"
        local outside = w.make_pg_suit(sopts.name or "Outside", nil, sopts)
        if sopts.no_sub then outside.Submarine = nil end
        w.set_rule(function(item) return item ~= outside end)
        _G.Item.ItemList = { own, free, outside }
        Ownership.invalidate_suit_index()
        assert_false(w.call_gate(free), c.label .. ": item outside safety set must not silence gate")
        assert_eq(AI.gate_stats.depth, 0, c.label)
    end

    -- A suit on another crew-team submarine that is not an outpost (a docked drone) is in the safety set, and so is
    -- one whose submarine's team or outpost flag cannot be read. It never sets the best tier.
    for _, c in ipairs({
        { label = "crew-team drone", fields = { TeamID = "Team1", Info = { IsOutpost = false } } },
        { label = "crew-team sub without Info", fields = { TeamID = "Team1" } },
        { label = "TeamID getter throws", throws = "TeamID" },
        { label = "Info getter throws", fields = { TeamID = "Team1" }, throws = "Info" },
        { label = "no CharacterTeamType global", fields = { TeamID = "Team1" }, no_enum = true },
    }) do
        reset_globals()
        local w = make_pressure_world({ suits = {}, world_items = {} })
        local drone = { ID = 9, Name = "Drone" }
        for k, v in pairs(c.fields or {}) do drone[k] = v end
        if c.throws then
            local fields = c.fields or {}
            drone = setmetatable({ ID = 9, Name = "Drone" }, { __index = function(_, key)
                if key == c.throws then error("sub boom") end
                return fields[key]
            end })
        end
        if c.no_enum then _G.CharacterTeamType = nil end
        local own = w.make_pg_suit("Own", BOT_NAME)
        local free = w.make_pg_suit("Free", nil)
        local on_drone = w.make_pg_suit("Drone Suit", nil, {
            sub_set = true, sub = drone, identifier = "dronesuit",
        })
        _G.Item.ItemList = { own, free, on_drone }
        Ownership.invalidate_suit_index()
        assert_false(w.call_gate(free), c.label .. ": a safe drone suit leaves the gate on")
        w.set_rule(function(item) return item ~= on_drone end)
        AI.clear_state()
        assert_nil(w.call_gate(free), c.label .. ": an unsafe drone suit silences the gate")
        assert_eq(AI.gate_stats.depth, 1, c.label)
        assert_false(AI.pressure_gate_disabled, c.label)

        reset_globals()
        local wt = make_pressure_world({ suits = {}, world_items = {} })
        local drone2 = { ID = 9, Name = "Drone", TeamID = "Team1" }
        local own_on_drone = wt.make_pg_suit("Own Drone", BOT_NAME, { sub_set = true, sub = drone2 })
        local free_main = wt.make_pg_suit("Free", nil)
        _G.Item.ItemList = { own_on_drone, free_main }
        Ownership.invalidate_suit_index()
        assert_eq(AI.best_pressure_tier(wt.bot, identifier("deepdiving"), Ownership), "unassigned",
            c.label .. ": a drone suit never sets the best tier")
    end

    -- Positive 10% boundary: 10.1% qualifies, so free IS demoted.
    reset_globals()
    local w10 = make_pressure_world({ suits = {}, world_items = {} })
    local own_10_1 = w10.make_pg_suit("Own 10.1", BOT_NAME, { cond = 10.1 })
    local free_10 = w10.make_pg_suit("Free", nil)
    _G.Item.ItemList = { own_10_1, free_10 }
    Ownership.invalidate_suit_index()
    assert_false(w10.call_gate(free_10), "ConditionPercentage 10.1 > 10 qualifies")

    -- Bot on a second sub (shuttle) with its own suit on MainSub gets own and demotes shuttle unassigned suit;
    -- a suit on a third sub is excluded.
    reset_globals()
    local wshuttle = make_pressure_world({ suits = {}, world_items = {} })
    local sub3 = { ID = 3, Name = "Wreck" }
    wshuttle.bot.Submarine = wshuttle.sub2
    local own_on_main = wshuttle.make_pg_suit("Own Main", BOT_NAME, { sub_set = true, sub = wshuttle.sub1 })
    local free_on_shuttle = wshuttle.make_pg_suit("Free Shuttle", nil, { sub_set = true, sub = wshuttle.sub2 })
    local unsafe_on_wreck = wshuttle.make_pg_suit("Wreck Suit", nil, {
        sub_set = true, sub = sub3, identifier = "wrecksuit",
    })
    wshuttle.set_rule(function(item) return item ~= unsafe_on_wreck end)
    _G.Item.ItemList = { own_on_main, free_on_shuttle, unsafe_on_wreck }
    Ownership.invalidate_suit_index()
    assert_eq(AI.best_pressure_tier(wshuttle.bot, identifier("deepdiving"), Ownership), "own",
        "bot on second sub sees own suit on MainSub")
    assert_false(wshuttle.call_gate(free_on_shuttle), "unassigned suit on shuttle demoted against own on MainSub")

    -- An unsafe suit on the bot's own submarine, when that is not the main one, silences the gate.
    reset_globals()
    local wown = make_pressure_world({ suits = {}, world_items = {} })
    wown.bot.Submarine = wown.sub2
    local own_main2 = wown.make_pg_suit("Own Main", BOT_NAME, { sub_set = true, sub = wown.sub1 })
    local free_main2 = wown.make_pg_suit("Free Main", nil, { sub_set = true, sub = wown.sub1 })
    local unsafe_here = wown.make_pg_suit("Unsafe Here", nil, {
        sub_set = true, sub = wown.sub2, identifier = "shallowsuit",
    })
    wown.set_rule(function(item) return item ~= unsafe_here end)
    _G.Item.ItemList = { own_main2, free_main2, unsafe_here }
    Ownership.invalidate_suit_index()
    assert_nil(wown.call_gate(free_main2), "unsafe suit on the bot's own non-main submarine silences the gate")
    assert_eq(AI.gate_stats.depth, 1)

    -- Bot with no Submarine (outside) falls back to Submarine.MainSub only.
    reset_globals()
    local wsub = make_pressure_world()
    wsub.bot.Submarine = nil
    assert_false(wsub.call_gate(wsub.suits.free), "bot.Submarine=nil falls back to Submarine.MainSub")
    _G.Submarine.MainSub = wsub.sub2
    AI.clear_state()
    assert_nil(wsub.call_gate(wsub.suits.free), "suits not on MainSub excluded when bot.Submarine=nil")
end)

test("pressure gate: cache hits inside 1s, rescans after 1s, clear_state and roundEnd drop cache", function()
    local w = make_pressure_world()
    assert_false(w.call_gate(w.suits.free))
    local first_calls = w.calls()
    assert_true(first_calls > 0, "initial cold scan called IsSuitablePressureProtection")

    -- Remove own suit from world, but stay inside 1s: cache hit still reports own -> free still demoted.
    _G.Item.ItemList = { w.suits.free, w.suits.other }
    Ownership.invalidate_suit_index()
    w.set_now(100.5)
    assert_false(w.call_gate(w.suits.free), "cache hit at +0.5s")
    assert_eq(w.calls(), first_calls, "no rescan at +0.5s")
    w.set_now(100.99)
    assert_false(w.call_gate(w.suits.free), "cache hit at +0.99s")
    assert_eq(w.calls(), first_calls, "no rescan at +0.99s")

    -- At +1.0s: cache expires and rescans -> best is now unassigned -> free is no longer demoted.
    w.set_now(101.0)
    assert_nil(w.call_gate(w.suits.free), "rescans at +1.0s")
    assert_true(w.calls() > first_calls, "rescan called IsSuitablePressureProtection")

    -- Restore own suit; clear_state drops cache immediately within 1s.
    _G.Item.ItemList = { w.suits.own, w.suits.free }
    Ownership.invalidate_suit_index()
    w.set_now(101.2)
    assert_nil(w.call_gate(w.suits.free), "still cached before clear_state")
    AI.clear_state()
    assert_false(w.call_gate(w.suits.free), "clear_state dropped cache")

    -- roundEnd hook drops cache too.
    _G.Item.ItemList = { w.suits.free }
    Ownership.invalidate_suit_index()
    w.set_now(101.3)
    assert_false(w.call_gate(w.suits.free), "still cached before roundEnd")
    hook_by_id(w.hook, "AssignedSuits.AIRoundEnd")()
    assert_nil(w.call_gate(w.suits.free), "roundEnd dropped cache")

    -- A clock that went backwards drops the cache instead of keeping it until the old time comes round again.
    _G.Item.ItemList = { w.suits.own, w.suits.free }
    Ownership.invalidate_suit_index()
    w.set_now(50)
    assert_false(w.call_gate(w.suits.free), "rescans when the clock is behind the cache")
end)

test("pressure gate: suit facts built after roundEnd are dropped at roundStart", function()
    local w = make_pressure_world()
    local root_calls = 0
    local orig_root = w.suits.own.GetRootInventoryOwner
    w.suits.own.GetRootInventoryOwner = function()
        root_calls = root_calls + 1
        return orig_root()
    end
    local tag = identifier("deepdiving")
    AI.best_pressure_tier(w.bot, tag, Ownership)
    assert_eq(root_calls, 1)
    for _, add in ipairs(w.hook.adds) do
        if add.event == "roundEnd" then add.fn() end
    end
    -- Bots may still ask after roundEnd.
    AI.best_pressure_tier(w.bot, tag, Ownership)
    assert_eq(root_calls, 2, "roundEnd dropped the facts and the ask built them again")
    for _, add in ipairs(w.hook.adds) do
        if add.event == "roundStart" then add.fn() end
    end
    AI.best_pressure_tier(w.bot, tag, Ownership)
    assert_eq(root_calls, 3, "roundStart dropped the facts built after roundEnd")
end)

test("pressure gate: FindTargetItem and TakeItem brackets silence gate, Before sets flag when AI.disabled", function()
    local w = make_pressure_world()
    local obj = make_objective(make_bot(BOT_NAME, { w.suits.own, w.suits.free }))

    -- FindTargetItem bracket silences gate until FindTargetItemAfter clears it.
    run_patch(w.hook, "FindTargetItemBefore", obj)
    assert_true(AI._in_find_target)
    assert_nil(w.call_gate(w.suits.free), "silenced inside FindTargetItem")
    run_patch(w.hook, "FindTargetItemAfter", obj)
    assert_false(AI._in_find_target)
    assert_false(w.call_gate(w.suits.free), "active again after FindTargetItemAfter")

    -- TakeItem bracket silences gate until TakeItemAfter clears it.
    run_patch(w.hook, "TakeItemBefore", {})
    assert_true(AI._in_take_item)
    assert_nil(w.call_gate(w.suits.free), "silenced inside TakeItem")
    run_patch(w.hook, "TakeItemAfter", {})
    assert_false(AI._in_take_item)
    assert_false(w.call_gate(w.suits.free), "active again after TakeItemAfter")

    -- FindTargetItemBefore sets its flag at the very first statement, even when AI.disabled is true.
    AI.disabled = true
    run_patch(w.hook, "FindTargetItemBefore", obj)
    assert_true(AI._in_find_target, "Before flag set even when AI.disabled")
    AI.disabled = false
    assert_nil(w.call_gate(w.suits.free), "gate stays silenced while flag from disabled Before is still set")
    run_patch(w.hook, "FindTargetItemAfter", obj)
    assert_false(AI._in_find_target)
    assert_false(w.call_gate(w.suits.free), "active once cleared")
end)

test("pressure gate: re-entrancy passes inner IsSuitablePressureProtection call through", function()
    local w = make_pressure_world({ wired_harmony = true })
    -- Calling the patched method on unassigned suit triggers PressureGate -> best_pressure_tier ->
    -- calls IsSuitablePressureProtection on own suit (which re-enters PressureGate and passes through).
    local res_free = w.dg_stub.IsSuitablePressureProtection(w.suits.free, identifier("deepdiving"), w.bot)
    assert_false(res_free, "outer call demotes unassigned suit")
    assert_false(AI._in_pressure_scan, "re-entrancy flag restored after scan")
    -- Without the flag the scan recurses until a stack error, which the gate's pcall would hide.
    assert_false(AI.pressure_gate_disabled, "gate survived the scan")
    assert_true(w.calls() < 10, "inner calls did not recurse")
    local res_own = w.dg_stub.IsSuitablePressureProtection(w.suits.own, identifier("deepdiving"), w.bot)
    assert_true(res_own, "outer call keeps own suit")
    assert_false(AI.pressure_gate_disabled, "gate survived the own-suit call")
    assert_true(w.calls() < 10, "own-suit call did not recurse")
end)

test("pressure gate: per-bot cache gives each bot ID its own answer inside the 1s window", function()
    local w = make_pressure_world()
    local bot2 = w.make_pg_char({ name = OTHER_NAME, id = 2002 })
    local bot3 = w.make_pg_char({ name = "Third Bot", id = 2003 })
    -- Inside the 1s window: bot1 owns suits.own, bot2 owns suits.other, bot3 owns none (best is unassigned).
    assert_nil(w.call_gate(w.suits.own, nil, w.bot), "bot1 keeps own")
    assert_false(w.call_gate(w.suits.other, nil, w.bot), "bot1 demotes bot2's suit")
    assert_false(w.call_gate(w.suits.free, nil, w.bot), "bot1 demotes free")
    w.set_now(100.2)
    assert_nil(w.call_gate(w.suits.other, nil, bot2), "bot2 keeps its own suit")
    assert_false(w.call_gate(w.suits.own, nil, bot2), "bot2 demotes bot1's suit")
    assert_false(w.call_gate(w.suits.free, nil, bot2), "bot2 demotes free")
    w.set_now(100.4)
    assert_nil(w.call_gate(w.suits.free, nil, bot3), "bot3 keeps unassigned")
    assert_false(w.call_gate(w.suits.own, nil, bot3), "bot3 demotes bot1's suit")
    assert_false(w.call_gate(w.suits.free, nil, w.bot), "bot1 still gets its own cached answer")
end)

test("pressure gate: counters, status segment and clear_state reset of counters and flags", function()
    local w = make_pressure_world()
    local worn = w.make_pg_suit("Worn", nil, { root_owner = w.bot })
    local mask = make_item({ name = "Diving Mask", tags = MASK_TAGS })
    mask.GetRootInventoryOwner = function() return w.locker end

    -- Early exits do not increment any counter.
    assert_nil(w.call_gate(worn))
    assert_nil(w.call_gate(w.suits.free, nil, w.player))
    assert_nil(w.call_gate(mask))
    assert_nil(w.call_gate(w.suits.free, nil, nil, false))
    assert_eq(AI.gate_stats.asked, 0)
    assert_eq(AI.gate_stats.demoted, 0)
    assert_eq(AI.gate_stats.depth, 0)

    -- Normal asks: own (not demoted), free (demoted).
    assert_nil(w.call_gate(w.suits.own))
    assert_false(w.call_gate(w.suits.free))
    assert_eq(AI.gate_stats.asked, 2)
    assert_eq(AI.gate_stats.demoted, 1)
    assert_eq(AI.gate_stats.depth, 0)

    -- Depth-silenced ask after cache expiry.
    w.set_now(102)
    w.suits.other.Prefab.Identifier = "shallowsuit"
    w.set_rule(function(item) return item ~= w.suits.other end)
    assert_nil(w.call_gate(w.suits.free))
    assert_eq(AI.gate_stats.asked, 3)
    assert_eq(AI.gate_stats.demoted, 1)
    assert_eq(AI.gate_stats.depth, 1)

    Commands.console({ "status" }, w.AS)
    assert_contains(w.AS.logs[1], " | PressureGate asked=3 demoted=1 depth=1")

    -- clear_state resets counters and all three bracket/scan flags.
    AI._in_find_target = true
    AI._in_take_item = true
    AI._in_pressure_scan = true
    AI.clear_state()
    assert_eq(AI.gate_stats.asked, 0)
    assert_eq(AI.gate_stats.demoted, 0)
    assert_eq(AI.gate_stats.depth, 0)
    assert_false(AI._in_find_target)
    assert_false(AI._in_take_item)
    assert_false(AI._in_pressure_scan)
end)

test("pressure gate: failed bracket, register, bind, gate patch and status branches", function()
    for _, fail_id in ipairs({ "AssignedSuits.FindTargetItemAfter", "AssignedSuits.TakeItemBefore",
        "AssignedSuits.TakeItemAfter" }) do
        reset_globals()
        local AS, hook = install_ai(nil, nil, fail_id)
        assert_nil(hook.patches["AssignedSuits.PressureGate"], fail_id .. ": gate must not be installed")
        assert_contains(AS.patches["PressureGate"], "OFF:", fail_id .. ": status must be OFF")
        assert_true(AI.pressure_gate_disabled, fail_id .. ": gate disabled")
        assert_false(AI.disabled, fail_id .. ": main bot AI stays on")
        assert_eq(AS.patches["CheckItem"], "on", fail_id .. ": CheckItem stays on")
    end

    -- Failed CreateStatic bind with no fallback: status and log include the CreateStatic error text.
    reset_globals()
    local AS, hook = install_ai(nil, nil, nil, false)
    assert_nil(hook.patches["AssignedSuits.PressureGate"])
    assert_contains(AS.patches["PressureGate"], "OFF:")
    assert_contains(AS.patches["PressureGate"], "cannot bind Barotrauma.AIObjectiveFindDivingGear")
    assert_contains(AS.logs[#AS.logs], "cannot bind Barotrauma.AIObjectiveFindDivingGear")
    assert_true(AI.pressure_gate_disabled)
    assert_false(AI.disabled)

    -- Failed RegisterType of AIObjectiveFindDivingGear: gate OFF, bot AI ON, no gate hook.
    reset_globals()
    local AS_reg, hook_reg = install_ai(nil, nil, nil, nil, "Barotrauma.AIObjectiveFindDivingGear")
    assert_nil(hook_reg.patches["AssignedSuits.PressureGate"])
    assert_contains(AS_reg.patches["reg_AIObjectiveFindDivingGear"], "FAILED:")
    assert_contains(AS_reg.patches["PressureGate"], "OFF:")
    assert_true(AI.pressure_gate_disabled)
    assert_false(AI.disabled)

    -- Failed PressureGate Hook.Patch keeps patch()'s FAILED: text and disables only the gate.
    reset_globals()
    local AS_gp, hook_gp = install_ai(nil, nil, "AssignedSuits.PressureGate")
    assert_nil(hook_gp.patches["AssignedSuits.PressureGate"])
    assert_contains(AS_gp.patches["PressureGate"], "FAILED:")
    assert_true(AI.pressure_gate_disabled)
    assert_false(AI.disabled)

    -- Failed setup (unlock field or HandlePotentialItems): PressureGate is OFF, no brackets or gate hook.
    for _, case in ipairs({
        { field = "currentSearchIndex", method = nil },
        { field = nil, method = "HandlePotentialItems" },
    }) do
        reset_globals()
        local AS_s, hook_s = install_ai(case.field, case.method)
        assert_contains(AS_s.patches["PressureGate"], "OFF:")
        assert_true(AI.pressure_gate_disabled)
        assert_nil(hook_s.patches["AssignedSuits.FindTargetItemAfter"])
        assert_nil(hook_s.patches["AssignedSuits.TakeItemBefore"])
        assert_nil(hook_s.patches["AssignedSuits.TakeItemAfter"])
        assert_nil(hook_s.patches["AssignedSuits.PressureGate"])
    end

    -- Failed FindTargetItemBefore or CheckItem: no brackets and no gate hook, PressureGate OFF with patch name.
    for _, fail_id in ipairs({ "AssignedSuits.FindTargetItemBefore", "AssignedSuits.CheckItem" }) do
        reset_globals()
        local AS_m, hook_m = install_ai(nil, nil, fail_id)
        assert_true(AI.pressure_gate_disabled, fail_id)
        assert_contains(AS_m.patches["PressureGate"], "OFF:", fail_id)
        assert_contains(AS_m.patches["PressureGate"], string.gsub(fail_id, "^AssignedSuits%.", ""), fail_id)
        assert_nil(hook_m.patches["AssignedSuits.FindTargetItemAfter"], fail_id)
        assert_nil(hook_m.patches["AssignedSuits.TakeItemBefore"], fail_id)
        assert_nil(hook_m.patches["AssignedSuits.TakeItemAfter"], fail_id)
        assert_nil(hook_m.patches["AssignedSuits.PressureGate"], fail_id)
    end

    -- AI.disable turns PressureGate from "on" to OFF, and leaves an already OFF or FAILED status intact.
    reset_globals()
    local AS_d = install_ai()
    assert_eq(AS_d.patches["PressureGate"], "on")
    AI.disable(AS_d, "CheckItem", "boom")
    assert_eq(AS_d.patches["PressureGate"],
        "OFF: bot AI disabled after an error in CheckItem; other mods use their own suit choice")

    local AS_keep_off = install_ai(nil, nil, "AssignedSuits.TakeItemBefore")
    local prev_off = AS_keep_off.patches["PressureGate"]
    AI.disable(AS_keep_off, "CheckItem", "boom")
    assert_eq(AS_keep_off.patches["PressureGate"], prev_off, "existing OFF status not overwritten")

    local AS_keep_fail = install_ai(nil, nil, "AssignedSuits.PressureGate")
    local prev_fail = AS_keep_fail.patches["PressureGate"]
    AI.disable(AS_keep_fail, "CheckItem", "boom")
    assert_eq(AS_keep_fail.patches["PressureGate"], prev_fail, "existing FAILED status not overwritten")
end)

test("pressure gate: runtime error in gate or pressure check disables only PressureGate", function()
    -- Error inside the gate body: turns off only the gate, never AI.disabled.
    local w = make_pressure_world()
    local broken = make_suit("Broken")
    broken.GetRootInventoryOwner = function() error("boom in gate") end
    assert_nil(w.call_gate(broken))
    assert_true(AI.pressure_gate_disabled)
    assert_false(AI.disabled, "bot AI must stay enabled")
    assert_eq(w.AS.patches["PressureGate"], "OFF: disabled after an error; other mods use their own suit choice")
    assert_eq(#w.AS.once, 1)
    assert_contains(w.AS.once[1], "PressureGate")
    -- Existing CheckItem still rejects suits below tier.
    local s = tier_items()
    local obj = make_objective(make_bot(BOT_NAME, s.list))
    run_patch(w.hook, "FindTargetItemBefore", obj)
    assert_false(check_item(w.hook, obj, s.free), "bot AI CheckItem still works after PressureGate error")

    -- The game's pressure check raising inside the scan: hook does not throw, only gate turns off,
    -- _in_pressure_scan is restored to false, and the error is logged once.
    reset_globals()
    local wp = make_pressure_world()
    wp.set_rule(function() error("pressure boom") end)
    assert_nil(wp.call_gate(wp.suits.free))
    assert_true(AI.pressure_gate_disabled)
    assert_false(AI.disabled)
    assert_false(AI._in_pressure_scan, "_in_pressure_scan cleared after throw")
    assert_eq(wp.AS.patches["PressureGate"], "OFF: disabled after an error; other mods use their own suit choice")
    assert_eq(#wp.AS.once, 1)
    assert_contains(wp.AS.once[1], "pressure boom")
    assert_nil(wp.call_gate(wp.suits.free))
    assert_eq(#wp.AS.once, 1, "logged once only")

    -- Unavailable method on AIObjectiveFindDivingGear raises the unavailable error and disables only the gate.
    reset_globals()
    local wu = make_pressure_world()
    AI.diving_gear_type = {}
    _G.AIObjectiveFindDivingGear = nil
    local ok, err = pcall(AI.best_pressure_tier, wu.bot, identifier("deepdiving"), Ownership)
    assert_false(ok)
    assert_contains(tostring(err), "IsSuitablePressureProtection is unavailable")
    assert_false(AI._in_pressure_scan)
    assert_nil(wu.call_gate(wu.suits.free))
    assert_true(AI.pressure_gate_disabled)
    assert_false(AI.disabled)
    assert_eq(#wu.AS.once, 1)
    assert_contains(wu.AS.once[1], "IsSuitablePressureProtection is unavailable")
end)

test("pressure gate: rankForOtherMods config default, load, and status output", function()
    assert_true(default_config_fn().rankForOtherMods)

    local w = make_pressure_world()
    Commands.console({ "status" }, w.AS)
    assert_contains(w.AS.logs[1], " | rankForOtherMods=true")
    assert_contains(w.AS.logs[1], " | PressureGate asked=0 demoted=0 depth=0")
    assert_contains(w.AS.logs[2], "PressureGate=on")
    w.AS.logs = {}
    w.AS.Config.rankForOtherMods = false
    Commands.console({ "status" }, w.AS)
    assert_contains(w.AS.logs[1], " | rankForOtherMods=false")

    -- init.lua config load: missing key defaults to true, non-boolean falls back to true, false is kept.
    _G.SERVER, _G.CLIENT = false, false
    _G.Game = { SaveFolder = "C:/Saves", IsSingleplayer = false, AddCommand = function() end }
    _G.File = { Exists = function() return true end, Read = function() return "{}" end, Write = function() end }
    _G.json = { parse = function() return {} end, serialize = function() return "{}" end }
    assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT)
    assert_true(_G.AssignedSuits.Config.rankForOtherMods)
    _G.json.parse = function() return { rankForOtherMods = "no" } end
    assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT)
    assert_true(_G.AssignedSuits.Config.rankForOtherMods)
    _G.json.parse = function() return { rankForOtherMods = false } end
    assert(loadfile(ROOT .. "/Lua/Autorun/init.lua"))(ROOT)
    assert_false(_G.AssignedSuits.Config.rankForOtherMods)
end)

test("pressure gate: assignedsuits perf timing lines, error branches and turned-off loop", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    local worn = w.make_pg_suit("Worn Suit", BOT_NAME, { root_owner = w.bot })
    local locker_suit = w.make_pg_suit("Locker Suit", nil, { container = w.locker })
    _G.Item.ItemList = { worn, locker_suit }
    Ownership.invalidate_suit_index()
    HomeLocker.authoritative = true
    local ticks = 0
    HomeLocker.clock = function()
        ticks = ticks + 1
        return ticks * 0.001
    end
    Commands.console({ "perf" }, w.AS)
    local function find_match(pattern)
        for _, line in ipairs(w.AS.logs) do
            if string.match(line, pattern) then return line end
        end
        return nil
    end
    assert_true(find_match("^Pressure gate, worn suit %(every frame per suited bot, 1000 calls%): [%d.]+ us$") ~= nil,
        "worn suit line")
    assert_true(find_match("^Pressure gate, locker suit %(warm cache, 200 calls%): [%d.]+ us$") ~= nil,
        "locker suit line")
    local cold_pat = "^Pressure gate, cold best%-tier scan %(builds the shared suit facts, at most once a second for "
        .. "all bots, 5 calls%): [%d.]+ us$"
    assert_true(find_match(cold_pat) ~= nil, "cold scan line")
    local warm_pat = "^Pressure gate, best%-tier scan %(shared suit facts warm, 5 calls%): [%d.]+ us$"
    assert_true(find_match(warm_pat) ~= nil, "warm-facts scan line")
    assert_eq(AI.gate_stats.asked, 0, "perf leaves live gate_stats untouched")
    assert_true(has_line(Commands.help_lines(),
        "  perf - time the mod's scans and the pressure gate (ms and us, for stutter reports)"), "perf help text")

    -- No suits at all (successful empty scan): "no suits to time".
    _G.Item.ItemList = {}
    Ownership.invalidate_suit_index()
    w.AS.logs = {}
    Commands.console({ "perf" }, w.AS)
    assert_true(has_line(w.AS.logs, "Pressure gate: no suits to time."), table.concat(w.AS.logs, " / "))

    -- No crew bot: "no crew bot to time with".
    _G.Item.ItemList = { worn, locker_suit }
    Ownership.invalidate_suit_index()
    _G.Character.CharacterList = { w.player }
    w.AS.logs = {}
    Commands.console({ "perf" }, w.AS)
    assert_true(has_line(w.AS.logs, "Pressure gate: no crew bot to time with."), table.concat(w.AS.logs, " / "))

    -- suit_index raising: "suit list unavailable: <err>".
    _G.Character.CharacterList = { w.player, w.bot }
    local real_suit_index = Ownership.suit_index
    Ownership.suit_index = function() error("index exploded") end
    local ok_err, lines_err = pcall(AI.perf_pressure_gate, w.AS, HomeLocker.clock)
    Ownership.suit_index = real_suit_index
    assert_true(ok_err)
    assert_eq(#lines_err, 1)
    assert_contains(lines_err[1], "Pressure gate: suit list unavailable: ")
    assert_contains(lines_err[1], "index exploded")

    -- Gate turns itself off during the locker-suit timing loop: loop stops early and prints the turned-off line.
    local root_calls = 0
    local in_gate_perf = false
    local flaky = w.make_pg_suit("Flaky Suit", nil, { container = w.locker })
    flaky.GetRootInventoryOwner = function()
        if not in_gate_perf then return w.locker end
        root_calls = root_calls + 1
        -- Call 1: suit scan; call 2: warmup body; call 3: warmup best_pressure_tier; call 4: first timed loop call.
        if root_calls >= 4 then error("mid-loop failure") end
        return w.locker
    end
    _G.Item.ItemList = { flaky }
    Ownership.invalidate_suit_index()
    w.AS.logs = {}
    local real_gate_for_flaky = AI.perf_pressure_gate
    AI.perf_pressure_gate = function(...)
        in_gate_perf = true
        local ok_g, res_g = pcall(real_gate_for_flaky, ...)
        in_gate_perf = false
        if not ok_g then error(res_g) end
        return res_g
    end
    Commands.console({ "perf" }, w.AS)
    AI.perf_pressure_gate = real_gate_for_flaky
    assert_true(AI.pressure_gate_disabled, "gate disabled during loop")
    assert_true(root_calls < 20, "loop stopped immediately when gate disabled: " .. root_calls)
    assert_true(has_line(w.AS.logs,
        "Pressure gate, locker suit (warm cache, 200 calls): failed: the gate turned itself off (see the log)"),
        table.concat(w.AS.logs, " / "))

    -- Commands.console perf catches a throw from perf_pressure_gate and logs Pressure gate: failed: <err>.
    local real_perf_gate = AI.perf_pressure_gate
    AI.perf_pressure_gate = function() error("perf crash") end
    w.AS.logs = {}
    local ok_cmd, cmd_err = pcall(Commands.console, { "perf" }, w.AS)
    AI.perf_pressure_gate = real_perf_gate
    assert_true(ok_cmd, tostring(cmd_err))
    assert_contains(w.AS.logs[#w.AS.logs], "Pressure gate: failed: ")
    assert_contains(w.AS.logs[#w.AS.logs], "perf crash")

    -- T4: held-suit probe raising for every suit keeps the first error and prints suit lookup failed (not no suits).
    AI.pressure_gate_disabled = false
    local err_suit_1 = w.make_pg_suit("Err1", nil)
    err_suit_1.GetRootInventoryOwner = function() error("first root boom") end
    local err_suit_2 = w.make_pg_suit("Err2", nil)
    err_suit_2.GetRootInventoryOwner = function() error("second root boom") end
    _G.Item.ItemList = { err_suit_1, err_suit_2 }
    Ownership.invalidate_suit_index()
    local lines_lookup_err = AI.perf_pressure_gate(w.AS, HomeLocker.clock)
    assert_eq(#lines_lookup_err, 1)
    assert_contains(lines_lookup_err[1], "Pressure gate: suit lookup failed: ")
    assert_contains(lines_lookup_err[1], "first root boom")
    assert_nil(string.find(lines_lookup_err[1], "second root boom", 1, true), "must keep first error")
    assert_nil(string.find(lines_lookup_err[1], "no suits to time", 1, true))

    -- If one suit raises in the held-suit probe and another succeeds, timing still runs on the succeeding suit.
    _G.Item.ItemList = { err_suit_1, locker_suit }
    Ownership.invalidate_suit_index()
    local lines_partial = AI.perf_pressure_gate(w.AS, HomeLocker.clock)
    assert_true(#lines_partial >= 3, "classified suit still timed despite earlier probe failure")
    assert_nil(string.find(table.concat(lines_partial, "\n"), "suit lookup failed", 1, true))
end)

test("pressure gate: headroom boundary (depth + 500 + 250), unreadable depth/rating, no level loaded", function()
    assert_eq(AI.PRESSURE_HEADROOM, 250)

    -- Exact headroom boundary: rating == depth + 500 + 250 passes; rating == depth + 500 + 249 silences.
    -- Game rule returns true for both, proving headroom alone silences the +249 case.
    local w = make_pressure_world({ suits = {}, world_items = {}, depth = 3250 })
    local own = w.make_pg_suit("Abyss Own", BOT_NAME, { rating = 6650 })
    local free = w.make_pg_suit("Abyss Free", nil, { rating = 6650 })
    local exact_pass = w.make_pg_suit("Regular 4000", nil, { rating = 4000 }) -- 3250 + 500 + 250
    _G.Item.ItemList = { own, free, exact_pass }
    Ownership.invalidate_suit_index()
    assert_false(w.call_gate(free), "rating == depth + 500 + 250 passes headroom and ranks")
    assert_eq(AI.gate_stats.depth, 0)

    -- 1 m deeper (or rating 3999 = depth + 500 + 249): headroom fails and silences gate without disabling it.
    local exact_fail = w.make_pg_suit("Just Under 3999", nil, { rating = 3999 }) -- 3250 + 500 + 249
    _G.Item.ItemList = { own, free, exact_fail }
    Ownership.invalidate_suit_index()
    AI.clear_state()
    assert_nil(w.call_gate(free), "rating == depth + 500 + 249 silences gate")
    local tier, reason = AI.best_pressure_tier(w.bot, identifier("deepdiving"), Ownership)
    assert_nil(tier)
    assert_eq(reason, "depth")
    assert_eq(AI.gate_stats.depth, 1)
    assert_false(AI.pressure_gate_disabled, "headroom failure must not disable gate")

    -- Regular 4000 suit at 3251 m (Codex boundary): rating 4000 == 3251 + 500 + 249 -> silenced.
    w.set_depth(3251)
    _G.Item.ItemList = { own, free, exact_pass }
    Ownership.invalidate_suit_index()
    AI.clear_state()
    assert_nil(w.call_gate(free), "regular 4000 suit at 3251 m silences gate")
    assert_eq(AI.gate_stats.depth, 1)

    -- No level loaded (Level.Loaded == nil, and Level == nil) means depth 0: 750 passes, 749 silences.
    for _, lvl_case in ipairs({
        { label = "Level.Loaded == nil", level = { Loaded = nil } },
        { label = "Level == nil", level = nil },
    }) do
        reset_globals()
        local wn = make_pressure_world({ suits = {}, world_items = {} })
        _G.Level = lvl_case.level
        local own_n = wn.make_pg_suit("Own 750", BOT_NAME, { rating = 750 })
        local free_n = wn.make_pg_suit("Free 750", nil, { rating = 750 })
        _G.Item.ItemList = { own_n, free_n }
        Ownership.invalidate_suit_index()
        assert_false(wn.call_gate(free_n), lvl_case.label .. ": rating 750 passes at depth 0")
        assert_eq(AI.gate_stats.depth, 0)

        local under_n = wn.make_pg_suit("Under 749", nil, { rating = 749 })
        _G.Item.ItemList = { own_n, free_n, under_n }
        Ownership.invalidate_suit_index()
        AI.clear_state()
        assert_nil(wn.call_gate(free_n), lvl_case.label .. ": rating 749 silences at depth 0")
        assert_eq(AI.gate_stats.depth, 1)
        assert_false(AI.pressure_gate_disabled)
    end

    -- Unreadable rating forms silence gate with reason "depth" and leave gate enabled.
    local bad_rating_cases = {
        { label = "no GetComponentString", sopts = { no_get_component = true } },
        { label = "nil Wearable component", sopts = { rating = false } },
        { label = "GetComponentString throws", sopts = { get_component = function() error("comp boom") end } },
        { label = "nil PressureProtection", sopts = { get_component = function() return {} end } },
        { label = "NaN PressureProtection",
            sopts = { get_component = function() return { PressureProtection = 0 / 0 } end } },
        { label = "non-number PressureProtection",
            sopts = { get_component = function() return { PressureProtection = "4000" } end } },
        { label = "PressureProtection getter throws", sopts = {
            get_component = function()
                return setmetatable({}, { __index = function() error("prop boom") end })
            end,
        } },
    }
    for _, c in ipairs(bad_rating_cases) do
        reset_globals()
        local wr = make_pressure_world({ suits = {}, world_items = {} })
        local own_r = wr.make_pg_suit("Own", BOT_NAME)
        local free_r = wr.make_pg_suit("Free", nil)
        local bad_r = wr.make_pg_suit("Bad Rating", nil, c.sopts)
        _G.Item.ItemList = { own_r, free_r, bad_r }
        Ownership.invalidate_suit_index()
        assert_nil(wr.call_gate(free_r), c.label .. ": must silence gate")
        local tr, rr = AI.best_pressure_tier(wr.bot, identifier("deepdiving"), Ownership)
        assert_nil(tr, c.label)
        assert_eq(rr, "depth", c.label)
        assert_eq(AI.gate_stats.depth, 1, c.label)
        assert_false(AI.pressure_gate_disabled, c.label .. ": must not disable gate")
    end

    -- Unreadable depth forms silence gate with reason "depth" and leave gate enabled.
    local bad_depth_cases = {
        { label = "GetRealWorldDepth throws", setup = function()
            _G.Level = { Loaded = { GetRealWorldDepth = function() error("depth boom") end } }
        end },
        { label = "GetRealWorldDepth returns nil", setup = function()
            _G.Level = { Loaded = { GetRealWorldDepth = function() return nil end } }
        end },
        { label = "GetRealWorldDepth returns NaN", setup = function()
            _G.Level = { Loaded = { GetRealWorldDepth = function() return 0 / 0 end } }
        end },
        { label = "GetRealWorldDepth returns string", setup = function()
            _G.Level = { Loaded = { GetRealWorldDepth = function() return "1000" end } }
        end },
        { label = "character.WorldPosition is nil", setup = function(wd)
            wd.bot.WorldPosition = nil
        end },
        { label = "Level.Loaded getter throws", setup = function()
            _G.Level = setmetatable({}, { __index = function() error("level boom") end })
        end },
    }
    for _, c in ipairs(bad_depth_cases) do
        reset_globals()
        local wd = make_pressure_world()
        c.setup(wd)
        assert_nil(wd.call_gate(wd.suits.free), c.label .. ": must silence gate")
        local td, rd = AI.best_pressure_tier(wd.bot, identifier("deepdiving"), Ownership)
        assert_nil(td, c.label)
        assert_eq(rd, "depth", c.label)
        assert_eq(AI.gate_stats.depth, 1, c.label)
        assert_false(AI.pressure_gate_disabled, c.label .. ": must not disable gate")
    end
end)

test("pressure gate: non-tier items never set best tier; those in the safety set silence on depth failure", function()
    local safety_only_cases = {
        { label = "10% condition suit", sopts = { cond = 10 } },
        { outside = true, label = "ordered-ignored suit", sopts = { ordered_ignored = true } },
        { outside = true, label = "ignorebyai suit", sopts = { tags = SUIT_TAGS .. ",ignorebyai" } },
        { outside = true, label = "disposable (brokendivingsuit id)", sopts = { identifier = "BrokenDivingSuit" } },
        { outside = true, label = "disposable (disposable id)", sopts = { identifier = "mod_DisposableSuit" } },
        { outside = true, label = "disposable (prefab name)", sopts = { prefab_name = "Disposable Diving Suit" } },
        { outside = true, label = "disposable (item name)",
            sopts = { name = "Disposable Suit", prefab_name = "Diving Suit" } },
        { label = "deepdiving+lightdiving (not is_diving_suit)",
            sopts = { tags = "deepdiving,lightdiving" }, not_suit = true },
        { label = "deepdiving non-outer-clothes (not is_diving_suit)",
            sopts = { tags = "deepdiving", allowed_slots = { "InnerClothes" } }, not_suit = true },
    }
    for _, c in ipairs(safety_only_cases) do
        -- (a) Fails game pressure rule -> silences gate even when own tier-set suit came first and is safe.
        reset_globals()
        local w1 = make_pressure_world({ suits = {}, world_items = {} })
        local own1 = w1.make_pg_suit("Own", BOT_NAME)
        local free1 = w1.make_pg_suit("Free", nil)
        local sopts_a = {}
        for k, v in pairs(c.sopts) do sopts_a[k] = v end
        if sopts_a.identifier == nil then sopts_a.identifier = "safety_extra" end
        local extra1 = w1.make_pg_suit(sopts_a.name or "Extra", nil, sopts_a)
        if c.not_suit then assert_false(Ownership.is_diving_suit(extra1), c.label) end
        w1.set_rule(function(item) return item ~= extra1 end)
        _G.Item.ItemList = { own1, free1, extra1 }
        Ownership.invalidate_suit_index()
        if c.outside then
            assert_false(w1.call_gate(free1), c.label .. ": outside the safety set, must not silence gate")
            assert_eq(AI.gate_stats.depth, 0, c.label)
        else
            assert_nil(w1.call_gate(free1), c.label .. ": game-rule failure must silence gate")
            local t1, r1 = AI.best_pressure_tier(w1.bot, identifier("deepdiving"), Ownership)
            assert_nil(t1, c.label)
            assert_eq(r1, "depth", c.label)
            assert_eq(AI.gate_stats.depth, 1, c.label)
        end

        -- (b) Fails headroom only -> silences gate even when own tier-set suit is safe.
        reset_globals()
        local w2 = make_pressure_world({ suits = {}, world_items = {}, depth = 3250 })
        local own2 = w2.make_pg_suit("Own Abyss", BOT_NAME, { rating = 6650 })
        local free2 = w2.make_pg_suit("Free Abyss", nil, { rating = 6650 })
        local sopts_headroom = { rating = 3999 }
        for k, v in pairs(c.sopts) do sopts_headroom[k] = v end
        local extra2 = w2.make_pg_suit(sopts_headroom.name or "Extra Shallow", nil, sopts_headroom)
        _G.Item.ItemList = { own2, free2, extra2 }
        Ownership.invalidate_suit_index()
        if c.outside then
            assert_false(w2.call_gate(free2), c.label .. ": outside the safety set, headroom not checked")
            assert_eq(AI.gate_stats.depth, 0, c.label)
        else
            assert_nil(w2.call_gate(free2), c.label .. ": headroom failure must silence gate")
            assert_eq(AI.gate_stats.depth, 1, c.label)
        end

        -- (c) Passes depth and is assigned to bot -> must NOT set best tier (unassigned wins; alone gives nil/none).
        reset_globals()
        local w3 = make_pressure_world({ suits = {}, world_items = {} })
        local extra_own = w3.make_pg_suit(c.sopts.name or "Extra Own", BOT_NAME, c.sopts)
        local free3 = w3.make_pg_suit("Free", nil)
        _G.Item.ItemList = { extra_own, free3 }
        Ownership.invalidate_suit_index()
        local t3, r3 = AI.best_pressure_tier(w3.bot, identifier("deepdiving"), Ownership)
        assert_eq(t3, "unassigned", c.label .. ": must not set best tier to own")
        assert_nil(r3, c.label)
        assert_nil(w3.call_gate(free3), c.label .. ": free must not be demoted by non-tier own suit")

        _G.Item.ItemList = { extra_own }
        Ownership.invalidate_suit_index()
        AI.clear_state()
        local t4, r4 = AI.best_pressure_tier(w3.bot, identifier("deepdiving"), Ownership)
        assert_nil(t4, c.label .. ": empty tier set gives nil")
        assert_eq(r4, "none", c.label .. ": empty tier set gives reason none")
    end
end)

test("deepdiving_index: an item whose HasTag raises is listed, so the pressure gate fails safe", function()
    reset_globals()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    local own = w.make_pg_suit("Own", BOT_NAME)
    local free = w.make_pg_suit("Free", nil)
    local broken = { ID = 77, Name = "Broken Userdata", Submarine = w.sub1,
        HasTag = function() error("tag boom") end }
    _G.Item.ItemList = { own, free, broken }
    Ownership.invalidate_suit_index()
    local seen = false
    for _, item in ipairs(Ownership.deepdiving_index()) do
        if item == broken then seen = true end
    end
    assert_true(seen, "an item whose HasTag raises is in deepdiving_index")
    assert_nil(w.call_gate(free), "the gate does not demote while such an item is aboard")
    assert_true(AI.pressure_gate_disabled, "an error reading a suit's details turns the gate off")
    assert_false(AI.disabled, "and only the gate")
end)

test("pressure gate: shared suit facts read once across five bots in one second, rebuilt after 1s", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    local drone_team_reads = 0
    local drone = setmetatable({ ID = 9, Name = "Drone", Info = { IsOutpost = false } }, {
        __index = function(_, key)
            if key == "TeamID" then
                drone_team_reads = drone_team_reads + 1
                return "Team1"
            end
            return nil
        end,
    })
    local suits = {
        w.make_pg_suit("Own", BOT_NAME),
        w.make_pg_suit("Free", nil),
        w.make_pg_suit("Other", OTHER_NAME),
        w.make_pg_suit("Extra", OTHER_NAME),
        w.make_pg_suit("Drone 1", nil, { sub_set = true, sub = drone }),
        w.make_pg_suit("Drone 2", nil, { sub_set = true, sub = drone }),
        w.make_pg_suit("Drone 3", nil, { sub_set = true, sub = drone }),
    }
    _G.Item.ItemList = suits
    Ownership.invalidate_suit_index()
    -- Warm deepdiving_index before counting per-suit reads inside best_pressure_tier.
    Ownership.deepdiving_index()

    local has_tag_calls, root_calls = 0, 0
    for _, suit in ipairs(suits) do
        local orig_has_tag = suit.HasTag
        suit.HasTag = function(t)
            has_tag_calls = has_tag_calls + 1
            return orig_has_tag(t)
        end
        local orig_root = suit.GetRootInventoryOwner
        suit.GetRootInventoryOwner = function()
            root_calls = root_calls + 1
            return orig_root()
        end
    end

    local bots = {
        w.bot,
        w.make_pg_char({ name = "Bot Two", id = 3002 }),
        w.make_pg_char({ name = "Bot Three", id = 3003 }),
        w.make_pg_char({ name = "Bot Four", id = 3004 }),
        w.make_pg_char({ name = "Bot Five", id = 3005 }),
    }
    local tag = identifier("deepdiving")
    for i, bot in ipairs(bots) do
        w.set_now(100 + (i - 1) * 0.1)
        local tier = AI.best_pressure_tier(bot, tag, Ownership)
        assert_eq(tier, i == 1 and "own" or "unassigned", "bot " .. i .. " tier")
    end
    assert_eq(has_tag_calls, #suits, "five bots in one second read HasTag once per suit, not 5x")
    assert_eq(root_calls, #suits, "five bots in one second read GetRootInventoryOwner once per suit, not 5x")
    assert_eq(drone_team_reads, #bots, "is_in_safety_sub checks drone TeamID once per bot scan, not once per suit")

    -- At +1.0s the shared facts expire and are rebuilt once for the next window.
    w.set_now(101.0)
    assert_eq(AI.best_pressure_tier(bots[1], tag, Ownership), "own")
    assert_eq(has_tag_calls, #suits * 2, "facts rebuilt after 1s")
    assert_eq(root_calls, #suits * 2, "root owner re-read after 1s")

    w.set_now(101.1)
    assert_eq(AI.best_pressure_tier(bots[2], tag, Ownership), "unassigned")
    assert_eq(has_tag_calls, #suits * 2, "second bot in new window reuses rebuilt facts")
    assert_eq(root_calls, #suits * 2)
end)

test("pressure gate: pressure check deduped per (prefab, rating) in a scan, nil key always checked", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    local list = {}
    local specs = {
        { id = "divingsuit", rating = 4000 },
        { id = "divingsuit", rating = 5000 },
        { id = "abyssdivingsuit", rating = 6650 },
    }
    for _, sp in ipairs(specs) do
        for i = 1, 4 do
            local owner = (sp.id == "divingsuit" and sp.rating == 4000 and i == 1) and BOT_NAME or nil
            list[#list + 1] = w.make_pg_suit(sp.id .. "_" .. sp.rating .. "_" .. i, owner, {
                identifier = sp.id,
                rating = sp.rating,
            })
        end
    end
    assert_eq(#list, 12)
    _G.Item.ItemList = list
    Ownership.invalidate_suit_index()

    local checked = {}
    w.set_rule(function(item)
        local wearable = item.GetComponentString("Wearable")
        local key = tostring(item.Prefab and item.Prefab.Identifier) .. ":" .. tostring(wearable.PressureProtection)
        checked[key] = (checked[key] or 0) + 1
        return true
    end)

    local tag = identifier("deepdiving")
    local bot2 = w.make_pg_char({ name = "Bot Two", id = 3102 })
    assert_eq(AI.best_pressure_tier(w.bot, tag, Ownership), "own")
    assert_eq(w.calls(), 3, "12 suits of 3 (prefab, rating) pairs call IsSuitablePressureProtection 3 times")
    assert_eq(checked["divingsuit:4000"], 1, "divingsuit@4000 checked once")
    assert_eq(checked["divingsuit:5000"], 1, "same prefab with different rating checked too")
    assert_eq(checked["abyssdivingsuit:6650"], 1, "abyssdivingsuit@6650 checked once")

    assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "unassigned")
    assert_eq(w.calls(), 6, "second bot scan also calls IsSuitablePressureProtection 3 times")

    -- Two suits of the same prefab with different ratings: failing the second rating silences the gate.
    AI.clear_pressure_cache()
    w.set_rule(function(item)
        local wearable = item.GetComponentString("Wearable")
        return wearable.PressureProtection ~= 5000
    end)
    local tier_fail, reason_fail = AI.best_pressure_tier(w.bot, tag, Ownership)
    assert_nil(tier_fail)
    assert_eq(reason_fail, "depth", "failing second rating of same prefab silences gate")

    -- Suits with a nil dedupe key (unreadable prefab identifier) are never deduped against each other.
    local no_prefab_1 = w.make_pg_suit("No Prefab 1", nil, { rating = 4000 })
    local no_prefab_2 = w.make_pg_suit("No Prefab 2", nil, { rating = 4000 })
    no_prefab_1.Prefab = nil
    no_prefab_2.Prefab = nil
    list[#list + 1] = no_prefab_1
    list[#list + 1] = no_prefab_2
    _G.Item.ItemList = list
    Ownership.invalidate_suit_index()
    AI.clear_pressure_cache()
    w.set_rule(function() return true end)
    w.set_calls(0)
    assert_eq(AI.best_pressure_tier(w.bot, tag, Ownership), "own")
    assert_eq(w.calls(), 5, "3 keyed combinations + 2 nil-key suits = 5 checks")
end)

test("pressure gate: table-driven parity with reference old best_pressure_tier", function()
    local tier_rank = { own = 3, unassigned = 2, other = 1 }

    local function ref_try_call(fn, ...)
        local ok, a = pcall(fn, ...)
        if ok then return a end
        return nil
    end

    local function ref_in_char_inv(item)
        if item == nil then return false end
        local owner = item.GetRootInventoryOwner()
        if owner == nil or owner == item then return false end
        return LuaUserData.IsTargetType(owner, "Barotrauma.Character") == true
    end

    local function ref_disposable(item)
        local id = ref_try_call(function() return item.Prefab and item.Prefab.Identifier end)
        if id ~= nil then
            local low = string.lower(tostring(id))
            if string.find(low, "brokendivingsuit", 1, true) ~= nil
                or string.find(low, "disposable", 1, true) ~= nil
            then
                return true
            end
        end
        local prefab_name = ref_try_call(function() return item.Prefab and item.Prefab.Name end)
        if prefab_name ~= nil and string.find(string.lower(tostring(prefab_name)), "disposable", 1, true) ~= nil then
            return true
        end
        local name = ref_try_call(function() return item.Name end)
        if name ~= nil and string.find(string.lower(tostring(name)), "disposable", 1, true) ~= nil then
            return true
        end
        return false
    end

    local function ref_pressure_suitable(item, tag, character)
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

    local function ref_read_depth(character)
        local ok_lvl, loaded = pcall(function() return _G.Level ~= nil and _G.Level.Loaded or nil end)
        if not ok_lvl then return nil end
        if loaded == nil then return 0 end
        local ok_d, d = pcall(function() return loaded.GetRealWorldDepth(character.WorldPosition.Y) end)
        if not ok_d or type(d) ~= "number" or d ~= d then return nil end
        return d
    end

    local function ref_read_rating(item)
        local ok, rating = pcall(function()
            if item.GetComponentString == nil then return nil end
            local wearable = item.GetComponentString("Wearable")
            if wearable == nil then return nil end
            return wearable.PressureProtection
        end)
        if not ok or type(rating) ~= "number" or rating ~= rating then return nil end
        return rating
    end

    local function ref_in_safety_sub(suit_sub, sub, main_sub)
        if suit_sub == sub or suit_sub == main_sub then return true end
        local ok, hit = pcall(function()
            local team1 = _G.CharacterTeamType.Team1
            if suit_sub.TeamID ~= team1 then return false end
            local info = suit_sub.Info
            return info == nil or info.IsOutpost ~= true
        end)
        return not ok or hit == true
    end

    local function old_best_pressure_tier(character, tag, ownership)
        local best = nil
        local best_rank = 0
        local reason = "none"
        local main_sub = _G.Submarine ~= nil and _G.Submarine.MainSub or nil
        local sub = character.Submarine or main_sub
        local bot_name = sub ~= nil and ownership.character_name(character) or nil
        if bot_name ~= nil then
            local depth_read = false
            local depth = nil
            for _, suit in ipairs(ownership.deepdiving_index()) do
                local suit_sub = suit.Submarine
                if suit.Removed ~= true
                    and suit_sub ~= nil and ref_in_safety_sub(suit_sub, sub, main_sub)
                    and suit.OrderedToBeIgnored ~= true
                    and suit.HasTag("ignorebyai") ~= true
                    and not ref_disposable(suit)
                    and not ref_in_char_inv(suit)
                then
                    if not ref_pressure_suitable(suit, tag, character) then
                        best = nil
                        reason = "depth"
                        break
                    end
                    if not depth_read then
                        depth_read = true
                        depth = ref_read_depth(character)
                    end
                    local rating = depth ~= nil and ref_read_rating(suit) or nil
                    if depth == nil or rating == nil or rating < depth + 500 + AI.PRESSURE_HEADROOM then
                        best = nil
                        reason = "depth"
                        break
                    end
                    if (suit_sub == sub or suit_sub == main_sub)
                        and (tonumber(suit.ConditionPercentage) or 0) > 10
                        and ownership.is_diving_suit(suit)
                    then
                        local tier = AI.classify_suit(suit, bot_name, ownership)
                        local rank = tier_rank[tier] or 0
                        if rank > best_rank then
                            best = tier
                            best_rank = rank
                            reason = nil
                        end
                    end
                end
            end
        end
        return best, reason
    end

    local function raise_on(suit, field)
        suit[field] = nil
        return setmetatable(suit, { __index = function(_, key)
            if key == field then error(field .. " boom") end
            return nil
        end })
    end

    local cases = {
        {
            label = "every suit fine",
            expect_tier = "own",
            setup = function(w)
                return {
                    w.make_pg_suit("Other", OTHER_NAME),
                    w.make_pg_suit("Free", nil),
                    w.make_pg_suit("Own", BOT_NAME),
                }
            end,
        },
        {
            label = "one suit too weak listed last (headroom)",
            depth = 3250,
            expect_reason = "depth",
            setup = function(w)
                return {
                    w.make_pg_suit("Own Abyss", BOT_NAME, { identifier = "abyssdivingsuit", rating = 6650 }),
                    w.make_pg_suit("Free Abyss", nil, { identifier = "abyssdivingsuit", rating = 6650 }),
                    w.make_pg_suit("Weak Last", nil, { identifier = "divingsuit", rating = 3999 }),
                }
            end,
        },
        {
            label = "one suit too weak listed last (game rule)",
            expect_reason = "depth",
            setup = function(w)
                local weak = w.make_pg_suit("Weak Last", nil, { identifier = "shallowsuit", rating = 4000 })
                w.set_rule(function(item) return item ~= weak end)
                return {
                    w.make_pg_suit("Own", BOT_NAME),
                    w.make_pg_suit("Free", nil),
                    weak,
                }
            end,
        },
        {
            label = "one suit with an unreadable rating",
            expect_reason = "depth",
            setup = function(w)
                return {
                    w.make_pg_suit("Own", BOT_NAME),
                    w.make_pg_suit("Unreadable", nil, { rating = false }),
                }
            end,
        },
        {
            label = "a suit on a non-crew submarine (other team)",
            expect_tier = "own",
            setup = function(w)
                local enemy = { ID = 8, Name = "Enemy", TeamID = "Team2" }
                local weak_enemy = w.make_pg_suit("Enemy Weak", nil, {
                    sub_set = true, sub = enemy, identifier = "shallowsuit", rating = 100,
                })
                return {
                    w.make_pg_suit("Own", BOT_NAME),
                    w.make_pg_suit("Free", nil),
                    weak_enemy,
                }
            end,
        },
        {
            label = "a suit on a non-crew submarine (crew outpost)",
            expect_tier = "own",
            setup = function(w)
                local outpost = { ID = 9, Name = "Outpost", TeamID = "Team1", Info = { IsOutpost = true } }
                local weak_outpost = w.make_pg_suit("Outpost Weak", nil, {
                    sub_set = true, sub = outpost, identifier = "shallowsuit", rating = 100,
                })
                -- A key of its own, so only the remembered answer for the outpost keeps it out of the scan.
                local weak_outpost_2 = w.make_pg_suit("Outpost Weak 2", nil, {
                    sub_set = true, sub = outpost, identifier = "shallowsuit2", rating = 200,
                })
                return {
                    w.make_pg_suit("Own", string.lower(BOT_NAME)), -- owner names match in any case
                    weak_outpost,
                    weak_outpost_2,
                }
            end,
        },
        {
            label = "an outpost, then an unsafe suit on a crew drone",
            expect_reason = "depth",
            setup = function(w)
                local outpost = { ID = 9, Name = "Outpost", TeamID = "Team1", Info = { IsOutpost = true } }
                local drone = { ID = 10, Name = "Drone", TeamID = "Team1" }
                return {
                    w.make_pg_suit("Own", BOT_NAME),
                    w.make_pg_suit("Outpost", nil, { sub_set = true, sub = outpost }),
                    w.make_pg_suit("Drone Weak", nil, { sub_set = true, sub = drone, rating = 100 }),
                }
            end,
        },
        {
            label = "a crew drone, then an unsafe suit on an outpost",
            expect_tier = "own",
            setup = function(w)
                local outpost = { ID = 9, Name = "Outpost", TeamID = "Team1", Info = { IsOutpost = true } }
                local drone = { ID = 10, Name = "Drone", TeamID = "Team1" }
                return {
                    w.make_pg_suit("Own", BOT_NAME),
                    w.make_pg_suit("Drone", nil, { sub_set = true, sub = drone }),
                    w.make_pg_suit("Outpost Weak", nil, { sub_set = true, sub = outpost, rating = 100 }),
                }
            end,
        },
        {
            label = "a held suit",
            expect_tier = "unassigned",
            setup = function(w)
                return {
                    w.make_pg_suit("Held Own", BOT_NAME, { root_owner = w.player, rating = 100 }),
                    w.make_pg_suit("Free", nil),
                }
            end,
        },
        {
            label = "an ignored suit (OrderedToBeIgnored and ignorebyai)",
            expect_tier = "unassigned",
            setup = function(w)
                return {
                    w.make_pg_suit("Ignored 1", BOT_NAME, { ordered_ignored = true, rating = 100 }),
                    w.make_pg_suit("Ignored 2", BOT_NAME, { tags = SUIT_TAGS .. ",ignorebyai", rating = 100 }),
                    w.make_pg_suit("Free", nil),
                }
            end,
        },
        {
            label = "a disposable suit",
            expect_tier = "unassigned",
            setup = function(w)
                return {
                    w.make_pg_suit("Broken", BOT_NAME, { identifier = "BrokenDivingSuit", rating = 100 }),
                    w.make_pg_suit("Disposable", BOT_NAME, { prefab_name = "Disposable Diving Suit", rating = 100 }),
                    w.make_pg_suit("Free", nil),
                }
            end,
        },
        {
            label = "an empty tier set (no suits)",
            expect_reason = "none",
            setup = function()
                return {}
            end,
        },
        {
            label = "an empty tier set (10% condition safety-only suit)",
            expect_reason = "none",
            setup = function(w)
                return {
                    w.make_pg_suit("Low Cond", BOT_NAME, { cond = 10 }),
                }
            end,
        },
        {
            label = "ConditionPercentage raises on a crew drone's suit",
            expect_tier = "own",
            setup = function(w)
                local drone = { ID = 10, Name = "Drone", TeamID = "Team1" }
                return {
                    raise_on(w.make_pg_suit("Drone", nil, { sub_set = true, sub = drone }), "ConditionPercentage"),
                    w.make_pg_suit("Own", BOT_NAME),
                }
            end,
        },
        {
            label = "ConditionPercentage raises on a main-sub suit that fails the pressure check",
            expect_reason = "depth",
            setup = function(w)
                local weak = w.make_pg_suit("Weak", nil, { identifier = "shallowsuit" })
                raise_on(weak, "ConditionPercentage")
                w.set_rule(function(item) return item ~= weak end)
                return { w.make_pg_suit("Own", BOT_NAME), weak }
            end,
        },
        {
            label = "ConditionPercentage raises on a main-sub suit that fails the headroom check",
            expect_reason = "depth",
            setup = function(w)
                return {
                    w.make_pg_suit("Own", BOT_NAME),
                    raise_on(w.make_pg_suit("Weak", nil, { rating = 100 }), "ConditionPercentage"),
                }
            end,
        },
        {
            label = "ConditionPercentage raises on a main-sub suit that holds the depth",
            expect_off = true,
            setup = function(w)
                return { w.make_pg_suit("Own", BOT_NAME), raise_on(w.make_pg_suit("Free"), "ConditionPercentage") }
            end,
        },
        {
            label = "Submarine raises on a suit after an unsuitable one",
            expect_reason = "depth",
            setup = function(w)
                return {
                    w.make_pg_suit("Own", BOT_NAME),
                    w.make_pg_suit("Weak", nil, { rating = 100 }),
                    raise_on(w.make_pg_suit("Free"), "Submarine"),
                }
            end,
        },
        {
            label = "Removed raises on a suit after an unsuitable one",
            expect_reason = "depth",
            setup = function(w)
                return {
                    w.make_pg_suit("Own", BOT_NAME),
                    w.make_pg_suit("Weak", nil, { rating = 100 }),
                    raise_on(w.make_pg_suit("Free"), "Removed"),
                }
            end,
        },
        {
            label = "Submarine raises on a suit before an unsuitable one",
            expect_off = true,
            setup = function(w)
                return { raise_on(w.make_pg_suit("Free"), "Submarine"), w.make_pg_suit("Weak", nil, { rating = 100 }) }
            end,
        },
        {
            label = "Submarine raises on a removed suit",
            expect_off = true,
            setup = function(w)
                return { w.make_pg_suit("Own", BOT_NAME), raise_on(w.make_pg_suit("Gone", nil, { removed = true }),
                    "Submarine") }
            end,
        },
    }

    local tag = identifier("deepdiving")
    for _, c in ipairs(cases) do
        reset_globals()
        local w = make_pressure_world({ suits = {}, world_items = {}, depth = c.depth })
        _G.Item.ItemList = c.setup(w)
        Ownership.invalidate_suit_index()
        local ref_ok, ref_tier, ref_reason = pcall(old_best_pressure_tier, w.bot, tag, Ownership)
        AI.clear_pressure_cache()
        local got_ok, got_tier, got_reason = pcall(AI.best_pressure_tier, w.bot, tag, Ownership)
        assert_eq(ref_ok, c.expect_off ~= true, c.label .. ": the reference raises or not")
        assert_eq(got_ok, ref_ok, c.label .. ": raises as the reference does: " .. tostring(got_tier))
        if ref_ok then
            assert_eq(got_tier, ref_tier, c.label .. ": tier matches reference")
            assert_eq(got_reason, ref_reason, c.label .. ": reason matches reference")
            assert_eq(got_tier, c.expect_tier, c.label .. ": expected tier")
            assert_eq(got_reason, c.expect_reason, c.label .. ": expected reason")
        end
        AI.clear_pressure_cache()
        w.call_gate(w.make_pg_suit("Asked About", nil))
        assert_eq(AI.pressure_gate_disabled, not ref_ok, c.label .. ": the gate is off only if the old scan raised")
    end
end)

test("pressure gate: bot cache drops when facts rebuild, and clear_pressure_cache forces both to rebuild", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    local bot2 = w.make_pg_char({ name = "Bot Two", id = 3202 })
    local own = w.make_pg_suit("Own", BOT_NAME)
    local free = w.make_pg_suit("Free", nil)
    _G.Item.ItemList = { own, free }
    Ownership.invalidate_suit_index()
    Ownership.deepdiving_index()

    local has_tag_calls = 0
    for _, suit in ipairs({ own, free }) do
        local orig = suit.HasTag
        suit.HasTag = function(t)
            has_tag_calls = has_tag_calls + 1
            return orig(t)
        end
    end

    local tag = identifier("deepdiving")
    -- t=100.0: bot1 builds facts; t=100.6: bot2 caches against those facts.
    w.set_now(100.0)
    assert_eq(AI.best_pressure_tier(w.bot, tag, Ownership), "own")
    assert_eq(has_tag_calls, 2)
    w.set_now(100.6)
    assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "unassigned")
    assert_eq(has_tag_calls, 2, "bot2 reuses bot1's facts")

    -- Assign free to bot2; inside 1s bot2 still sees its cached answer.
    Ownership.set_suit_owner(free, "Bot Two")
    w.set_now(100.7)
    local calls_before = w.calls()
    assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "unassigned")
    assert_eq(w.calls(), calls_before, "bot2 hits cache at +0.1s")

    -- t=101.0: bot1 triggers a facts rebuild. At t=101.1 bot2's own entry is only 0.5s old,
    -- yet it was made from the old facts and must be dropped and rescanned.
    w.set_now(101.0)
    assert_eq(AI.best_pressure_tier(w.bot, tag, Ownership), "own")
    assert_eq(has_tag_calls, 4, "facts rebuilt at +1.0s")
    w.set_now(101.1)
    local calls_before_bot2 = w.calls()
    assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "own", "bot2 cache dropped when facts rebuilt")
    assert_true(w.calls() > calls_before_bot2, "bot2 rescanned against rebuilt facts")
    assert_eq(has_tag_calls, 4, "bot2 reused the 101.0 facts")

    -- Single-bot expiry through aged facts: bot2 cached at 101.1 against the 101.0 facts, then asks alone at 102.05,
    -- when its own entry is 0.95s old but the facts are 1.05s old.
    Ownership.clear_suit_owner(free)
    w.set_now(102.05)
    assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "unassigned", "expired facts invalidate bot2 even <1s old")
    assert_eq(has_tag_calls, 6, "facts rebuilt at 102.05")

    -- clear_pressure_cache forces BOTH facts and bot cache to rebuild inside 1s.
    Ownership.set_suit_owner(free, "Bot Two")
    w.set_now(102.2)
    local calls_before_clear = w.calls()
    AI.clear_pressure_cache()
    assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "own", "clear_pressure_cache drops bot cache")
    assert_eq(has_tag_calls, 8, "clear_pressure_cache drops shared suit facts")
    assert_true(w.calls() > calls_before_clear, "rescan ran after clear_pressure_cache")

    -- Runtime error through the gate (disable_pressure_gate) drops shared suit facts too.
    local broken = make_suit("Broken")
    broken.GetRootInventoryOwner = function() error("gate boom") end
    assert_nil(w.call_gate(broken))
    assert_true(AI.pressure_gate_disabled)
    AI.pressure_gate_disabled = false
    w.set_now(102.3)
    assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "own")
    assert_eq(has_tag_calls, 10, "disable_pressure_gate dropped shared suit facts")
end)

test("pressure gate: five bots' scans over suits already read read nothing from any suit", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    -- MainSub holds only BOT_NAME's suit and the shuttle a free one: BOT_NAME gets own, a bot on the shuttle
    -- unassigned, any other bot on MainSub other.
    local suits = {
        w.make_pg_suit("Own", BOT_NAME),
        w.make_pg_suit("Free Shuttle", nil, { sub_set = true, sub = w.sub2 }),
    }
    _G.Item.ItemList = suits
    Ownership.invalidate_suit_index()
    Ownership.deepdiving_index()

    local own_reads, free_reads = count_reads(suits[1]), count_reads(suits[2])
    local owner_reads = 0
    local counting = setmetatable({
        get_suit_owner = function(item)
            owner_reads = owner_reads + 1
            return Ownership.get_suit_owner(item)
        end,
    }, { __index = Ownership })

    local tag = identifier("deepdiving")
    local builder = w.make_pg_char({ name = "Bot Builder", id = 3400 })
    local shuttle_builder = w.make_pg_char({ name = "Bot Builder 2", id = 3401, sub_set = true, sub = w.sub2 })
    assert_eq(AI.best_pressure_tier(builder, tag, counting), "other")
    assert_eq(AI.best_pressure_tier(shuttle_builder, tag, counting), "unassigned")
    assert_eq(owner_reads, #suits, "the first scans read each suit's owner once")
    for _, key in ipairs({ "GetTags", "Tags", "HasTag", "GetComponentString", "Submarine", "ConditionPercentage",
        "Prefab" }) do
        assert_true((own_reads[key] or 0) > 0 and (free_reads[key] or 0) > 0, key .. " is counted")
    end

    take_reads(own_reads, free_reads)
    owner_reads = 0
    w.set_calls(0)
    local bots = {
        { char = w.bot, tier = "own" },
        { char = w.make_pg_char({ name = "Bot Two", id = 3402, sub_set = true, sub = w.sub2 }), tier = "unassigned" },
        { char = w.make_pg_char({ name = "Bot Three", id = 3403 }), tier = "other" },
        { char = w.make_pg_char({ name = "Bot Four", id = 3404, sub_set = true, sub = w.sub2 }), tier = "unassigned" },
        { char = w.make_pg_char({ name = "Bot Five", id = 3405 }), tier = "other" },
    }
    for i, b in ipairs(bots) do
        w.set_now(100 + i * 0.1)
        assert_eq(AI.best_pressure_tier(b.char, tag, counting), b.tier, "bot " .. i .. " tier")
    end
    assert_eq(w.calls(), #bots, "every bot ran a scan of its own (one pressure check each)")
    assert_eq(take_reads(own_reads, free_reads), "", "reads of the suits")
    assert_eq(owner_reads, 0, "owner reads")
end)

test("pressure gate: suits that count for nothing are read once for five bots too, and never for an owner", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    local no_sub = w.make_pg_suit("No Sub", nil)
    no_sub.Submarine = nil
    local suits = {
        w.make_pg_suit("Removed", nil, { removed = true }),
        no_sub,
        w.make_pg_suit("Held", nil, { root_owner = w.player }),
        w.make_pg_suit("Ignored", nil, { ordered_ignored = true }),
        w.make_pg_suit("Worn Out", nil, { cond = 5 }),
    }
    local reads = {}
    for i, suit in ipairs(suits) do reads[i] = count_reads(suit) end
    local owner_reads = 0
    local ownership = setmetatable({
        deepdiving_index = function() return suits end,
        get_suit_owner = function(item)
            owner_reads = owner_reads + 1
            return Ownership.get_suit_owner(item)
        end,
    }, { __index = Ownership })

    local tag = identifier("deepdiving")
    for i = 1, 5 do
        local bot = w.make_pg_char({ name = "Bot " .. i, id = 3430 + i })
        local tier, reason = AI.best_pressure_tier(bot, tag, ownership)
        assert_nil(tier)
        assert_eq(reason, "none")
        if i == 1 then
            for n, suit_reads in ipairs(reads) do assert_eq(suit_reads.Submarine, 1, "suit " .. n .. " is read") end
            assert_eq(reads[3].GetRootInventoryOwner, 1, "held")
            assert_eq(reads[4].OrderedToBeIgnored, 1, "ignored")
            assert_eq(reads[5].ConditionPercentage, 1, "worn out")
            take_reads(reads[1], reads[2], reads[3], reads[4], reads[5])
        end
    end
    assert_eq(take_reads(reads[1], reads[2], reads[3], reads[4], reads[5]), "", "reads by the four later bots")
    assert_eq(owner_reads, 0, "owner reads")
end)

test("pressure gate: a suit on an outpost is read only for Removed and Submarine", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    local outpost = { ID = 9, Name = "Outpost", TeamID = "Team1", Info = { IsOutpost = true } }
    local own = w.make_pg_suit("Own", BOT_NAME)
    local station = w.make_pg_suit("Station Suit", nil, { sub_set = true, sub = outpost })
    _G.Item.ItemList = { station, own }
    Ownership.invalidate_suit_index()
    Ownership.deepdiving_index()
    local reads = count_reads(station)

    local tag = identifier("deepdiving")
    assert_eq(AI.best_pressure_tier(w.bot, tag, Ownership), "own")
    assert_eq(AI.best_pressure_tier(w.make_pg_char({ name = "Bot Two", id = 3412 }), tag, Ownership), "other")
    assert_eq(take_reads(reads), "1.Removed=1,1.Submarine=1")
end)

test("pressure gate: a suit whose HasTag raises turns the gate off on the main sub, not on an outpost", function()
    for _, on_outpost in ipairs({ true, false }) do
        reset_globals()
        local w = make_pressure_world({ suits = {}, world_items = {} })
        local outpost = { ID = 9, Name = "Outpost", TeamID = "Team1", Info = { IsOutpost = true } }
        local own = w.make_pg_suit("Own", BOT_NAME)
        local free = w.make_pg_suit("Free", nil)
        local broken = w.make_pg_suit("Broken", nil, { sub_set = true, sub = on_outpost and outpost or w.sub1 })
        broken.HasTag = function() error("tag boom") end
        _G.Item.ItemList = { broken, own, free }
        Ownership.invalidate_suit_index()
        local result = w.call_gate(free)
        if on_outpost then
            assert_false(result, "outpost: the unassigned suit is still demoted")
            assert_false(AI.pressure_gate_disabled, "outpost: the gate stays on")
        else
            assert_nil(result, "main sub: the game's answer is kept")
            assert_true(AI.pressure_gate_disabled, "main sub: the gate turns off")
            assert_false(AI.disabled, "main sub: only the gate")
        end
    end
end)

test("pressure gate: suits listed after the first unsuitable one are not read until a scan reaches them", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    local own = w.make_pg_suit("Own", BOT_NAME)
    local weak = w.make_pg_suit("Weak", nil, { identifier = "shallowsuit" })
    local last = w.make_pg_suit("Last", OTHER_NAME)
    _G.Item.ItemList = { own, weak, last }
    Ownership.invalidate_suit_index()
    Ownership.deepdiving_index()
    local own_reads, reads = count_reads(own), count_reads(last)

    local tag = identifier("deepdiving")
    w.set_rule(function(item) return item ~= weak end)
    local tier, reason = AI.best_pressure_tier(w.bot, tag, Ownership)
    assert_nil(tier)
    assert_eq(reason, "depth")
    assert_eq(take_reads(reads), "", "the scan stopped before it")
    take_reads(own_reads)

    -- A bot the weak suit is fine for (shallower, say) gets further on the same facts.
    w.set_rule(function() return true end)
    local bot2 = w.make_pg_char({ name = OTHER_NAME, id = 3422 })
    assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "own", "read once a scan reaches it")
    assert_eq(reads.Submarine, 1)
    assert_eq(take_reads(own_reads), "", "on the facts already built")
end)

test("pressure gate: an ask after a read raised reads the suit again instead of using half its details", function()
    local tag = identifier("deepdiving")
    for _, c in ipairs({
        { field = "Submarine", tier = "own" },
        { field = "Removed", tier = "own" },
        { field = "Removed", removed = true, reason = "none" },
        { field = "HasTag", tier = "own" },
        { field = "GetRootInventoryOwner", tier = "own" },
        { field = "ConditionPercentage", tier = "own" },
        { field = "owner", tier = "own" },
    }) do
        reset_globals()
        local field = c.field
        local w = make_pressure_world({ suits = {}, world_items = {} })
        local own = w.make_pg_suit("Own", BOT_NAME, { removed = c.removed })
        local raised = false
        local function raise_once()
            if raised then return end
            raised = true
            error(field .. " boom")
        end
        local value = own[field]
        own[field] = nil
        setmetatable(own, { __index = function(_, key)
            if key ~= field then return nil end
            raise_once()
            return value
        end })
        local ownership = setmetatable({
            deepdiving_index = function() return { own } end,
            get_suit_owner = function(item)
                if field == "owner" then raise_once() end
                return Ownership.get_suit_owner(item)
            end,
        }, { __index = Ownership })
        assert_false((pcall(AI.best_pressure_tier, w.bot, tag, ownership)), field .. ": the first ask raises")
        local tier, reason = AI.best_pressure_tier(w.bot, tag, ownership)
        local label = field .. (c.removed and " (removed suit)" or "")
        assert_eq(tier, c.tier, label .. ": the next one reads it again")
        assert_eq(reason, c.reason, label .. ": reason")
    end
end)

test("pressure gate: a suit taken, reassigned, removed or ignored after it was read is seen a second later", function()
    local cases = {
        {
            label = "taken by another bot",
            change = function(w, own)
                own.GetRootInventoryOwner = function() return w.bot end
            end,
        },
        {
            label = "reassigned",
            change = function(_, own) Ownership.set_suit_owner(own, OTHER_NAME) end,
        },
        {
            label = "removed",
            change = function(_, own) own.Removed = true end,
        },
        {
            label = "ordered to be ignored",
            change = function(_, own) own.OrderedToBeIgnored = true end,
        },
    }
    local tag = identifier("deepdiving")
    for _, c in ipairs(cases) do
        reset_globals()
        local w = make_pressure_world({ suits = {}, world_items = {} })
        local bot2 = w.make_pg_char({ name = "Bot Two", id = 3502 })
        local own = w.make_pg_suit("Own", "Bot Two")
        _G.Item.ItemList = { own, w.make_pg_suit("Free", nil) }
        Ownership.invalidate_suit_index()

        w.set_now(100.0)
        assert_eq(AI.best_pressure_tier(w.bot, tag, Ownership), "unassigned", c.label .. ": builds the facts")
        c.change(w, own)
        w.set_now(100.5)
        assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "own", c.label .. ": first scan uses the built facts")
        -- bot2's own answer is only 0.5s old here: the facts' age is what ends it.
        w.set_now(101.0)
        assert_eq(AI.best_pressure_tier(bot2, tag, Ownership), "unassigned", c.label .. ": seen after a second")
    end
end)

test("pressure gate: stage timers record facts and scan separately, and perf does not add to them", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    local bot2 = w.make_pg_char({ name = "Bot Two", id = 3302 })
    local worn = w.make_pg_suit("Worn Suit", BOT_NAME, { root_owner = w.bot })
    local locker_suit = w.make_pg_suit("Locker Suit", nil, { container = w.locker })
    _G.Item.ItemList = { worn, locker_suit }
    Ownership.invalidate_suit_index()
    Ownership.deepdiving_index()
    Ownership.reset_stages()

    local now = 100.0
    Ownership.clock = function() return now end
    local facts_has_tag = 0
    local orig_has_tag = locker_suit.HasTag
    locker_suit.HasTag = function(t)
        facts_has_tag = facts_has_tag + 1
        now = now + 0.003 -- 3 ms to read the suit's details
        return orig_has_tag(t)
    end
    local real_index = Ownership.deepdiving_index
    Ownership.deepdiving_index = function()
        now = now + 0.010 -- 10 ms facts build
        return real_index()
    end
    w.set_rule(function()
        now = now + 0.002 -- 2 ms bot scan
        return true
    end)

    local tag = identifier("deepdiving")
    AI.best_pressure_tier(w.bot, tag, Ownership)
    local facts_stage = Ownership.stage("pressure suit facts")
    local scan_stage = Ownership.stage("pressure scan")
    assert_true(facts_stage ~= nil, "pressure suit facts recorded")
    assert_true(scan_stage ~= nil, "pressure scan recorded")
    assert_eq(facts_stage.count, 1)
    assert_eq(scan_stage.count, 1)
    assert_eq(string.format("%.2f", facts_stage.worst), "10.00", "facts stage timed its 10 ms build")
    assert_eq(string.format("%.2f", scan_stage.worst), "5.00",
        "scan stage counts reading the suit's details and excludes the 10 ms facts build")

    -- Second bot in the same second: facts not rebuilt, scan recorded a second time.
    AI.best_pressure_tier(bot2, tag, Ownership)
    assert_eq(Ownership.stage("pressure suit facts").count, 1, "facts not rebuilt for second bot")
    assert_eq(Ownership.stage("pressure scan").count, 2, "second bot scan recorded")
    assert_eq(string.format("%.1f", Ownership.stage("pressure scan").total), "7.0")

    -- Warm bot cache hit records neither stage.
    AI.best_pressure_tier(w.bot, tag, Ownership)
    assert_eq(Ownership.stage("pressure suit facts").count, 1)
    assert_eq(Ownership.stage("pressure scan").count, 2)

    local stage_snapshot = Ownership.stage_lines()
    local joined = table.concat(stage_snapshot, "\n")
    assert_contains(joined, "pressure suit facts: worst 10.00 ms, 1 call, 10.0 ms in all")
    assert_contains(joined, "pressure scan: worst 5.00 ms, 2 calls, 7.0 ms in all")

    -- assignedsuits perf (and direct perf_pressure_gate) must not add to stage timers, and the 4th line runs with
    -- facts already built (HasTag not called during its 5 timed runs).
    HomeLocker.authoritative = true
    local ticks = 0
    HomeLocker.clock = function()
        ticks = ticks + 1
        return ticks * 0.001
    end
    Commands.console({ "perf" }, w.AS)
    assert_list(Ownership.stage_lines(), stage_snapshot, "assignedsuits perf does not add to stage timers")
    assert_false(Ownership.stages_paused, "stages_paused restored after perf")

    facts_has_tag = 0
    local gate_lines = AI.perf_pressure_gate(w.AS, HomeLocker.clock, 5)
    assert_list(Ownership.stage_lines(), stage_snapshot, "direct perf_pressure_gate does not add to stage timers")
    assert_false(Ownership.stages_paused, "stages_paused restored after direct perf_pressure_gate")
    assert_eq(#gate_lines, 4, "perf_pressure_gate returns 4 lines")
    assert_true(string.match(gate_lines[4],
        "^Pressure gate, best%-tier scan %(shared suit facts warm, 5 calls%): [%d.]+ us$") ~= nil,
        "4th line format: " .. tostring(gate_lines[4]))
    -- 1 (locker warmup) + 6 (cold warmup + 5 cold runs) + 1 (warm-facts warmup) = 8; NOT 13.
    assert_eq(facts_has_tag, 8, "warm-facts timing runs reuse built facts instead of rebuilding")
    Ownership.deepdiving_index = real_index
end)

test("pressure gate: perf says when the best-tier scans stopped early", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    _G.Item.ItemList = { w.make_pg_suit("Locker Suit", nil, { container = w.locker }) }
    Ownership.invalidate_suit_index()
    local ticks = 0
    local function clock()
        ticks = ticks + 1
        return ticks * 0.001
    end
    -- One pressure check a scan: 1 is the locker line's, 2 the cold line's warm-up, 3 to 7 its timed scans, 8 the warm
    -- line's warm-up, 9 to 13 its timed scans.
    local plain, marked = " us$", " us %(stopped early: depth%)$"
    for _, c in ipairs({
        { fails = function() return false end, ending = plain },
        { fails = function() return true end, ending = marked },
        { fails = function(n) return n == 2 or n == 8 end, ending = plain }, -- the warm-ups only
        { fails = function(n) return n == 7 or n == 13 end, ending = marked }, -- the last timed scans only
    }) do
        w.set_calls(0)
        w.set_rule(function() return not c.fails(w.calls()) end)
        local lines = AI.perf_pressure_gate(w.AS, clock, 5)
        assert_eq(#lines, 4)
        assert_eq(w.calls(), 13)
        assert_true(string.match(lines[2], " us$") ~= nil, "a cached answer is never marked: " .. lines[2])
        assert_true(string.match(lines[3], "^Pressure gate, cold .*" .. c.ending) ~= nil, lines[3])
        assert_true(string.match(lines[4], "^Pressure gate, best%-tier .*" .. c.ending) ~= nil, lines[4])
    end
end)

test("pressure gate: perf restores the stage timers and counters when a timed scan raises", function()
    local w = make_pressure_world({ suits = {}, world_items = {} })
    _G.Item.ItemList = { w.make_pg_suit("Locker Suit", nil, { container = w.locker }) }
    Ownership.invalidate_suit_index()
    AI.gate_stats = { asked = 7, demoted = 5, depth = 3 }
    local real_best = AI.best_pressure_tier
    local calls, asked_at_error = 0, nil
    AI.best_pressure_tier = function()
        calls = calls + 1
        -- The locker line asks 201 times (through the gate, which counts) and the cold line's warm-up once.
        if calls > 202 then
            asked_at_error = AI.gate_stats.asked
            error("scan boom")
        end
        return nil, "depth"
    end
    local ok, err = pcall(AI.perf_pressure_gate, w.AS, function() return 0 end, 5)
    AI.best_pressure_tier = real_best
    assert_false(ok, "the error reaches the caller")
    assert_contains(tostring(err), "scan boom")
    assert_eq(asked_at_error, 208, "perf had moved the counters")
    assert_false(Ownership.stages_paused, "stage timers count again")
    assert_eq(AI.gate_stats.asked, 7)
    assert_eq(AI.gate_stats.demoted, 5)
    assert_eq(AI.gate_stats.depth, 3)
end)

test("deepdiving_index: built in one pass with suit_index, includes non-suit deepdiving, shares cache", function()
    local w = indexed_world()
    local modded_light = make_item({ name = "Modded Light", tags = "deepdiving,lightdiving",
        allowed_slots = { "OuterClothes" } })
    local modded_inner = make_item({ name = "Modded Inner", tags = "deepdiving",
        allowed_slots = { "InnerClothes" } })
    local no_dd_suit = make_item({ name = "No DD Suit", tags = "diving,divingsuit,human",
        allowed_slots = { "OuterClothes" } })
    assert_false(Ownership.is_diving_suit(modded_light))
    assert_false(Ownership.is_diving_suit(modded_inner))
    assert_true(Ownership.is_diving_suit(no_dd_suit))
    w.items[#w.items + 1] = modded_light
    w.items[#w.items + 1] = modded_inner
    w.items[#w.items + 1] = no_dd_suit

    local function names_of(list)
        local out = {}
        for _, it in ipairs(list) do out[#out + 1] = it.Name end
        table.sort(out)
        return table.concat(out, ",")
    end

    -- Calling suit_index() then deepdiving_index() walks ItemList only once.
    local suits = Ownership.suit_index()
    local dd = Ownership.deepdiving_index()
    assert_eq(w.walks(), 1, "suit_index + deepdiving_index share one pass")
    assert_eq(names_of(suits), "No DD Suit,one,spare,two", "suit_index output unchanged")
    assert_eq(names_of(dd), "Modded Inner,Modded Light,one,spare,two",
        "deepdiving_index includes non-suit deepdiving and omits non-deepdiving suit")

    -- Reversed order after invalidate: deepdiving_index() first, then suit_index() -> still one pass.
    Ownership.invalidate_suit_index()
    dd = Ownership.deepdiving_index()
    suits = Ownership.suit_index()
    assert_eq(w.walks(), 1, "deepdiving_index + suit_index share one pass")
    assert_eq(names_of(dd), "Modded Inner,Modded Light,one,spare,two")
    assert_eq(names_of(suits), "No DD Suit,one,spare,two")

    -- Cache stays warm under SUIT_INDEX_SECONDS; expires at SUIT_INDEX_SECONDS and on clock rollback.
    local swapped = make_item({ name = "ModzSwap", tags = "deepdiving", allowed_slots = { "InnerClothes" } })
    w.items[#w.items - 1] = swapped -- replaces modded_inner without changing count
    w.now = Ownership.SUIT_INDEX_SECONDS - 1
    assert_eq(names_of(Ownership.deepdiving_index()), "Modded Inner,Modded Light,one,spare,two", "cached before expiry")
    assert_eq(w.walks(), 0)
    w.now = Ownership.SUIT_INDEX_SECONDS
    assert_eq(names_of(Ownership.deepdiving_index()), "Modded Light,ModzSwap,one,spare,two", "rebuilt at expiry")
    assert_eq(w.walks(), 1)
    w.now = 0
    Ownership.deepdiving_index()
    assert_eq(w.walks(), 1, "rebuilt on clock rollback")

    -- A new item joins deepdiving_index at once, from item.created.
    w.create(make_item({ name = "Added DD", tags = "deepdiving", allowed_slots = { "InnerClothes" } }), false)
    assert_contains(names_of(Ownership.deepdiving_index()), "Added DD")
    assert_eq(w.walks(), 0, "added from the queue, no list read")

    -- keep_in_suit_index (via set_suit_owner on an unlisted suit) invalidates deepdiving_index too.
    local unlisted = home_suit("ModzUnlisted")
    w.items[#w.items] = unlisted -- replaces Added DD without changing count
    assert_eq(names_of(Ownership.deepdiving_index()), "Added DD,Modded Light,ModzSwap,one,spare,two",
        "stale before keep_in_suit_index")
    assert_eq(w.walks(), 0)
    Ownership.set_suit_owner(unlisted, "Bob")
    assert_eq(names_of(Ownership.deepdiving_index()), "Modded Light,ModzSwap,ModzUnlisted,one,spare,two",
        "keep_in_suit_index invalidated deepdiving_index")
    assert_eq(w.walks(), 1)
end)

-- Tests: suits not aboard (A1-A6) -----------------------------------------------------------------

-- World helper for away_reason and away-suit integration tests.
local function make_away_world(opts)
    opts = opts or {}
    local function away_sub(sopts)
        local sub = make_sub(sopts.name or "Sub")
        sub.ID = sopts.id or new_id()
        sub.TeamID = sopts.team
        if sopts.no_info then
            sub.Info = nil
        else
            sub.Info = {
                IsPlayer = sopts.is_player == true,
                DisplayName = sopts.display_name,
                Name = sopts.info_name,
            }
        end
        return sub
    end

    local main_sub = away_sub({
        name = "Barsuk", is_player = true, team = identifier("Team1"),
        display_name = "Barsuk", info_name = "Barsuk",
    })
    local drone = away_sub({
        name = "Drone", is_player = true, team = identifier("Team1"),
        display_name = "Scout Drone", info_name = "ScoutDrone",
    })
    local enemy_sub = away_sub({
        name = "Rival", is_player = true, team = identifier("Team2"),
        display_name = "Rival Sub", info_name = "RivalSub",
    })
    local outpost = away_sub({
        name = "Outpost", is_player = false, team = identifier("FriendlyNPC"),
        display_name = identifier("Calypso Colony"), info_name = "Colony_01",
    })
    local wreck = away_sub({
        name = "Wreck", is_player = false, team = identifier("None"),
        display_name = nil, info_name = "Humpback_Wreck",
    })
    local unnamed_sub = away_sub({
        name = "Unnamed", is_player = false, team = identifier("None"),
        no_info = true,
    })

    _G.Submarine = { MainSub = main_sub, MainSubs = { main_sub } }
    _G.LuaUserData = {
        IsTargetType = function(obj, type_name)
            return type_name == "Barotrauma.Character" and type(obj) == "table" and obj._is_char == true
        end,
    }

    local function away_char(copts)
        local ch = make_char(copts)
        ch._is_char = true
        ch.TeamID = copts.team ~= nil and copts.team or identifier("Team1")
        ch.Submarine = copts.sub
        return ch
    end

    local controlled = nil
    if not opts.no_controlled then
        controlled = away_char({
            name = "Cooper", is_bot = false, job = "Captain", job_id = "captain", sub = main_sub,
        })
    end
    _G.Character = { CharacterList = controlled and { controlled } or {}, Controlled = controlled }
    _G.Game = { IsSingleplayer = opts.singleplayer ~= false }

    local function away_suit(name, owner, sub, root_owner, root_container)
        local suit = home_suit(name, owner)
        suit.Submarine = sub
        suit.RootContainer = root_container
        suit.GetRootInventoryOwner = function()
            if suit._root_owner ~= nil then return suit._root_owner end
            if suit.RootContainer ~= nil then return suit.RootContainer end
            return suit
        end
        suit._root_owner = root_owner
        return suit
    end

    return {
        main_sub = main_sub,
        drone = drone,
        enemy_sub = enemy_sub,
        outpost = outpost,
        wreck = wreck,
        unnamed_sub = unnamed_sub,
        controlled = controlled,
        away_sub = away_sub,
        away_char = away_char,
        away_suit = away_suit,
    }
end

test("away_reason: living crew, residents, enemy team and dead bodies (Rule 1)", function()
    local w = make_away_world()
    local crew = w.away_char({ name = BOT_NAME, sub = w.main_sub })
    local crew_at_outpost = w.away_char({ name = "Bob", sub = w.outpost })
    local crew_outside = w.away_char({ name = "Avril", sub = nil })
    local resident = w.away_char({
        name = "Commoner", on_player_team = false, team = identifier("FriendlyNPC"), sub = w.outpost,
    })
    local enemy = w.away_char({
        name = "Raider", on_player_team = true, team = identifier("Team2"), sub = w.enemy_sub,
    })
    local dead_aboard = w.away_char({ name = BOT_NAME, is_dead = true, sub = w.main_sub })
    local dead_outpost = w.away_char({ name = BOT_NAME, is_dead = true, sub = w.outpost })
    local dead_outside = w.away_char({ name = BOT_NAME, is_dead = true, sub = nil })
    local dead_resident_aboard = w.away_char({
        name = "Commoner", on_player_team = false, team = identifier("FriendlyNPC"), is_dead = true, sub = w.main_sub,
    })
    local dead_resident_wreck = w.away_char({
        name = "Commoner", on_player_team = false, team = identifier("FriendlyNPC"), is_dead = true, sub = w.wreck,
    })

    -- Living crew: aboard wherever they are.
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.main_sub, crew)), "living crew on sub")
    assert_nil(Ownership.away_reason(w.away_suit("Suit", "Bob", w.outpost, crew_at_outpost)),
        "living crew at station is aboard")
    assert_nil(Ownership.away_reason(w.away_suit("Suit", "Avril", nil, crew_outside)),
        "living crew outside is aboard")

    -- Living non-crew: resident at outpost, on crew sub, outside, unnamed sub, throwing sub read.
    assert_eq(Ownership.away_reason(w.away_suit("Hardsuit", BOT_NAME, w.outpost, resident)),
        "carried by Commoner, not crew, at Calypso Colony")
    resident.Submarine = w.main_sub
    assert_eq(Ownership.away_reason(w.away_suit("Hardsuit", BOT_NAME, w.main_sub, resident)),
        "carried by Commoner, not crew", "resident on crew sub omits at <place>")
    resident.Submarine = nil
    assert_eq(Ownership.away_reason(w.away_suit("Hardsuit", BOT_NAME, nil, resident)),
        "carried by Commoner, not crew", "resident outside omits at <place>")
    resident.Submarine = w.unnamed_sub
    assert_eq(Ownership.away_reason(w.away_suit("Hardsuit", BOT_NAME, w.unnamed_sub, resident)),
        "carried by Commoner, not crew", "resident on unnamed sub omits at <place>")
    local throwing_sub_resident = setmetatable({
        _is_char = true, IsDead = false, IsOnPlayerTeam = false, Name = "Commoner",
    }, {
        __index = function(_, k)
            if k == "Submarine" then error("sub read boom") end
            return nil
        end,
    })
    assert_eq(Ownership.away_reason(w.away_suit("Hardsuit", BOT_NAME, w.outpost, throwing_sub_resident)),
        "carried by Commoner, not crew", "raising holder.Submarine still reports carried by non-crew")

    -- Enemy player team while local_team is Team1.
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.enemy_sub, enemy)),
        "carried by Raider, not crew, at Rival Sub")

    -- Dead bodies: the place check runs on the body's submarine.
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.main_sub, dead_aboard)),
        "dead crew aboard is aboard")
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.outpost, dead_outpost)),
        "on " .. BOT_NAME .. "'s body, at Calypso Colony")
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, nil, dead_outside)),
        "on " .. BOT_NAME .. "'s body, outside the sub")
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.main_sub, dead_resident_aboard)),
        "dead resident aboard is aboard")
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.wreck, dead_resident_wreck)),
        "on Commoner's body, at Humpback_Wreck")
end)

test("away_reason: places, crew subs, drone, root container, non-char Info guard and nil local_team", function()
    local w = make_away_world()

    -- Crew subs: MainSub, MainSubs entry (table and C# enumerable), docked crew drone.
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.main_sub)), "MainSub is aboard")
    local second_main = w.away_sub({
        name = "SecondMain", is_player = false, team = identifier("None"), display_name = "SecondMain",
    })
    _G.Submarine.MainSubs = { w.main_sub, second_main }
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, second_main)), "MainSubs table entry is aboard")
    _G.Submarine.MainSubs = clr_enumerable({ w.main_sub, second_main })
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, second_main)), "MainSubs enumerable is aboard")
    _G.Submarine.MainSubs = { w.main_sub }

    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.drone)), "docked crew drone is aboard")
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.enemy_sub)), "at Rival Sub",
        "Team2 player sub is away when local_team is Team1")

    -- Non-crew places: outpost, wreck, unnamed, nil submarine.
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.outpost)), "at Calypso Colony")
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.wreck)), "at Humpback_Wreck")
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.unnamed_sub)), "at another station or sub")
    local blank_sub = w.away_sub({ name = "Blank", is_player = false, display_name = "  ", info_name = "" })
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, blank_sub)), "at another station or sub")
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, nil)), "outside the sub")

    -- Root container fallback when item.Submarine is nil; never reads Info on an Item locker.
    local info_read_on_item = false
    local function strict_locker(sub)
        return setmetatable({ Submarine = sub }, {
            __index = function(_, k)
                if k == "Info" then
                    info_read_on_item = true
                    error("never read Info on an Item")
                end
                return nil
            end,
        })
    end
    local crew_locker = strict_locker(w.main_sub)
    local station_locker = strict_locker(w.outpost)
    local loose_crate = strict_locker(nil)
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, nil, crew_locker, crew_locker)),
        "nil item sub falls back to crew root container")
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, nil, station_locker, station_locker)),
        "at Calypso Colony", "nil item sub falls back to station root container")
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, nil, loose_crate, loose_crate)),
        "outside the sub", "nil item sub and nil root container sub is outside")
    assert_false(info_read_on_item, "away_reason never reads Info on an Item")

    -- nil local_team (multiplayer server): both Team1 and Team2 player subs and crews are aboard.
    local mw = make_away_world({ no_controlled = true, singleplayer = false })
    assert_nil(Ownership.local_team(), "precondition: local_team is nil")
    assert_nil(Ownership.away_reason(mw.away_suit("Suit", BOT_NAME, mw.drone)), "Team1 player sub with nil local_team")
    assert_nil(Ownership.away_reason(mw.away_suit("Suit", BOT_NAME, mw.enemy_sub)),
        "Team2 player sub with nil local_team")
    local npc_player_sub = mw.away_sub({
        name = "NPCSub", is_player = true, team = identifier("FriendlyNPC"), display_name = "NPC Sub",
    })
    assert_eq(Ownership.away_reason(mw.away_suit("Suit", BOT_NAME, npc_player_sub)), "at NPC Sub",
        "FriendlyNPC sub is away even when local_team is nil")
    local t1_char = mw.away_char({ name = "A", team = identifier("Team1"), sub = mw.outpost })
    local t2_char = mw.away_char({ name = "B", team = identifier("Team2"), sub = mw.outpost })
    local npc_char = mw.away_char({
        name = "Commoner", on_player_team = false, team = identifier("FriendlyNPC"), sub = mw.outpost,
    })
    assert_nil(Ownership.away_reason(mw.away_suit("Suit", "A", mw.outpost, t1_char)))
    assert_nil(Ownership.away_reason(mw.away_suit("Suit", "B", mw.outpost, t2_char)))
    assert_eq(Ownership.away_reason(mw.away_suit("Suit", "A", mw.outpost, npc_char)),
        "carried by Commoner, not crew, at Calypso Colony")
end)

test("away_reason: fail open on nil, removed and every failing read (Rule 3)", function()
    local w = make_away_world()
    local function throwing_prop(base, field)
        return setmetatable(base or {}, {
            __index = function(_, k)
                if k == field then error("boom:" .. field) end
                return nil
            end,
        })
    end

    assert_nil(Ownership.away_reason(nil), "nil item")
    local removed = w.away_suit("Suit", BOT_NAME, w.outpost)
    removed.Removed = true
    assert_nil(Ownership.away_reason(removed), "removed item fails open")

    -- item.Removed raises
    local bad_removed = throwing_prop({
        Submarine = w.outpost,
        GetRootInventoryOwner = function(self) return self end,
    }, "Removed")
    assert_nil(Ownership.away_reason(bad_removed), "item.Removed raising fails open")

    -- GetRootInventoryOwner raises
    local bad_root = w.away_suit("Suit", BOT_NAME, w.outpost)
    bad_root.GetRootInventoryOwner = function() error("boom:root") end
    assert_nil(Ownership.away_reason(bad_root), "GetRootInventoryOwner raising fails open")

    -- LuaUserData.IsTargetType raises
    local real_lud = _G.LuaUserData
    _G.LuaUserData = { IsTargetType = function() error("boom:type") end }
    local resident = w.away_char({ name = "Commoner", on_player_team = false, sub = w.outpost })
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.outpost, resident)),
        "IsTargetType raising fails open")
    _G.LuaUserData = real_lud

    -- holder.IsDead raises
    local bad_dead = throwing_prop({ _is_char = true, IsOnPlayerTeam = false, Name = "Commoner" }, "IsDead")
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.outpost, bad_dead)),
        "holder.IsDead raising fails open")

    -- holder.IsOnPlayerTeam raises
    local bad_player = throwing_prop({ _is_char = true, IsDead = false, Name = "Commoner" }, "IsOnPlayerTeam")
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.outpost, bad_player)),
        "holder.IsOnPlayerTeam raising fails open")

    -- holder.TeamID raises (with IsOnPlayerTeam = true)
    local bad_char_team = throwing_prop({ _is_char = true, IsDead = false, IsOnPlayerTeam = true, Name = "X" },
        "TeamID")
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.outpost, bad_char_team)),
        "holder.TeamID raising fails open")

    -- dead holder.Submarine raises
    local bad_body_sub = throwing_prop({ _is_char = true, IsDead = true, Name = "Bob" }, "Submarine")
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, w.outpost, bad_body_sub)),
        "dead holder.Submarine raising fails open")

    -- item.Submarine raises
    local bad_item_sub = throwing_prop({ Removed = false }, "Submarine")
    bad_item_sub.GetRootInventoryOwner = function() return bad_item_sub end
    assert_nil(Ownership.away_reason(bad_item_sub), "item.Submarine raising fails open")

    -- item.Submarine is nil and item.RootContainer raises
    local bad_rc = throwing_prop({ Removed = false, Submarine = nil }, "RootContainer")
    bad_rc.GetRootInventoryOwner = function() return bad_rc end
    assert_nil(Ownership.away_reason(bad_rc), "item.RootContainer raising fails open")

    -- item.Submarine is nil and RootContainer.Submarine raises
    local bad_rc_sub = throwing_prop({}, "Submarine")
    local suit_bad_rc_sub = w.away_suit("Suit", BOT_NAME, nil, bad_rc_sub, bad_rc_sub)
    assert_nil(Ownership.away_reason(suit_bad_rc_sub), "RootContainer.Submarine raising fails open")

    -- Submarine global nil or MainSub/MainSubs raising
    local outpost_suit = w.away_suit("Suit", BOT_NAME, w.outpost)
    local real_sub = _G.Submarine
    _G.Submarine = nil
    assert_nil(Ownership.away_reason(outpost_suit), "nil Submarine global fails open")
    _G.Submarine = throwing_prop({}, "MainSub")
    assert_nil(Ownership.away_reason(outpost_suit), "Submarine.MainSub raising fails open")
    _G.Submarine = throwing_prop({ MainSub = w.main_sub }, "MainSubs")
    assert_nil(Ownership.away_reason(outpost_suit), "Submarine.MainSubs raising fails open")
    _G.Submarine = { MainSub = w.main_sub, MainSubs = function() error("boom:iter") end }
    assert_eq(Ownership.away_reason(outpost_suit), "at Calypso Colony",
        "an unreadable MainSubs list does not hide a station: MainSub and Info still tell")
    _G.Submarine = real_sub

    -- sub.Info, info.IsPlayer, sub.TeamID raising
    local bad_sub_info = throwing_prop({}, "Info")
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, bad_sub_info)), "sub.Info raising fails open")
    local bad_is_player = { Info = throwing_prop({}, "IsPlayer") }
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, bad_is_player)),
        "sub.Info.IsPlayer raising fails open")
    local bad_sub_team = throwing_prop({ Info = { IsPlayer = true, DisplayName = "X" } }, "TeamID")
    assert_nil(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, bad_sub_team)),
        "sub.TeamID raising on player sub fails open")

    -- Info.DisplayName raising falls back to Info.Name; both raising falls back to generic label.
    local bad_disp = { Info = throwing_prop({ IsPlayer = false, Name = "FallbackName" }, "DisplayName") }
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, bad_disp)), "at FallbackName")
    local bad_both = {
        Info = setmetatable({ IsPlayer = false }, {
            __index = function(_, k)
                if k == "DisplayName" or k == "Name" then error("boom:" .. k) end
                return nil
            end,
        }),
    }
    assert_eq(Ownership.away_reason(w.away_suit("Suit", BOT_NAME, bad_both)), "at another station or sub")
end)

test("A2 + A3: collect_suits sets away in one pass; format_suits_list groups away suits and return", function()
    local w = make_away_world()
    local resident = w.away_char({
        name = "Commoner", on_player_team = false, team = identifier("FriendlyNPC"), sub = w.outpost,
    })
    local locker = make_locker("Diving Suit Locker", SUIT_LOCKER_TAGS, "Airlock")
    locker.Submarine = w.main_sub
    local aboard_suit = w.away_suit("Diving Suit", "Bob", w.main_sub)
    local away_suit = w.away_suit("Hardsuit", BOT_NAME, w.outpost, resident)
    local spare_aboard = w.away_suit("Spare Suit", nil, w.main_sub)
    local stock_1 = w.away_suit("Station Suit 1", nil, w.outpost)
    local stock_2 = w.away_suit("Station Suit 2", nil, w.outpost)

    local AS = home_world({ locker }, { w.controlled })
    HomeLocker.set_home(aboard_suit, locker)
    HomeLocker.set_home(away_suit, locker)

    -- One Item.ItemList walk for collect_suits (no extra pass for away_reason).
    local walks = 0
    local world_items = { aboard_suit, away_suit, spare_aboard, stock_1, stock_2 }
    _G.Item.ItemList = nil
    clr_property(_G.Item, "ItemList", function()
        walks = walks + 1
        return world_items
    end)
    Ownership.invalidate_suit_index()
    local rows = Ownership.collect_suits()
    assert_eq(walks, 1, "collect_suits reads ItemList once")

    local lines = Commands.format_suits_list(rows, HomeLocker.home_label)
    local joined = table.concat(lines, "\n")
    assert_contains(joined, " - Diving Suit -> Bob [on floor] home: Diving Suit Locker (Airlock)")
    assert_contains(joined, "Not aboard (the owner is kept):\n - Hardsuit -> " .. BOT_NAME
        .. " [carried by Commoner, not crew, at Calypso Colony]")
    assert_true(string.find(joined, "Hardsuit -> " .. BOT_NAME .. " [^\n]+ home:", 1, false) == nil,
        "away suit line has no home:")
    assert_eq(lines[#lines], "Unassigned diving suits: 1 (2 more not aboard)")

    -- Only away assigned suits: no "No assigned diving suits." line.
    local away_only = Commands.format_suits_list(Ownership.collect_suits({ away_suit, spare_aboard }),
        HomeLocker.home_label)
    assert_eq(away_only[1], "Not aboard (the owner is kept):")
    assert_eq(away_only[2], " - Hardsuit -> " .. BOT_NAME .. " [carried by Commoner, not crew, at Calypso Colony]")
    assert_eq(away_only[3], "Unassigned diving suits: 1")

    -- Neither group has assigned suits: "No assigned diving suits." appears.
    local none_assigned = Commands.format_suits_list(Ownership.collect_suits({ spare_aboard, stock_1 }))
    assert_eq(none_assigned[1], "No assigned diving suits.")
    assert_eq(none_assigned[2], "Unassigned diving suits: 1 (1 more not aboard)")

    -- Suit comes back aboard: returns to the main list with its owner and home intact.
    away_suit._root_owner = nil
    away_suit.Submarine = w.main_sub
    local back = Commands.format_suits_list(Ownership.collect_suits({ aboard_suit, away_suit, spare_aboard }),
        HomeLocker.home_label)
    local back_text = table.concat(back, "\n")
    assert_true(string.find(back_text, "Not aboard", 1, true) == nil, "no Not aboard section once back")
    assert_contains(back_text, " - Hardsuit -> " .. BOT_NAME .. " [on floor] home: Diving Suit Locker (Airlock)")
    assert_eq(back[#back], "Unassigned diving suits: 1")
    assert_eq(Ownership.get_suit_owner(away_suit), BOT_NAME, "owner tag kept")
    assert_eq(AS.HomeLocker.find_home(away_suit), locker, "home tag kept")
end)

test("A4: picker counts away suits separately, keeps legacy shapes, and updates on return", function()
    assert_eq(UI.format_suit_list({ "Exosuit", away = 1 }), "Exosuit (1 not aboard)")
    assert_eq(UI.format_suit_list({ away = 1 }), "no suit (1 not aboard)")
    assert_eq(UI.format_suit_list({ "Exosuit", "Diving Suit", "PUCS", away = 2 }),
        "Exosuit, Diving Suit +1 (2 not aboard)")
    assert_eq(UI.format_suit_list({ "Exosuit" }), "Exosuit", "legacy array without away still works")

    -- Legacy rows without `away` keep the exact old shape.
    local legacy = UI.suits_by_owner({ { name = "Exosuit", owner = "Bob" } }, Ownership)
    assert_eq(#legacy["bob"], 1)
    assert_eq(legacy["bob"][1], "Exosuit")
    assert_nil(legacy["bob"].away)

    local w = make_away_world()
    local resident = w.away_char({
        name = "Commoner", on_player_team = false, team = identifier("FriendlyNPC"), sub = w.outpost,
    })
    local exo = w.away_suit("Exosuit", "Bob", w.main_sub)
    local bob_away = w.away_suit("Hardsuit", "Bob", w.outpost, resident)
    local artie_away = w.away_suit("Abyss Suit", BOT_NAME, w.outpost)
    local free = w.away_suit("Diving Suit", nil, w.main_sub)
    local crew = {
        { name = "Bob", job = "Mechanic", is_bot = true },
        { name = BOT_NAME, job = "Assistant", is_bot = true },
        { name = "Cooper", job = "Captain", is_bot = false },
    }

    local by_owner = UI.suits_by_owner(Ownership.collect_suits({ exo, bob_away, artie_away, free }), Ownership)
    local model = UI.build_picker_entries(free, crew, Ownership, nil, by_owner)
    assert_eq(model.entries[1].label, "Bob (Mechanic) [Bot]" .. UI.SUIT_SEPARATOR .. "Exosuit (1 not aboard)")
    assert_eq(model.entries[2].label, BOT_NAME .. " (Assistant) [Bot]" .. UI.SUIT_SEPARATOR .. "no suit (1 not aboard)")
    assert_eq(model.entries[3].label, "Cooper (Captain)" .. UI.SUIT_SEPARATOR .. "no suit")

    local bob_away2 = w.away_suit("PUCS", "Bob", w.outpost)
    local two = UI.suits_by_owner(Ownership.collect_suits({ exo, bob_away, bob_away2 }), Ownership)
    assert_eq(UI.format_suit_list(two["bob"]), "Exosuit (2 not aboard)", "every away suit is counted")

    -- Both away suits come back aboard.
    bob_away._root_owner = nil
    bob_away.Submarine = w.main_sub
    artie_away.Submarine = w.main_sub
    local by_owner_back = UI.suits_by_owner(Ownership.collect_suits({ exo, bob_away, artie_away, free }), Ownership)
    local model_back = UI.build_picker_entries(free, crew, Ownership, nil, by_owner_back)
    assert_eq(model_back.entries[1].label, "Bob (Mechanic) [Bot]" .. UI.SUIT_SEPARATOR .. "Exosuit, Hardsuit")
    assert_eq(model_back.entries[2].label, BOT_NAME .. " (Assistant) [Bot]" .. UI.SUIT_SEPARATOR .. "Abyss Suit")
end)

test("A5: away suits hold no home slot, tidy never moves them or station suits, and claim returns", function()
    local w = make_away_world()
    local resident = w.away_char({
        name = "Commoner", on_player_team = false, team = identifier("FriendlyNPC"), sub = w.outpost,
    })

    local locker_a = slotted(make_locker("Locker A", SUIT_LOCKER_TAGS, "Airlock"), 1)
    local locker_b = slotted(make_locker("Locker B", SUIT_LOCKER_TAGS, "Airlock"), 1)
    local station_locker = slotted(make_locker("Station Locker", SUIT_LOCKER_TAGS, "Dock"), 1)
    locker_a.ID, locker_b.ID, station_locker.ID = 10, 20, 30
    locker_a.Submarine, locker_b.Submarine = w.main_sub, w.main_sub
    station_locker.Submarine = w.outpost

    local bot = home_bot()
    bot.Submarine = w.main_sub
    local AS, hook = home_world({ locker_a, locker_b, station_locker }, { w.controlled, bot })
    local before_fn = hook.patches["AssignedSuits.HomeLockerReserve"].fn
    assert_true(before_fn ~= nil, "HomeLockerReserve patch installed")

    local away_suit = w.away_suit("Hardsuit", BOT_NAME, w.outpost, resident)
    local crew_with_station_home = w.away_suit("Combat Suit", "Bob", w.main_sub)
    local spare = w.away_suit("Spare Suit", nil, w.main_sub)
    local untagged_owned = w.away_suit("Untagged Owned", "Bob", w.main_sub)
    local station_stock = w.away_suit("Station Suit", nil, w.outpost, station_locker, station_locker)
    local away_in_station_locker = w.away_suit("Left Behind", "Avril", w.outpost, station_locker, station_locker)

    -- Track GetRootInventoryOwner calls on suits without a token/owner: add_live_home_suit must not call away_reason.
    local spare_root_calls, untagged_root_calls = 0, 0
    local orig_spare_root = spare.GetRootInventoryOwner
    spare.GetRootInventoryOwner = function()
        spare_root_calls = spare_root_calls + 1
        return orig_spare_root()
    end
    local orig_untagged_root = untagged_owned.GetRootInventoryOwner
    untagged_owned.GetRootInventoryOwner = function()
        untagged_root_calls = untagged_root_calls + 1
        return orig_untagged_root()
    end

    -- Track Drop calls on station suits: tidy must never drop them.
    local station_drops = 0
    station_stock.Drop = function() station_drops = station_drops + 1 end
    away_in_station_locker.Drop = function() station_drops = station_drops + 1 end

    HomeLocker.set_home(away_suit, locker_a)
    HomeLocker.set_home(crew_with_station_home, station_locker)
    HomeLocker.set_home(away_in_station_locker, locker_b)
    station_locker.OwnInventory.TryPutItem(station_stock)
    station_stock.Container = station_locker
    station_stock.ParentInventory = station_locker.OwnInventory

    -- 1. Reservation (add_live_home_suit): locker_a is NOT reserved while away_suit is away.
    local now = 10
    HomeLocker.clock = function() return now end
    _G.Item.ItemList = { away_suit, spare, untagged_owned }
    Ownership.invalidate_suit_index()
    local pt, _, values = find_ptable(bot, spare)
    before_fn(nil, pt)
    assert_nil(values.PreventExecution, "locker A is not reserved while its suit is away")
    assert_eq(spare_root_calls, 0, "add_live_home_suit never calls away_reason on an untagged unassigned suit")
    assert_eq(untagged_root_calls, 0, "add_live_home_suit never calls away_reason on a suit without a home token")

    -- 2. Put spare in locker A while away_suit is away: stow_worn_suit can also use locker A, tidy leaves spare alone.
    place(spare, locker_a)
    _G.Item.ItemList = { away_suit, crew_with_station_home, spare, station_stock, away_in_station_locker }
    Ownership.invalidate_suit_index()
    local lines, moved = HomeLocker.tidy()
    assert_eq(moved, 0, "tidy moves nothing while away_suit is away: " .. table.concat(lines, " / "))
    assert_eq(spare.Container, locker_a, "spare stays in locker A while its owner's suit is away")
    assert_eq(station_drops, 0, "tidy never drops a station suit or an away suit")
    local tidy_text = table.concat(lines, "\n")
    assert_true(string.find(tidy_text, "Nothing to tidy", 1, true) == nil, tidy_text)
    assert_true(string.find(tidy_text, "Left Behind -> Avril: not aboard (at Calypso Colony), left alone", 1, true)
        ~= nil, tidy_text)
    assert_true(string.find(tidy_text, "Tidied 0 suits; 2 not aboard.", 1, true) ~= nil, tidy_text)
    assert_true(string.find(tidy_text, "Station Suit", 1, true) == nil, "unowned station stock gets no line")
    assert_eq(station_stock.Container, station_locker, "station stock stays in its locker")
    local rep = table.concat(HomeLocker.report(), "\n")
    assert_true(string.find(rep, "in the way", 1, true) == nil,
        "report does not mark spare in away suit's locker or station stock as in the way: " .. rep)
    assert_true(string.find(rep, "its home is Locker", 1, true) == nil,
        "report does not mark away suit in station locker as misplaced: " .. rep)

    -- stow_worn_suit treats locker A (whose only suit is away) as unclaimed when locker A is free.
    spare.Container, spare.ParentInventory = nil, nil
    local worn_pucs = w.away_suit("PUCS", nil, w.main_sub, bot)
    _G.Item.ItemList = { away_suit, worn_pucs }
    Ownership.invalidate_suit_index()
    local stowed = HomeLocker.stow_worn_suit(worn_pucs, w.main_sub)
    assert_eq(stowed, locker_a, "stow_worn_suit can use a locker whose only suit is away")
    worn_pucs.Container, worn_pucs.ParentInventory = nil, nil

    -- 3. away_suit returns aboard: reservation and tidy claim both come back without re-tagging.
    local drops = { n = 0 }
    movable(spare, drops)
    away_suit._root_owner = nil
    away_suit.Submarine = w.main_sub
    away_suit.Container, away_suit.ParentInventory = nil, nil
    _G.Item.ItemList = { away_suit, spare }
    Ownership.invalidate_suit_index()

    -- Reservation returns once cache expires.
    now = now + HomeLocker.RESERVE_CACHE_SECONDS + 1
    local pt2, _, values2 = find_ptable(bot, spare)
    before_fn(nil, pt2)
    assert_true(values2.PreventExecution, "locker A is reserved again once its suit returns")
    assert_eq(values2.suitableContainer, locker_b, "bot routed to unreserved locker B")

    -- Tidy evicts spare from locker A to locker B and puts away_suit back home in locker A.
    place(spare, locker_a)
    local _, moved_back = HomeLocker.tidy()
    assert_eq(moved_back, 2, "tidy moves returning suit home and evicts spare")
    assert_eq(away_suit.Container, locker_a, "returning suit went back to its home locker A")
    assert_eq(spare.Container, locker_b, "spare moved out to unclaimed locker B")
    assert_eq(Ownership.get_suit_owner(away_suit), BOT_NAME, "owner tag kept after return")
    assert_eq(AS.HomeLocker.find_home(away_suit), locker_a, "home tag kept after return")
end)

test("A5: homes report counts no slot or missing home for an away suit, and does again on return", function()
    local w = make_away_world()
    local resident = w.away_char({
        name = "Commoner", on_player_team = false, team = identifier("FriendlyNPC"), sub = w.outpost,
    })
    local locker = slotted(make_locker("Locker A", SUIT_LOCKER_TAGS, "Airlock"), 1)
    locker.ID, locker.Submarine = 10, w.main_sub
    home_world({ locker }, { w.controlled })
    local taken = w.away_suit("Taken Suit", BOT_NAME, w.outpost, resident)
    local replacement = w.away_suit("New Suit", BOT_NAME, w.main_sub)
    local taken_no_home = w.away_suit("Taken Spare", "Bob", w.outpost, resident)
    HomeLocker.set_home(taken, locker)
    HomeLocker.set_home(replacement, locker)
    place(replacement, locker)
    _G.Item.ItemList = { taken, replacement, taken_no_home }
    Ownership.invalidate_suit_index()
    local rep = table.concat(HomeLocker.report(), "\n")
    assert_true(string.find(rep, "Taken Suit -> " .. BOT_NAME .. " (not aboard)", 1, true) ~= nil, rep)
    assert_true(string.find(rep, "New Suit -> " .. BOT_NAME .. " (not aboard)", 1, true) == nil, rep)
    assert_true(string.find(rep, "PROBLEM", 1, true) == nil, rep)
    assert_true(string.find(rep, "No home yet", 1, true) == nil, rep)
    assert_true(string.find(rep, "No mix-ups found.", 1, true) ~= nil, rep)

    for _, suit in ipairs({ taken, taken_no_home }) do
        suit._root_owner = nil
        suit.Submarine = w.main_sub
    end
    rep = table.concat(HomeLocker.report(), "\n")
    assert_true(string.find(rep, "PROBLEM: 2 assigned suits share 1 slot", 1, true) ~= nil, rep)
    assert_true(string.find(rep, "No home yet: Taken Spare -> Bob", 1, true) ~= nil, rep)
    assert_true(string.find(rep, "(not aboard)", 1, true) == nil, rep)
end)

test("A6: multiplayer one-suit cap skips away suits and counts them again on return", function()
    stub_permissions()
    local w = make_away_world()
    local resident = w.away_char({
        name = "Commoner", on_player_team = false, team = identifier("FriendlyNPC"), sub = w.outpost,
    })
    local bob = make_client(w.away_char({ name = "Bob", is_bot = false, job_id = "mechanic", sub = w.main_sub }))
    local away_mine = w.away_suit("Hardsuit", "Bob", w.outpost, resident)
    local free = w.away_suit("Diving Suit", nil, w.main_sub)

    assert_eq(Net.count_other_suits("Bob", free, Ownership, { away_mine, free }), 0,
        "away suit is not counted toward cap")
    assert_true(Net.authorize(bob, free, "Bob", Ownership, { away_mine, free }),
        "player whose only suit is away may claim another")

    -- A suit its owner left outside or at a station still counts: dropping suits must not get round the cap.
    away_mine._root_owner = nil
    for _, place_sub in ipairs({ "outside", w.outpost }) do
        away_mine.Submarine = place_sub ~= "outside" and place_sub or nil
        assert_true(Ownership.away_reason(away_mine) ~= nil, "the suit is away")
        local ok_claim, why = Net.authorize(bob, free, "Bob", Ownership, { away_mine, free })
        assert_false(ok_claim, "a suit left off the sub still fills the cap")
        assert_eq(why, Net.REFUSE_LIMIT)
    end

    -- Suit returns aboard: now counted toward cap again, with owner preserved.
    away_mine._root_owner = nil
    away_mine.Submarine = w.main_sub
    assert_eq(Net.count_other_suits("Bob", free, Ownership, { away_mine, free }), 1,
        "returned suit is counted again")
    local ok, reason = Net.authorize(bob, free, "Bob", Ownership, { away_mine, free })
    assert_false(ok)
    assert_eq(reason, Net.REFUSE_LIMIT)
    assert_eq(Ownership.get_suit_owner(away_mine), "Bob", "owner tag preserved")
end)

print(string.format("\nResults: %d/%d passed, %d failed", passed, total, failed))
if failed > 0 then os.exit(1) end
