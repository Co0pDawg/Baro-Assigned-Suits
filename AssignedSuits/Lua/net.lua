-- Singleplayer + Multiplayer networking and mid-round sync for AssignedSuits.
-- Authoritative state (Item.Tags) lives on Singleplayer and on the Multiplayer Server;
-- MP clients send assignment requests via LuaCs Networking and receive sync updates.

local Net = {}

Net.NET_ASSIGN_REQ = "AssignedSuits.AssignReq"
Net.NET_SYNC_SUIT = "AssignedSuits.SyncSuit"
Net.NET_SYNC_ALL = "AssignedSuits.SyncAll"
Net.NET_REQ_SYNC = "AssignedSuits.ReqSync"

local function get_ownership()
    if AssignedSuits ~= nil and AssignedSuits.Ownership ~= nil then
        return AssignedSuits.Ownership
    end
    return Net.Ownership
end

local function try_call(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

local function client_is_admin(client)
    if client == nil then return false end
    return try_call(function()
        if _G.ClientPermissions == nil then return false end
        return client.HasPermission(_G.ClientPermissions.ConsoleCommands)
            or client.HasPermission(_G.ClientPermissions.ManageCampaign)
    end) == true
end

-- True when the character is alive and its job is captain (Character.Info.Job.Prefab.Identifier).
function Net.is_captain(character)
    return try_call(function()
        if character == nil or character.IsDead == true then return false end
        return string.lower(tostring(character.Info.Job.Prefab.Identifier)) == "captain"
    end) == true
end

-- Server side: a nil sender is the server console (or singleplayer) and is privileged.
function Net.is_privileged(client)
    if client == nil then return true end
    if client_is_admin(client) then return true end
    return Net.is_captain(try_call(function() return client.Character end))
end

-- Name of the sender's living character, or nil.
function Net.sender_character_name(client, ownership)
    ownership = ownership or get_ownership()
    local character = try_call(function() return client.Character end)
    if character == nil or try_call(function() return character.IsDead end) == true then return nil end
    return ownership.character_name(character)
end

Net.REFUSE_ASSIGN = "You can only assign suits to yourself; ask the captain or an admin."
Net.REFUSE_UNASSIGN = "You can only unassign your own suit; ask the captain or an admin."
Net.REFUSE_LIMIT = "You already have a suit; unassign it first, or ask the captain or an admin."

-- Pure multiplayer permission rule ("own suit plus admins").
-- requested_owner is the new owner's name, or nil to clear the assignment.
-- A non-privileged sender may assign a suit to themself when it is unassigned or already theirs,
-- and may clear only their own suit. Clearing a suit that is already unassigned is allowed (it changes nothing).
-- other_owned is how many other suits the sender already owns: a non-privileged sender may hold one suit, so
-- claiming an unassigned suit is refused when it is 1 or more. Only the captain or an admin gives someone several.
function Net.check_permission(is_privileged, sender_name, current_owner, requested_owner, ownership, other_owned)
    ownership = ownership or get_ownership()
    if is_privileged then return true end
    if sender_name == nil then
        return false, "You must have a living character to change suit assignments."
    end
    if requested_owner == nil then
        if current_owner == nil or ownership.same_owner(current_owner, sender_name) then return true end
        return false, Net.REFUSE_UNASSIGN
    end
    if not ownership.same_owner(requested_owner, sender_name) then
        return false, Net.REFUSE_ASSIGN
    end
    if current_owner ~= nil and not ownership.same_owner(current_owner, sender_name) then
        return false, Net.REFUSE_ASSIGN
    end
    if current_owner == nil and (other_owned or 0) >= 1 then
        return false, Net.REFUSE_LIMIT
    end
    return true
end

-- How many suits other than `item` the named character owns. One that someone outside the crew has taken is left out;
-- one merely left off the sub still counts, or dropping a suit outside would get round the one-suit cap.
-- items is optional (tests); default: every item.
function Net.count_other_suits(owner_name, item, ownership, items)
    local count = 0
    for _, entry in ipairs(ownership.collect_suits(items)) do
        if entry.item ~= item and not entry.taken and entry.owner ~= nil
            and ownership.same_owner(entry.owner, owner_name)
        then
            count = count + 1
        end
    end
    return count
end

-- Applies check_permission to a request from a connected client (nil = server console or singleplayer).
function Net.authorize(sender, item, requested_owner, ownership, items)
    ownership = ownership or get_ownership()
    if sender == nil then return true end
    local privileged = Net.is_privileged(sender)
    local sender_name = Net.sender_character_name(sender, ownership)
    local other_owned = 0
    if not privileged and sender_name ~= nil and requested_owner ~= nil then
        other_owned = Net.count_other_suits(sender_name, item, ownership, items)
    end
    return Net.check_permission(
        privileged,
        sender_name,
        ownership.get_suit_owner(item),
        requested_owner,
        ownership,
        other_owned
    )
end

function Net.validate_assign_request(sender, item, clear, owner_name, ownership)
    ownership = ownership or get_ownership()
    if item == nil or try_call(function() return item.Removed end) == true then
        return false, "Diving suit no longer exists."
    end
    if not ownership.is_diving_suit(item) then
        return false, "Target item is not a diving suit."
    end
    if sender ~= nil then
        local alive = try_call(function()
            return sender.Character ~= nil and sender.Character.IsDead ~= true
        end) == true
        if not alive and not client_is_admin(sender) then
            return false, "You must have a living character to change suit assignments."
        end
    end
    if clear == true then
        return true, true, nil
    end
    local cleaned = ownership.character_name(owner_name)
    if cleaned == nil then
        return false, "Invalid crew member name."
    end
    return true, false, cleaned
end

function Net.collect_assigned_entries(items, ownership)
    ownership = ownership or get_ownership()
    local entries = {}
    local list = items
    if list == nil and _G.Item ~= nil then
        list = try_call(function() return _G.Item.ItemList end)
    end
    for _, item in ipairs(ownership.to_array(list)) do
        local removed = try_call(function() return item.Removed end) == true
        local id = try_call(function() return item.ID end)
        if not removed and id ~= nil and ownership.is_diving_suit(item) then
            local owner = ownership.get_suit_owner(item)
            if owner ~= nil then
                entries[#entries + 1] = {
                    id = id,
                    item = item,
                    owner = owner,
                }
            end
        end
    end
    table.sort(entries, function(a, b) return (tonumber(a.id) or 0) < (tonumber(b.id) or 0) end)
    return entries
end

function Net.invalidate_item_ui(item)
    if not _G.CLIENT or item == nil then return end
    pcall(function()
        local slot = _G.Inventory and _G.Inventory.SelectedSlot
        if slot ~= nil and slot.Item == item then
            slot.ForceTooltipRefresh = true
        end
    end)
    pcall(function()
        local controlled = _G.Character and _G.Character.Controlled
        if controlled ~= nil and item.GetHUDTexts ~= nil then
            item.GetHUDTexts(controlled, true)
        end
    end)
end

function Net.apply_local_assignment(item, owner_name, ownership)
    ownership = ownership or get_ownership()
    if item == nil then return false, "no item" end
    local ok, result
    if owner_name == nil or ownership.trim(tostring(owner_name)) == "" then
        ok, result = ownership.clear_suit_owner(item)
    else
        ok, result = ownership.set_suit_owner(item, owner_name)
    end
    if ok then
        Net.invalidate_item_ui(item)
    end
    return ok, result
end

-- Applies a full server snapshot, clearing stale suitowner: tags from suits omitted by the server.
function Net.apply_sync_all(items, entries, ownership)
    ownership = ownership or get_ownership()
    local by_id = {}
    for _, entry in ipairs(entries or {}) do
        if entry.id ~= nil then
            by_id[entry.id] = entry.owner
        end
    end

    local seen_ids = {}
    local list = items
    if list == nil and _G.Item ~= nil then
        list = try_call(function() return _G.Item.ItemList end)
    end
    for _, item in ipairs(ownership.to_array(list)) do
        local removed = try_call(function() return item.Removed end) == true
        local id = try_call(function() return item.ID end)
        if not removed and id ~= nil and ownership.is_diving_suit(item) then
            seen_ids[id] = true
            local target_owner = by_id[id]
            if target_owner ~= nil then
                Net.apply_local_assignment(item, target_owner, ownership)
            elseif ownership.get_suit_owner(item) ~= nil then
                Net.apply_local_assignment(item, nil, ownership)
            end
        end
    end

    for id, owner_name in pairs(by_id) do
        if not seen_ids[id] and _G.Entity ~= nil then
            local item = try_call(function() return _G.Entity.FindEntityByID(id) end)
            if item ~= nil and ownership.is_diving_suit(item) then
                Net.apply_local_assignment(item, owner_name, ownership)
            end
        end
    end
end

local function send_sync_suit_to_all(item_id, owner_name, ownership)
    if not _G.SERVER or _G.Networking == nil or _G.Client == nil then return end
    for _, client in ipairs(ownership.to_array(try_call(function() return _G.Client.ClientList end))) do
        local conn = try_call(function() return client.Connection end)
        if conn ~= nil then
            pcall(function()
                local msg = _G.Networking.Start(Net.NET_SYNC_SUIT)
                msg.WriteUInt16(item_id)
                msg.WriteString(owner_name or "")
                _G.Networking.Send(msg, conn, _G.DeliveryMethod.Reliable)
            end)
        end
    end
end

local function send_sync_all_to_client(client, ownership)
    if not _G.SERVER or _G.Networking == nil or client == nil then return end
    local conn = try_call(function() return client.Connection end)
    if conn == nil then return end
    local entries = Net.collect_assigned_entries(nil, ownership)
    pcall(function()
        local msg = _G.Networking.Start(Net.NET_SYNC_ALL)
        msg.WriteUInt16(#entries)
        for _, entry in ipairs(entries) do
            msg.WriteUInt16(entry.id)
            msg.WriteString(entry.owner)
        end
        _G.Networking.Send(msg, conn, _G.DeliveryMethod.Reliable)
    end)
end

function Net.broadcast_all(AS)
    local ownership = (AS and AS.Ownership) or get_ownership()
    if not _G.SERVER or _G.Client == nil then return end
    for _, client in ipairs(ownership.to_array(try_call(function() return _G.Client.ClientList end))) do
        send_sync_all_to_client(client, ownership)
    end
end

function Net.request_sync()
    if _G.Networking == nil then return false end
    local ok = pcall(function()
        local msg = _G.Networking.Start(Net.NET_REQ_SYNC)
        _G.Networking.Send(msg, _G.DeliveryMethod.Reliable)
    end)
    return ok
end

function Net.assign_suit(item, owner_name, AS)
    local ownership = (AS and AS.Ownership) or get_ownership()
    local ok_val, _, cleaned = Net.validate_assign_request(nil, item, false, owner_name, ownership)
    if not ok_val then return false, cleaned end

    if Net.mp_client then
        local id = try_call(function() return item.ID end)
        if id == nil then return false, "Missing item ID." end
        local sent, err = pcall(function()
            local msg = _G.Networking.Start(Net.NET_ASSIGN_REQ)
            msg.WriteUInt16(id)
            msg.WriteBoolean(false)
            msg.WriteString(cleaned)
            _G.Networking.Send(msg, _G.DeliveryMethod.Reliable)
        end)
        if not sent then return false, tostring(err) end
        return true, cleaned, true
    end

    local applied, res = Net.apply_local_assignment(item, cleaned, ownership)
    if not applied then return false, res end
    if AS ~= nil and AS.HomeLocker ~= nil then
        pcall(AS.HomeLocker.on_assigned, item, AS)
    end
    if _G.SERVER then
        local id = try_call(function() return item.ID end)
        if id ~= nil then
            send_sync_suit_to_all(id, cleaned, ownership)
        end
    end
    return true, cleaned
end

function Net.clear_suit(item, AS)
    local ownership = (AS and AS.Ownership) or get_ownership()
    local ok_val, _, err_msg = Net.validate_assign_request(nil, item, true, nil, ownership)
    if not ok_val then return false, err_msg end

    if Net.mp_client then
        local id = try_call(function() return item.ID end)
        if id == nil then return false, "Missing item ID." end
        local sent, err = pcall(function()
            local msg = _G.Networking.Start(Net.NET_ASSIGN_REQ)
            msg.WriteUInt16(id)
            msg.WriteBoolean(true)
            msg.WriteString("")
            _G.Networking.Send(msg, _G.DeliveryMethod.Reliable)
        end)
        if not sent then return false, tostring(err) end
        return true, nil, true
    end

    local prev = ownership.get_suit_owner(item)
    local cleared, cerr = Net.apply_local_assignment(item, nil, ownership)
    if not cleared then return false, cerr end
    if _G.SERVER then
        local id = try_call(function() return item.ID end)
        if id ~= nil then
            send_sync_suit_to_all(id, "", ownership)
        end
    end
    return true, prev
end

-- Server handler for NET_ASSIGN_REQ. Returns the reply text for the sender.
function Net.handle_assign_request(sender, item, clear, raw_owner, AS)
    -- validate_assign_request returns false, message on refusal; true, is_clear, cleaned_name otherwise.
    local valid, is_clear_or_err, cleaned = Net.validate_assign_request(sender, item, clear, raw_owner, AS.Ownership)
    if not valid then return tostring(is_clear_or_err) end
    local is_clear = is_clear_or_err

    local suit_name = AS.Ownership.item_display_name(item)
    local requested = nil
    if not is_clear then
        local resolved = AS.Ownership.resolve_crew_member(cleaned, AS.Ownership.get_crew_list())
        requested = resolved and resolved.name or cleaned
    end
    local allowed, reason = Net.authorize(sender, item, requested, AS.Ownership)
    if not allowed then return reason end

    if is_clear then
        local ok, prev = Net.clear_suit(item, AS)
        if not ok then return tostring(prev) end
        if prev == nil then return suit_name .. " was already unassigned." end
        return "Unassigned " .. suit_name .. " (was " .. prev .. ")."
    end
    local ok, assigned_or_err = Net.assign_suit(item, requested, AS)
    if not ok then return tostring(assigned_or_err) end
    return "Assigned " .. suit_name .. " to " .. tostring(assigned_or_err) .. "."
end

function Net.install(AS, authoritative, client)
    Net.Ownership = AS.Ownership
    Net.mp_client = (client == true) and not authoritative

    if authoritative and _G.SERVER then
        pcall(function()
            _G.Networking.Receive(Net.NET_ASSIGN_REQ, function(message, sender)
                local read_ok, item_id, clear, raw_owner = pcall(function()
                    return message.ReadUInt16(), message.ReadBoolean(), message.ReadString()
                end)
                if not read_ok then return end

                local item = try_call(function() return _G.Entity.FindEntityByID(item_id) end)
                local ok, reply = pcall(Net.handle_assign_request, sender, item, clear, raw_owner, AS)
                if not ok then
                    AS.log_once("AssignRequest", reply)
                    return
                end
                if AS.Commands ~= nil then
                    AS.Commands.send_reply(sender, "[AssignedSuits] " .. tostring(reply))
                end
            end)
        end)

        pcall(function()
            _G.Networking.Receive(Net.NET_REQ_SYNC, function(_, sender)
                send_sync_all_to_client(sender, AS.Ownership)
            end)
        end)

        Hook.Add("roundStart", "AssignedSuits.NetRoundStart", function()
            pcall(Net.broadcast_all, AS)
        end)

        Hook.Add("client.connected", "AssignedSuits.ClientConnected", function(connected_client)
            pcall(send_sync_all_to_client, connected_client, AS.Ownership)
        end)
    elseif Net.mp_client then
        pcall(function()
            _G.Networking.Receive(Net.NET_SYNC_SUIT, function(message)
                local read_ok, item_id, owner_name = pcall(function()
                    return message.ReadUInt16(), message.ReadString()
                end)
                if not read_ok then return end
                local item = try_call(function() return _G.Entity.FindEntityByID(item_id) end)
                if item ~= nil then
                    Net.apply_local_assignment(item, owner_name, AS.Ownership)
                end
            end)
        end)

        pcall(function()
            _G.Networking.Receive(Net.NET_SYNC_ALL, function(message)
                local read_ok, count = pcall(function() return message.ReadUInt16() end)
                if not read_ok or count == nil then return end
                local entries = {}
                for _ = 1, count do
                    local ok_pair, item_id, owner_name = pcall(function()
                        return message.ReadUInt16(), message.ReadString()
                    end)
                    if not ok_pair then break end
                    entries[#entries + 1] = { id = item_id, owner = owner_name }
                end
                Net.apply_sync_all(nil, entries, AS.Ownership)
            end)
        end)

        Hook.Add("roundStart", "AssignedSuits.ClientRoundStart", function()
            Net.request_sync()
        end)

        if try_call(function() return _G.Game.RoundStarted end) == true then
            Net.request_sync()
        end
    end
end

return Net
