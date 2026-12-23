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

-- Item indexes: the suit index below and the locker index in homelocker.lua, kept between calls (a modded sub has
-- thousands of items). Reading Item.ItemList or Item.ContainerItems makes MoonSharp copy the whole C# list into a new
-- Lua table on every read of the property (about 4,000 items: 1.8 ms on average, up to 23 ms), and that table has no
-- Count. So a call that finds an index never reads the list:
--  * With the item.created hook on (created_items_tracked), each new item is queued (its tags may not be loaded yet)
--    and classified on the next use, or by background_tick. Removed items are pruned whenever the queue is drained
--    (the game gives a removed item's ID to the next new item, which is always queued; some callers compare by ID),
--    and otherwise at most once every PRUNE_SECONDS. An index older than its age limit is still served while the
--    think hook (init.lua) rebuilds it: one read of the list in one frame, a walk of that copy in later frames under
--    INDEX_BUDGET_SECONDS a frame, then a swap. Without the think hook (Ownership.background false) it is rebuilt at
--    once, as is an index after an invalidation (round start and end, assignedsuits reload, assigning a suit the
--    index lacks).
--  * Without the item.created hook, the list is read at most once every ENUMERATION_CHECK_SECONDS; when its length
--    differs from the index's or the index is too old, the index is rebuilt from that read, so a change is seen up to
--    that much later.
-- Seconds come from each index's clock (MoonSharp's os.clock is wall time since load).
Ownership.SUIT_INDEX_SECONDS = 300
Ownership.ENUMERATION_CHECK_SECONDS = 1
Ownership.PRUNE_SECONDS = 1
-- Without the think hook, a queue longer than this drops the index (a rebuild is due); with it the queue is drained a
-- little every frame, and dropping the index mid-round would cost a whole rebuild in one call.
Ownership.MAX_CREATED_ITEMS = 2000
-- The background work's share of each frame, read with Ownership.clock every INDEX_CHUNK items; each frame makes at
-- least one chunk of progress.
Ownership.INDEX_BUDGET_SECONDS = 0.001
Ownership.INDEX_CHUNK = 16
Ownership.created_items_tracked = false
-- True while init.lua's think hook runs background_tick; an error there sets it false.
Ownership.background = false
Ownership.clock = os.clock

-- Stage timers for `assignedsuits perf`: count, total and worst milliseconds of each stage since round start.
Ownership.STAGES = {
    "suit list copy", "suit list chunk", "locker list copy", "locker list chunk", "synchronous suit build",
    "synchronous locker build", "suit queue drain", "locker queue drain",
    "reservation sync build", "reservation step", "scan list", "scan filter", "scan path", "settle",
    "pressure suit facts", "pressure scan",
}
-- Set while perf runs its own timings, which must not count.
Ownership.stages_paused = false
local stages = {}

function Ownership.stage_add(name, seconds)
    if Ownership.stages_paused or type(seconds) ~= "number" then return end
    local stage = stages[name]
    if stage == nil then
        stage = { count = 0, total = 0, worst = 0 }
        stages[name] = stage
    end
    local ms = seconds * 1000
    stage.count = stage.count + 1
    stage.total = stage.total + ms
    if ms > stage.worst then stage.worst = ms end
end

function Ownership.reset_stages()
    stages = {}
end

-- One stage's counters ({ count, total, worst }, in ms), or nil when it has not run since round start.
function Ownership.stage(name)
    return stages[name]
end

