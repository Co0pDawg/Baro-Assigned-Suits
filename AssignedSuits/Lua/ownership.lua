-- Pure-Lua suit ownership, tag encoding, diving suit classification, and crew matching.
-- Ownership is keyed by persistent Character.Name / CharacterInfo.Name (case-insensitive)
-- and stored in Item.Tags with prefix "suitowner:" using percent-encoding so Barotrauma's
-- comma-separated tag serialization and campaign saves round-trip cleanly.

local Ownership = {}

Ownership.TAG_PREFIX = "suitowner:"

local SUIT_TAGS = {
    deepdiving = true,
    deepdivinglarge = true,
    divingsuit = true,
}

local EXCLUDED_TAGS = {
    oxygensource = true,
    oxygentank = true,
    oxygenitetank = true,
    divingsuitfuel = true,
    divingsuitcontainer = true,
    divingsuitcontainervertical = true,
    divingsuitcontainerhorizontal = true,
    divingsuitcontainerwindow = true,
    divingsuitlocker = true,
    divingmask = true,
    lightdiving = true,
}

local function try_call(fn, ...)
    local ok, a, b, c = pcall(fn, ...)
    if ok then return a, b, c end
    return nil
end
Ownership.try = try_call

function Ownership.trim(s)
    if type(s) ~= "string" then return "" end
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

