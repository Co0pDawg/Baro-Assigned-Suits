-- Suit-up toggle for AssignedSuits: gives every player-team bot the vanilla "Prepare for expedition" order
-- (prepareforexpedition), which makes a bot put on a diving suit and keep it on until the order is dismissed.
-- The mod's orders have no order giver; vanilla always sets one (the player who gave the order), so a press of the
-- hotkey can tell its own orders apart from vanilla's, also after a campaign round change (orders are saved).
-- Vanilla's order first fetches two oxygen tanks and a scooter, and only then the suit; for the mod's orders those
-- fetches are abandoned as soon as they are created, before the bot moves for them, so the bot goes straight for
-- its suit (and uses the tank already in it).

local SuitUp = {}

SuitUp.ORDER_ID = "prepareforexpedition"
-- Vanilla's own priority for a hand-given Prepare for expedition (CharacterInfo.HighestManualOrderPriority).
-- A lower one would be pushed out by the bot's next order.
SuitUp.PRIORITY = 3
SuitUp.NET_REQ = "AssignedSuits.SuitUpReq"
SuitUp.REFUSE = "Only the captain or an admin can order everyone to suit up."
SuitUp.OFF_TEXT = "Suit-up is off after an error; type assignedsuits in the console for details."

-- Set when the suit-up feature failed (setup or runtime). The tier-gate AI is unaffected. Tank and scooter stripping
-- keeps running for orders already given, unless the stripping itself failed (strip_broken).
SuitUp.disabled = false
SuitUp.strip_broken = false

-- Suits the game lets a bot keep on indoors (Tags.DivingGearWearableIndoors: PUCS, the exosuit and modded ones):
-- HumanAIController.UnequipUnnecessaryItems never takes them off, so after a dismiss the mod does (config
-- dismissIndoorSuits). For INDOOR_OFF_WINDOW seconds, every INDOOR_OFF_INTERVAL seconds, each bot on the list whose
-- situation is safe has its suit put straight into a locker.
SuitUp.INDOOR_TAG = "divinggear_wearableindoors"
SuitUp.INDOOR_OFF_WINDOW = 120
SuitUp.INDOOR_OFF_INTERVAL = 5
-- The game keeps diving gear on below this hull oxygen percentage (UnequipUnnecessaryItems).
SuitUp.INDOOR_MIN_OXYGEN = 40
SuitUp.INDOOR_MAX_WATER = 60
SuitUp.INDOOR_MAX_GAP_OPEN = 0.9
-- Seconds; injectable as HomeLocker.clock is.
SuitUp.clock = os.clock
-- Set after a throw in the indoor-suit feature; until the next install nothing is put on the list.
SuitUp.indoor_broken = false
SuitUp.LOCKER_TAG = "divingsuitcontainer"
-- While bots are pending: { next = <clock>, stop = <clock>, list = { { bot = ..., suit = ..., name = ... }, ... } }.
-- The bot and suit are kept as values, never as table keys.
local indoor = nil

