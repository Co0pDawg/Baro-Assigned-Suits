-- Client-side hotkey crew-picker UI and diving suit tooltips for AssignedSuits.
-- Never fires hotkeys while GUI.KeyboardDispatcher.Subscriber ~= nil (typing in chat/console).
-- The keys come from the Mod Settings page (Config/Settings.xml); with no readable page, from AssignedSuits.json.

local UI = {}

local function get_ownership()
    if AssignedSuits ~= nil and AssignedSuits.Ownership ~= nil then
        return AssignedSuits.Ownership
    end
    return UI.Ownership
end

local function try_call(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

local KEY_ALIASES = {
    ctrl = "ctrl",
    control = "ctrl",
    lctrl = "ctrl",
    rctrl = "ctrl",
    leftcontrol = "ctrl",
    rightcontrol = "ctrl",
    alt = "alt",
    lalt = "alt",
    ralt = "alt",
    leftalt = "alt",
    rightalt = "alt",
    shift = "shift",
    lshift = "shift",
    rshift = "shift",
    leftshift = "shift",
    rightshift = "shift",
}

local function normalize_key_token(token)
    local trimmed = token and string.gsub(token, "^%s*(.-)%s*$", "%1") or ""
    if trimmed == "" then return nil end
    if #trimmed == 1 then
        local upper = string.upper(trimmed)
        if string.match(upper, "^[A-Z]$") then
            return upper
        elseif string.match(upper, "^[0-9]$") then
            return "D" .. upper
        end
    end
    local fnum = string.match(string.lower(trimmed), "^f(%d+)$")
    if fnum ~= nil then
        return "F" .. fnum
    end
    if _G.Keys ~= nil then
        local low = string.lower(trimmed)
        if _G.Keys[trimmed] ~= nil then return trimmed end
        local titled = string.upper(string.sub(trimmed, 1, 1)) .. string.sub(trimmed, 2)
        if _G.Keys[titled] ~= nil then return titled end
        local upper = string.upper(trimmed)
        if _G.Keys[upper] ~= nil then return upper end
        if low == "space" and _G.Keys.Space ~= nil then return "Space" end
        if low == "tab" and _G.Keys.Tab ~= nil then return "Tab" end
    end
    return string.upper(string.sub(trimmed, 1, 1)) .. string.sub(trimmed, 2)
end

function UI.parse_hotkey(spec)
    if type(spec) ~= "string" then return nil end
    local trimmed = string.gsub(spec, "^%s*(.-)%s*$", "%1")
    if trimmed == "" then return nil end

    local parsed = { alt = false, ctrl = false, shift = false, key = nil }
    for part in string.gmatch(trimmed, "[^%+]+") do
        local token = string.gsub(part, "^%s*(.-)%s*$", "%1")
        local mod = KEY_ALIASES[string.lower(token)]
        if mod ~= nil then
            parsed[mod] = true
        else
            parsed.key = normalize_key_token(token)
        end
    end
    if parsed.key == nil or parsed.key == "" then
        return nil
    end
    return parsed
end

-- key_field: the config key holding the hotkey ("hotkey" for the picker, "suitUpHotkey" for suit-up).
function UI.is_hotkey_triggered(config, key_hit_fn, key_down_fn, input_blocked, key_field)
    if input_blocked then return false end
    if config == nil or type(key_hit_fn) ~= "function" or type(key_down_fn) ~= "function" then
        return false
    end
    local spec = UI.parse_hotkey(config[key_field or "hotkey"])
    if spec == nil then return false end

    local alt_down = key_down_fn("LeftAlt") == true or key_down_fn("RightAlt") == true
    local ctrl_down = key_down_fn("LeftControl") == true or key_down_fn("RightControl") == true
    local shift_down = key_down_fn("LeftShift") == true or key_down_fn("RightShift") == true

    if alt_down ~= spec.alt then return false end
    if ctrl_down ~= spec.ctrl then return false end
    if spec.shift and not shift_down then return false end

    return key_hit_fn(spec.key) == true
end

local function get_single_suit_from_container(item, ownership)
    if item == nil then return nil end
    local inv = try_call(function()
        if item.OwnInventory ~= nil then return item.OwnInventory end
        if item.GetComponentString ~= nil then
            local cont = item.GetComponentString("ItemContainer")
            if cont ~= nil then return cont.Inventory end
        end
        return nil
    end)
    if inv == nil then return nil end
    local all = ownership.to_array(try_call(function() return inv.AllItems end))
    local found = nil
    for _, inner in ipairs(all) do
        if ownership.is_diving_suit(inner) and try_call(function() return inner.Removed end) ~= true then
            if found ~= nil and found ~= inner then
                return nil -- ambiguous container with multiple suits
            end
            found = inner
        end
    end
    return found
end

function UI.resolve_target_suit(controlled, selected_slot, ownership)
    ownership = ownership or get_ownership()

    if selected_slot ~= nil then
        local slot_item = try_call(function() return selected_slot.Item end)
        local mouse_ok = try_call(function()
            if selected_slot.Slot ~= nil and selected_slot.Slot.MouseOn ~= nil then
                return selected_slot.Slot.MouseOn()
            end
            return true
        end)
        if slot_item ~= nil and mouse_ok ~= false and ownership.is_diving_suit(slot_item) then
            return slot_item, "hovered slot"
        end
    end

    if controlled ~= nil then
        local focused = try_call(function() return controlled.FocusedItem end)
        if focused ~= nil then
            if ownership.is_diving_suit(focused) then
                return focused, "focused item"
            end
            local locker_suit = get_single_suit_from_container(focused, ownership)
            if locker_suit ~= nil then
                return locker_suit, "focused locker"
            end
        end

        local worn = try_call(function()
            if controlled.Inventory == nil or controlled.Inventory.GetItemInLimbSlot == nil then return nil end
            local slot_type = _G.InvSlotType and _G.InvSlotType.OuterClothes or "OuterClothes"
            return controlled.Inventory.GetItemInLimbSlot(slot_type)
        end)
        if worn ~= nil and ownership.is_diving_suit(worn) then
            return worn, "worn suit"
        end
    end

    return nil, nil
end

function UI.format_tooltip_text(base_text, owner_name)
    if owner_name == nil or owner_name == "" then return nil end
    local base = tostring(base_text or "")
    if string.find(base, "Assigned to:", 1, true) ~= nil then
        return nil
    end
    local line = "‖color:255,190,90‖Assigned to: " .. owner_name .. "‖color:end‖"
    if base == "" then
        return line
    end
    return base .. "\n" .. line
end

-- Suit names per owner (normalized name -> list of aboard suit names, with .away count when any suit is not aboard),
-- from one pass over Ownership.collect_suits().
function UI.suits_by_owner(suits, ownership)
    ownership = ownership or get_ownership()
    local by_owner = {}
    for _, entry in ipairs(suits or {}) do
        local key = ownership.normalize_name(entry.owner)
        if key ~= "" then
            local bucket = by_owner[key]
            if bucket == nil then
                bucket = {}
                by_owner[key] = bucket
            end
            if entry.away then
                bucket.away = (bucket.away or 0) + 1
            else
                bucket[#bucket + 1] = entry.name
            end
        end
    end
    return by_owner
end

-- "no suit", "Exosuit", "Exosuit, Diving Suit", or "Exosuit, Diving Suit +1" for three or more,
-- with " (N not aboard)" when any of the member's suits are away.
function UI.format_suit_list(names, away)
    names = names or {}
    local away_count = away
    if away_count == nil then away_count = names.away or 0 end
    local text
    if #names == 0 then
        text = "no suit"
    else
        text = table.concat({ names[1], names[2] }, ", ")
        if #names > 2 then text = text .. " +" .. (#names - 2) end
    end
    if away_count > 0 then
        text = text .. " (" .. away_count .. " not aboard)"
    end
    return text
end

UI.SUIT_SEPARATOR = " — " -- an em dash

-- restrict_to: on a multiplayer client without admin or captain rights, the player's own character name.
-- The picker then lists only that character, and Unassign is offered only for the player's own suit.
-- The server enforces the full rule (Net.check_permission, including the one-suit cap); the picker hides only the
-- choices it would always refuse.
-- suits_by_owner (from UI.suits_by_owner): when given, each label ends with the member's suits.
function UI.build_picker_entries(suit, crew_list, ownership, restrict_to, suits_by_owner)
    ownership = ownership or get_ownership()
    local current_owner = ownership.get_suit_owner(suit)
    local entries = {}
    for _, member in ipairs(crew_list or {}) do
        local name = type(member) == "string" and member or member.name
        local job = type(member) == "table" and member.job or nil
        local is_bot = type(member) == "table" and member.is_bot == true or false
        local is_current = current_owner ~= nil and ownership.same_owner(current_owner, name)
        -- Skip anyone but the player's own character when restricted: the server would refuse it.
        if restrict_to == nil or ownership.same_owner(name, restrict_to) then
            local label = (is_current and "* " or "") .. name
            if job ~= nil and job ~= "" then
                label = label .. " (" .. job .. ")"
            end
            if is_bot then
                label = label .. " [Bot]"
            end
            if suits_by_owner ~= nil then
                label = label .. UI.SUIT_SEPARATOR
                    .. UI.format_suit_list(suits_by_owner[ownership.normalize_name(name)])
            end
            entries[#entries + 1] = {
                name = name,
                label = label,
                is_current = is_current,
                is_bot = is_bot,
                job = job,
            }
        end
    end
    local can_unassign = current_owner ~= nil
        and (restrict_to == nil or ownership.same_owner(current_owner, restrict_to))
    return {
        suit_name = ownership.item_display_name(suit),
        current_owner = current_owner,
        entries = entries,
        can_unassign = can_unassign,
    }
end

-- Client side: the name to restrict the picker to, or nil for no restriction (singleplayer, an admin or captain,
-- or when the client's rights can't be read; the server then refuses what isn't allowed).
function UI.picker_restriction(AS)
    if try_call(function() return _G.Game.IsMultiplayer end) ~= true then return nil end
    local ok, privileged = pcall(function()
        local client = _G.Game.Client
        return client.HasPermission(_G.ClientPermissions.ConsoleCommands)
            or client.HasPermission(_G.ClientPermissions.ManageCampaign)
    end)
    if not ok or privileged == true then return nil end
    local controlled = try_call(function() return _G.Character.Controlled end)
    if controlled == nil or try_call(function() return controlled.IsDead end) == true then return nil end
    if AS.Net.is_captain(controlled) then return nil end
    return AS.Ownership.character_name(controlled)
end

-- Barotrauma runtime integration ------------------------------------------------------------------

UI.picker_frame = nil
UI.picker_suit = nil

local function key_hit(key_name)
    local ok, res = pcall(function() return _G.PlayerInput.KeyHit(_G.Keys[key_name]) end)
    return ok and res == true
end

local function key_down(key_name)
    local ok, res = pcall(function() return _G.PlayerInput.KeyDown(_G.Keys[key_name]) end)
    return ok and res == true
end

function UI.is_input_blocked()
    if try_call(function() return _G.GUI.KeyboardDispatcher.Subscriber end) ~= nil then
        return true
    end
    if try_call(function() return _G.Character.DisableControls end) == true then
        return true
    end
    if try_call(function() return _G.Game.Paused end) == true then
        return true
    end
    if try_call(function() return _G.GUI.PauseMenuOpen end) == true then
        return true
    end
    if try_call(function() return _G.GUI.SettingsMenuOpen end) == true then
        return true
    end
    if try_call(function() return _G.GUI.InputBlockingMenuOpen end) == true then
        return true
    end
    return false
end

-- Mod Settings page ---------------------------------------------------------------------------------------

-- The content package name, as filelist.xml gives it; settings are looked up per package.
UI.PACKAGE_NAME = "Assigned Suits"
UI.CHANGE_KEYS_TEXT = "Change the keys in Settings > Mod Settings > Assigned Suits."
UI.CHANGE_INDOOR_TEXT = "Change this in Settings > Mod Settings > Assigned Suits."
-- The JSON key each page key replaces, and the words used when the bound key's name can't be read.
local FALLBACK_FIELDS = { picker = "hotkey", suit_up = "suitUpHotkey" }
local KEY_WORDS = { picker = "the picker key", suit_up = "the suit-up key" }

-- The setting objects ({ picker, suit_up, indoor }) while the page is in force; nil while the JSON keys are used.
UI.settings = nil

local function first_line(err)
    return string.match(tostring(err), "^[^\r\n]*") or ""
end

local function find_package(AS)
    -- EnabledPackages.All is a C# collection: pairs() fails on it in game, to_array reads it by generic for.
    for _, package in ipairs(AS.Ownership.to_array(_G.ContentPackageManager.EnabledPackages.All)) do
        if package.Name == UI.PACKAGE_NAME then
            return package
        end
    end
    return nil
end

-- ConfigService.TryGetConfig<T>(package, internalName, out instance) (ILuaConfigService.cs:10): the generic type
-- comes first as a static userdata, and the out value is returned after the bool (as Hold Fire reads its page).
local function get_setting(kind, package, name)
    local found, setting = _G.ConfigService.TryGetConfig(kind, package, name)
    if not found or setting == nil then
        error("setting " .. name .. " not found", 0)
    end
    return setting
end

-- Settings exist before any script runs (PackageManagementService.cs, "Config/Settings are instanced in
-- LoadPackages()"). SettingControl and SettingBase.Boolean: LuaScriptManagementService.cs:397-420.
function UI.load_settings(AS)
    if _G.ConfigService == nil or _G.SettingControl == nil or _G.SettingBase == nil then
        error("no ConfigService in this LuaCs", 0)
    end
    local package = find_package(AS)
    if package == nil then
        error("package " .. UI.PACKAGE_NAME .. " not found", 0)
    end
    local loaded = {
        picker = get_setting(_G.SettingControl, package, "PickerKey"),
        suit_up = get_setting(_G.SettingControl, package, "SuitUpKey"),
        indoor = get_setting(_G.SettingBase.Boolean, package, "DismissIndoorSuits"),
    }
    -- Poll each key once, so an unusable setting switches to the JSON keys now, not at the first press or every
    -- frame. IsHit only reads the input state (SettingControl.cs:130-154).
    loaded.picker:IsHit()
    loaded.suit_up:IsHit()
    return loaded
end

-- Back to the JSON keys (and the JSON dismissIndoorSuits), with one line in the log.
function UI.use_json_keys(AS, why)
    UI.settings = nil
    AS.patches["KeySettings"] = "OFF: " .. why
    AS.log("key settings unavailable (" .. why .. "); using hotkey=" .. tostring(AS.Config.hotkey)
        .. ", suitUpHotkey=" .. tostring(AS.Config.suitUpHotkey) .. " from AssignedSuits.json")
end

function UI.install_settings(AS)
    local ok, loaded = pcall(UI.load_settings, AS)
    if not ok then
        UI.use_json_keys(AS, first_line(loaded))
        return
    end
    UI.settings = loaded
    AS.patches["KeySettings"] = "on"
end

-- which: "picker" or "suit_up". True on a hit of that key with no input blocked. A throw from the page's key
-- switches to the JSON keys once; the press is then read from the JSON key.
function UI.is_key_pressed(AS, which, input_blocked)
    if UI.settings ~= nil then
        if input_blocked then return false end
        local setting = UI.settings[which]
        local ok, hit = pcall(function() return setting:IsHit() end)
        if ok then return hit == true end
        UI.use_json_keys(AS, "IsHit failed: " .. first_line(hit))
    end
    return UI.is_hotkey_triggered(AS.Config, key_hit, key_down, input_blocked, FALLBACK_FIELDS[which])
end

-- The name of the key in use, for the load and status lines.
function UI.key_label(AS, which)
    if UI.settings == nil then
        return tostring(AS.Config[FALLBACK_FIELDS[which]])
    end
    local setting = UI.settings[which]
    local ok, name = pcall(function() return setting:GetStringValue() end)
    if ok and type(name) == "string" and name ~= "" then
        return name
    end
    return KEY_WORDS[which]
end

-- The page's "Take indoor suits off after a dismiss" when it decides: the page is in force and this game runs the
-- dismiss itself (singleplayer). nil otherwise, and on any read failure; the caller then uses the JSON value.
function UI.indoor_setting(AS)
    if UI.settings == nil then return nil end
    if try_call(function() return _G.Game.IsSingleplayer end) ~= true then return nil end
    local setting = UI.settings.indoor
    local ok, value = pcall(function() return setting.Value end)
    if ok and type(value) == "boolean" then return value end
    AS.log_once("DismissIndoorSuits setting", ok and ("not a boolean: " .. tostring(value)) or value)
    return nil
end

function UI.notify(text, is_error)
    local msg = tostring(text or "")
    pcall(function()
        if _G.GUI ~= nil and _G.GUI.AddMessage ~= nil and _G.Color ~= nil then
            local col = is_error and _G.Color(255, 110, 110) or _G.Color(255, 200, 100)
            _G.GUI.AddMessage(msg, col)
        end
    end)
end

function UI.close_picker()
    if UI.picker_frame ~= nil then
        pcall(function()
            if UI.picker_frame.ClearChildren ~= nil then
                UI.picker_frame.ClearChildren()
            end
            if UI.picker_frame.Parent ~= nil then
                UI.picker_frame.Parent.RemoveChild(UI.picker_frame)
            end
        end)
    end
    UI.picker_frame = nil
    UI.picker_suit = nil
end

function UI.open_picker(suit, AS)
    UI.close_picker()
    if suit == nil or _G.GUI == nil then return false end

    local parent_rect = try_call(function() return _G.GUI.Screen.Selected.Frame.RectTransform end)
    if parent_rect == nil then return false end

    local restrict_to = UI.picker_restriction(AS)
    -- If the suit list can't be read, the picker still opens, just without each member's suits.
    local suits_by_owner = try_call(function() return UI.suits_by_owner(AS.Ownership.collect_suits(), AS.Ownership) end)
    local model = UI.build_picker_entries(suit, AS.Ownership.get_crew_list(), AS.Ownership, restrict_to,
        suits_by_owner)
    local ok, err = pcall(function()
        local frame = _G.GUI.Frame(_G.GUI.RectTransform(_G.Vector2(0.3, 0.48), parent_rect, _G.GUI.Anchor.Center))
        frame.CanBeFocused = true
        UI.picker_frame = frame
        UI.picker_suit = suit

        local layout = _G.GUI.LayoutGroup(
            _G.GUI.RectTransform(_G.Vector2(0.92, 0.92), frame.RectTransform, _G.GUI.Anchor.Center)
        )
        layout.Stretch = true
        layout.RelativeSpacing = 0.02

        local header_row = _G.GUI.LayoutGroup(_G.GUI.RectTransform(_G.Vector2(1, 0.12), layout.RectTransform), true)
        header_row.Stretch = true

        _G.GUI.TextBlock(
            _G.GUI.RectTransform(_G.Vector2(0.84, 1), header_row.RectTransform),
            "Assign: " .. model.suit_name,
            nil, nil, _G.GUI.Alignment.CenterLeft, true
        )

        local close_btn = _G.GUI.Button(
            _G.GUI.RectTransform(_G.Vector2(0.16, 1), header_row.RectTransform),
            "X", _G.GUI.Alignment.Center, "GUIButtonSmall"
        )
        close_btn.OnClicked = function()
            UI.close_picker()
            return true
        end

        local status_text = model.current_owner and ("Current owner: " .. model.current_owner) or "Currently unassigned"
        _G.GUI.TextBlock(
            _G.GUI.RectTransform(_G.Vector2(1, 0.08), layout.RectTransform),
            status_text,
            nil, nil, _G.GUI.Alignment.CenterLeft, true
        )

        local list = _G.GUI.ListBox(_G.GUI.RectTransform(_G.Vector2(1, 0.66), layout.RectTransform))
        for _, entry in ipairs(model.entries) do
            local btn = _G.GUI.Button(
                _G.GUI.RectTransform(_G.Vector2(1, 0.14), list.Content.RectTransform),
                entry.label, _G.GUI.Alignment.CenterLeft, "GUIButtonSmall"
            )
            -- A long row (name, job and suits) is cut at the button's edge instead of spilling past it.
            pcall(function() btn.TextBlock.OverflowClip = true end)
            btn.OnClicked = function()
                local ok_assign, res, pending = AS.Net.assign_suit(suit, entry.name, AS)
                if not ok_assign then
                    UI.notify("Could not assign suit: " .. tostring(res), true)
                elseif not pending then
                    UI.notify("Assigned " .. model.suit_name .. " to " .. tostring(res) .. ".")
                end
                UI.close_picker()
                return true
            end
        end

        if #model.entries == 0 then
            _G.GUI.TextBlock(
                _G.GUI.RectTransform(_G.Vector2(1, 0.2), list.Content.RectTransform),
                "No living crew members found.",
                nil, nil, _G.GUI.Alignment.Center, true
            )
        end

        local unassign_btn = _G.GUI.Button(
            _G.GUI.RectTransform(_G.Vector2(1, 0.1), layout.RectTransform),
            "Unassign Suit", _G.GUI.Alignment.Center, "GUIButtonSmall"
        )
        unassign_btn.Enabled = model.can_unassign
        unassign_btn.OnClicked = function()
            local ok_clear, prev, pending = AS.Net.clear_suit(suit, AS)
            if not ok_clear then
                UI.notify("Could not unassign suit: " .. tostring(prev), true)
            elseif not pending then
                UI.notify(prev and ("Unassigned " .. model.suit_name .. " (was " .. prev .. ").")
                    or ("Unassigned " .. model.suit_name .. "."))
            end
            UI.close_picker()
            return true
        end
    end)

    if not ok then
        UI.close_picker()
        AS.log("could not open crew picker: " .. tostring(err))
        return false
    end
    return true
end

function UI.install(AS)
    UI.Ownership = AS.Ownership
    if not _G.CLIENT then return end
    UI.install_settings(AS)

    local patches = AS.patches

    local function register(name, class_name)
        local ok, err = pcall(function() LuaUserData.RegisterType(class_name) end)
        patches[name] = ok and "on" or ("FAILED: " .. tostring(err))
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

    register("reg_SlotReference", "Barotrauma.Inventory+SlotReference")
    register("reg_ColoredText", "Barotrauma.ColoredText")
    local ok_ct, ct_static = pcall(function()
        return LuaUserData.CreateStatic("Barotrauma.ColoredText", true)
    end)
    local ColoredTextCtor = (ok_ct and ct_static ~= nil and ct_static) or _G.ColoredText
    patches["static_ColoredText"] = ColoredTextCtor ~= nil and "on" or ("FAILED: " .. tostring(ct_static))

    local after = Hook.HookMethodType.After

    patch("GameScreenGUI", "Barotrauma.GameScreen", "AddToGUIUpdateList", nil, function()
        if UI.picker_frame ~= nil then
            local ok_add, err_add = pcall(function()
                UI.picker_frame.AddToGUIUpdateList(false, 0)
            end)
            if not ok_add then
                AS.log_once("GameScreenGUI", err_add)
            end
        end
    end, after)

    patch("SlotTooltip", "Barotrauma.Inventory+SlotReference", "GetTooltip", nil, function(_, ptable)
        if AS.Config.enableTooltip == false then return end
        local ok, result = pcall(function()
            local item = ptable["item"]
            if not AS.Ownership.is_diving_suit(item) then return nil end
            local owner = AS.Ownership.get_suit_owner(item)
            if owner == nil then return nil end
            local orig = ptable.OriginalReturnValue
            local base = ""
            if orig ~= nil then
                local nested = try_call(function() return orig.NestedStr end)
                base = nested ~= nil and tostring(nested) or tostring(orig)
            end
            local updated = UI.format_tooltip_text(base, owner)
            if updated == nil then return nil end
            return _G.RichString.Rich(updated)
        end)
        if not ok then
            AS.log_once("SlotTooltip", result)
            return
        end
        if result ~= nil then return result end
    end, after)

    local hud_texts_ok = register("reg_ItemTexts",
        "System.Collections.Generic.List`1[[Barotrauma.ColoredText, Barotrauma]]")
    if hud_texts_ok and ColoredTextCtor ~= nil then
        patch("WorldHudTexts", "Barotrauma.Item", "GetHUDTexts", nil, function(instance, ptable)
            if AS.Config.enableTooltip == false then return end
            local ok, err = pcall(function()
                if not AS.Ownership.is_diving_suit(instance) then return end
                local owner = AS.Ownership.get_suit_owner(instance)
                local texts = ptable.OriginalReturnValue
                if texts == nil then return end
                local target_prefix = "Assigned to: "
                local found_index = nil
                local count = try_call(function() return texts.Count end) or 0
                for i = 0, count - 1 do
                    local entry_text = try_call(function() return tostring(texts[i].Text) end) or ""
                    if string.sub(entry_text, 1, #target_prefix) == target_prefix then
                        found_index = i
                        break
                    end
                end
                if owner == nil then
                    if found_index ~= nil then
                        texts.RemoveAt(found_index)
                    end
                else
                    local line = target_prefix .. owner
                    if found_index ~= nil then
                        local existing_text = try_call(function() return tostring(texts[found_index].Text) end)
                        if existing_text ~= line then
                            texts[found_index] = ColoredTextCtor(line, _G.Color(255, 190, 90), false, false)
                        end
                    else
                        texts.Add(ColoredTextCtor(line, _G.Color(255, 190, 90), false, false))
                    end
                end
            end)
            if not ok then
                AS.log_once("WorldHudTexts", err)
            end
        end, after)
    end

    Hook.Add("think", "AssignedSuits.UIThink", function()
        local ok, err = pcall(function()
            if UI.picker_frame ~= nil then
                if try_call(function() return _G.Game.RoundStarted end) ~= true
                    or try_call(function() return UI.picker_suit.Removed end) == true
                    or key_hit("Escape")
                then
                    UI.close_picker()
                    return
                end
            end

            if try_call(function() return _G.Game.RoundStarted end) ~= true then return end
            if AS.SuitUp ~= nil and UI.is_key_pressed(AS, "suit_up", UI.is_input_blocked()) then
                local text = AS.SuitUp.request(AS)
                if text ~= nil then UI.notify(text) end
            end
            if UI.is_key_pressed(AS, "picker", UI.is_input_blocked()) then
                if UI.picker_frame ~= nil then
                    UI.close_picker()
                    return
                end
                local controlled = try_call(function() return _G.Character.Controlled end)
                local slot = try_call(function() return _G.Inventory.SelectedSlot end)
                local suit = UI.resolve_target_suit(controlled, slot, AS.Ownership)
                if suit == nil then
                    UI.notify("Hover a diving suit slot, focus a suit, or wear one to assign it.", true)
                    return
                end
                UI.open_picker(suit, AS)
            end
        end)
        if not ok then AS.log_once("UIThink", err) end
    end)

    Hook.Add("roundEnd", "AssignedSuits.UIRoundEnd", UI.close_picker)
end

return UI
