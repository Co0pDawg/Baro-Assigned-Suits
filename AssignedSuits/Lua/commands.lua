-- Chat commands (!assignsuit, !unassignsuit, !suits) and console command (assignedsuits) for AssignedSuits.

local Commands = {}

Commands.USAGE = "assignedsuits [list | assign <name|me> | unassign | suitup | hotkey <key> | suithotkey <key>"
    .. " | homelockers <on|off> | indoorsuits <on|off> | homes | tidy | perf | reset [homes|assignments]"
    .. " | watch [stop|report] | reload | debug <on|off> | help]"

-- One line per subcommand for `assignedsuits help` and the game's `help assignedsuits`, in USAGE order.
Commands.DESCRIPTIONS = {
    { "list", "show the settings, the patch status and every assigned suit with its owner and home" },
    { "assign <name|me>", "assign the suit you hover, look at or wear to a crew member, or to yourself" },
    { "unassign", "unassign the suit you hover, look at or wear" },
    { "suitup", "order every bot to suit up, or dismiss that order (the same as the suit-up hotkey)" },
    { "hotkey <key>",
        "set the key that opens the assign picker (default F7) (older LuaCs only; otherwise use Mod Settings)" },
    { "suithotkey <key>", "set the suit-up key (default F8) (older LuaCs only; otherwise use Mod Settings)" },
    { "homelockers <on|off>", "turn home lockers on or off: bots put an assigned suit back in its own locker" },
    { "indoorsuits <on|off>",
        "turn on or off taking indoor-wearable suits (PUCS and the like) off the bots after an F8 dismiss" },
    { "homes", "list the suit lockers, the suits that call each one home and any mix-ups" },
    { "tidy", "put misplaced suits back in their home lockers at once" },
    { "perf", "time the mod's scans and the pressure gate (ms and us, for stutter reports)" },
    { "reset [homes|assignments]",
        "unassign every suit and clear every home on the loaded subs; add homes or assignments to do only that" },
    { "watch [stop|report]",
        "record one F8 suit-up cycle; stop prints the report (abnormal lines first) and saves it; report prints it" },
    { "reload", "reload the settings from AssignedSuits.json" },
    { "debug <on|off>", "turn the extra logging on or off" },
    { "help", "show this list" },
}

local CHAT_HELP = "Chat commands: !assignsuit <name|me>, !unassignsuit, !suits"