-- The stage counters as lines, the worst single call first; stages that did not run share one line.
function Ownership.stage_lines()
    local ran, idle = {}, {}
    for _, name in ipairs(Ownership.STAGES) do
        if stages[name] ~= nil then ran[#ran + 1] = name else idle[#idle + 1] = name end
    end
    table.sort(ran, function(a, b)
        if stages[a].worst ~= stages[b].worst then return stages[a].worst > stages[b].worst end
        return a < b
    end)
    local lines = { "Since the round started, worst single call first:" }
    for _, name in ipairs(ran) do
        local stage = stages[name]
        lines[#lines + 1] = string.format("  %s: worst %.2f ms, %d %s, %.1f ms in all", name, stage.worst,
            stage.count, stage.count == 1 and "call" or "calls", stage.total)
    end
    if #idle > 0 then lines[#lines + 1] = "  Not run: " .. table.concat(idle, ", ") .. "." end
    return lines
end

-- Appends to a list that keeps its length in n (see to_array).
function Ownership.append(list, item)
    list.n = list.n + 1
    list[list.n] = item
end

-- One read of a list property as (values, count): the table MoonSharp made (a new one on every read, so nobody else
-- holds it) as it is, and any other shape (an iterator) read into a table. Raises when that read fails, so that half a
-- list is never kept as an index.
local function snapshot(list)
    if type(list) == "table" then return list, #list end
    local out, n = {}, 0
    if list == nil then return out, n end
    for value in list do
        n = n + 1
        out[n] = value
    end
    return out, n
end

local function new_data(spec, now)
    local data = { at = now, pruned = now }
    for _, name in ipairs(spec.lists) do data[name] = { n = 0 } end
    return data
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

local function prune(spec, data, now)
    for _, name in ipairs(spec.lists) do data[name] = without_removed(data[name]) end
    data.pruned = now
end

-- Prunes `data`, then passes its queued items to spec.add, oldest first. With a deadline, stops once
-- Ownership.clock passes it (read after every INDEX_CHUNK items, so at least one chunk) and returns that last read.
local function drain(spec, data, now, deadline)
    local queue = data.queue
    prune(spec, data, now)
    local at, last, t = queue.first, queue.n, nil
    while at <= last do
        local stop = deadline ~= nil and math.min(at + Ownership.INDEX_CHUNK - 1, last) or last
        for i = at, stop do
            local item = queue[i]
            queue[i] = nil
            queue.first = i + 1
            if try_call(function() return item.Removed end) ~= true then spec.add(data, item) end
        end
        at = stop + 1
        if deadline ~= nil then
            t = Ownership.clock()
            if t >= deadline then break end
        end
    end
    if at > queue.n then data.queue = nil end
    Ownership.stage_add(spec.drain_stage, spec.clock() - now)
    return t
end

-- Builds the index from one read of its list, at once.
local function build_from(ix, now, values, count)
    local spec = ix.spec
    local data = new_data(spec, now)
    for i = 1, count do
        local item = values[i]
        if item ~= nil then spec.add(data, item) end
    end
    data.count = count
    ix.data, ix.job, ix.checked = data, nil, now
    Ownership.stage_add(spec.build_stage, spec.clock() - now)
    return data
end

local function build_now(ix, now)
    return build_from(ix, now, snapshot(ix.spec.read()))
end

-- Without the item.created hook: the list is read at most once every ENUMERATION_CHECK_SECONDS (see above).
local function fallback_get(ix)
    local spec = ix.spec
    local data = ix.data
    local now = spec.clock()
    if data == nil then return build_now(ix, now) end
    local checked = ix.checked
    if checked ~= nil and now >= checked and now - checked < Ownership.ENUMERATION_CHECK_SECONDS then return data end
    local values, count = snapshot(spec.read())
    if count == data.count and now >= data.at and now - data.at < spec.seconds() then
        ix.checked = now
        Ownership.stage_add(spec.copy_stage, spec.clock() - now)
        return data
    end
    return build_from(ix, now, values, count)
end

-- The index `ix` ({ spec = ... }; see SUIT_SPEC for the fields) as it stands now: its lists by spec.lists name.
-- Raises when the list can't be read.
function Ownership.index_get(ix)
    if not Ownership.created_items_tracked then return fallback_get(ix) end
    local spec = ix.spec
    local data = ix.data
    local now = spec.clock()
    if data == nil then return build_now(ix, now) end
    if now < data.at or now - data.at >= spec.seconds() then
        if not Ownership.background then return build_now(ix, now) end
        if ix.job == nil then ix.job = {} end -- background_tick reads the list next frame
    end
    if data.queue ~= nil then
        drain(spec, data, now, nil)
    elseif now < data.pruned or now - data.pruned >= Ownership.PRUNE_SECONDS then
        prune(spec, data, now)
    end
    return data
end

-- item.created, for an index: queues `item` for its next read (and for the rebuild under way, once it has read the
-- list). The item's tags may not be loaded yet, so nothing is read here.
function Ownership.index_note_created(ix, item)
    local data = ix.data
    if data == nil or not Ownership.created_items_tracked then return end
    local queue = data.queue
    if queue == nil then
        queue = { first = 1, n = 0 }
        data.queue = queue
    end
    Ownership.append(queue, item)
    local job = ix.job
    if job ~= nil and job.pending ~= nil then Ownership.append(job.pending, item) end
    if queue.n - queue.first >= Ownership.MAX_CREATED_ITEMS and not Ownership.background then
        ix.data, ix.job = nil, nil
    end
end

function Ownership.index_drop(ix)
    ix.data, ix.job, ix.checked = nil, nil, nil
end

-- Whether `item` waits in the queue of `data`: the next read lists it.
local function is_queued(data, item)
    local queue = data.queue
    if queue == nil then return false end
    for i = queue.first, queue.n do
        if queue[i] == item then return true end
    end
    return false
end

-- After `item` changed so that it now belongs in the index (a container got a home tag): adds it when the index has
-- neither listed nor queued it, and drops a rebuild under way, which may have passed it already.
function Ownership.index_keep(ix, item)
    local data = ix.data
    if data == nil then return end
    ix.job = nil
    if is_queued(data, item) then return end
    local id = try_call(function() return item.ID end)
    local list = data[ix.spec.lists[1]]
    for i = 1, list.n do
        local entry = list[i]
        if entry == item or (id ~= nil and try_call(function() return entry.ID end) == id
            and try_call(function() return entry.Removed end) ~= true) then
            return
        end
    end
    ix.spec.add(data, item)
end

-- Background rebuild, first frame: reads the list (only a step of a worker a search waits for runs
-- before it in that frame); items made from now on also go
-- to job.pending.
local function copy_step(ix)
    local spec = ix.spec
    local t0 = Ownership.clock()
    local values, count = snapshot(spec.read())
    ix.job = {
        values = values, count = count, cursor = 1, data = new_data(spec, spec.clock()),
        pending = { first = 1, n = 0 },
    }
    Ownership.stage_add(spec.copy_stage, Ownership.clock() - t0)
end

-- Background rebuild, later frames: classifies the copy until the deadline, then swaps the new index in with the
-- items made meanwhile queued, oldest first, and the items removed meanwhile pruned. Returns the last clock read.
local function walk_step(ix, deadline, t0)
    local spec, job = ix.spec, ix.job
    local values, data, count = job.values, job.data, job.count
    local at, t = job.cursor, t0
    while at <= count do
        local stop = math.min(at + Ownership.INDEX_CHUNK - 1, count)
        for i = at, stop do
            local item = values[i]
            if item ~= nil then spec.add(data, item) end
        end
        at = stop + 1
        t = Ownership.clock()
        if t >= deadline then break end
    end
    job.cursor = at
    Ownership.stage_add(spec.chunk_stage, t - t0)
    if at > count then
        job.values = nil
        data.count = count
        prune(spec, data, data.at)
        if job.pending.n >= job.pending.first then data.queue = job.pending end
        ix.data, ix.job = data, nil
    end
    return t
end

-- What background_tick keeps: indexes (1: suits, 2: the locker index) and other work (1: the reserved homes), each
-- { busy = function() -> true when it has work, waiting = function() -> true while a search waits for it,
-- run = function(deadline) -> last clock read, stop = function() }.
local indexes = {}
local workers = {}

function Ownership.register_index(slot, ix)
    indexes[slot] = ix
end

function Ownership.register_worker(slot, worker)
    workers[slot] = worker
end

local function index_busy(ix)
    return ix.job ~= nil or (ix.data ~= nil and ix.data.queue ~= nil)
end

-- Runs each worker a search waits for until `deadline` (at least one step each). Returns the last clock read, or nil
-- when none ran, and which ran.
local function run_waiting(deadline)
    local t, ran = nil, {}
    for slot, worker in ipairs(workers) do
        if worker.waiting() then
            t = worker.run(deadline) or Ownership.clock()
            ran[slot] = true
        end
    end
    return t, ran
end

-- The think hook's work, once a frame: a worker a search waits for goes first, at least one step every frame; a due
-- list read takes the rest of the frame; otherwise queues are drained, rebuilds walked and the other workers run,
-- sharing INDEX_BUDGET_SECONDS. With nothing to do it reads neither clock nor list.
function Ownership.background_tick()
    if not Ownership.background then return end
    local busy = false
    for _, ix in ipairs(indexes) do
        if ix.job ~= nil and ix.job.values == nil then
            run_waiting(Ownership.clock())
            copy_step(ix)
            return
        end
        busy = busy or index_busy(ix)
    end
    for _, worker in ipairs(workers) do busy = busy or worker.busy() end
    if not busy then return end
    local t = Ownership.clock()
    local deadline = t + Ownership.INDEX_BUDGET_SECONDS
    local waited, ran = run_waiting(deadline)
    local worked = waited ~= nil
    t = waited or t
    for _, ix in ipairs(indexes) do
        local data = ix.data
        if data ~= nil and data.queue ~= nil and not (worked and t >= deadline) then
            t = drain(ix.spec, data, ix.spec.clock(), deadline)
            worked = true
        end
        if ix.job ~= nil and not (worked and t >= deadline) then
            t = walk_step(ix, deadline, t)
            worked = true
        end
    end
    for slot, worker in ipairs(workers) do
        if not ran[slot] and worker.busy() and not (worked and t >= deadline) then
            t = worker.run(deadline) or Ownership.clock()
            worked = true
        end
    end
end

-- After an error in the think hook: no more background work; every index and the workers go back to working in the
-- calls that ask.
function Ownership.stop_background()
    Ownership.background = false
    for _, ix in ipairs(indexes) do ix.job = nil end
    for _, worker in ipairs(workers) do worker.stop() end
end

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

-- Adds `item` to the index lists it belongs in.
local function add_to_suit_index(data, item)
    -- Cheap prefilter first: only an item HasTag clears of every suit tag skips the full check.
    local ok, is_dd, hit = pcall(prefilter_item, item)
    -- An item whose HasTag raises goes in too, so the pressure gate's safety check sees it and fails safe.
    if not ok or is_dd then Ownership.append(data.deepdiving, item) end
    if (not ok or hit) and Ownership.is_diving_suit(item) then Ownership.append(data.suits, item) end
end

-- The suit index: the diving suits and deepdiving items in Item.ItemList (see above). spec fields: lists (the lists
-- each index entry has), read (reads the list property), add (classifies one item into the lists), seconds (the age
-- limit), clock, and the stage names for the timers.
local SUIT_SPEC = {
    lists = { "suits", "deepdiving" },
    read = function() return _G.Item ~= nil and _G.Item.ItemList or nil end,
    add = add_to_suit_index,
    seconds = function() return Ownership.SUIT_INDEX_SECONDS end,
    clock = function() return Ownership.clock() end,
    copy_stage = "suit list copy",
    chunk_stage = "suit list chunk",
    build_stage = "synchronous suit build",
    drain_stage = "suit queue drain",
}
local suit_ix = { spec = SUIT_SPEC }
Ownership.register_index(1, suit_ix)

function Ownership.note_created_item(item)
    Ownership.index_note_created(suit_ix, item)
end

function Ownership.invalidate_suit_index()
    Ownership.index_drop(suit_ix)
end

-- After an assign: a suit the current index lacks drops the index, so the next read lists it. It is not appended:
-- the lists are oldest first (the pressure gate stops at the first unsuitable suit), and only a read of the list
-- knows where it goes.
function Ownership.keep_in_suit_index(item)
    local data = suit_ix.data
    if data == nil then return end
    if is_queued(data, item) then return end
    local id = try_call(function() return item.ID end)
    local suits = data.suits
    for i = 1, suits.n do
        local suit = suits[i]
        if suit == item or (id ~= nil and try_call(function() return suit.ID end) == id
            and try_call(function() return suit.Removed end) ~= true) then
            return
        end
    end
    Ownership.invalidate_suit_index()
end

-- The diving-suit items, oldest first. Removed items may be in it; callers check. Do not change the list.
-- Raises when Item.ItemList can't be read.
function Ownership.suit_index()
    return Ownership.index_get(suit_ix).suits
end

-- Every item whose HasTag("deepdiving") is true, oldest first, built in the same pass and under the same
-- cache rules as suit_index. Removed items may be in it; callers check. Do not change the list.
function Ownership.deepdiving_index()
    return Ownership.index_get(suit_ix).deepdiving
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
