-- Standalone pure-Lua unit test suite for AssignedSuits.
-- Usage (repo root): lua tests/run_tests.lua

local function resolve_root()
    local src = debug.getinfo(1, "S").source
    if type(src) == "string" and string.sub(src, 1, 1) == "@" then
        src = string.sub(src, 2)
    else
        src = "tests/run_tests.lua"
    end
    local normalized = string.gsub(src, "\\", "/")
    local root = string.match(normalized, "^(.*)/tests/run_tests%.lua$")
    if root == nil or root == "" then return "." end
    return root
end

local ROOT = resolve_root() .. "/AssignedSuits"
local default_config_fn = assert(loadfile(ROOT .. "/Lua/defaultConfig.lua"))()
local Ownership = assert(loadfile(ROOT .. "/Lua/ownership.lua"))()
local AI = assert(loadfile(ROOT .. "/Lua/ai.lua"))()
local Net = assert(loadfile(ROOT .. "/Lua/net.lua"))()
local Commands = assert(loadfile(ROOT .. "/Lua/commands.lua"))()
local UI = assert(loadfile(ROOT .. "/Lua/ui.lua"))()

local total, passed, failed = 0, 0, 0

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

local function assert_near(actual, expected, eps, msg)
    if math.abs(actual - expected) > (eps or 1e-6) then
        error((msg or "numeric assertion failed") .. ": expected ~" .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

local function test(name, fn)
    total = total + 1
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print("PASS: " .. name)
    else
        failed = failed + 1
        print("FAIL: " .. name .. "\n  " .. tostring(err))
    end
end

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
        Illegitimate = opts.illegitimate == true,
        AllowedSlots = opts.allowed_slots,
        ParentInventory = opts.parent_inventory,
        Container = opts.container,
        CurrentHull = opts.hull,
        Tags = opts.tags or "",
        Prefab = {
            Identifier = opts.identifier or "divingsuit",
            Name = opts.name or "Diving Suit",
            BotPriority = opts.bot_priority ~= nil and opts.bot_priority or 1,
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
        HasAccess = function()
            return opts.has_access ~= false
        end,
        GetRootInventoryOwner = function()
            return opts.root_owner or item
        end,
    }
    return item
end

local function make_char(opts)
    opts = opts or {}
    local worn_suit = opts.worn_suit
    local hull_val = { DisplayName = "Ballast" }
    if opts.hull == false then
        hull_val = nil
    elseif opts.hull ~= nil then
        hull_val = opts.hull
    end
    return {
        Name = opts.name or "Bot",
        IsBot = opts.is_bot ~= false,
        IsHuman = opts.is_human ~= false,
        IsDead = opts.is_dead == true,
        IsOnPlayerTeam = opts.on_player_team ~= false,
        Oxygen = opts.oxygen ~= nil and opts.oxygen or 100,
        InPressure = opts.in_pressure == true,
        CurrentHull = hull_val,
        FocusedItem = opts.focused_item,
        Info = {
            ID = opts.info_id or 1,
            Name = opts.info_name or opts.name or "Bot",
            Job = { Name = opts.job or "Mechanic" },
        },
        Inventory = {
            AllItems = opts.inv_items or {},
            GetItemInLimbSlot = function(slot_type)
                if tostring(slot_type) == "OuterClothes" then
                    return worn_suit
                end
                return nil
            end,
        },
        IsItemTakenBySomeoneElse = function()
            return opts.taken_by_other == true
        end,
    }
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
    }
    -- Wire globals temporarily during tests that inspect global Item/Character/Game
    _G.Character = { CharacterList = crew_chars or {}, Controlled = crew_chars and crew_chars[1] or nil }
    _G.Item = { ItemList = world_items or {} }
    _G.Game = { GameSession = nil }
    AI.Ownership = Ownership
    Net.Ownership = Ownership
    UI.Ownership = Ownership
    return env
end

-- Tests -------------------------------------------------------------------------------------------

test("defaultConfig provides expected defaults", function()
    local cfg = default_config_fn()
    assert_eq(cfg.hotkey, "Alt+E")
    assert_eq(cfg.emergencyOxygenThreshold, 35)
    assert_eq(cfg.ownSuitPriorityMultiplier, 100)
    assert_eq(cfg.otherSuitPriorityMultiplier, 0.0005)
    assert_true(cfg.enableTooltip)
    assert_true(cfg.enableBotAI)
end)