-- The usage line, one "  <subcommand> - <description>" line per subcommand, then the chat commands.
function Commands.help_lines()
    local lines = { Commands.USAGE }
    for _, entry in ipairs(Commands.DESCRIPTIONS) do
        lines[#lines + 1] = "  " .. entry[1] .. " - " .. entry[2]
    end
    lines[#lines + 1] = CHAT_HELP
    return lines
end

-- Tab completion for the game console. The game asks with no arguments and completes by position, so the second
-- word's list is shared by every subcommand that takes one.
function Commands.valid_args()
    local subs = {}
    for _, entry in ipairs(Commands.DESCRIPTIONS) do
        subs[#subs + 1] = string.match(entry[1], "^%S+")
    end
    return { subs, { "on", "off", "homes", "assignments", "stop", "report" } }
end

local function try_call(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

function Commands.parse_chat_command(text)
    if type(text) ~= "string" then return nil end
    local s = trim(text)
    if s == "" or string.sub(s, 1, 1) ~= "!" then return nil end

    local verb, rest = string.match(s, "^!(%S+)%s*(.-)$")
    if verb == nil then return nil end
    verb = string.lower(verb)

    if verb == "assignsuit" then
        local arg = trim(rest)
        return { cmd = "assignsuit", arg = (arg ~= "" and arg or nil) }
    elseif verb == "unassignsuit" then
        return { cmd = "unassignsuit" }
    elseif verb == "suits" then
        return { cmd = "suits" }
    end
    return nil
end

-- home_of(item), optional, returns the suit's home locker label or nil.
function Commands.format_suits_list(suits, home_of)
    suits = suits or {}
    if #suits == 0 then
        return { "No diving suits found." }
    end
    local lines = {}
    local away_lines = {}
    local unassigned = 0
    local unassigned_away = 0
    for _, s in ipairs(suits) do
        if s.owner ~= nil then
            local head = " - " .. s.name .. " -> " .. s.owner .. " ["
            if s.away then
                away_lines[#away_lines + 1] = head .. s.away .. "]"
            else
                local line = head .. (s.location or "unknown") .. "]"
                local home = home_of ~= nil and try_call(home_of, s.item) or nil
                if home ~= nil then line = line .. " home: " .. home end
                lines[#lines + 1] = line
            end
        elseif s.away then
            unassigned_away = unassigned_away + 1
        else
            unassigned = unassigned + 1
        end
    end
    if #away_lines > 0 then
        lines[#lines + 1] = "Not aboard (the owner is kept):"
        for _, line in ipairs(away_lines) do
            lines[#lines + 1] = line
        end
    elseif #lines == 0 then
        lines[#lines + 1] = "No assigned diving suits."
    end
    local count_line = "Unassigned diving suits: " .. unassigned
    if unassigned_away > 0 then
        count_line = count_line .. " (" .. unassigned_away .. " more not aboard)"
    end
    lines[#lines + 1] = count_line
    return lines
end

function Commands.send_reply(client, text)
    local msg = tostring(text or "")
    if _G.SERVER and client ~= nil then
        local ok = pcall(function()
            _G.Game.Server.SendDirectChatMessage(msg, client, _G.ChatMessageType.Default)
        end)
        if ok then return end
    end
    if _G.CLIENT then
        local is_sp = try_call(function() return _G.Game and _G.Game.IsSingleplayer end) == true
        if is_sp then
            local ok_sp = pcall(function()
                local crew_mgr = _G.Game and _G.Game.GameSession and _G.Game.GameSession.CrewManager
                if crew_mgr ~= nil and crew_mgr.AddSinglePlayerChatMessage ~= nil then
                    crew_mgr.AddSinglePlayerChatMessage("AssignedSuits", msg, _G.ChatMessageType.Default, nil)
                    return
                end
                error("no crew manager")
            end)
            if ok_sp then return end
        else
            local ok_mp = pcall(function()
                local chat_box = _G.Game and _G.Game.ChatBox
                if chat_box ~= nil and _G.ChatMessage ~= nil and _G.ChatMessage.Create ~= nil then
                    local chat_msg = _G.ChatMessage.Create("AssignedSuits", msg, _G.ChatMessageType.Default, nil)
                    chat_box.AddMessage(chat_msg)
                    return
                end
                error("no mp chatbox")
            end)
            if ok_mp then return end
        end
        local ok_gui = pcall(function()
            if _G.GUI ~= nil and _G.GUI.AddMessage ~= nil and _G.Color ~= nil then
                _G.GUI.AddMessage(msg, _G.Color(255, 200, 100))
                return
            end
            error("no gui")
        end)
        if ok_gui then return end
    end
    print("[AssignedSuits] " .. msg)
end

local function home_label_fn(AS)
    if AS.HomeLocker == nil then return nil end
    return AS.HomeLocker.home_label
end

local function resolve_suit_for_actor(actor_char, selected_slot, AS)
    if AS.UI ~= nil then
        return AS.UI.resolve_target_suit(actor_char, selected_slot, AS.Ownership)
    end
    if actor_char == nil then return nil, nil end
    local focused = try_call(function() return actor_char.FocusedItem end)
    if focused ~= nil and AS.Ownership.is_diving_suit(focused) then
        return focused, "focused item"
    end
    local worn = try_call(function()
        if actor_char.Inventory == nil or actor_char.Inventory.GetItemInLimbSlot == nil then return nil end
        local slot_type = _G.InvSlotType and _G.InvSlotType.OuterClothes or "OuterClothes"
        return actor_char.Inventory.GetItemInLimbSlot(slot_type)
    end)
    if worn ~= nil and AS.Ownership.is_diving_suit(worn) then
        return worn, "worn suit"
    end
    return nil, nil
end

function Commands.execute_chat(parsed, actor_char, selected_slot, sender_client, AS, reply_fn)
    local reply = reply_fn or function(txt) Commands.send_reply(sender_client, txt) end
    if parsed == nil then return false end

    if parsed.cmd == "suits" then
        local suits = AS.Ownership.collect_suits()
        for _, line in ipairs(Commands.format_suits_list(suits, home_label_fn(AS))) do
            reply(line)
        end
        return true
    end

    local suit = resolve_suit_for_actor(actor_char, selected_slot, AS)
    if suit == nil then
        reply("No diving suit targeted. Hover a suit slot, look at a suit, or wear one.")
        return true
    end

    local suit_name = AS.Ownership.item_display_name(suit)

    if parsed.cmd == "unassignsuit" then
        local allowed, reason = AS.Net.authorize(sender_client, suit, nil, AS.Ownership)
        if not allowed then
            reply(reason)
            return true
        end
        local ok, prev, pending = AS.Net.clear_suit(suit, AS)
        if not ok then
            reply("Could not unassign " .. suit_name .. ": " .. tostring(prev))
        elseif not pending then
            if prev ~= nil then
                reply("Unassigned " .. suit_name .. " (was " .. prev .. ").")
            else
                reply(suit_name .. " was already unassigned.")
            end
        end
        return true
    end

    if parsed.cmd == "assignsuit" then
        local owner_name
        local arg = parsed.arg
        if arg == nil or string.lower(arg) == "me" then
            owner_name = AS.Ownership.character_name(actor_char)
            if owner_name == nil then
                reply("No active character found; specify a crew member name (!assignsuit <name>).")
                return true
            end
        else
            local crew = AS.Ownership.get_crew_list()
            local match, status, extra = AS.Ownership.resolve_crew_member(arg, crew)
            if match ~= nil then
                owner_name = match.name
            elseif status == "ambiguous" then
                local names = {}
                for _, m in ipairs(extra or {}) do names[#names + 1] = m.name end
                reply("Ambiguous name '" .. arg .. "': " .. table.concat(names, ", "))
                return true
            else
                reply("No living crew member matching '" .. arg .. "'.")
                return true
            end
        end

        local allowed, reason = AS.Net.authorize(sender_client, suit, owner_name, AS.Ownership)
        if not allowed then
            reply(reason)
            return true
        end
        local ok, res, pending = AS.Net.assign_suit(suit, owner_name, AS)
        if not ok then
            reply("Could not assign " .. suit_name .. ": " .. tostring(res))
        elseif not pending then
            reply("Assigned " .. suit_name .. " to " .. tostring(res) .. ".")
        end
        return true
    end

    return false
end

-- Server or singleplayer: the home lockers' own test, else init.lua's.
local function is_authoritative(AS)
    if AS.HomeLocker ~= nil then return AS.HomeLocker.authoritative == true end
    return _G.SERVER == true or try_call(function() return _G.Game.IsSingleplayer end) == true
end

local function count_of(n, word)
    return n .. " " .. word .. (n == 1 and "" or "s")
end

-- Clears the owner of every assigned suit, worn and carried ones included. Returns the counts cleared and failed.
local function unassign_all(AS)
    local cleared, failed = 0, 0
    for _, suit in ipairs(AS.Ownership.collect_suits()) do
        if suit.owner ~= nil then
            if AS.Ownership.clear_suit_owner(suit.item) then
                cleared = cleared + 1
                -- As a single unassign does (Net.apply_local_assignment): an open tooltip drops the old owner.
                if AS.Net ~= nil and AS.Net.invalidate_item_ui ~= nil then AS.Net.invalidate_item_ui(suit.item) end
            else
                failed = failed + 1
            end
        end
    end
    return cleared, failed
end

Commands.RESET_USAGE = "Usage: assignedsuits reset [homes|assignments]"

-- `assignedsuits reset [homes|assignments]`: unassigns every suit and/or clears every home. Returns the lines to
-- print. Each part runs in its own pcall, so one failing never stops the other.
function Commands.reset(AS, what)
    what = string.lower(trim(tostring(what or "")))
    if what ~= "" and what ~= "homes" and what ~= "assignments" then return { Commands.RESET_USAGE } end
    if not is_authoritative(AS) then return { "Reset only works on the server or in singleplayer." } end
    if what == "homes" and AS.HomeLocker == nil then return { "Home lockers are not loaded." } end
    local parts, notes, homes_cleared = {}, {}, false
    if what ~= "homes" then
        local ok, cleared, failed = pcall(unassign_all, AS)
        if ok then
            parts[#parts + 1] = "unassigned " .. count_of(cleared, "suit")
            if failed > 0 then notes[#notes + 1] = "Could not unassign " .. count_of(failed, "suit") .. "." end
        else
            notes[#notes + 1] = "Could not unassign the suits: " .. tostring(cleared)
        end
        if AS.Net ~= nil then pcall(AS.Net.broadcast_all, AS) end
    end
    if what ~= "assignments" then
        if AS.HomeLocker == nil then
            notes[#notes + 1] = "Home lockers are not loaded, so homes were not cleared."
        else
            local ok, cleared = pcall(AS.HomeLocker.clear_homes)
            if ok then
                parts[#parts + 1] = "cleared " .. count_of(cleared, "home")
                homes_cleared = true
            else
                notes[#notes + 1] = "Could not clear the homes: " .. tostring(cleared)
            end
        end
    end
    local lines = {}
    if #parts > 0 then lines[1] = "Reset: " .. table.concat(parts, ", ") .. "." end
    for _, note in ipairs(notes) do lines[#lines + 1] = note end
    if homes_cleared then
        lines[#lines + 1] = "Suits get a home again when you assign them in a locker or put them in one by hand."
    end
    return lines
end

Commands.WATCH_USAGE = "Usage: assignedsuits watch [stop|report]"

-- `assignedsuits watch [stop|report]`: starts (or restarts) a recording, stops it with the report, or prints the
-- report. Returns the lines to print.
function Commands.watch(AS, what)
    what = string.lower(trim(tostring(what or "")))
    if what ~= "" and what ~= "stop" and what ~= "report" then return { Commands.WATCH_USAGE } end
    if not is_authoritative(AS) then return { "Watch only works on the server or in singleplayer." } end
    if what == "stop" then return AS.Watch.stop() end
    if what == "report" then return AS.Watch.report() end
    return AS.Watch.start(AS)
end

-- The key in use ("picker" or "suit_up"): from the Mod Settings page when it is in force, else from the JSON.
function Commands.key_label(AS, which)
    if AS.UI ~= nil then return AS.UI.key_label(AS, which) end
    return tostring(AS.Config[which == "picker" and "hotkey" or "suitUpHotkey"])
end

local function is_key_page_active(AS)
    return AS.UI ~= nil and AS.UI.settings ~= nil
end

-- The dismissIndoorSuits value in force: the Mod Settings checkbox where it decides, else the JSON.
local function indoor_in_force(AS)
    if AS.SuitUp ~= nil then return AS.SuitUp.indoor_enabled(AS) end
    return AS.Config.dismissIndoorSuits ~= false
end

function Commands.console(args, AS)
    args = AS.Ownership.to_array(args)
    local sub = string.lower(trim(tostring(args[1] or "list")))

    if sub == "help" then
        for _, line in ipairs(Commands.help_lines()) do AS.log(line) end
        return
    elseif sub == "reset" then
        for _, line in ipairs(Commands.reset(AS, args[2])) do AS.log(line) end
        return
    elseif sub == "watch" then
        local ok, lines = pcall(Commands.watch, AS, args[2])
        if not ok then
            AS.log("Could not run assignedsuits watch: " .. tostring(lines))
            return
        end
        for _, line in ipairs(lines) do AS.log(line) end
        return
    elseif sub == "list" or sub == "status" then
        local gate_segment = ""
        local gs = AS.AI ~= nil and AS.AI.gate_stats or nil
        if gs ~= nil then
            gate_segment = " | PressureGate asked=" .. tostring(gs.asked or 0)
                .. " demoted=" .. tostring(gs.demoted or 0)
                .. " depth=" .. tostring(gs.depth or 0)
        end
        -- The setting alone would claim protection that a failed patch or an error has switched off.
        local guard = AS.patches ~= nil and AS.patches["ResidentGuard"] or nil
        local guard_state = AS.Config.protectFromResidents == false and "false"
            or (guard ~= nil and guard ~= "on") and "OFF" or "true"
        AS.log("v" .. AS.VERSION .. " | hotkey=" .. Commands.key_label(AS, "picker")
            .. " | suitUpHotkey=" .. Commands.key_label(AS, "suit_up")
            .. " | botAI=" .. tostring(AS.Config.enableBotAI)
            .. " | tooltip=" .. tostring(AS.Config.enableTooltip)
            .. " | homeLockers=" .. tostring(AS.Config.homeLockers == true)
            .. " | dismissIndoorSuits=" .. tostring(indoor_in_force(AS))
            .. " | rankForOtherMods=" .. tostring(AS.Config.rankForOtherMods ~= false)
            .. gate_segment
            .. " | protectFromResidents=" .. guard_state
            .. " blocked=" .. tostring(AS.AI ~= nil and AS.AI.residents_blocked or 0))
        local patch_list = {}
        for k, v in pairs(AS.patches or {}) do
            patch_list[#patch_list + 1] = k .. "=" .. tostring(v)
        end
        table.sort(patch_list)
        if #patch_list > 0 then
            AS.log("patches: " .. table.concat(patch_list, ", "))
        end
        for _, line in ipairs(Commands.format_suits_list(AS.Ownership.collect_suits(), home_label_fn(AS))) do
            AS.log(line)
        end
        return
    elseif sub == "assign" then
        local rest = {}
        for i = 2, #args do rest[#rest + 1] = tostring(args[i]) end
        local target_name = trim(table.concat(rest, " "))
        local controlled = try_call(function() return _G.Character and _G.Character.Controlled or nil end)
        local slot = try_call(function() return _G.Inventory and _G.Inventory.SelectedSlot or nil end)
        Commands.execute_chat(
            { cmd = "assignsuit", arg = (target_name ~= "" and target_name or nil) },
            controlled, slot, nil, AS,
            function(line) AS.log(line) end
        )
        return
    elseif sub == "unassign" then
        local controlled = try_call(function() return _G.Character and _G.Character.Controlled or nil end)
        local slot = try_call(function() return _G.Inventory and _G.Inventory.SelectedSlot or nil end)
        Commands.execute_chat(
            { cmd = "unassignsuit" },
            controlled, slot, nil, AS,
            function(line) AS.log(line) end
        )
        return
    elseif sub == "suitup" then
        if AS.SuitUp == nil then return end
        local text = AS.SuitUp.request(AS)
        AS.log(text or "Suit-up request sent; the server replies in chat.")
        return
    elseif sub == "hotkey" or sub == "suithotkey" then
        if is_key_page_active(AS) then
            AS.log(AS.UI.CHANGE_KEYS_TEXT)
            return
        end
        local field = sub == "hotkey" and "hotkey" or "suitUpHotkey"
        local example = sub == "hotkey" and "F7" or "F8"
        local spec = trim(tostring(args[2] or ""))
        if spec == "" then
            AS.log("Current " .. field .. ": " .. tostring(AS.Config[field])
                .. " (usage: assignedsuits " .. sub .. " " .. example .. ")")
            return
        end
        if AS.UI ~= nil and AS.UI.parse_hotkey(spec) == nil then
            AS.log("Invalid hotkey '" .. spec .. "'. Example: " .. example .. ", Ctrl+Shift+U, Alt+K.")
            return
        end
        AS.Config[field] = spec
        AS.save_config()
        AS.log((sub == "hotkey" and "Hotkey" or "Suit-up hotkey") .. " set to " .. spec .. " and saved.")
        return
    elseif sub == "homes" or sub == "tidy" then
        if AS.HomeLocker == nil then
            AS.log("Home lockers are not loaded.")
            return
        end
        local ok, lines = pcall(sub == "tidy" and AS.HomeLocker.tidy or AS.HomeLocker.report)
        if not ok then
            AS.log("Could not run assignedsuits " .. sub .. ": " .. tostring(lines))
            return
        end
        if sub == "tidy" then AS.Watch.tidy("manual", lines) end
        for _, line in ipairs(lines) do AS.log(line) end
        return
    elseif sub == "perf" then
        if AS.HomeLocker == nil or not AS.HomeLocker.authoritative then
            AS.log("assignedsuits perf only works on the server or in singleplayer.")
            return
        end
        local ok, lines = pcall(AS.HomeLocker.perf)
        if not ok then
            AS.log("Could not run assignedsuits perf: " .. tostring(lines))
            return
        end
        for _, line in ipairs(lines) do AS.log(line) end
        if AS.AI ~= nil and AS.AI.perf_pressure_gate ~= nil then
            local ok_gate, gate_lines = pcall(AS.AI.perf_pressure_gate, AS, AS.HomeLocker.clock)
            if ok_gate and type(gate_lines) == "table" then
                for _, line in ipairs(gate_lines) do AS.log(line) end
            else
                AS.log("Pressure gate: failed: " .. tostring(gate_lines))
            end
        end
        return
    elseif sub == "homelockers" then
        local arg = string.lower(trim(tostring(args[2] or "")))
        local value
        if arg == "on" or arg == "true" then
            value = true
        elseif arg == "off" or arg == "false" then
            value = false
        else
            AS.log("homeLockers = " .. tostring(AS.Config.homeLockers == true)
                .. " (usage: assignedsuits homelockers on|off)")
            return
        end
        AS.Config.homeLockers = value
        AS.save_config()
        AS.log("homeLockers = " .. tostring(value) .. " (saved). In multiplayer the server's config decides.")
        return
    elseif sub == "indoorsuits" then
        if AS.UI ~= nil and AS.UI.indoor_setting(AS) ~= nil then
            AS.log(AS.UI.CHANGE_INDOOR_TEXT)
            return
        end
        local arg = string.lower(trim(tostring(args[2] or "")))
        local value
        if arg == "on" or arg == "true" then
            value = true
        elseif arg == "off" or arg == "false" then
            value = false
        else
            AS.log("dismissIndoorSuits = " .. tostring(AS.Config.dismissIndoorSuits ~= false)
                .. " (usage: assignedsuits indoorsuits on|off)")
            return
        end
        AS.Config.dismissIndoorSuits = value
        AS.save_config()
        AS.log("dismissIndoorSuits = " .. tostring(value) .. " (saved). In multiplayer the server's config decides.")
        return
    elseif sub == "reload" then
        AS.load_config()
        AS.Ownership.invalidate_suit_index()
        if AS.HomeLocker ~= nil then AS.HomeLocker.invalidate_locker_index() end
        AS.log("Reloaded config from " .. tostring(AS.config_path()))
        return
    elseif sub == "debug" then
        local arg = string.lower(trim(tostring(args[2] or "")))
        if arg == "on" or arg == "true" then
            AS.Config.debug = true
        elseif arg == "off" or arg == "false" then
            AS.Config.debug = false
        else
            AS.Config.debug = AS.Config.debug ~= true
        end
        AS.save_config()
        AS.log("debug = " .. tostring(AS.Config.debug))
        return
    end

    AS.log("Unknown subcommand '" .. sub .. "'. " .. Commands.USAGE)
end

function Commands.install(AS, authoritative, client)
    if authoritative then
        Hook.Add("chatMessage", "AssignedSuits.chatMessage", function(message_text, sender)
            local parsed = Commands.parse_chat_command(message_text)
            if parsed == nil then return end

            local actor = nil
            local slot = nil
            if _G.SERVER and sender ~= nil then
                actor = try_call(function() return sender.Character end)
            elseif _G.CLIENT then
                actor = try_call(function() return _G.Character.Controlled end)
                slot = try_call(function() return _G.Inventory.SelectedSlot end)
            end

            local ok, err = pcall(Commands.execute_chat, parsed, actor, slot, sender, AS)
            if not ok then
                AS.log("chat command error: " .. tostring(err))
            end
            return true
        end)
    elseif client and _G.Game.IsMultiplayer then
        -- Intercept locally on MP clients so hovered inventory slots (Inventory.SelectedSlot) work
        -- cleanly via NET_ASSIGN_REQ without spamming multiplayer chat.
        local ok, err = pcall(function()
            Hook.Patch(
                "AssignedSuits.SendChatMessage",
                "Barotrauma.Networking.GameClient",
                "SendChatMessage",
                { "System.String", "Barotrauma.Networking.ChatMessageType" },
                function(_, ptable)
                    local text = ptable["message"]
                    local parsed = Commands.parse_chat_command(text)
                    if parsed == nil then return end

                    local actor = try_call(function() return _G.Character.Controlled end)
                    local slot = try_call(function() return _G.Inventory.SelectedSlot end)
                    local exec_ok, exec_err = pcall(Commands.execute_chat, parsed, actor, slot, nil, AS)
                    if not exec_ok then
                        AS.log("client chat command error: " .. tostring(exec_err))
                    end
                    ptable.PreventExecution = true
                end,
                Hook.HookMethodType.Before
            )
        end)
        AS.patches["ClientSendChat"] = ok and "on" or ("FAILED: " .. tostring(err))
    end

    local help = table.concat(Commands.help_lines(), "\n")
    local function run(args) Commands.console(args, AS) end
    -- LuaCs: AddCommand(name, help, onExecute, getValidArgs); without tab completion if that call fails.
    local ok, err = pcall(function() _G.Game.AddCommand("assignedsuits", help, run, Commands.valid_args) end)
    if not ok then
        AS.log("assignedsuits tab completion is off: " .. tostring(err))
        ok, err = pcall(function() _G.Game.AddCommand("assignedsuits", help, run) end)
    end
    if not ok then
        AS.log("could not register assignedsuits console command: " .. tostring(err))
    end
end

return Commands