local function try_call(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

local function get_ownership()
    if AssignedSuits ~= nil and AssignedSuits.Ownership ~= nil then
        return AssignedSuits.Ownership
    end
    return SuitUp.Ownership
end

local function lower_id(value)
    if value == nil then return "" end
    return string.lower(tostring(value))
end

-- Pure rules ------------------------------------------------------------------------------------------

-- True when the order is a suit-up order this mod gave: prepareforexpedition with no order giver.
function SuitUp.is_mod_order(order)
    if order == nil then return false end
    if lower_id(try_call(function() return order.Identifier end)) ~= SuitUp.ORDER_ID then return false end
    local ok, giver = pcall(function() return order.OrderGiver end)
    return ok and giver == nil
end

-- entries: { { bot = ..., state = "mod" | "vanilla" | "none" } }. Any mod order means the press turns suit-up off
-- for those bots; otherwise it turns it on for every bot with no Prepare order. Vanilla orders are never touched.
-- Returns "dismiss" | "issue", and the bots to act on.
function SuitUp.decide(entries)
    local with_mod, without = {}, {}
    for _, entry in ipairs(entries) do
        if entry.state == "mod" then
            with_mod[#with_mod + 1] = entry.bot
        elseif entry.state == "none" then
            without[#without + 1] = entry.bot
        end
    end
    if #with_mod > 0 then return "dismiss", with_mod end
    return "issue", without
end

-- count: the bots only; with_controlled: the character the player controls (singleplayer) is among them too.
function SuitUp.result_text(action, count, with_controlled)
    if count == 0 and not with_controlled then return "No bots to suit up." end
    local who = count == 1 and "1 bot" or (count .. " bots")
    if with_controlled then who = count == 0 and "your character" or (who .. " and your character") end
    if action == "dismiss" then return "Suit-up dismissed for " .. who .. "." end
    return (string.gsub(who, "^%l", string.upper)) .. " suiting up."
end

-- True when the tag collection (C# collection or Lua list) holds the tag, compared case-insensitively.
function SuitUp.has_tag(collection, tag, ownership)
    ownership = ownership or get_ownership()
    for _, value in ipairs(ownership.to_array(collection)) do
        if lower_id(value) == tag then return true end
    end
    return false
end

-- True for a suit the game lets a bot wear indoors: the tag on the item or its prefab, in any case.
function SuitUp.is_wearable_indoors(item, ownership)
    if item == nil then return false end
    ownership = ownership or get_ownership()
    return SuitUp.has_tag(ownership.get_all_tags(item), SuitUp.INDOOR_TAG, ownership)
end

-- The extras vanilla's order fetches before the suit (Orders.xml targetitems): spare oxygen tanks and a scooter.
SuitUp.STRIP_TAGS = { "scooter", "oxygensource" }

-- The sub-objectives that would fetch one of those extras (an AIObjectiveGetItem whose IdentifiersOrTags holds a
-- STRIP_TAGS entry). The name is from when only the scooter was stripped.
function SuitUp.scooter_objectives(sub_objectives, ownership)
    ownership = ownership or get_ownership()
    local out = {}
    for _, objective in ipairs(ownership.to_array(sub_objectives)) do
        local tags = try_call(function() return objective.IdentifiersOrTags end)
        if tags ~= nil then
            local list = ownership.to_array(tags) -- read once: a C# collection may be a one-shot iterator
            for _, strip_tag in ipairs(SuitUp.STRIP_TAGS) do
                if SuitUp.has_tag(list, strip_tag, ownership) then
                    out[#out + 1] = objective
                    break
                end
            end
        end
    end
    return out
end

-- Engine-facing helpers -------------------------------------------------------------------------------

-- "mod", "vanilla" or "none": the bot's prepareforexpedition order, if any, and who gave it.
function SuitUp.order_state(bot, ownership)
    ownership = ownership or get_ownership()
    for _, order in ipairs(ownership.to_array(bot.CurrentOrders)) do
        if lower_id(try_call(function() return order.Identifier end)) == SuitUp.ORDER_ID then
            return SuitUp.is_mod_order(order) and "mod" or "vanilla", order
        end
    end
    return "none", nil
end

-- True for the character the player controls right now (singleplayer, or this client).
function SuitUp.is_controlled(character)
    local controlled = try_call(function() return _G.Character.Controlled end)
    return controlled ~= nil and controlled == character
end

-- The team whose bots a press orders, as text: the team of the character the player controls (singleplayer), of the
-- requesting client's character or the client itself (multiplayer), else Team1. IsOnPlayerTeam alone is true for
-- Team2 as well, which is the crew of an AI submarine in a sub-versus-sub mission.
function SuitUp.crew_team(sender)
    local function team_of(owner)
        if owner == nil then return nil end
        local team = try_call(function() return owner.TeamID end)
        if team == nil then return nil end
        return try_call(function() return tostring(team) end)
    end
    return team_of(sender ~= nil and try_call(function() return sender.Character end) or nil)
        or team_of(sender)
        or team_of(try_call(function() return _G.Character.Controlled end))
        or "Team1"
end

-- Living bots of the crew's team (crew_team) that no player controls, and in singleplayer the living character the
-- player controls (so it is suited when the player switches to another one). In multiplayer every player's character
-- is skipped; so is the controlled one when singleplayer can't be read. A character on a player team whose own team
-- can't be read is kept, as before. `team` nil means any player team (dismiss_all).
function SuitUp.eligible_bots(AS, team)
    local controlled = try_call(function() return _G.Character.Controlled end)
    local singleplayer = try_call(function() return _G.Game.IsSingleplayer end) == true
    local out = {}
    for _, character in ipairs(AS.Ownership.to_array(try_call(function() return _G.Character.CharacterList end))) do
        local own_team = try_call(function() return character.TeamID end)
        if try_call(function() return character.IsOnPlayerTeam end) == true
            and (team == nil or own_team == nil or try_call(function() return tostring(own_team) end) == team) then
            if character ~= controlled then
                if AS.AI.is_bot(character) then out[#out + 1] = character end
            elseif singleplayer and try_call(function() return character.IsDead end) == false then
                out[#out + 1] = character
            end
        end
    end
    return out
end

function SuitUp.find_prefab(ownership)
    ownership = ownership or get_ownership()
    for _, prefab in ipairs(ownership.to_array(try_call(function() return _G.OrderPrefab.Prefabs end))) do
        if lower_id(try_call(function() return prefab.Identifier end)) == SuitUp.ORDER_ID then
            return prefab
        end
    end
    return nil
end

-- Character.SetOrder (not HumanAIController.SetOrder, which the objective manager would prune), no speech, forced.
-- CreateInstance(0) is OrderTargetType.Entity with a null target and no order giver.
function SuitUp.issue(bot, prefab)
    local order = prefab.CreateInstance(0).WithManualPriority(SuitUp.PRIORITY)
    bot.SetOrder(order, true, false, true)
end

function SuitUp.dismiss(bot, order)
    bot.SetOrder(order.GetDismissal(), false, false, true)
end

local STATUS_KEYS = { "SuitUp", "SuitUpNoScooter" }

function SuitUp.disable(AS, context, err)
    SuitUp.disabled = true
    for _, name in ipairs(STATUS_KEYS) do
        local current = AS.patches[name]
        if current == nil or current == "on" then
            AS.patches[name] = "OFF: disabled after an error in " .. context .. "; F8 does nothing"
        end
    end
    AS.log_once(context, err)
end

-- Indoor suits after a dismiss ------------------------------------------------------------------------

-- A throw in the indoor-suit feature: it stops until the next install; F8 and the rest keep working.
local function indoor_fail(AS, err)
    indoor = nil
    SuitUp.indoor_broken = true
    pcall(function() AS.patches["SuitUpIndoorOff"] = "OFF: " .. tostring(err) end)
    pcall(AS.log_once, "SuitUpIndoorOff", err)
end

local function worn_suit(character)
    local slot = try_call(function() return _G.InvSlotType.OuterClothes end) or "OuterClothes"
    return try_call(function() return character.Inventory.GetItemInLimbSlot(slot) end)
end

-- Same game object: userdata equality, else the ID.
local function same_entity(a, b)
    if a == nil or b == nil then return false end
    if a == b then return true end
    local id = try_call(function() return a.ID end)
    return id ~= nil and id == try_call(function() return b.ID end)
end

local function reads_false(fn)
    return try_call(fn) == false
end

-- A main sub (Submarine.MainSubs, or MainSub): never an outpost, wreck, ruin, beacon or shuttle.
local function is_main_sub(sub, ownership)
    for _, main in ipairs(ownership.to_array(try_call(function() return _G.Submarine.MainSubs end))) do
        if same_entity(main, sub) then return true end
    end
    return same_entity(try_call(function() return _G.Submarine.MainSub end), sub)
end

-- True when the bot's situation is one where the game itself takes diving gear off (UnequipUnnecessaryItems): alive
-- and conscious, on a player sub of its own team that is a main sub (no outpost, wreck, ruin or shuttle), in a dry
-- hull (not in water, head included, not a wet room) with at least INDOOR_MIN_OXYGEN percent oxygen, no lethal
-- pressure, at most INDOOR_MAX_WATER percent water and no open gap to the outside, not climbing, and holding no
-- Prepare for expedition order. Every read is guarded; a value that can't be read means not safe.
function SuitUp.is_safe_to_undress(bot, ownership)
    ownership = ownership or get_ownership()
    if not reads_false(function() return bot.IsDead end) then return false end
    if not reads_false(function() return bot.IsUnconscious end) then return false end
    if not reads_false(function() return bot.AnimController.InWater end) then return false end
    if not reads_false(function() return bot.AnimController.HeadInWater end) then return false end
    local sub = try_call(function() return bot.Submarine end)
    if sub == nil then return false end
    local bot_team = try_call(function() return bot.TeamID end)
    local sub_team = try_call(function() return sub.TeamID end)
    if bot_team == nil or sub_team == nil then return false end
    local team = try_call(function() return tostring(bot_team) end)
    if team == nil or try_call(function() return tostring(sub_team) end) ~= team then return false end
    if try_call(function() return sub.Info.IsPlayer end) ~= true then return false end
    if not is_main_sub(sub, ownership) then return false end
    local hull = try_call(function() return bot.CurrentHull end)
    if hull == nil then return false end
    local oxygen = try_call(function() return hull.OxygenPercentage end)
    if type(oxygen) ~= "number" or oxygen < SuitUp.INDOOR_MIN_OXYGEN then return false end
    if not reads_false(function() return hull.IsWetRoom end) then return false end
    -- The rest of the game's own keep-it-on rule (HumanAIController.NeedsDivingGear): lethal pressure, a hull more
    -- than 60 percent flooded, or a gap to the outside that is open (a breach that has not flooded the room yet).
    local pressure = try_call(function() return hull.LethalPressure end)
    if type(pressure) ~= "number" or pressure > 0 then return false end
    local water = try_call(function() return hull.WaterPercentage end)
    if type(water) ~= "number" or water > SuitUp.INDOOR_MAX_WATER then return false end
    local gaps = try_call(function() return hull.ConnectedGaps end)
    if gaps == nil then return false end
    for _, gap in ipairs(ownership.to_array(gaps)) do
        local inner = try_call(function() return gap.IsRoomToRoom end)
        if inner ~= true then
            local open = try_call(function() return gap.Open end)
            if inner == nil or type(open) ~= "number" or open > SuitUp.INDOOR_MAX_GAP_OPEN then return false end
        end
    end
    if not reads_false(function() return bot.IsClimbing end) then return false end
    -- Any Prepare for expedition order, the mod's or one given by hand, keeps the suit on.
    local ok, state = pcall(SuitUp.order_state, bot, ownership)
    return ok and state == "none"
end

-- Puts the worn suit straight into a locker on `sub` with no user (so no home changes): through HomeLocker, else
-- (home lockers not loaded or failed) any suit locker on that sub that takes it. Returns the locker, or nil.
local function put_away(AS, suit, sub)
    local HL = AS.HomeLocker
    if HL ~= nil and not HL.disabled then return HL.stow_worn_suit(suit, sub) end
    local own = AS.Ownership
    for _, container in ipairs(own.to_array(try_call(function() return _G.Item.ContainerItems end))) do
        if try_call(function() return container.Removed end) ~= true
            and SuitUp.has_tag(own.get_all_tags(container), SuitUp.LOCKER_TAG, own)
            and same_entity(try_call(function() return container.Submarine end), sub) then
            local ok, put = pcall(function() return container.OwnInventory.TryPutItem(suit, nil) end)
            if ok and put == true then return container end
        end
    end
    return nil
end

-- One pending bot at a check. True when it leaves the list: dead, no longer wearing the suit, or the suit is put away.
-- A player-controlled character, an unsafe situation or a suit no locker took stays (the suit stays on).
local function check_indoor(entry, AS)
    if try_call(function() return entry.bot.IsDead end) == true then return true end
    if not same_entity(worn_suit(entry.bot), entry.suit) then return true end
    -- Never off a character a player controls: this client's, or (multiplayer) a remote player's.
    if SuitUp.is_controlled(entry.bot) or not AS.AI.is_bot(entry.bot) then return false end
    if not SuitUp.is_safe_to_undress(entry.bot, AS.Ownership) then return false end
    local locker = put_away(AS, entry.suit, try_call(function() return entry.bot.Submarine end))
    if locker == nil then return false end
    AS.log(entry.name .. "'s " .. AS.Ownership.item_display_name(entry.suit) .. " put in "
        .. AS.Ownership.item_display_name(locker) .. " after the dismiss.")
    AS.Watch.indoor_off(entry.name, entry.suit, locker) -- never throws
    return true
end

-- Whether a dismiss takes indoor suits off: the Mod Settings checkbox where it decides (UI.indoor_setting,
-- singleplayer), else dismissIndoorSuits from AssignedSuits.json (on unless false). Read at each dismiss; never throws.
function SuitUp.indoor_enabled(AS)
    if AS.UI ~= nil and AS.UI.indoor_setting ~= nil then
        local ok, value = pcall(AS.UI.indoor_setting, AS)
        if ok and type(value) == "boolean" then return value end
    end
    return AS.Config.dismissIndoorSuits ~= false
end

-- After an F8 dismiss (SuitUp.indoor_enabled): every bot in `entries` that held the mod's
-- order and wears a suit wearable indoors goes on the pending list. Returns how many; never throws.
function SuitUp.schedule_indoor_off(AS, entries)
    indoor = nil
    if SuitUp.indoor_broken or not SuitUp.indoor_enabled(AS) then return 0 end
    local ok, count = pcall(function()
        local list = {}
        for _, entry in ipairs(entries) do
            local suit = entry.state == "mod" and worn_suit(entry.bot) or nil
            if suit ~= nil and AS.Ownership.is_diving_suit(suit) and SuitUp.is_wearable_indoors(suit, AS.Ownership) then
                list[#list + 1] = { bot = entry.bot, suit = suit, name = AS.Ownership.character_name(entry.bot) or "?" }
            end
        end
        if #list == 0 then return 0 end
        local now = SuitUp.clock()
        indoor = { next = now + SuitUp.INDOOR_OFF_INTERVAL, stop = now + SuitUp.INDOOR_OFF_WINDOW, list = list }
        return #list
    end)
    if ok then return count end
    indoor_fail(AS, count)
    return 0
end

-- A new suit-up or the round end: nothing is pending any more.
function SuitUp.cancel_indoor_off()
    indoor = nil
end

-- The number of bots pending.
function SuitUp.indoor_pending()
    return indoor ~= nil and #indoor.list or 0
end

-- Called every frame while bots are pending; does nothing but read the clock unless a check is due. Each pending
-- bot is checked; the list ends with the window or when it is empty.
function SuitUp.indoor_tick(AS)
    if indoor == nil then return end
    local now = SuitUp.clock()
    if now < indoor.next then return end
    local kept = {}
    for _, entry in ipairs(indoor.list) do
        if not check_indoor(entry, AS) then kept[#kept + 1] = entry end
    end
    if now >= indoor.stop or #kept == 0 then
        indoor = nil
    else
        indoor.list = kept
        indoor.next = now + SuitUp.INDOOR_OFF_INTERVAL
    end
end

-- Runs the toggle on the server or in singleplayer. Returns the text to show.
function SuitUp.toggle(AS, sender)
    if SuitUp.disabled then
        AS.Watch.f8_text(SuitUp.OFF_TEXT)
        return SuitUp.OFF_TEXT
    end
    local ok, result, action = pcall(function()
        local entries = {}
        for _, bot in ipairs(SuitUp.eligible_bots(AS, SuitUp.crew_team(sender))) do
            local state, order = SuitUp.order_state(bot, AS.Ownership)
            entries[#entries + 1] = { bot = bot, state = state, order = order, controlled = SuitUp.is_controlled(bot) }
        end
        local action, bots = SuitUp.decide(entries)
        if action == "dismiss" then
            for _, entry in ipairs(entries) do
                if entry.state == "mod" then SuitUp.dismiss(entry.bot, entry.order) end
            end
        elseif #bots > 0 then
            local prefab = SuitUp.find_prefab(AS.Ownership)
            if prefab == nil then error("order prefab " .. SuitUp.ORDER_ID .. " not found") end
            for _, bot in ipairs(bots) do SuitUp.issue(bot, prefab) end
        end
        local with_controlled = false
        for _, bot in ipairs(bots) do
            if SuitUp.is_controlled(bot) then with_controlled = true end
        end
        local text = SuitUp.result_text(action, #bots - (with_controlled and 1 or 0), with_controlled)
        if action == "dismiss" then
            local count = SuitUp.schedule_indoor_off(AS, entries) -- never throws
            if count > 0 then
                text = string.sub(text, 1, -2) .. "; " .. count .. (count == 1 and " indoor suit" or " indoor suits")
                    .. " will come off."
            end
        else
            SuitUp.cancel_indoor_off()
        end
        AS.Watch.f8(action, entries, text) -- never throws
        return text, action
    end)
    if not ok then
        SuitUp.disable(AS, "SuitUp", result)
        AS.Watch.f8_text(SuitUp.OFF_TEXT)
        return SuitUp.OFF_TEXT
    end
    -- Home lockers tidy up after a dismiss, and stop tidying when the bots are told to suit up again.
    pcall(function()
        if AS.HomeLocker == nil then return end
        if action == "dismiss" then AS.HomeLocker.schedule_tidy(AS) else AS.HomeLocker.cancel_tidy() end
    end)
    return result
end

-- Server handler for a client's request: the captain or an admin may toggle.
function SuitUp.handle_request(sender, AS)
    if SuitUp.disabled then
        AS.Watch.f8_text(SuitUp.OFF_TEXT, sender)
        return SuitUp.OFF_TEXT
    end
    if not AS.Net.is_privileged(sender) then
        AS.Watch.f8_text(SuitUp.REFUSE, sender)
        return SuitUp.REFUSE
    end
    return SuitUp.toggle(AS, sender)
end

-- The hotkey or console command: toggles directly when authoritative, otherwise asks the server.
-- Returns the text to show, or nil when the server's reply will arrive in chat.
function SuitUp.request(AS)
    if not AS.Net.mp_client then return SuitUp.toggle(AS) end
    local ok, err = pcall(function()
        local msg = _G.Networking.Start(SuitUp.NET_REQ)
        _G.Networking.Send(msg, _G.DeliveryMethod.Reliable)
    end)
    if not ok then return "Could not send the suit-up request: " .. tostring(err) end
    return nil
end

-- AIObjectiveGetItems.Act After: abandon the tank and scooter fetches of a mod suit-up order before the bot moves.
-- An optional fetch that abandons is just dropped (RequireAllItems is false for these), so the order stays.
function SuitUp.strip_scooter(get_items, ownership)
    local source = try_call(function() return get_items.SourceObjective end)
    if source == nil or lower_id(try_call(function() return source.Identifier end)) ~= SuitUp.ORDER_ID then
        return 0
    end
    local scooters = SuitUp.scooter_objectives(get_items.SubObjectives, ownership)
    if #scooters == 0 then return 0 end
    if SuitUp.order_state(get_items.character, ownership) ~= "mod" then return 0 end
    for _, objective in ipairs(scooters) do
        objective.Abandon = true
    end
    return #scooters
end

-- Dismisses every mod suit-up order (used when tank and scooter stripping breaks, so no bot goes for either).
local function dismiss_all(AS)
    for _, bot in ipairs(SuitUp.eligible_bots(AS)) do
        local state, order = SuitUp.order_state(bot, AS.Ownership)
        if state == "mod" then pcall(SuitUp.dismiss, bot, order) end
    end
end

-- Barotrauma runtime integration ------------------------------------------------------------------

function SuitUp.install(AS, authoritative)
    SuitUp.Ownership = AS.Ownership
    SuitUp.disabled = false
    SuitUp.strip_broken = false
    SuitUp.indoor_broken = false
    indoor = nil
    if not authoritative then return end
    local patches = AS.patches

    -- The request receiver goes in first, so a client always gets a reply (OFF_TEXT when suit-up is off).
    if _G.SERVER then
        local net_ok, net_err = pcall(function()
            _G.Networking.Receive(SuitUp.NET_REQ, function(_, sender)
                local handled, reply = pcall(SuitUp.handle_request, sender, AS)
                if not handled then
                    AS.log_once("SuitUpRequest", reply)
                    return
                end
                AS.Commands.send_reply(sender, "[AssignedSuits] " .. tostring(reply))
            end)
        end)
        patches["SuitUpRequest"] = net_ok and "on" or ("FAILED: " .. tostring(net_err))
        if not net_ok then AS.log("could not receive suit-up requests: " .. tostring(net_err)) end
    end

    -- Indoor suits after a dismiss: the check runs from a think hook (one comparison while nothing is pending); a
    -- round end clears the list. A failure here switches off only this feature.
    local hooked, hook_err = pcall(function()
        Hook.Add("think", "AssignedSuits.SuitUpIndoorOff", function()
            if indoor == nil then return end
            local done, run_err = pcall(SuitUp.indoor_tick, AS)
            if not done then indoor_fail(AS, run_err) end
        end)
        Hook.Add("roundEnd", "AssignedSuits.SuitUpIndoorOffRoundEnd", function() indoor = nil end)
    end)
    patches["SuitUpIndoorOff"] = hooked and "on" or ("FAILED: " .. tostring(hook_err))
    if not hooked then
        SuitUp.indoor_broken = true
        AS.log("indoor suits stay on after a dismiss: could not add the hooks: " .. tostring(hook_err))
    end

    local ok, err = pcall(function()
        Hook.Patch("AssignedSuits.SuitUpNoScooter", "Barotrauma.AIObjectiveGetItems", "Act", { "System.Single" },
            function(instance)
                if SuitUp.strip_broken then return end
                local stripped, strip_err = pcall(SuitUp.strip_scooter, instance, AS.Ownership)
                if not stripped then
                    SuitUp.strip_broken = true
                    SuitUp.disable(AS, "SuitUpNoScooter", strip_err)
                    pcall(dismiss_all, AS)
                end
            end, Hook.HookMethodType.After)
    end)
    patches["SuitUpNoScooter"] = ok and "on" or ("FAILED: " .. tostring(err))
    if not ok then
        -- Without the scooter strip the mod never gives the order.
        SuitUp.disabled = true
        patches["SuitUp"] = "OFF: scooter patch failed; F8 does nothing"
        AS.log("suit-up is off: could not patch Barotrauma.AIObjectiveGetItems.Act: " .. tostring(err))
        return
    end
    -- The order prefab is looked up when F8 is pressed; a missing one then turns suit-up off with a log line.
    patches["SuitUp"] = "on"
end

return SuitUp