-- Appends keep their own count: MoonSharp's # walks the table, so out[#out + 1] in a loop is quadratic (8000 items:
-- about 0.5 s against 20 ms).
function Ownership.to_array(list)
    local out, n = {}, 0
    if list == nil then return out end
    if type(list) == "table" then
        for i = 1, #list do
            local value = list[i]
            if value ~= nil then
                n = n + 1
                out[n] = value
            end
        end
        return out
    end
    -- C# collections: MoonSharp enumerates any IEnumerable used directly in a generic for (LuaCs's own
    -- CompatibilityLib does `for item in character.Inventory.AllItems do`). Calling GetEnumerator() from Lua fails
    -- in game (the enumerator type isn't registered), so it is only a fallback.
    local ok = pcall(function()
        for value in list do
            n = n + 1
            out[n] = value
        end
    end)
    if ok then return out end
    out, n = {}, 0
    pcall(function()
        local enum = list.GetEnumerator()
        while enum.MoveNext() do
            local value = enum.Current
            if value ~= nil then
                n = n + 1
                out[n] = value
            end
        end
    end)
    return out
end

-- Unreserved ASCII bytes kept literal: A-Z a-z 0-9 - . _ ~ '
local function is_unreserved_byte(b)
    return (b >= 48 and b <= 57)
        or (b >= 65 and b <= 90)
        or (b >= 97 and b <= 122)
        or b == 39 -- '
        or b == 45 -- -
        or b == 46 -- .
        or b == 95 -- _
        or b == 126 -- ~
end

function Ownership.encode_name(name)
    local cleaned = Ownership.trim(tostring(name or ""))
    if cleaned == "" then return "" end
    return (string.gsub(cleaned, ".", function(ch)
        local b = string.byte(ch)
        if is_unreserved_byte(b) then
            return ch
        end
        return string.format("%%%02X", b)
    end))
end

function Ownership.decode_name(encoded)
    if type(encoded) ~= "string" then return "" end
    local decoded = string.gsub(encoded, "%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end)
    return Ownership.trim(decoded)
end

function Ownership.make_tag(owner_name)
    local encoded = Ownership.encode_name(owner_name)
    if encoded == "" then return nil end
    return Ownership.TAG_PREFIX .. encoded
end

function Ownership.parse_tag(tag)
    if type(tag) ~= "string" then return nil end
    local trimmed = Ownership.trim(tag)
    local prefix_len = #Ownership.TAG_PREFIX
    if string.lower(string.sub(trimmed, 1, prefix_len)) ~= Ownership.TAG_PREFIX then
        return nil
    end
    local rest = string.sub(trimmed, prefix_len + 1)
    local decoded = Ownership.decode_name(rest)
    if decoded == "" then return nil end
    return decoded
end

function Ownership.normalize_name(name)
    if type(name) ~= "string" then return "" end
    return string.lower(Ownership.trim(name))
end

function Ownership.same_owner(a, b)
    local na = Ownership.normalize_name(a)
    local nb = Ownership.normalize_name(b)
    return na ~= "" and na == nb
end

function Ownership.character_name(target)
    if target == nil then return nil end
    if type(target) == "string" then
        local trimmed = Ownership.trim(target)
        if trimmed ~= "" then return trimmed end
        return nil
    end
    local info_name = try_call(function()
        if target.Info ~= nil and target.Info.Name ~= nil then
            return tostring(target.Info.Name)
        end
        return nil
    end)
    if info_name ~= nil then
        local trimmed = Ownership.trim(info_name)
        if trimmed ~= "" then return trimmed end
    end
    local direct = try_call(function()
        if target.Name ~= nil then return tostring(target.Name) end
        return nil
    end)
    if direct ~= nil then
        local trimmed = Ownership.trim(direct)
        if trimmed ~= "" then return trimmed end
    end
    return nil
end

function Ownership.split_tags(tag_string)
    local out = {}
    if type(tag_string) ~= "string" or tag_string == "" then return out end
    for token in string.gmatch(tag_string, "[^,]+") do
        local trimmed = Ownership.trim(token)
        if trimmed ~= "" then
            out[#out + 1] = trimmed
        end
    end
    return out
end

local function collect_tags_from(source, out, seen)
    for _, raw in ipairs(Ownership.to_array(source)) do
        local s = Ownership.trim(tostring(raw))
        if s ~= "" and not seen[s] then
            seen[s] = true
            out[#out + 1] = s
        end
    end
end

-- Returns an array of current instance tags on `item` (preserves original casing).
function Ownership.get_instance_tags(item)
    if item == nil then return {} end
    local out, seen = {}, {}
    local raw_tags = try_call(function() return item.GetTags and item.GetTags() or nil end)
    if raw_tags ~= nil then
        collect_tags_from(raw_tags, out, seen)
    end
    local tag_str = try_call(function() return item.Tags end)
    if type(tag_str) == "string" and tag_str ~= "" then
        for _, t in ipairs(Ownership.split_tags(tag_str)) do
            if not seen[t] then
                seen[t] = true
                out[#out + 1] = t
            end
        end
    end
    return out
end

-- Returns an array of tags including Prefab.Tags when present (used for suit classification).
function Ownership.get_all_tags(item)
    local out = Ownership.get_instance_tags(item)
    local seen = {}
    for _, t in ipairs(out) do
        seen[string.lower(t)] = true
    end
    local prefab_tags = try_call(function() return item.Prefab and item.Prefab.Tags or nil end)
    if prefab_tags ~= nil then
        for _, raw in ipairs(Ownership.to_array(prefab_tags)) do
            local s = Ownership.trim(tostring(raw))
            local low = string.lower(s)
            if s ~= "" and not seen[low] then
                seen[low] = true
                out[#out + 1] = s
            end
        end
    end
    return out
end

local function slot_is_outer_clothes(slot_val)
    if slot_val == nil then return false end
    if type(slot_val) == "string" then
        return string.lower(slot_val) == "outerclothes"
    end
    if _G.InvSlotType ~= nil and _G.InvSlotType.OuterClothes ~= nil and slot_val == _G.InvSlotType.OuterClothes then
        return true
    end
    return string.find(string.lower(tostring(slot_val)), "outerclothes", 1, true) ~= nil
end

local function allows_outer_clothes(item)
    local allowed = try_call(function() return item.AllowedSlots end)
    if allowed == nil then
        return nil -- slot info unavailable (e.g. lightweight mock)
    end
    local slots = Ownership.to_array(allowed)
    if #slots == 0 then
        return nil -- couldn't read the slots; let the tags decide rather than reject every suit
    end
    for _, slot in ipairs(slots) do
        if slot_is_outer_clothes(slot) then
            return true
        end
    end
    return false
end

-- True only for diving suits (never oxygen tanks, diving masks, lockers, or tools).
function Ownership.is_diving_suit(item)
    if item == nil then return false end
    local tag_set = {}
    for _, tag in ipairs(Ownership.get_all_tags(item)) do
        local low = string.lower(tag)
        tag_set[low] = true
    end

    for excluded in pairs(EXCLUDED_TAGS) do
        if tag_set[excluded] then
            return false
        end
    end

    local has_suit_tag = false
    for suit_tag in pairs(SUIT_TAGS) do
        if tag_set[suit_tag] then
            has_suit_tag = true
            break
        end
    end

    local outer = allows_outer_clothes(item)
    if has_suit_tag then
        if outer ~= nil then return outer end
        return true
    end

    if tag_set["diving"] and not tag_set["smallitem"] then
        return outer == true
    end

    return false
end

function Ownership.get_suit_owner(item)
    if item == nil then return nil end
    for _, tag in ipairs(Ownership.get_instance_tags(item)) do
        local owner = Ownership.parse_tag(tag)
        if owner ~= nil then
            return owner
        end
    end
    return nil
end

local function remove_tag_from_item(item, tag)
    if type(item.RemoveTag) == "function" or try_call(function() return item.RemoveTag ~= nil end) then
        local ok = pcall(function()
            if _G.Identifier ~= nil then
                item.RemoveTag(_G.Identifier(tag))
            else
                item.RemoveTag(tag)
            end
        end)
        if ok then return true end
        local ok2 = pcall(function() item.RemoveTag(tag) end)
        if ok2 then return true end
    end
    return false
end

local function add_tag_to_item(item, tag)
    if type(item.AddTag) == "function" or try_call(function() return item.AddTag ~= nil end) then
        local ok = pcall(function() item.AddTag(tag) end)
        if ok then return true end
    end
    return false
end

local function rewrite_tags_string(item, remove_fn, extra_tag)
    local kept = {}
    local seen = {}
    for _, t in ipairs(Ownership.get_instance_tags(item)) do
        if not remove_fn(t) and not seen[t] then
            seen[t] = true
            kept[#kept + 1] = t
        end
    end
    if extra_tag ~= nil and not seen[extra_tag] then
        kept[#kept + 1] = extra_tag
    end
    local ok = pcall(function()
        item.Tags = table.concat(kept, ",")
    end)
    return ok
end

-- Adds one instance tag (AddTag, else a Tags-string rewrite). Returns true on success.
function Ownership.add_tag(item, tag)
    if item == nil then return false end
    if add_tag_to_item(item, tag) then return true end
    return rewrite_tags_string(item, function() return false end, tag)
end

-- Removes one instance tag, matched case-insensitively (RemoveTag, else a Tags-string rewrite).
function Ownership.remove_tag(item, tag)
    if item == nil then return false end
    if remove_tag_from_item(item, tag) then return true end
    local target = string.lower(tag)
    return rewrite_tags_string(item, function(t) return string.lower(t) == target end, nil)
end

function Ownership.clear_suit_owner(item)
    if item == nil then return false, "no item" end
    local prev = Ownership.get_suit_owner(item)
    local owner_tags = {}
    for _, tag in ipairs(Ownership.get_instance_tags(item)) do
        if Ownership.parse_tag(tag) ~= nil then
            owner_tags[#owner_tags + 1] = tag
        end
    end
    if #owner_tags == 0 then
        return true, nil
    end

    local removed_all = true
    for _, tag in ipairs(owner_tags) do
        if not remove_tag_from_item(item, tag) then
            removed_all = false
        end
    end
    if not removed_all then
        local ok = rewrite_tags_string(item, function(t) return Ownership.parse_tag(t) ~= nil end, nil)
        if not ok then
            return false, "could not remove ownership tag"
        end
    end
    return true, prev
end

function Ownership.set_suit_owner(item, owner_or_char)
    if item == nil then return false, "no item" end
    local name = Ownership.character_name(owner_or_char)
    if name == nil then return false, "invalid owner name" end
    local new_tag = Ownership.make_tag(name)
    if new_tag == nil then return false, "could not encode owner name" end

    local existing_count = 0
    local existing_first = nil
    for _, tag in ipairs(Ownership.get_instance_tags(item)) do
        local parsed = Ownership.parse_tag(tag)
        if parsed ~= nil then
            existing_count = existing_count + 1
            if existing_first == nil then existing_first = parsed end
        end
    end
    if existing_count == 1 and existing_first == name then
        Ownership.keep_in_suit_index(item)
        return true, name
    end

    local ok_clear, clear_err = Ownership.clear_suit_owner(item)
    if not ok_clear then return false, clear_err end

    if not add_tag_to_item(item, new_tag) then
        local ok_str = rewrite_tags_string(item, function(t) return Ownership.parse_tag(t) ~= nil end, new_tag)
        if not ok_str then
            return false, "could not write ownership tag"
        end
    end
    Ownership.keep_in_suit_index(item)
    return true, name
end

function Ownership.item_display_name(item)
    if item == nil then return "Diving Suit" end
    local name = try_call(function()
        if item.Name ~= nil and tostring(item.Name) ~= "" then return tostring(item.Name) end
        if item.Prefab ~= nil and item.Prefab.Name ~= nil then return tostring(item.Prefab.Name) end
        if item.Prefab ~= nil and item.Prefab.Identifier ~= nil then return tostring(item.Prefab.Identifier) end
        return nil
    end)
    return name or "Diving Suit"
end

function Ownership.resolve_crew_member(query, crew_list)
    local q = Ownership.normalize_name(query)
    if q == "" then return nil, "empty" end
    crew_list = crew_list or {}

    local exact = nil
    local prefixes = {}
    local substrings = {}

    for _, entry in ipairs(crew_list) do
        local name = type(entry) == "string" and entry or entry.name
        local norm = Ownership.normalize_name(name)
        if norm == q then
            exact = entry
            break
        elseif string.sub(norm, 1, #q) == q then
            prefixes[#prefixes + 1] = entry
        elseif string.find(norm, q, 1, true) ~= nil then
            substrings[#substrings + 1] = entry
        end
    end

    if exact ~= nil then return exact, "exact" end
    if #prefixes == 1 then return prefixes[1], "prefix" end
    if #prefixes > 1 then return nil, "ambiguous", prefixes end
    if #substrings == 1 then return substrings[1], "substring" end
    if #substrings > 1 then return nil, "ambiguous", substrings end
    return nil, "not_found"
end

-- CharacterTeamType by value. LuaCs doesn't register this enum, so the game hands a TeamID to Lua as a number; it
-- would come as an object that prints its name if another mod registered the enum.
local TEAM_NAMES = { [0] = "None", [1] = "Team1", [2] = "Team2", [3] = "FriendlyNPC" }

-- A team's name ("Team1", "FriendlyNPC", ...), or nil when it can't be read.
function Ownership.team_of(owner)
    if owner == nil then return nil end
    local team = try_call(function() return owner.TeamID end)
    if team == nil then return nil end
    local text = try_call(function() return tostring(team) end)
    if text == nil then return nil end
    return TEAM_NAMES[tonumber(text)] or text
end

-- The crew's own team as text: the team of the character the player controls; with none, Team1 in singleplayer.
-- nil on a server and when it can't be told: both player teams then count (two player crews in multiplayer).
-- IsOnPlayerTeam alone is true for Team2 as well, the crew of an AI submarine in a sub-versus-sub mission.
function Ownership.local_team()
    local team = Ownership.team_of(try_call(function() return _G.Character.Controlled end))
    if team ~= nil then return team end
    if try_call(function() return _G.Game.IsSingleplayer end) == true then return "Team1" end
    return nil
end

-- True for a character on a player team and, when `team` is given, on that one. A character whose own team can't be
-- read counts.
function Ownership.on_crew_team(character, team)
    if try_call(function() return character.IsOnPlayerTeam end) ~= true then return false end
    if team == nil then return true end
    local own_team = Ownership.team_of(character)
    return own_team == nil or own_team == team
end

-- Gathers living crew members (players + bots) in the current game session: the crew's own team only
-- (local_team), so the picker and the name commands never list another submarine's crew.
function Ownership.get_crew_list()
    local entries = {}
    local seen = {}
    local team = Ownership.local_team()

    local function add_char(ch)
        if ch == nil then return end
        if team ~= nil then
            local own_team = Ownership.team_of(ch)
            if own_team ~= nil and own_team ~= team then return end
        end
        if try_call(function() return ch.IsDead end) == true then return end
        if try_call(function() return ch.IsHuman end) == false then return end
        local name = Ownership.character_name(ch)
        if name == nil then return end
        local norm = Ownership.normalize_name(name)
        if seen[norm] then return end
        seen[norm] = true
        local job = try_call(function()
            return ch.Info and ch.Info.Job and ch.Info.Job.Name and tostring(ch.Info.Job.Name) or nil
        end)
        local is_bot = try_call(function() return ch.IsBot end) == true
        entries[#entries + 1] = {
            name = name,
            job = job,
            is_bot = is_bot,
            character = ch,
        }
    end

    local crew_mgr = try_call(function()
        return _G.Game and _G.Game.GameSession and _G.Game.GameSession.CrewManager or nil
    end)
    if crew_mgr ~= nil then
        for _, ch in ipairs(Ownership.to_array(try_call(function() return crew_mgr.GetCharacters() end))) do
            add_char(ch)
        end
    end

    local char_list = try_call(function() return _G.Character and _G.Character.CharacterList or nil end)
    if char_list ~= nil then
        for _, ch in ipairs(Ownership.to_array(char_list)) do
            if Ownership.on_crew_team(ch, team) then
                add_char(ch)
            end
        end
    end

    table.sort(entries, function(a, b)
        if a.is_bot ~= b.is_bot then return not a.is_bot end
        return Ownership.normalize_name(a.name) < Ownership.normalize_name(b.name)
    end)

    return entries
end

function Ownership.suit_location_hint(item)
    if item == nil then return "unknown" end
    local container_name = try_call(function()
        local c = item.Container
        if c ~= nil then return tostring(c.Name) end
        return nil
    end)
    local hull_name = try_call(function()
        local h = item.CurrentHull
        if h ~= nil and h.DisplayName ~= nil then return tostring(h.DisplayName) end
        return nil
    end)
    local wearer = try_call(function()
        local inv = item.ParentInventory
        if inv == nil or inv.Owner == nil then return nil end
        local owner = inv.Owner
        if owner.Info ~= nil or owner.IsHuman ~= nil then
            return Ownership.character_name(owner)
        end
        return nil
    end)
    if wearer ~= nil then return "carried by " .. wearer end
    if container_name and hull_name then
        return container_name .. " (" .. hull_name .. ")"
    elseif container_name then
        return container_name
    elseif hull_name then
        return hull_name
    end
    return "on floor"
end

-- How many entries `list` (a C# collection or a table) has, and the array of them when they had to be read. `state`
-- remembers the way that worked: mode "Count" reads list.Count; mode "enumeration" (Count can't be read) reads the
-- list once into a table with `enumerate` (default to_array), touching no item. Count is not tried again in that mode.
-- In enumeration mode the list is read at most once every ENUMERATION_CHECK_SECONDS: find_home asks on every
-- container search, which the game makes every frame, and reading a few thousand entries each frame is the stutter
-- this index exists to remove. A change in the list is then seen up to that much later.
Ownership.ENUMERATION_CHECK_SECONDS = 1

function Ownership.list_size(list, state, enumerate)
    if state.mode ~= "enumeration" then
        local count = try_call(function() return list.Count end)
        if type(count) == "number" then
            state.mode = "Count"
            return count, nil
        end
    elseif state.count ~= nil then
        local now = Ownership.clock()
        if now >= state.at and now - state.at < Ownership.ENUMERATION_CHECK_SECONDS then
            return state.count, nil
        end
    end
    state.mode = "enumeration"
    local values = (enumerate or Ownership.to_array)(list)
    state.count, state.at = #values, Ownership.clock()
    return state.count, values
end

-- The diving suits and deepdiving items in Item.ItemList, kept between calls (a modded sub has thousands of items).
-- Rebuilt when there is none, when the item count changed (index_is_current), when SUIT_INDEX_SECONDS have passed, or
-- after invalidate_suit_index (round start and end, assignedsuits reload, assigning a suit the index lacks). Seconds
-- come from Ownership.clock (MoonSharp's os.clock is wall time since load).
--
-- A rebuild reads every item, 60 to 125 ms on a big outpost, and the count there changes all the time as things are
-- made and used up. So once the item.created hook is on (created_items_tracked), new items are queued and only those
-- are read; a lower count only drops the removed items, and a higher one than the queue explains rebuilds.
Ownership.SUIT_INDEX_SECONDS = 300
Ownership.MAX_CREATED_ITEMS = 2000
Ownership.created_items_tracked = false
Ownership.clock = os.clock
local suit_index_cache = nil
local suit_count_state = {}

-- The tags is_diving_suit can accept (SUIT_TAGS and "diving"). "deepdiving" is first so one check feeds both lists.
local PREFILTER_TAGS = { "deepdiving", "deepdivinglarge", "divingsuit", "diving" }

-- Item.HasTag reads the instance and the prefab tags (Item.cs, HasTag(Identifier)); LuaCs turns the string into an
-- Identifier, which compares case-insensitively. Raises when HasTag can't be called.
-- Returns (has_deepdiving, has_prefilter_tag).
local function prefilter_item(item)
    local dd = item.HasTag("deepdiving")
    if dd == true then return true, true end
    if dd ~= false then return false, true end
    for i = 2, #PREFILTER_TAGS do
        if item.HasTag(PREFILTER_TAGS[i]) ~= false then return false, true end
    end
    return false, false
end

-- item.created, for an index (the suits here, the suit lockers in homelocker.lua): queues `item` for its next read.
-- The item's tags may not be loaded yet, so nothing is read here. Returns the index to keep, or nil when the queue is
-- too long to be worth keeping (a rebuild is due then).
function Ownership.queue_created_item(index, item)
    if index == nil then return nil end
    index.created_count = (index.created_count or 0) + 1
    index.created = index.created or { n = 0 }
    index.created.n = index.created.n + 1
    index.created[index.created.n] = item
    if index.created.n > Ownership.MAX_CREATED_ITEMS then return nil end
    return index
end

-- Whether `index`, last matched to its list at index.count entries, still covers a list that now has `count`.
function Ownership.index_is_current(index, count)
    if not Ownership.created_items_tracked then return count == index.count end
    return count <= index.count + (index.created_count or 0)
end

-- `list` (with its length in n) without the items that no longer exist: a new table, as a caller may still be walking
-- the old one.
local function without_removed(list)
    local out = { n = 0 }
    for i = 1, list.n do
        local item = list[i]
        if try_call(function() return item.Removed end) ~= true then
            out.n = out.n + 1
            out[out.n] = item
        end
    end
    return out
end

-- Appends to a list that keeps its length in n (see to_array).
function Ownership.append(list, item)
    list.n = list.n + 1
    list[list.n] = item
end

-- Brings a current index up to date: drops removed items from the lists named in `names` (the game gives a removed
-- item's ID to the next new one, and some callers compare by ID) and passes each queued item to add(index, item).
-- `fresh` means `count` was read just now: the index then matches the list at that count, so only a creation missed
-- since this read could hide behind a removal.
function Ownership.update_index(index, count, fresh, names, add)
    local created = index.created
    if created == nil and count == index.count then
        if fresh then index.created_count = 0 end -- items made and used up between two fresh counts
        return
    end
    for _, name in ipairs(names) do index[name] = without_removed(index[name]) end
    index.created = nil
    if created ~= nil then
        for i = 1, created.n do
            local item = created[i]
            if try_call(function() return item.Removed end) ~= true then add(index, item) end
        end
    end
    if fresh then index.count, index.created_count = count, 0 end
end

function Ownership.note_created_item(item)
    suit_index_cache = Ownership.queue_created_item(suit_index_cache, item)
end

function Ownership.invalidate_suit_index()
    suit_index_cache = nil
    suit_count_state = {}
end

-- "Count" or "enumeration": how the suit index reads the item count (nil before its first read).
function Ownership.suit_count_mode()
    return suit_count_state.mode
end

-- After an assign: a suit the current index lacks (it appeared without the item count changing) drops the index, so
-- the next read lists it.
function Ownership.keep_in_suit_index(item)
    local cache = suit_index_cache
    if cache == nil then return end
    for _, queued in ipairs(cache.created or {}) do
        if queued == item then return end -- the next read lists it
    end
    local id = try_call(function() return item.ID end)
    for _, suit in ipairs(cache.suits) do
        if suit == item or (id ~= nil and try_call(function() return suit.ID end) == id) then return end
    end
    Ownership.invalidate_suit_index()
end

-- Adds `item` to the index lists it belongs in.
local function add_to_suit_index(cache, item)
    -- Cheap prefilter first: only an item HasTag clears of every suit tag skips the full check.
    local ok, is_dd, hit = pcall(prefilter_item, item)
    -- An item whose HasTag raises goes in too, so the pressure gate's safety check sees it and fails safe.
    if not ok or is_dd then Ownership.append(cache.deepdiving, item) end
    if (not ok or hit) and Ownership.is_diving_suit(item) then Ownership.append(cache.suits, item) end
end

local SUIT_LISTS = { "suits", "deepdiving" }

local function suit_cache()
    local list = _G.Item ~= nil and _G.Item.ItemList or nil
    local count, values = Ownership.list_size(list, suit_count_state)
    local now = Ownership.clock()
    local cache = suit_index_cache
    if cache ~= nil and Ownership.index_is_current(cache, count) and now >= cache.at
        and now - cache.at < Ownership.SUIT_INDEX_SECONDS then
        Ownership.update_index(cache, count, suit_count_state.mode == "Count" or values ~= nil, SUIT_LISTS,
            add_to_suit_index)
        return cache
    end
    cache = { suits = { n = 0 }, deepdiving = { n = 0 }, count = count, at = now }
    for _, item in ipairs(values or Ownership.to_array(list)) do add_to_suit_index(cache, item) end
    suit_index_cache = cache
    return cache
end

-- The diving-suit items, oldest first. Removed items may be in it; callers check. Do not change the list.
-- Raises when Item.ItemList can't be read.
function Ownership.suit_index()
    return suit_cache().suits
end

-- Every item whose HasTag("deepdiving") is true, oldest first, built in the same pass and under the same
-- cache rules as suit_index. Removed items may be in it; callers check. Do not change the list.
function Ownership.deepdiving_index()
    return suit_cache().deepdiving
end

-- Same game object: userdata equality, else the ID.
local function same_entity(a, b)
    if a == nil or b == nil then return false end
    if a == b then return true end
    local id_a = try_call(function() return a.ID end)
    return id_a ~= nil and id_a == try_call(function() return b.ID end)
end

-- Readable name of a submarine: Info.DisplayName, then Info.Name, else nil.
local function submarine_name(sub)
    if sub == nil then return nil end
    for _, field in ipairs({ "DisplayName", "Name" }) do
        local text = try_call(function()
            local value = sub.Info[field]
            return value ~= nil and tostring(value) or nil
        end)
        local trimmed = Ownership.trim(text or "")
        if trimmed ~= "" then return trimmed end
    end
    return nil
end

-- True when `sub` is a crew submarine: Submarine.MainSub, any entry of Submarine.MainSubs, or a submarine whose
-- Info.IsPlayer is true and whose TeamID is the crew's (local_team; either player team when local_team is nil).
-- Returns false when positively not a crew submarine, or nil when a read raised so we fail open.
local function is_crew_submarine(sub)
    local ok_main, main_sub = pcall(function() return _G.Submarine.MainSub end)
    if not ok_main then return nil end
    if main_sub ~= nil and same_entity(main_sub, sub) then return true end

    local ok_mains, main_subs = pcall(function() return _G.Submarine.MainSubs end)
    if not ok_mains then return nil end
    for _, entry in ipairs(Ownership.to_array(main_subs)) do
        if same_entity(entry, sub) then return true end
    end

    local ok_info, info = pcall(function() return sub.Info end)
    if not ok_info then return nil end
    if info == nil then return false end

    local ok_player, is_player = pcall(function() return info.IsPlayer end)
    if not ok_player then return nil end
    if is_player ~= true then return false end

    local sub_team = Ownership.team_of(sub)
    if sub_team == nil then return nil end

    local local_team = Ownership.local_team()
    if local_team ~= nil then
        return sub_team == local_team
    end
    return sub_team == "Team1" or sub_team == "Team2"
end

-- The place check of away_reason (also for a dead body's submarine): nil on a crew sub (or
-- indeterminate), else "outside the sub", "at <name>" or
-- "at another station or sub".
local function place_away_reason(sub)
    if sub == nil then return "outside the sub" end
    local crew_sub = is_crew_submarine(sub)
    if crew_sub ~= false then return nil end
    local place = submarine_name(sub)
    if place ~= nil then return "at " .. place end
    return "at another station or sub"
end

-- Returns nil when the suit is aboard (or removed, or a read that decides it raises), else a short text saying why it
-- is away, and true when a living character outside the crew has it.
function Ownership.away_reason(item)
    if item == nil then return nil end
    local ok_rem, removed = pcall(function() return item.Removed end)
    if not ok_rem or removed == true then return nil end

    local ok_owner, root_owner = pcall(function() return item.GetRootInventoryOwner() end)
    if not ok_owner then return nil end

    local is_char = false
    if root_owner ~= nil and root_owner ~= item then
        local ok_type, res = pcall(function()
            return _G.LuaUserData.IsTargetType(root_owner, "Barotrauma.Character")
        end)
        if not ok_type then return nil end
        is_char = res == true
    end

    if is_char then
        local ok_dead, is_dead = pcall(function() return root_owner.IsDead end)
        if not ok_dead then return nil end
        if is_dead == true then
            local ok_sub, body_sub = pcall(function() return root_owner.Submarine end)
            if not ok_sub then return nil end
            local reason = place_away_reason(body_sub)
            if reason == nil then return nil end
            local body_name = Ownership.character_name(root_owner) or "someone"
            return "on " .. body_name .. "'s body, " .. reason
        end

        local ok_player, on_player_team = pcall(function() return root_owner.IsOnPlayerTeam end)
        if not ok_player or on_player_team == nil then return nil end
        if Ownership.on_crew_team(root_owner, Ownership.local_team()) then return nil end

        local holder_name = Ownership.character_name(root_owner) or "someone"
        local reason = "carried by " .. holder_name .. ", not crew"
        local ok_sub, holder_sub = pcall(function() return root_owner.Submarine end)
        if ok_sub and holder_sub ~= nil and is_crew_submarine(holder_sub) == false then
            local place = submarine_name(holder_sub)
            if place ~= nil then
                reason = reason .. ", at " .. place
            end
        end
        return reason, true
    end

    local ok_sub, sub = pcall(function() return item.Submarine end)
    if not ok_sub then return nil end
    if sub == nil then
        local ok_rc, root = pcall(function() return item.RootContainer end)
        if not ok_rc then return nil end
        if root ~= nil then
            local ok_rsub, rsub = pcall(function() return root.Submarine end)
            if not ok_rsub then return nil end
            sub = rsub
        end
    end
    return place_away_reason(sub)
end

local function suit_row(item)
    local away, taken = Ownership.away_reason(item)
    return {
        item = item,
        id = try_call(function() return item.ID end),
        name = Ownership.item_display_name(item),
        owner = Ownership.get_suit_owner(item),
        location = Ownership.suit_location_hint(item),
        away = away,
        taken = taken == true,
    }
end

-- With no list: every diving suit in the world, from suit_index (owner, name and location read fresh each call).
function Ownership.collect_suits(items)
    local suits = {}
    if items == nil then
        for _, item in ipairs(try_call(Ownership.suit_index) or {}) do
            if try_call(function() return item.Removed end) ~= true then
                suits[#suits + 1] = suit_row(item)
            end
        end
    else
        for _, item in ipairs(Ownership.to_array(items)) do
            local removed = try_call(function() return item.Removed end) == true
            if not removed and Ownership.is_diving_suit(item) then
                suits[#suits + 1] = suit_row(item)
            end
        end
    end
    table.sort(suits, function(a, b)
        local oa = Ownership.normalize_name(a.owner or "~")
        local ob = Ownership.normalize_name(b.owner or "~")
        if oa ~= ob then return oa < ob end
        return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
    end)
    return suits
end

return Ownership
