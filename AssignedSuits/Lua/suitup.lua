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
-- Seconds; injectable as HomeLocker.clock is.
SuitUp.clock = os.clock
-- Set after a throw in the indoor-suit feature; until the next install nothing is put on the list.
SuitUp.indoor_broken = false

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

function SuitUp.result_text(action, count)
    if count == 0 then return "No bots to suit up." end
    local bots = count == 1 and "1 bot" or (count .. " bots")
    if action == "dismiss" then return "Suit-up dismissed for " .. bots .. "." end
    return bots .. " suiting up."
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

-- Living player-team bots that no player controls.
function SuitUp.eligible_bots(AS)
    local controlled = try_call(function() return _G.Character.Controlled end)
    local out = {}
    for _, character in ipairs(AS.Ownership.to_array(try_call(function() return _G.Character.CharacterList end))) do
        if character ~= controlled
            and try_call(function() return character.IsOnPlayerTeam end) == true
            and AS.AI.is_bot(character)
        then
            out[#out + 1] = character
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

-- Runs the toggle on the server or in singleplayer. Returns the text to show.
function SuitUp.toggle(AS)
    if SuitUp.disabled then
        AS.Watch.f8_text(SuitUp.OFF_TEXT)
        return SuitUp.OFF_TEXT
    end
    local ok, result, action = pcall(function()
        local entries = {}
        for _, bot in ipairs(SuitUp.eligible_bots(AS)) do
            local state, order = SuitUp.order_state(bot, AS.Ownership)
            entries[#entries + 1] = { bot = bot, state = state, order = order }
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
        local text = SuitUp.result_text(action, #bots)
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
    return SuitUp.toggle(AS)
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