test("tag encode/decode round-trips real names with spaces, apostrophes, commas, colons, percent", function()
    local names = {
        "Artie Doolittle",
        "O'Connor, Jr.",
        "100%:Captain,Bob",
        "H. R. Giger",
    }
    for _, name in ipairs(names) do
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

test("ownership persists on multi-tag suit without corrupting existing tags and overwrites cleanly", function()
    local suit = make_item({
        name = "Combat Diving Suit",
        tags = "deepdiving,diving,provocative",
        allowed_slots = { "OuterClothes" },
    })
    assert_true(Ownership.is_diving_suit(suit), "multi-tag suit should classify as diving suit")
    assert_nil(Ownership.get_suit_owner(suit))

    local ok, assigned = Ownership.set_suit_owner(suit, "Artie Doolittle")
    assert_true(ok)
    assert_eq(assigned, "Artie Doolittle")
    assert_eq(Ownership.get_suit_owner(suit), "Artie Doolittle")
    assert_true(string.find(suit.Tags, "deepdiving", 1, true) ~= nil)
    assert_true(string.find(suit.Tags, "provocative", 1, true) ~= nil)
    assert_true(string.find(suit.Tags, "suitowner:Artie%20Doolittle", 1, true) ~= nil)

    -- Reassigning to a comma/apostrophe name replaces previous owner tag with no duplicates
    local ok2, assigned2 = Ownership.set_suit_owner(suit, "O'Connor, Jr.")
    assert_true(ok2)
    assert_eq(assigned2, "O'Connor, Jr.")
    assert_eq(Ownership.get_suit_owner(suit), "O'Connor, Jr.")
    local owner_tag_count = 0
    for _, t in ipairs(Ownership.get_instance_tags(suit)) do
        if Ownership.parse_tag(t) ~= nil then owner_tag_count = owner_tag_count + 1 end
    end
    assert_eq(owner_tag_count, 1, "reassignment must leave exactly one suitowner tag")

    -- Unassigning removes suitowner tag while preserving deepdiving,diving,provocative
    local ok_clr, prev = Ownership.clear_suit_owner(suit)
    assert_true(ok_clr)
    assert_eq(prev, "O'Connor, Jr.")
    assert_nil(Ownership.get_suit_owner(suit))
    assert_eq(suit.Tags, "deepdiving,diving,provocative")
end)

test("ownership works on plain string-tag items without AddTag/RemoveTag methods", function()
    local suit = { Tags = "deepdiving,diving,provocative" }
    local ok = Ownership.set_suit_owner(suit, "O'Connor, Jr.")
    assert_true(ok)
    assert_eq(Ownership.get_suit_owner(suit), "O'Connor, Jr.")
    assert_true(string.find(suit.Tags, "suitowner:O'Connor%2C%20Jr.", 1, true) ~= nil)
    local ok_clr, prev = Ownership.clear_suit_owner(suit)
    assert_true(ok_clr)
    assert_eq(prev, "O'Connor, Jr.")
    assert_eq(suit.Tags, "deepdiving,diving,provocative")
end)

test("ownership keys by Name case-insensitively and ignores CharacterInfo.ID", function()
    local suit = make_item({ tags = "deepdiving,diving" })
    local bot_a = make_char({ name = "Artie Doolittle", info_id = 42 })
    local bot_a_new_session = make_char({ name = "artie doolittle", info_id = 999 })
    local bot_b_reused_id = make_char({ name = "Jocelyn Vance", info_id = 42 })

    Ownership.set_suit_owner(suit, bot_a)
    assert_eq(AI.classify_suit(suit, Ownership.character_name(bot_a_new_session), Ownership), "own")
    assert_eq(AI.classify_suit(suit, Ownership.character_name(bot_b_reused_id), Ownership), "other")
end)

test("is_diving_suit accepts suits and rejects oxygen tanks, masks, lockers, tools, uniforms", function()
    assert_true(Ownership.is_diving_suit(make_item({ tags = "diving,deepdiving,human", allowed_slots = { "OuterClothes" } })))
    assert_true(Ownership.is_diving_suit(make_item({ tags = "diving,deepdiving,deepdivinglarge,human", allowed_slots = { "OuterClothes" } })))
    assert_true(Ownership.is_diving_suit(make_item({ tags = "deepdiving,diving,provocative" })))
    assert_true(Ownership.is_diving_suit(make_item({ tags = "diving,customsuit", allowed_slots = { "OuterClothes" } })))

    assert_false(Ownership.is_diving_suit(make_item({ tags = "smallitem,oxygensource,oxygentank" })))
    assert_false(Ownership.is_diving_suit(make_item({ tags = "smallitem,oxygensource,oxygenitetank" })))
    assert_false(Ownership.is_diving_suit(make_item({ tags = "smallitem,diving,lightdiving", allowed_slots = { "Any", "Head" } })))
    assert_false(Ownership.is_diving_suit(make_item({ tags = "divingsuitcontainer,divingsuitcontainervertical" })))
    assert_false(Ownership.is_diving_suit(make_item({ tags = "smallitem,weldingtool" })))
    assert_false(Ownership.is_diving_suit(make_item({ tags = "clothing", allowed_slots = { "InnerClothes" } })))
    assert_false(Ownership.is_diving_suit(make_item({ tags = "diving", allowed_slots = { "Head" } })))
end)

test("crew resolution supports exact case-insensitive, prefix, substring, and detects ambiguity", function()
    local crew = {
        { name = "Artie Doolittle", job = "Assistant" },
        { name = "Arthur Pendelton", job = "Captain" },
        { name = "O'Connor, Jr.", job = "Security Officer" },
    }
    local m1 = Ownership.resolve_crew_member("artie doolittle", crew)
    assert_eq(m1.name, "Artie Doolittle")
    local m2 = Ownership.resolve_crew_member("artie", crew)
    assert_eq(m2.name, "Artie Doolittle")
    local m3 = Ownership.resolve_crew_member("connor", crew)
    assert_eq(m3.name, "O'Connor, Jr.")
    local m4, err4 = Ownership.resolve_crew_member("art", crew)
    assert_nil(m4)
    assert_eq(err4, "ambiguous")
    local m5, err5 = Ownership.resolve_crew_member("nobody", crew)
    assert_nil(m5)
    assert_eq(err5, "not_found")
end)

test("bot AI prefers own suit, takes unassigned, and forbids other's suit in normal state", function()
    local cfg = default_config_fn()
    local bot = make_char({ name = "Artie Doolittle", oxygen = 100, in_pressure = false })
    local own_suit = make_item({ name = "Own Suit", tags = "deepdiving,diving,provocative", bot_priority = 0.5 })
    local free_suit = make_item({ name = "Free Suit", tags = "deepdiving,diving,provocative", bot_priority = 3.0 })
    local other_suit = make_item({ name = "Connor Suit", tags = "deepdiving,diving,provocative", bot_priority = 5.0 })

    Ownership.set_suit_owner(own_suit, "Artie Doolittle")
    Ownership.set_suit_owner(other_suit, "O'Connor, Jr.")
    local candidates = { free_suit, other_suit, own_suit }

    assert_false(AI.is_emergency(bot, cfg))
    assert_true(AI.should_allow_suit(own_suit, bot, candidates, cfg, { ownership = Ownership }))
    assert_true(AI.should_allow_suit(free_suit, bot, candidates, cfg, { ownership = Ownership }))
    assert_false(AI.should_allow_suit(other_suit, bot, candidates, cfg, { ownership = Ownership }))
    -- Even when NO own or unassigned suit exists, normal bot still cannot steal another's suit
    assert_false(AI.should_allow_suit(other_suit, bot, { other_suit }, cfg, { ownership = Ownership }))

    local picked = AI.pick_preferred_suit(candidates, bot, cfg, { ownership = Ownership })
    assert_eq(picked, own_suit, "own suit priority bonus must beat higher base-priority unassigned suit")
    assert_true(
        AI.score_suit_priority(1000, own_suit, bot, cfg, Ownership)
            > AI.score_suit_priority(1000, free_suit, bot, cfg, Ownership)
    )
end)

test("bot AI emergency triggers (low oxygen, InPressure, outside sub) and fallback priority", function()
    local cfg = default_config_fn()
    local own_suit = make_item({ name = "Own Suit", tags = "deepdiving,diving,provocative" })
    local free_suit = make_item({ name = "Free Suit", tags = "deepdiving,diving,provocative" })
    local other_suit = make_item({ name = "Connor Suit", tags = "deepdiving,diving,provocative" })
    Ownership.set_suit_owner(own_suit, "Artie Doolittle")
    Ownership.set_suit_owner(other_suit, "O'Connor, Jr.")

    local bot_low_ox = make_char({ name = "Artie Doolittle", oxygen = 20, in_pressure = false })
    local bot_pressure = make_char({ name = "Artie Doolittle", oxygen = 100, in_pressure = true })
    local bot_outside = make_char({ name = "Artie Doolittle", oxygen = 100, in_pressure = false, hull = false })
    assert_true(AI.is_emergency(bot_low_ox, cfg))
    assert_true(AI.is_emergency(bot_pressure, cfg))
    assert_true(AI.is_emergency(bot_outside, cfg))

    -- Emergency WITH valid own or unassigned suit available: other's suit still blocked
    assert_false(AI.should_allow_suit(other_suit, bot_low_ox, { own_suit, free_suit, other_suit }, cfg, { ownership = Ownership }))
    assert_false(AI.should_allow_suit(other_suit, bot_pressure, { free_suit, other_suit }, cfg, { ownership = Ownership }))

    -- Emergency when own suit is broken/removed and unassigned suit is worn by someone else: fallback allowed!
    local broken_own = make_item({ tags = "deepdiving,diving", condition = 0 })
    Ownership.set_suit_owner(broken_own, "Artie Doolittle")
    local worn_free = make_item({
        tags = "deepdiving,diving",
        parent_inventory = { Owner = make_char({ name = "Bob" }) },
    })
    local dead_candidates = { broken_own, worn_free, other_suit }
    assert_true(AI.should_allow_suit(other_suit, bot_outside, dead_candidates, cfg, { ownership = Ownership }))

    local p_own = AI.score_suit_priority(1000, own_suit, bot_outside, cfg, Ownership)
    local p_free = AI.score_suit_priority(1000, free_suit, bot_outside, cfg, Ownership)
    local p_other = AI.score_suit_priority(1000, other_suit, bot_outside, cfg, Ownership)
    assert_true(p_own > p_free and p_free > p_other)
    assert_near(p_other, 1000 * cfg.otherSuitPriorityMultiplier, 1e-6)
end)

test("bot AI never filters or alters priority of oxygen tanks, masks, tools, or non-bots", function()
    local cfg = default_config_fn()
    local bot = make_char({ name = "Artie Doolittle", is_bot = true, oxygen = 100 })
    local player = make_char({ name = "Artie Doolittle", is_bot = false, oxygen = 100 })
    local tank = make_item({ tags = "smallitem,oxygensource,oxygentank,suitowner:O'Connor%2C%20Jr." })
    local mask = make_item({ tags = "smallitem,diving,lightdiving,suitowner:O'Connor%2C%20Jr.", allowed_slots = { "Head" } })
    local other_suit = make_item({ tags = "deepdiving,diving" })
    Ownership.set_suit_owner(other_suit, "O'Connor, Jr.")

    assert_true(AI.should_allow_suit(tank, bot, { tank }, cfg, { ownership = Ownership }))
    assert_true(AI.should_allow_suit(mask, bot, { mask }, cfg, { ownership = Ownership }))
    assert_eq(AI.score_suit_priority(10, tank, bot, cfg, Ownership), 10)
    assert_eq(AI.score_suit_priority(10, mask, bot, cfg, Ownership), 10)
    assert_true(AI.should_allow_suit(other_suit, player, { other_suit }, cfg, { ownership = Ownership }))
end)

test("UI hotkey parsing, chat-typing guard, target suit resolution, and tooltip formatting", function()
    local parsed = UI.parse_hotkey("Alt+E")
    assert_eq(parsed.key, "E")
    assert_true(parsed.alt)
    assert_false(parsed.ctrl)

    local parsed2 = UI.parse_hotkey("Ctrl+Shift+f6")
    assert_eq(parsed2.key, "F6")
    assert_true(parsed2.ctrl)
    assert_true(parsed2.shift)
    assert_nil(UI.parse_hotkey("Alt+"))

    local cfg = default_config_fn()
    local hit_e = function(k) return k == "E" end
    local down_alt = function(k) return k == "LeftAlt" end
    local down_none = function() return false end

    assert_true(UI.is_hotkey_triggered(cfg, hit_e, down_alt, false))
    assert_false(UI.is_hotkey_triggered(cfg, hit_e, down_alt, true), "must not fire while KeyboardDispatcher.Subscriber ~= nil")
    assert_false(UI.is_hotkey_triggered(cfg, hit_e, down_none, false), "Alt+E must not fire without Alt held")

    local slot_suit = make_item({ name = "Locker Suit", tags = "deepdiving,diving" })
    local focused_suit = make_item({ name = "Floor Suit", tags = "deepdiving,diving" })
    local worn_suit = make_item({ name = "Worn Suit", tags = "deepdiving,diving" })
    local locker = {
        Tags = "divingsuitcontainer",
        OwnInventory = { AllItems = { slot_suit } },
    }
    local ch = make_char({ name = "Artie Doolittle", focused_item = focused_suit, worn_suit = worn_suit })

    assert_eq(UI.resolve_target_suit(ch, { Item = slot_suit }, Ownership), slot_suit)
    assert_eq(UI.resolve_target_suit(ch, nil, Ownership), focused_suit)
    ch.FocusedItem = locker
    assert_eq(UI.resolve_target_suit(ch, nil, Ownership), slot_suit)
    ch.FocusedItem = nil
    assert_eq(UI.resolve_target_suit(ch, nil, Ownership), worn_suit)

    local tip = UI.format_tooltip_text("Diving Suit\nCondition: 100%", "O'Connor, Jr.")
    assert_true(string.find(tip, "Assigned to: O'Connor, Jr.", 1, true) ~= nil)
    assert_nil(UI.format_tooltip_text("Diving Suit", nil))
    assert_nil(UI.format_tooltip_text(tip, "O'Connor, Jr."), "must not duplicate Assigned to line")

    Ownership.set_suit_owner(slot_suit, "Artie Doolittle")
    local picker = UI.build_picker_entries(slot_suit, {
        { name = "Artie Doolittle", job = "Assistant", is_bot = true },
        { name = "O'Connor, Jr.", job = "Captain", is_bot = false },
    }, Ownership)
    assert_eq(picker.current_owner, "Artie Doolittle")
    assert_eq(picker.entries[1].label, "* Artie Doolittle (Assistant) [Bot]")
    assert_eq(picker.entries[2].label, "O'Connor, Jr. (Captain)")
end)

test("chat commands and net sync validation/collection", function()
    local suit = make_item({ id = 501, name = "Abyss Diving Suit", tags = "deepdiving,diving,provocative" })
    local suit2 = make_item({ id = 502, name = "PUCS", tags = "deepdiving,diving" })
    local tank = make_item({ id = 503, tags = "smallitem,oxygensource,oxygentank" })
    local artie = make_char({ name = "Artie Doolittle", is_bot = true, job = "Assistant" })
    local connor = make_char({ name = "O'Connor, Jr.", is_bot = false, job = "Captain", focused_item = suit })
    local AS = make_env({ connor, artie }, { suit, suit2, tank })

    local p1 = Commands.parse_chat_command("!assignsuit me")
    assert_eq(p1.cmd, "assignsuit")
    assert_eq(p1.arg, "me")
    local p2 = Commands.parse_chat_command("  !assignsuit   Artie  ")
    assert_eq(p2.cmd, "assignsuit")
    assert_eq(p2.arg, "Artie")
    assert_eq(Commands.parse_chat_command("!unassignsuit").cmd, "unassignsuit")
    assert_eq(Commands.parse_chat_command("!suits").cmd, "suits")
    assert_nil(Commands.parse_chat_command("!assignsuitsomething"))

    local replies = {}
    local capture = function(msg) replies[#replies + 1] = msg end

    Commands.execute_chat(Commands.parse_chat_command("!assignsuit Artie"), connor, nil, nil, AS, capture)
    assert_eq(Ownership.get_suit_owner(suit), "Artie Doolittle")
    assert_true(string.find(replies[#replies], "Artie Doolittle", 1, true) ~= nil)

    Commands.execute_chat(Commands.parse_chat_command("!assignsuit me"), connor, nil, nil, AS, capture)
    assert_eq(Ownership.get_suit_owner(suit), "O'Connor, Jr.")

    local list_replies = {}
    Commands.execute_chat(Commands.parse_chat_command("!suits"), connor, nil, nil, AS, function(m) list_replies[#list_replies + 1] = m end)
    assert_true(string.find(list_replies[1], "O'Connor, Jr.", 1, true) ~= nil)
    assert_eq(list_replies[2], "Unassigned diving suits: 1")

    local entries = Net.collect_assigned_entries({ suit2, tank, suit }, Ownership)
    assert_eq(#entries, 1)
    assert_eq(entries[1].id, 501)
    assert_eq(entries[1].owner, "O'Connor, Jr.")

    local dead_sender = { Character = make_char({ name = "Ghost", is_dead = true }) }
    local ok_dead = Net.validate_assign_request(dead_sender, suit, false, "Artie Doolittle", Ownership)
    assert_false(ok_dead)
    local ok_tank = Net.validate_assign_request({ Character = connor }, tank, false, "Artie Doolittle", Ownership)
    assert_false(ok_tank)
    local ok_live, is_clr, cleaned = Net.validate_assign_request({ Character = connor }, suit, false, "  Artie Doolittle ", Ownership)
    assert_true(ok_live)
    assert_false(is_clr)
    assert_eq(cleaned, "Artie Doolittle")

    Commands.execute_chat(Commands.parse_chat_command("!unassignsuit"), connor, nil, nil, AS, capture)
    assert_nil(Ownership.get_suit_owner(suit))
end)

test("AI fallback override handles isDoneSeeking, targetItem, and itemCandidates paths", function()
    local cfg = default_config_fn()
    local bot = make_char({ name = "Artie Doolittle", oxygen = 100, in_pressure = false })
    local own_suit = make_item({ name = "Own Suit", tags = "deepdiving,diving", bot_priority = 0.5 })
    local free_suit = make_item({ name = "Free Suit", tags = "deepdiving,diving", bot_priority = 3.0 })
    local other_suit = make_item({ name = "Connor Suit", tags = "deepdiving,diving", bot_priority = 5.0 })
    Ownership.set_suit_owner(own_suit, "Artie Doolittle")
    Ownership.set_suit_owner(other_suit, "O'Connor, Jr.")
    local candidates = { free_suit, other_suit, own_suit }
    local opts = { ownership = Ownership }

    -- Must not override before seeking completes
    local partial_state = { targetItem = free_suit, isDoneSeeking = false, prio_hook_fired = false }
    assert_false(AI.apply_fallback_override(partial_state, candidates, bot, cfg, opts))
    assert_eq(partial_state.targetItem, free_suit)

    -- Must not override when priority hook already ran
    local hooked_state = { targetItem = free_suit, isDoneSeeking = true, prio_hook_fired = true }
    assert_false(AI.apply_fallback_override(hooked_state, candidates, bot, cfg, opts))
    assert_eq(hooked_state.targetItem, free_suit)

    -- Replaces unassigned suit with own suit when priority hook did not fire
    local fallback_state = { targetItem = free_suit, isDoneSeeking = true, prio_hook_fired = false }
    assert_true(AI.apply_fallback_override(fallback_state, candidates, bot, cfg, opts))
    assert_eq(fallback_state.targetItem, own_suit)
    assert_eq(fallback_state.moveToTarget, own_suit)

    -- Handles itemCandidates path when targetItem is nil and allow_from_candidates=true
    local cand_state = { targetItem = nil, isDoneSeeking = true, prio_hook_fired = false }
    assert_true(AI.apply_fallback_override(cand_state, candidates, bot, cfg, {
        ownership = Ownership,
        allow_from_candidates = true,
    }))
    assert_eq(cand_state.targetItem, own_suit)

    -- Never downgrades own suit
    assert_false(AI.apply_fallback_override(fallback_state, candidates, bot, cfg, opts))
end)

test("AI.install unlocks private fields, forces EvaluateAllItems, and handles HandlePotentialItems fallback", function()
    local bot = make_char({ name = "Artie Doolittle", oxygen = 100 })
    local own_suit = make_item({ id = 701, name = "Own Suit", tags = "deepdiving,diving", bot_priority = 0.5 })
    local free_suit = make_item({ id = 702, name = "Free Suit", tags = "deepdiving,diving", bot_priority = 3.0 })
    Ownership.set_suit_owner(own_suit, "Artie Doolittle")
    local AS = make_env({ bot }, { own_suit, free_suit })
    AS.log = function() end
    AS.log_once = function() end

    local unlocked = {}
    local patches = {}
    _G.Descriptors = {
        ["Barotrauma.AIObjectiveGetItem"] = { name = "GetItemDesc" },
        ["Barotrauma.AIObjectiveFindDivingGear"] = { name = "FindGearDesc" },
    }
    _G.LuaUserData = {
        RegisterType = function() end,
        MakeFieldAccessible = function(desc, field)
            unlocked[desc.name .. "." .. field] = true
        end,
    }
    _G.Hook = {
        HookMethodType = { Before = "Before", After = "After" },
        Patch = function(id, class_name, method, params, fn, hook_type)
            if type(params) == "function" then
                hook_type = fn
                fn = params
            end
            -- Simulate absent/renamed compiler-generated priority lambdas
            if method == "<Act>b__20_7" or method == "<Act>b__8" then
                error("method not found: " .. method)
            end
            patches[id] = { class_name = class_name, method = method, fn = fn, hook_type = hook_type }
        end,
    }

    AI.install(AS, true)

    for _, f in ipairs({ "itemList", "checkInventory", "targetItem", "moveToTarget", "isDoneSeeking", "itemCandidates", "currItemPriority", "currentSearchIndex" }) do
        assert_true(unlocked["GetItemDesc." .. f], "must unlock AIObjectiveGetItem." .. f)
        assert_eq(AS.patches["field_" .. f], "on")
    end
    for _, f in ipairs({ "getDivingGear", "gearTag", "targetItem" }) do
        assert_true(unlocked["FindGearDesc." .. f], "must unlock AIObjectiveFindDivingGear." .. f)
        assert_eq(AS.patches["field_" .. f], "on")
    end

    local obj = {
        IsFindDivingGearSubObjective = true,
        ContainTarget = nil,
        character = bot,
        EvaluateAllItems = false,
        IdentifiersOrTags = { "lightdiving" },
        itemList = { free_suit, own_suit },
        isDoneSeeking = true,
        targetItem = nil,
    }

    -- Even when priority lambdas fail and IdentifiersOrTags is LightDivingGear, EvaluateAllItems becomes true
    patches["AssignedSuits.FindTargetItemBefore"].fn(obj)
    assert_true(obj.EvaluateAllItems, "EvaluateAllItems must be forced true when priority lambdas fail")
    patches["AssignedSuits.FindTargetItemAfter"].fn(obj)

    -- HandlePotentialItems sets targetItem = free_suit; HandlePotentialItemsAfter overrides to own_suit
    obj.targetItem = free_suit
    patches["AssignedSuits.HandlePotentialItemsAfter"].fn(obj)
    assert_eq(obj.targetItem, own_suit, "HandlePotentialItemsAfter must fall back to own suit")

    _G.Descriptors = nil
    _G.LuaUserData = nil
    _G.Hook = nil
end)

test("UI.install patches GameScreen.AddToGUIUpdateList, creates ColoredText static, and guards InputBlockingMenuOpen", function()
    local AS = make_env({}, {})
    AS.log = function() end
    AS.log_once = function() end

    local patched = {}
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
    _G.ColoredText = nil -- explicitly verify UI does NOT rely on _G.ColoredText
    _G.Color = function(r, g, b) return { r = r, g = g, b = b } end
    _G.Hook = {
        HookMethodType = { Before = "Before", After = "After" },
        Patch = function(id, class_name, method, params, fn, hook_type)
            if type(params) == "function" then
                hook_type = fn
                fn = params
            end
            patched[id] = { class_name = class_name, method = method, fn = fn, hook_type = hook_type }
        end,
        Add = function() end,
    }

    UI.install(AS)
    assert_true(static_calls["Barotrauma.ColoredText"] == true, "must use CreateStatic for ColoredText")
    assert_eq(AS.patches["static_ColoredText"], "on")
    assert_true(patched["AssignedSuits.GameScreenGUI"] ~= nil, "must patch GameScreen.AddToGUIUpdateList")

    -- GameScreen.AddToGUIUpdateList calls UI.picker_frame.AddToGUIUpdateList(false, 0) when open
    UI.picker_frame = {
        AddToGUIUpdateList = function(ignore_children, order)
            assert_false(ignore_children)
            assert_eq(order, 0)
            add_gui_calls = add_gui_calls + 1
        end,
    }
    patched["AssignedSuits.GameScreenGUI"].fn()
    assert_eq(add_gui_calls, 1)
    UI.picker_frame = nil
    patched["AssignedSuits.GameScreenGUI"].fn()
    assert_eq(add_gui_calls, 1)

    -- WorldHudTexts creates ColoredText using static handle without touching _G.ColoredText
    local suit = make_item({ tags = "deepdiving,diving" })
    Ownership.set_suit_owner(suit, "Artie Doolittle")
    local texts = {
        Count = 0,
        Add = function(entry)
            texts_added[#texts_added + 1] = entry
        end,
    }
    patched["AssignedSuits.WorldHudTexts"].fn(suit, { OriginalReturnValue = texts })
    assert_eq(#texts_added, 1)
    assert_eq(texts_added[1].Text, "Assigned to: Artie Doolittle")

    -- InputBlockingMenuOpen blocks hotkey activation
    _G.GUI = { KeyboardDispatcher = {}, PauseMenuOpen = false, SettingsMenuOpen = false, InputBlockingMenuOpen = false }
    _G.Character = { DisableControls = false }
    _G.Game = { Paused = false }
    assert_false(UI.is_input_blocked())
    _G.GUI.InputBlockingMenuOpen = true
    assert_true(UI.is_input_blocked())
    _G.GUI.InputBlockingMenuOpen = false
    _G.GUI.KeyboardDispatcher.Subscriber = {}
    assert_true(UI.is_input_blocked())

    _G.CLIENT = nil
    _G.LuaUserData = nil
    _G.Hook = nil
    _G.GUI = nil
    _G.Color = nil
end)

test("Commands.send_reply uses ChatBox in MP (never AddSinglePlayerChatMessage), and Net avoids stale optimistic tags", function()
    local sp_calls = 0
    local mp_msgs = {}
    _G.CLIENT = true
    _G.SERVER = false
    _G.ChatMessageType = { Default = "Default" }
    _G.ChatMessage = {
        Create = function(sender, text, mtype)
            return { SenderName = sender, Text = text, Type = mtype }
        end,
    }
    _G.Game = {
        IsSingleplayer = false,
        IsMultiplayer = true,
        GameSession = {
            CrewManager = {
                AddSinglePlayerChatMessage = function()
                    sp_calls = sp_calls + 1
                end,
            },
        },
        ChatBox = {
            AddMessage = function(chat_msg)
                mp_msgs[#mp_msgs + 1] = chat_msg
            end,
        },
    }

    Commands.send_reply(nil, "Suit list reply")
    assert_eq(sp_calls, 0, "must NEVER call AddSinglePlayerChatMessage in multiplayer")
    assert_eq(#mp_msgs, 1)
    assert_eq(mp_msgs[1].Text, "Suit list reply")

    _G.Game.IsSingleplayer = true
    Commands.send_reply(nil, "SP reply")
    assert_eq(sp_calls, 1)

    -- Net MP client: no optimistic local tag mutation and no duplicate local chat reply when pending
    local suit_a = make_item({ id = 801, name = "Suit A", tags = "deepdiving,diving" })
    local suit_b = make_item({ id = 802, name = "Suit B", tags = "deepdiving,diving" })
    Ownership.set_suit_owner(suit_b, "Stale Owner")

    local sent_packets = {}
    _G.DeliveryMethod = { Reliable = "Reliable" }
    _G.Networking = {
        Start = function(net_id)
            local pkt = { net_id = net_id, fields = {} }
            pkt.WriteUInt16 = function(v) pkt.fields[#pkt.fields + 1] = v end
            pkt.WriteBoolean = function(v) pkt.fields[#pkt.fields + 1] = v end
            pkt.WriteString = function(v) pkt.fields[#pkt.fields + 1] = v end
            return pkt
        end,
        Send = function(pkt)
            sent_packets[#sent_packets + 1] = pkt
        end,
    }

    local actor = make_char({ name = "Artie Doolittle", focused_item = suit_a })
    local AS = make_env({ actor }, { suit_a, suit_b })
    Net.mp_client = true
    local local_replies = {}
    Commands.execute_chat(Commands.parse_chat_command("!assignsuit me"), actor, nil, nil, AS, function(m)
        local_replies[#local_replies + 1] = m
    end)
    assert_eq(#sent_packets, 1)
    assert_eq(sent_packets[1].net_id, Net.NET_ASSIGN_REQ)
    assert_nil(Ownership.get_suit_owner(suit_a), "MP client must NOT optimistically mutate tags before server confirm")
    assert_eq(#local_replies, 0, "MP client must NOT emit duplicate local success reply while awaiting server")

    -- apply_sync_all updates synced suits AND clears stale suitowner: tags on omitted suits
    Net.apply_sync_all({ suit_a, suit_b }, { { id = 801, owner = "Artie Doolittle" } }, Ownership)
    assert_eq(Ownership.get_suit_owner(suit_a), "Artie Doolittle")
    assert_nil(Ownership.get_suit_owner(suit_b), "omitted suit must have stale suitowner tag cleared by SyncAll")

    Net.mp_client = false
    _G.CLIENT = nil
    _G.Networking = nil
    _G.DeliveryMethod = nil
    _G.ChatMessage = nil
    _G.ChatMessageType = nil
end)

print(string.format("\nResults: %d/%d passed, %d failed", passed, total, failed))
if failed > 0 then os.exit(1) end
