-- Home lockers (config homeLockers, default off): bots put an assigned diving suit back in its home locker instead
-- of the nearest suitable container. Runs on the server or in singleplayer only.
-- The home is a pair of tags, never item IDs (those are re-offset when a sub loads): the suit keeps
-- suithomeid:<token> for life, and its home locker carries suithome:<token>.

local HomeLocker = {}

HomeLocker.SUIT_PREFIX = "suithomeid:"
HomeLocker.LOCKER_PREFIX = "suithome:"
HomeLocker.LOCKER_TAG = "divingsuitcontainer"
HomeLocker.disabled = false
HomeLocker.authoritative = false
HomeLocker.path_broken = false
HomeLocker.reserve_off = false
-- Set when the automatic tidy failed (its hooks, or a run); until the next install nothing schedules it.
HomeLocker.auto_tidy_broken = false
-- Seconds, for the reserved-locker cache. MoonSharp's os.clock is wall time since load.
HomeLocker.clock = os.clock
HomeLocker.RESERVE_CACHE_SECONDS = 1

-- Character.FindItem's distance cutoff: AIObjective.GetDistanceFactor(suit position, target, 0, 5, 10000) is 0 from
-- here on, so vanilla never picks the container.
HomeLocker.MAX_ITEM_DISTANCE = 10000
local VERTICAL_DISTANCE_MULTIPLIER = 5

local STATUS_KEYS = {
    "HomeLockers", "HomeLockerContainer", "HomeLockerPutItem", "HomeLockerPath", "HomeLockerReserve",
    "HomeLockerAutoTidy",
}
-- The reservation's open container scans (see before_find), or nil when there are none and the frame budget is reset.
local scan = nil
local HEX = "0123456789abcdef"

local function ownership()
    return HomeLocker.Ownership
end

local function enabled(AS)
    return not HomeLocker.disabled and AS.Config ~= nil and AS.Config.homeLockers == true
end

-- A C# List arrives as a table (MoonSharp copies it on each read of the property), other C# collections as iterators;
-- tables are read by index. Never GetEnumerator.
-- Appends keep their own count (MoonSharp's # walks the table; see Ownership.to_array).
local function each(coll)
    local out, n = {}, 0
    if coll == nil then return out end
    if type(coll) == "table" then
        for i = 1, #coll do
            local value = coll[i]
            if value ~= nil then
                n = n + 1
                out[n] = value
            end
        end
        return out
    end
    for value in coll do
        n = n + 1
        out[n] = value
    end
    return out
end

-- Every container item in the world, read fresh (one copy of Item.ContainerItems; see Ownership.index_get).
local function container_items()
    if _G.Item == nil then return {} end
    return each(_G.Item.ContainerItems)
end

-- The containers survey, set_home and reserved_homes look at: each one that is a suit locker or carries a suithome
-- tag, oldest first except for a container set_home adds (at the end; no caller needs the order), kept between calls by
-- Ownership.index_get: with the item.created and think hooks on, Item.ContainerItems is not read while the index
-- stands; it is rebuilt in the background every LOCKER_INDEX_SECONDS, and at once after invalidate_locker_index
-- (clear_homes, round start and end, assignedsuits reload). Callers read the tags fresh. A home tag is
-- always in the raw Tags string (Item.Tags is the instance tag set), so every container carrying one is a candidate.
HomeLocker.LOCKER_INDEX_SECONDS = 300

-- A suit locker, or a container carrying a suithome tag.
local function is_locker_candidate(container)
    local tags = ownership().try(function() return container.Tags end)
    return (type(tags) == "string" and string.find(string.lower(tags), HomeLocker.LOCKER_PREFIX, 1, true) ~= nil)
        or HomeLocker.is_locker(container)
end

local function add_to_locker_index(data, container)
    if is_locker_candidate(container) then ownership().append(data.containers, container) end
end

local locker_ix = {
    spec = {
        lists = { "containers" },
        read = function() return _G.Item ~= nil and _G.Item.ContainerItems or nil end,
        add = add_to_locker_index,
        seconds = function() return HomeLocker.LOCKER_INDEX_SECONDS end,
        clock = function() return HomeLocker.clock() end,
        copy_stage = "locker list copy",
        chunk_stage = "locker list chunk",
        build_stage = "synchronous locker build",
        drain_stage = "locker queue drain",
    },
}

-- The reserved homes (see reserved_homes): the last complete set, the refresh under way, when it was last asked, and
-- since when a search has been waiting for a set (nil: none waits).
local reserve_cache = nil
local reserve_job = nil
local reserve_asked = nil
local reserve_wait = nil

-- After a change to the home tags: the set and its refresh go. A waiting search keeps its place, so repeated changes
-- cannot hold it past RESERVE_WAIT_SECONDS.
local function drop_reserved()
    reserve_cache, reserve_job = nil, nil
end

-- Forgets the reserved homes altogether, a waiting search included.
local function reset_reserved()
    reserve_cache, reserve_job, reserve_asked, reserve_wait = nil, nil, nil, nil
end

-- Drops the locker index and the reserved homes built on it (round start and end, a reload, clear_homes).
function HomeLocker.invalidate_locker_index()
    ownership().index_drop(locker_ix)
    reset_reserved()
end

function HomeLocker.note_created_item(item)
    ownership().index_note_created(locker_ix, item)
end

local function locker_candidates()
    return ownership().index_get(locker_ix).containers
end

-- The locker index (built when there is none); round start builds it inside the loading time.
function HomeLocker.locker_list()
    return locker_candidates()
end

-- Same item: userdata equality, else the session ID (fine for comparing; never stored).
local function same_item(a, b)
    if a == b then return true end
    if a == nil or b == nil then return false end
    local id_a = ownership().try(function() return a.ID end)
    return id_a ~= nil and id_a == ownership().try(function() return b.ID end)
end

local function has_tag(item, tag)
    local target = string.lower(tag)
    for _, t in ipairs(ownership().get_all_tags(item)) do
        if string.lower(t) == target then return true end
    end
    return false
end

-- The value after `prefix` on the first instance tag that starts with it (the colon included), lower-cased.
local function tag_value(item, prefix)
    for _, t in ipairs(ownership().get_instance_tags(item)) do
        local low = string.lower(t)
        if string.sub(low, 1, #prefix) == prefix then
            local value = string.sub(low, #prefix + 1)
            if string.match(value, "^%x%x%x%x%x%x%x%x$") then return value end
        end
    end
    return nil
end

function HomeLocker.new_token()
    local chars = {}
    for i = 1, 8 do
        local n = math.random(1, 16)
        chars[i] = string.sub(HEX, n, n)
    end
    return table.concat(chars)
end

function HomeLocker.get_token(suit)
    if suit == nil then return nil end
    return tag_value(suit, HomeLocker.SUIT_PREFIX)
end

-- Returns the suit's token, creating it once.
function HomeLocker.ensure_token(suit)
    local token = HomeLocker.get_token(suit)
    if token ~= nil then return token end
    token = HomeLocker.new_token()
    if not ownership().add_tag(suit, HomeLocker.SUIT_PREFIX .. token) then return nil end
    return token
end

-- An item tagged divingsuitcontainer (exact tag; the wrecked locker's wreckdivingsuitcontainer doesn't count).
-- Any read failure (a Character owner, say) means "not a locker".
function HomeLocker.is_locker(item)
    if item == nil then return false end
    return ownership().try(function() return has_tag(item, HomeLocker.LOCKER_TAG) end) == true
end

-- Makes `locker` the suit's home: tags the locker and removes the token from every other container (each one carrying
-- a home tag is in the locker index). The index is kept, with the locker added; the reserved homes are dropped.
function HomeLocker.set_home(suit, locker)
    local token = HomeLocker.ensure_token(suit)
    if token == nil then return false, "could not tag the suit" end
    local home_tag = HomeLocker.LOCKER_PREFIX .. token
    local candidates = locker_candidates()
    for i = 1, candidates.n do
        local container = candidates[i]
        if not same_item(container, locker) and has_tag(container, home_tag) then
            ownership().remove_tag(container, home_tag)
        end
    end
    drop_reserved() -- the suithome tags change
    if not has_tag(locker, home_tag) and not ownership().add_tag(locker, home_tag) then
        return false, "could not tag the locker"
    end
    ownership().index_keep(locker_ix, locker)
    return true
end

-- The container carrying the suit's home tag, or nil. Searches the locker index: every container with a home tag is
-- in it (after_find runs this on every container search for an assigned suit).
function HomeLocker.find_home(suit)
    local token = HomeLocker.get_token(suit)
    if token == nil then return nil end
    local home_tag = HomeLocker.LOCKER_PREFIX .. token
    for _, container in ipairs(locker_candidates()) do
        if has_tag(container, home_tag) then return container end
    end
    return nil
end

-- "<locker name> (<hull>)" for the suit's home, or nil. Only where the data exists (server or singleplayer).
function HomeLocker.home_label(suit)
    if not HomeLocker.authoritative then return nil end
    local home = HomeLocker.find_home(suit)
    if home == nil or home.Removed == true then return nil end
    local name = ownership().item_display_name(home)
    local hull = ownership().try(function()
        local h = home.CurrentHull
        if h ~= nil and h.DisplayName ~= nil then return tostring(h.DisplayName) end
        return nil
    end)
    if hull ~= nil then return name .. " (" .. hull .. ")" end
    return name
end

function HomeLocker.disable(AS, context, err)
    HomeLocker.disabled = true
    scan = nil
    for _, name in ipairs(STATUS_KEYS) do
        local current = AS.patches[name]
        if current == nil or current == "on" then
            AS.patches[name] = "OFF: disabled after an error in " .. context .. "; bots use vanilla containers"
        end
    end
    AS.log_once(context, err)
end

-- Assigning a suit that sits directly in a suit locker makes that locker its home. A worn or loose suit gets none.
function HomeLocker.on_assigned(suit, AS)
    if HomeLocker.disabled or not HomeLocker.authoritative then return end
    local ok, err = pcall(function()
        local container = ownership().try(function() return suit.Container end)
        if not HomeLocker.is_locker(container) then return end
        local set, why = HomeLocker.set_home(suit, container)
        if not set then error(why) end
    end)
    if not ok then HomeLocker.disable(AS, "HomeLockerAssign", err) end
end

-- inventoryPutItem: a player putting an assigned suit in a suit locker moves its home there, whether or not
-- homeLockers is on (homes are always recorded, and used only while it's on). Bots and spawns (no user) never change
-- a home. Returns nothing, so the put always goes ahead.
function HomeLocker.on_put_item(inventory, item, user)
    if HomeLocker.disabled or not HomeLocker.authoritative then return end
    if user == nil or ownership().try(function() return user.IsPlayer end) ~= true then return end
    if item == nil or not ownership().is_diving_suit(item) or ownership().get_suit_owner(item) == nil then return end
    local locker = ownership().try(function() return inventory.Owner end)
    if not HomeLocker.is_locker(locker) then return end
    local set, why = HomeLocker.set_home(item, locker)
    if not set then error(why) end
end

-- Vanilla's filters on a container candidate, in Character.FindItem with FindSuitableContainer's arguments
-- (ignoreBroken, the ignored list, searchSubmarine = the suit's sub). Returns false, or vanilla's distance factor
-- (0 < factor <= 1) when the container passes. A false comes with the watch's reason as a second value (callers that
-- take one value never see it).
local function passes_find_item(home, suit, character, ignored_items)
    if home.IsInteractable(character) ~= true then return false, "not interactable" end
    for _, ignored in ipairs(each(ignored_items)) do
        if same_item(ignored, home) then return false, "unknown" end -- vanilla's ignored list says no why
    end
    local sub = home.Submarine
    if sub == nil then return false, "not on this sub" end
    if character.IsAllowedToInteractWithItemsOnSub(sub) ~= true then return false, "not interactable" end
    if home.CurrentHull == nil then return false, "unknown" end
    if home.Condition <= 0 then return false, "unknown" end
    local search_sub = suit.Submarine
    if search_sub == nil then search_sub = character.Submarine end
    if search_sub ~= nil and search_sub.IsEntityFoundOnThisSub(home, true) ~= true then
        return false, "not on this sub"
    end
    if character.IsItemTakenBySomeoneElse(home) == true then return false, "not interactable" end
    -- GetRootInventoryOwner is a character, or else RootContainer ?? the home: that item must be interactable too.
    local root_owner = home.GetRootInventoryOwner()
    if same_item(root_owner, home) or same_item(root_owner, home.RootContainer) then
        if root_owner.IsInteractable(character) ~= true then return false, "not interactable" end
    end
    -- GetDistanceFactor's v, from the suit's position to (root owner ?? home); a factor of 0 is never picked.
    local self_pos = suit.WorldPosition
    local target_pos = (root_owner or home).WorldPosition
    local dy = math.abs(self_pos.Y - target_pos.Y)
    if dy > 100 then dy = dy * VERTICAL_DISTANCE_MULTIPLIER else dy = 0 end
    local v = math.abs(self_pos.X - target_pos.X) + dy
    if v >= HomeLocker.MAX_ITEM_DISTANCE then return false, "too far" end
    return 1 - v / HomeLocker.MAX_ITEM_DISTANCE
end

-- Vanilla's priority function in FindSuitableContainer: 0 is never chosen; otherwise 10 (containable restrictions
-- defined), 5 (preferred), 2 (secondary preferred), 1 (no preferences, or none defined), 0.5 (fallback locker).
-- A 0 comes with the watch's reason as a second value.
local function priority_score(home, suit, character)
    if home.HasAccess(character) ~= true then return 0, "not interactable" end
    local inventory = home.OwnInventory
    if inventory == nil or inventory.Container == nil then return 0, "unknown" end
    if inventory.CanBePut(suit) ~= true then return 0, "full" end
    local root = home.RootContainer
    if root == nil then root = home end
    for _, component in ipairs(each(root.Components)) do
        local name = string.lower(tostring(component.Name))
        if name == "fabricator" or name == "deconstructor" then return 0, "priority 0" end
    end
    local container = inventory.Container
    local should, restrictions_defined = container.ShouldBeContained(suit)
    if should ~= true then return 0, "priority 0" end
    if restrictions_defined == true then return 10 end
    local preferred, preferences_defined, secondary = suit.IsContainerPreferred(container)
    if preferred == true then
        if preferences_defined ~= true then return 1 end
        if secondary == true then return 2 end
        return 5
    end
    if preferences_defined == true then
        if has_tag(home, "locker") then return 0.5 end -- Tags.FallbackLocker
        return 0, "priority 0"
    end
    return 1
end

local function passes_priority(home, suit, character)
    return priority_score(home, suit, character) > 0
end

-- Vanilla's reachability check in FindSuitableContainer, for a HumanAIController only. False when the path is
-- unreachable. The three node filters are nil (vanilla's can't be built in the sandbox), which is slightly more
-- permissive. A failing call switches only this check off: the home is then accepted as before.
local function reachable(home, character, AS)
    if HomeLocker.path_broken then return true end
    local ok, result = pcall(function()
        local ai = character.AIController
        if ai == nil or LuaUserData.IsTargetType(ai, "Barotrauma.HumanAIController") ~= true then return true end
        local steering = ai.PathSteering
        if steering == nil then return true end
        local path = steering.PathFinder.FindPath(character.SimPosition,
            _G.Submarine.GetRelativeSimPosition(character, home), character.Submarine,
            "AssignedSuits home locker", 0, nil, nil, nil, true, 0, nil, nil, character.CurrentHull)
        return path.Unreachable ~= true
    end)
    if ok then return result end
    HomeLocker.path_broken = true
    AS.patches["HomeLockerPath"] = "OFF: " .. tostring(result)
    AS.log_once("HomeLockerPath", result)
    return true
end

-- The home if vanilla could pick it right now, else nil.
local function usable_home(suit, character, ignored_items, AS)
    local home = HomeLocker.find_home(suit)
    if home == nil or home.Removed == true or character == nil then return nil end
    if not passes_find_item(home, suit, character, ignored_items) then return nil end
    if not passes_priority(home, suit, character) then return nil end
    if not reachable(home, character, AS) then return nil end
    return home
end

-- For the watch only: the first of usable_home's filters that `home` fails, as a reason (`gone`, `full`, `not on this
-- sub`, `not interactable`, `too far`, `priority 0` or `unknown`), or nil when it passes them. The path check is not
-- run: the caller already knows its answer. Changes nothing.
function HomeLocker.why_unusable(home, suit, character, ignored_items)
    if home == nil or home.Removed == true then return "gone" end
    if character == nil then return "unknown" end
    local factor, why = passes_find_item(home, suit, character, ignored_items)
    if not factor then return why end
    local score, low = priority_score(home, suit, character)
    if score <= 0 then return low end
    return nil
end

-- The suithome:<token> values on a container.
local function home_tokens(container)
    local out = {}
    local prefix = HomeLocker.LOCKER_PREFIX
    for _, t in ipairs(ownership().get_instance_tags(container)) do
        local low = string.lower(t)
        if string.sub(low, 1, #prefix) == prefix then
            local value = string.sub(low, #prefix + 1)
            if string.match(value, "^%x%x%x%x%x%x%x%x$") then out[#out + 1] = value end
        end
    end
    return out
end

-- Adds `item` to `suits` (token -> the suit carrying suithomeid:<token>) when it still exists, has an owner and is
-- aboard. Reads its Tags string once first; only suits get a suithomeid tag, through set_home.
local function add_live_home_suit(suits, item)
    local own = ownership()
    local tags = own.try(function() return item.Tags end)
    if type(tags) == "string" and string.find(string.lower(tags), HomeLocker.SUIT_PREFIX, 1, true) then
        local token = HomeLocker.get_token(item)
        if token ~= nil and item.Removed ~= true and own.get_suit_owner(item) ~= nil
            and own.away_reason(item) == nil then
            suits[token] = item
        end
    end
end

-- The suit index, or an empty list when there is no Item global.
local function suits_to_check()
    if _G.Item == nil then return { n = 0 } end
    return ownership().suit_index()
end

-- { container, tokens } for a container carrying suithome tags, else nil. Cheap prefilter on the raw Tags string; the
-- tag list is only split for containers that carry a home tag.
local function tagged_entry(container)
    local tags = ownership().try(function() return container.Tags end)
    if type(tags) == "string" and string.find(string.lower(tags), HomeLocker.LOCKER_PREFIX, 1, true) then
        local tokens = home_tokens(container)
        if #tokens > 0 then return { container = container, tokens = tokens } end
    end
    return nil
end

-- The tagged containers that hold a home for a live suit, with those suits.
local function join_homes(tagged, suits)
    local homes = {}
    for _, entry in ipairs(tagged) do
        local owners = {}
        for _, token in ipairs(entry.tokens) do
            if suits[token] ~= nil then owners[#owners + 1] = suits[token] end
        end
        if #owners > 0 then homes[#homes + 1] = { container = entry.container, suits = owners } end
    end
    return homes
end

-- Every container carrying a suithome tag of a live, assigned suit, with those suits, from the locker index; the suit
-- index is read only when some container carries a suithome tag. In one call.
local function build_reserved()
    local tagged = {}
    local candidates = locker_candidates()
    for i = 1, candidates.n do
        local entry = tagged_entry(candidates[i])
        if entry ~= nil then tagged[#tagged + 1] = entry end
    end
    if #tagged == 0 then return {} end
    local suits = {}
    local list = suits_to_check()
    for i = 1, list.n do add_live_home_suit(suits, list[i]) end
    return join_homes(tagged, suits)
end

-- Seconds: a set RESERVE_CACHE_SECONDS old is refreshed; with the think hook it is still served until
-- RESERVE_MAX_SECONDS while the refresh runs, RESERVE_STEP containers or suits per step. The think hook keeps
-- refreshing for RESERVE_IDLE_SECONDS after the last ask, then drops the set. A search that finds no set to serve waits
-- for the refresh at most RESERVE_WAIT_SECONDS; then the set is built in its call.
HomeLocker.RESERVE_MAX_SECONDS = 2
HomeLocker.RESERVE_IDLE_SECONDS = 5
HomeLocker.RESERVE_WAIT_SECONDS = 1
HomeLocker.RESERVE_STEP = 1

-- The reserved homes (see build_reserved). Vanilla calls FindSuitableContainer every frame while it searches, so the
-- set is kept and refreshed in steps by the think hook (Ownership.background_tick) once it is RESERVE_CACHE_SECONDS
-- old, and served meanwhile. With no set to serve (the first ask, after set_home, clear_homes, a reload, a round
-- start or a quiet spell) or one older than RESERVE_MAX_SECONDS, a search (may_wait) gets nil while the think hook
-- builds it, for at most RESERVE_WAIT_SECONDS; any other ask, a search waiting longer and every ask without the think
-- hook build it in the call (without the think hook, also once it is RESERVE_CACHE_SECONDS old).
local function reserved_homes(may_wait)
    local now = HomeLocker.clock()
    local own = ownership()
    local cache = reserve_cache
    reserve_asked = now
    if cache ~= nil then
        local age = now - cache.at
        if age < HomeLocker.RESERVE_CACHE_SECONDS then return cache.homes end
        if own.background and age < HomeLocker.RESERVE_MAX_SECONDS then
            if reserve_job == nil then reserve_job = { at = now, phase = "lockers" } end
            return cache.homes
        end
    end
    if may_wait and own.background then
        if reserve_wait == nil or now < reserve_wait then reserve_wait = now end
        if now - reserve_wait < HomeLocker.RESERVE_WAIT_SECONDS then
            if reserve_job == nil then reserve_job = { at = now, phase = "lockers" } end
            return nil
        end
    end
    reserve_job, reserve_wait = nil, nil
    cache = { at = now, homes = build_reserved() }
    reserve_cache = cache
    own.stage_add("reservation sync build", HomeLocker.clock() - now)
    return cache.homes
end

-- One step of the refresh: RESERVE_STEP containers of the locker index, then RESERVE_STEP suits of the suit index
-- (only when a container carries a home tag), then the swap.
local function reserve_step(job)
    local list = job.list
    if list == nil then
        list = job.phase == "lockers" and locker_candidates() or suits_to_check()
        job.list, job.cursor = list, 1
        job.tagged = job.tagged or {}
        job.suits = job.suits or {}
    end
    local last = math.min(job.cursor + HomeLocker.RESERVE_STEP - 1, list.n)
    for i = job.cursor, last do
        if job.phase == "lockers" then
            local entry = tagged_entry(list[i])
            if entry ~= nil then job.tagged[#job.tagged + 1] = entry end
        else
            add_live_home_suit(job.suits, list[i])
        end
    end
    job.cursor = last + 1
    if job.cursor <= list.n then return end
    job.list = nil
    if job.phase == "lockers" and #job.tagged > 0 then
        job.phase = "suits"
        return
    end
    reserve_cache = { at = job.at, homes = job.phase == "suits" and join_homes(job.tagged, job.suits) or {} }
    reserve_job, reserve_wait = nil, nil
end

-- The think hook's share for the reserved homes: starts a refresh when the set is old or a search waits for one and
-- it was asked for lately, and runs its steps until `deadline` (Ownership.clock; at least one step). Returns the last
-- clock read, or nil.
local function reserve_tick(deadline)
    if HomeLocker.disabled or HomeLocker.reserve_off then
        reset_reserved()
        return nil
    end
    if reserve_job == nil then
        local now = HomeLocker.clock()
        if reserve_asked == nil or now < reserve_asked or now - reserve_asked >= HomeLocker.RESERVE_IDLE_SECONDS
            or (reserve_cache == nil and reserve_wait == nil) then
            reset_reserved()
            return nil
        end
        if reserve_cache ~= nil and now - reserve_cache.at < HomeLocker.RESERVE_CACHE_SECONDS then return nil end
        reserve_job = { at = now, phase = "lockers" }
    end
    local own = ownership()
    local t0 = own.clock()
    local t
    repeat
        reserve_step(reserve_job)
        t = own.clock()
    until reserve_job == nil or t >= deadline
    own.stage_add("reservation step", t - t0)
    return t
end

-- The reserved homes: { container, suits } for each home held for a live, assigned suit; built in the call when there
-- is none to serve (before_find waits for the think hook instead).
function HomeLocker.reserved_homes()
    return reserved_homes(false)
end

-- What an error in the refresh does: install sets it to switch off the reservation.
local on_reserve_error = nil

-- waiting: a search waits for the set, so background_tick gives it a step first, every frame. An error switches off
-- only the reservation, not the upkeep of the indexes.
local RESERVE_WORKER = {
    busy = function() return reserve_job ~= nil or reserve_asked ~= nil end,
    waiting = function() return reserve_wait ~= nil end,
    run = function(deadline)
        local done, result = pcall(reserve_tick, deadline)
        if done then return result end
        reset_reserved()
        if on_reserve_error == nil then error(result, 0) end
        on_reserve_error(result)
        return nil
    end,
    stop = function() reserve_job, reserve_wait = nil, nil end,
}

-- Empty slots in a container. When the capacity can't be read it counts as one slot, so the container is held.
local function free_slots(container)
    local inventory = container.OwnInventory
    local capacity = inventory ~= nil and inventory.Capacity or nil
    if type(capacity) ~= "number" then return 1 end
    local free = 0
    for index = 0, capacity - 1 do
        if inventory.GetItemAt(index) == nil then free = free + 1 end
    end
    return free
end

-- The containers reserved against `item`. A home holds one slot for each of its live, assigned suits that is aboard
-- and out of it right now (`item` itself aside); it is reserved when taking `item` would eat into those slots. So a
-- five-suit locker that is one suit's home still takes spares in its other slots. Read fresh on every call, from
-- `homes` (see reserved_homes).
local function reserved_against(item, homes)
    local out = {}
    for _, home in ipairs(homes) do
        local away = 0
        for _, suit in ipairs(home.suits) do
            if not same_item(suit, item) and not same_item(suit.Container, home.container) then away = away + 1 end
        end
        if away > 0 and free_slots(home.container) <= away then out[#out + 1] = home.container end
    end
    return out
end

local function contains_item(list, item)
    for _, entry in ipairs(list) do
        if same_item(entry, item) then return true end
    end
    return false
end

-- The reservation's choice is vanilla's without the reserved containers: its filters and score times distance (ties
-- go to the earlier container), then the path check, best first. With hundreds of containers that took up to 129 ms
-- in one call, so it runs as a scan job per bot and item, spread over frames. Steps: read the container list; filter
-- and score SCAN_CHUNK containers; take the best candidate left and check its path. The candidates are kept in a heap
-- in that order, so the sort is spread over the steps too (one table.sort of 400 took 24 ms on MoonSharp). The steps
-- of all jobs share one budget of SCAN_BUDGET_SECONDS per frame (between two think calls), read with HomeLocker.clock
-- between steps.
HomeLocker.SCAN_BUDGET_SECONDS = 0.002
HomeLocker.SCAN_CHUNK = 8
-- A job nobody asked about for this long is dropped. A bot waiting for an answer asks every frame
-- (HumanAIController.Update runs UnequipUnnecessaryItems each frame while findItemState is set), and otherwise every
-- reaction time (GetReactionTime: 0.225 to 0.375 s).
HomeLocker.SCAN_IDLE_SECONDS = 3

-- Drops every open scan and the frame budget; nothing is kept for later.
function HomeLocker.drop_scans()
    scan = nil
end

-- The number of open scans.
function HomeLocker.open_scans()
    return scan ~= nil and scan.n or 0
end

local function find_job(character, item)
    if scan == nil then return nil end
    for index = 1, scan.n do
        local job = scan.jobs[index]
        if same_item(job.bot, character) and same_item(job.item, item) then return job, index end
    end
    return nil
end

local function remove_job(index)
    table.remove(scan.jobs, index)
    scan.n = scan.n - 1
end

-- Candidate order: the higher score first, ties to the earlier container (indexes are unique, so the order is total).
local function is_better(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.index < b.index
end

-- A binary heap of candidates in job.heap[1..job.size], the best on top.
local function heap_push(job, candidate)
    local heap = job.heap
    job.size = job.size + 1
    local at = job.size
    heap[at] = candidate
    while at > 1 do
        local parent = math.floor(at / 2)
        if not is_better(heap[at], heap[parent]) then break end
        heap[at], heap[parent] = heap[parent], heap[at]
        at = parent
    end
end

local function heap_pop(job)
    local heap, size = job.heap, job.size
    if size == 0 then return nil end
    local top = heap[1]
    heap[1] = heap[size]
    heap[size] = nil
    size = size - 1
    job.size = size
    local at = 1
    while true do
        local best, left = at, at * 2
        if left <= size and is_better(heap[left], heap[best]) then best = left end
        if left + 1 <= size and is_better(heap[left + 1], heap[best]) then best = left + 1 end
        if best == at then break end
        heap[at], heap[best] = heap[best], heap[at]
        at = best
    end
    return top
end

-- Item.ContainerItems for a scan, read once: the table MoonSharp copies it into (a new one on every read, so nobody
-- else holds it) as it is, any other shape read into one.
local function scan_containers()
    if _G.Item == nil then return {} end
    local list = _G.Item.ContainerItems
    if type(list) == "table" then return list end
    return each(list)
end

local SCAN_STAGES = { list = "scan list", filter = "scan filter", path = "scan path" }

-- One step of a job; its phase becomes "done" with job.winner set (nil: no container) when it has an answer.
local function scan_step(job, AS)
    local stage = SCAN_STAGES[job.phase]
    local t0 = HomeLocker.clock()
    if job.phase == "list" then
        job.containers = scan_containers()
        job.count = #job.containers
        job.cursor = 1
        job.phase = "filter"
    elseif job.phase == "filter" then
        local containers = job.containers
        local last = math.min(job.cursor + HomeLocker.SCAN_CHUNK - 1, job.count)
        for index = job.cursor, last do
            local container = containers[index]
            if container ~= nil and container.Removed ~= true and not contains_item(job.reserved, container) then
                local factor = passes_find_item(container, job.item, job.bot, job.ignored)
                local score = factor and priority_score(container, job.item, job.bot) * factor or 0
                if score > 0 then heap_push(job, { container = container, score = score, index = index }) end
            end
        end
        job.cursor = last + 1
        if job.cursor > job.count then
            job.containers = nil
            job.phase = "path"
        end
    elseif job.phase == "path" then
        local candidate = heap_pop(job)
        if candidate == nil then
            job.phase = "done"
        elseif candidate.container.Removed ~= true and reachable(candidate.container, job.bot, AS) then
            job.winner = candidate.container
            job.phase = "done"
        end
    end
    if stage ~= nil then ownership().stage_add(stage, HomeLocker.clock() - t0) end
end

-- Runs steps of `job` until it has an answer or `budget` seconds have passed since `start`; with at_least_one, one
-- step even when that time is already up. Returns the number of steps.
local function run_job(job, AS, start, budget, at_least_one)
    local steps = 0
    while job.phase ~= "done" do
        if (steps > 0 or not at_least_one) and HomeLocker.clock() - start >= budget then break end
        scan_step(job, AS)
        steps = steps + 1
    end
    return steps
end

-- The winner still passes vanilla's filters and score against what holds now: not removed, not ignored, not reserved.
local function still_suitable(job, container, ignored, reserved)
    if container.Removed == true or contains_item(reserved, container) then return false end
    return passes_find_item(container, job.item, job.bot, ignored) ~= false
        and passes_priority(container, job.item, job.bot)
end

-- True when `was` holds a container that `now` does not.
local function has_dropped(was, now)
    for _, container in ipairs(was) do
        if not contains_item(now, container) then return true end
    end
    return false
end

-- "No container" makes a bot drop the item, so it must not rest on containers that were ignored or reserved when the
-- scan began and are not any more (or that only another caller ignores): then the scan starts over, once.
local function restart_once(job, ignored, reserved)
    if job.restarted or not (has_dropped(job.ignored, ignored) or has_dropped(job.reserved, reserved)) then
        return false
    end
    job.restarted = true
    job.ignored, job.reserved = ignored, reserved
    job.heap, job.size = {}, 0
    job.phase = "list"
    return true
end

-- Runs `job` within the budget and checks its winner. True and the container (nil: none) once it has an answer that
-- holds; a winner that no longer does gives way to the next candidate. False while it is still running.
local function settle(job, AS, start, budget, ignored, reserved)
    while true do
        run_job(job, AS, start, budget, false)
        if job.phase ~= "done" then return false end
        if job.winner == nil then
            if not restart_once(job, ignored, reserved) then return true, nil end
        elseif still_suitable(job, job.winner, ignored, reserved) then
            return true, job.winner
        else
            job.winner = nil
            job.phase = "path"
        end
    end
end

-- think: advances the open scans with what is left of this frame's budget, at least one step a frame, starting with
-- a different job each frame. Drops jobs nobody asked about for SCAN_IDLE_SECONDS, or whose bot died or whose bot or
-- item was removed, and every job when home lockers or the reservation are off.
function HomeLocker.scan_tick(AS)
    if scan == nil then return end
    if HomeLocker.disabled or HomeLocker.reserve_off or not enabled(AS) then
        scan = nil
        return
    end
    local start = HomeLocker.clock()
    local index = 1
    while index <= scan.n do
        local job = scan.jobs[index]
        if job.bot.Removed == true or job.bot.IsDead == true or job.item.Removed == true
            or start - job.asked >= HomeLocker.SCAN_IDLE_SECONDS then
            remove_job(index)
        else
            index = index + 1
        end
    end
    local budget = HomeLocker.SCAN_BUDGET_SECONDS - scan.spent
    local at_least_one = true
    for offset = 0, scan.n - 1 do
        local job = scan.jobs[(scan.turn + offset - 1) % scan.n + 1]
        if run_job(job, AS, start, budget, at_least_one) > 0 then at_least_one = false end
    end
    scan.turn = scan.turn + 1
    scan.spent = 0
    if scan.n == 0 then scan = nil end
end

-- Before HumanAIController.FindSuitableContainer (static, 5 parameters): bots keep other items out of an assigned
-- suit's home. When no reserved locker could take the item, vanilla runs untouched; so does an assigned suit that has
-- a home (the home, when usable, comes from the After hook; otherwise vanilla's pick stands, even another suit's
-- home). Otherwise vanilla is skipped and this bot's scan for this item runs within the frame budget (see
-- SCAN_BUDGET_SECONDS); the think hook carries it on. Until it has an answer the call returns false, vanilla's own
-- "still searching", with the out slot left null. Then, once: the best other container, or none (true with the out
-- slot left null, so the unequip paths drop the item and cleanup abandons it), and the job is dropped. The same
-- "still searching" comes while the think hook builds the reserved homes (see reserved_homes), an open scan job
-- kept. Writes only suitableContainer and the return value, never itemIndex or ignoredItems. Every write comes last,
-- so a throw writes nothing.
function HomeLocker.before_find(ptable, AS)
    if not enabled(AS) then
        scan = nil
        return
    end
    local item = ptable["containableItem"]
    local character = ptable["character"]
    if item == nil or character == nil then return end
    if ownership().is_diving_suit(item) and ownership().get_suit_owner(item) ~= nil
        and HomeLocker.get_token(item) ~= nil then
        return
    end
    local homes = reserved_homes(true)
    if homes == nil then
        local waiting = find_job(character, item)
        if waiting ~= nil then waiting.asked = HomeLocker.clock() end
        ptable.ReturnValue = false
        ptable.PreventExecution = true
        return
    end
    local reserved = reserved_against(item, homes)
    local wanted = false
    for _, container in ipairs(reserved) do
        local inventory = container.OwnInventory
        if container.Removed ~= true and inventory ~= nil and inventory.CanBePut(item) == true then
            wanted = true
            break
        end
    end
    local job, index = find_job(character, item)
    if not wanted then
        if job ~= nil then remove_job(index) end
        return
    end
    local ignored = each(ptable["ignoredItems"]) -- read once: it may be a one-shot iterator
    local start = HomeLocker.clock()
    if scan == nil then scan = { jobs = {}, n = 0, spent = 0, turn = 1 } end
    if job == nil then
        job = {
            bot = character, item = item, ignored = ignored, reserved = reserved, phase = "list", heap = {}, size = 0,
        }
        scan.n = scan.n + 1
        scan.jobs[scan.n] = job
        index = scan.n
    end
    job.asked = start
    local found, best = settle(job, AS, start, HomeLocker.SCAN_BUDGET_SECONDS - scan.spent, ignored, reserved)
    local spent = HomeLocker.clock() - start
    scan.spent = scan.spent + spent
    ownership().stage_add("settle", spent)
    if not found then
        ptable.ReturnValue = false
        ptable.PreventExecution = true
        return
    end
    remove_job(index)
    if best ~= nil then ptable["suitableContainer"] = best end
    ptable.ReturnValue = true
    ptable.PreventExecution = true
end

-- After HumanAIController.FindSuitableContainer (static, 5 parameters; it also runs after the Before patch skipped
-- vanilla): an assigned suit with a usable home goes there. Writes only suitableContainer and the return value, never
-- itemIndex or ignoredItems; otherwise the result stands.
function HomeLocker.after_find(ptable, AS)
    if not enabled(AS) then return end
    local item = ptable["containableItem"]
    if item == nil then return end
    if not ownership().is_diving_suit(item) or ownership().get_suit_owner(item) == nil
        or HomeLocker.get_token(item) == nil then
        return
    end
    local home = usable_home(item, ptable["character"], ptable["ignoredItems"], AS)
    if home ~= nil then
        ptable["suitableContainer"] = home
        ptable.ReturnValue = true
    end
end

-- Same sub: both are the same non-nil submarine.
local function same_sub(a, b)
    return a ~= nil and b ~= nil and same_item(a, b)
end

-- The lockers and suits that `homes` and `tidy` work on, so both number the lockers alike (in item-ID order). A
-- container tagged divingsuitcontainer or carrying a suithome tag is listed when it is some suit's home or is on the
-- same sub as one. Each suit (a collect_suits entry) gets: home (its home locker), claim (it has an owner and a
-- home, and is aboard), locker (the listed locker holding it), loose (in no inventory) and sub (its locker's
-- sub, else its own).
local function survey()
    local own = ownership()
    local found, by_token = {}, {}
    for _, container in ipairs(locker_candidates()) do
        if container.Removed ~= true then
            -- Raw Tags prefilter for the suithome tags only (instance tags, as in reserved_homes). The locker tag is
            -- still read with the prefab's tags, which the raw string may not carry.
            local tags = own.try(function() return container.Tags end)
            local tokens = {}
            if type(tags) == "string" and string.find(string.lower(tags), HomeLocker.LOCKER_PREFIX, 1, true) then
                tokens = home_tokens(container)
            end
            if #tokens > 0 or HomeLocker.is_locker(container) then
                found[#found + 1] = container
                for _, token in ipairs(tokens) do by_token[token] = container end
            end
        end
    end
    local suits = own.collect_suits()
    local homes = {}
    for _, suit in ipairs(suits) do
        local token = HomeLocker.get_token(suit.item)
        suit.home = token ~= nil and by_token[token] or nil
        suit.claim = suit.home ~= nil and suit.owner ~= nil and not suit.away
        if suit.home ~= nil and not contains_item(homes, suit.home) then homes[#homes + 1] = suit.home end
    end
    local lockers = {}
    for _, container in ipairs(found) do
        local listed = contains_item(homes, container)
        for _, home in ipairs(homes) do
            if listed then break end
            listed = same_sub(container.Submarine, home.Submarine)
        end
        if listed then lockers[#lockers + 1] = container end
    end
    table.sort(lockers, function(x, y) return (tonumber(x.ID) or 0) < (tonumber(y.ID) or 0) end)
    for _, suit in ipairs(suits) do
        local container = own.try(function() return suit.item.Container end)
        for _, locker in ipairs(lockers) do
            if same_item(locker, container) then
                suit.locker = locker
                break
            end
        end
        suit.loose = own.try(function() return suit.item.ParentInventory == nil end) == true
        if suit.locker ~= nil then
            suit.sub = suit.locker.Submarine
        else
            suit.sub = own.try(function() return suit.item.Submarine end)
        end
    end
    return lockers, suits
end

-- The held-slots rule (as in reserved_against): a locker keeps a free slot for each suit with a claim on it that is
-- out of it. While it has fewer, that many of the no-claim suits in it (aboard ones) are in the way, lowest
-- item ID first.
-- Returns the set of those suits.
local function in_the_way(lockers, suits)
    local out = {}
    for _, locker in ipairs(lockers) do
        local away, spares = 0, {}
        for _, suit in ipairs(suits) do
            if suit.claim and same_item(suit.home, locker) and not same_item(suit.locker, locker) then
                away = away + 1
            elseif not suit.claim and not suit.away and same_item(suit.locker, locker) then
                spares[#spares + 1] = suit
            end
        end
        local excess = away > 0 and away - free_slots(locker) or 0
        if excess > 0 then
            table.sort(spares, function(x, y) return (tonumber(x.id) or 0) < (tonumber(y.id) or 0) end)
            for index = 1, math.min(excess, #spares) do out[spares[index]] = true end
        end
    end
    return out
end

-- TryPutItem with no user, so on_put_item never moves a home. True, or false and why not.
local function put(locker, item)
    local ok, result = pcall(function() return locker.OwnInventory.TryPutItem(item, nil) end)
    if ok and result == true then return true end
    return false, ok and "it did not fit" or tostring(result)
end

-- After an F8 dismiss (SuitUp's indoor suits): puts a suit a bot wears straight into a locker on `sub`, the way tidy
-- moves suits (no user, so no home changes). Its home when it has a claim, the home is on `sub` and has a slot left
-- once each other suit of that home that is out holds one (the held-slots rule); else a suit locker on `sub` that is
-- no aboard suit's home and takes it (lowest item ID first). Returns the locker, or nil when none took it:
-- the suit stays on.
function HomeLocker.stow_worn_suit(suit, sub)
    local _, suits = survey()
    local claimed, entry = {}, nil
    for _, s in ipairs(suits) do
        if s.claim then claimed[#claimed + 1] = s.home end
        if same_item(s.item, suit) then entry = s end
    end
    if entry ~= nil and entry.claim and same_sub(entry.home.Submarine, sub) then
        local held = 0
        for _, s in ipairs(suits) do
            if s.claim and not same_item(s.item, suit) and same_item(s.home, entry.home)
                and not same_item(s.locker, entry.home) then
                held = held + 1
            end
        end
        if free_slots(entry.home) > held and put(entry.home, suit) then return entry.home end
    end
    local candidates = {}
    for _, container in ipairs(locker_candidates()) do
        if container.Removed ~= true and HomeLocker.is_locker(container) and not contains_item(claimed, container)
            and same_sub(container.Submarine, sub) then
            candidates[#candidates + 1] = container
        end
    end
    table.sort(candidates, function(x, y) return (tonumber(x.ID) or 0) < (tonumber(y.ID) or 0) end)
    for _, locker in ipairs(candidates) do
        if put(locker, suit) then return locker end
    end
    return nil
end

-- `assignedsuits perf`: first the stage timers since round start (Ownership.stage_lines), then how long the mod's
-- whole-sub scans take here, in milliseconds per run (HomeLocker.clock is wall time in the game). Each scan runs once
-- to warm up and then `runs` times; the survey and the reservation rebuild run with the suit and locker indexes warm.
-- Its own runs are not counted in the stage timers. Changes nothing but those caches, which it leaves freshly built
-- (the reserved homes are dropped and rebuilt on their next use).
function HomeLocker.perf(runs)
    runs = runs or 5
    local own = ownership()
    local lines = own.stage_lines()
    local function count(list)
        local ok, n = pcall(function() return #each(list) end)
        return ok and n or "?"
    end
    local function time(label, fn)
        local ok, err = pcall(fn)
        if not ok then
            lines[#lines + 1] = label .. ": failed: " .. tostring(err)
            return
        end
        local start = HomeLocker.clock()
        for _ = 1, runs do fn() end
        lines[#lines + 1] = string.format("%s: %.1f ms", label, (HomeLocker.clock() - start) * 1000 / runs)
    end
    local paused = own.stages_paused
    own.stages_paused = true
    local ok, err = pcall(function()
        local listed, suits = {}, {}
        pcall(function() listed, suits = survey() end)
        lines[#lines + 1] = "Items: " .. tostring(_G.Item ~= nil and count(_G.Item.ItemList) or "?")
            .. ", containers: " .. tostring(_G.Item ~= nil and count(_G.Item.ContainerItems) or "?")
            .. ", diving suits: " .. #suits .. ", suit lockers listed: " .. #listed .. ". Average of " .. runs
            .. " runs."
        time("Suit list (reads every item)", function()
            own.invalidate_suit_index()
            own.suit_index()
        end)
        time("Suit list, cached", function() own.suit_index() end)
        time("Locker list (reads every container)", function()
            own.index_drop(locker_ix)
            locker_candidates()
        end)
        time("Locker list, cached", function() locker_candidates() end)
        time("Locker and suit survey (each tidy, each homes report, each indoor suit put away)", function()
            survey()
        end)
        time("Home reservation rebuild (when bots start putting things away)", function()
            drop_reserved()
            reserved_homes(false)
        end)
        drop_reserved()
        local claimed = nil
        for _, suit in ipairs(suits) do
            if suit.claim and claimed == nil then claimed = suit.item end
        end
        if claimed ~= nil then
            time("Home lookup for an assigned suit (each container search by a bot holding one)", function()
                HomeLocker.find_home(claimed)
            end)
        else
            lines[#lines + 1] = "Home lookup for an assigned suit: no assigned suit with a home."
        end
        lines[#lines + 1] = "New items: "
            .. (own.created_items_tracked and "added as they are made"
                or ("found by reading the lists at most once every " .. own.ENUMERATION_CHECK_SECONDS .. " s"))
            .. "; background upkeep: " .. (own.background and "on" or "off") .. "."
        lines[#lines + 1] = "After an F8 dismiss the automatic tidy runs the survey every "
            .. HomeLocker.AUTO_TIDY_INTERVAL .. " seconds for " .. HomeLocker.AUTO_TIDY_WINDOW .. " seconds."
    end)
    own.stages_paused = paused
    if not ok then error(err, 0) end
    return lines
end

-- A report of the suit lockers for `assignedsuits homes`: which suits call each one home, what it holds now, and the
-- mix-ups that keep suits from going home. Lockers are numbered in item-ID order so two in one room can be told
-- apart. Server or singleplayer only (the home tags aren't synced to clients).
function HomeLocker.report()
    if not HomeLocker.authoritative then
        return { "Homes are only known on the server or in singleplayer." }
    end
    local own = ownership()
    local lockers, suits = survey()
    local number_of = {}
    for index, locker in ipairs(lockers) do number_of[locker] = index end
    local in_way = in_the_way(lockers, suits)
    local function describe(suit)
        return suit.name .. " -> " .. (suit.owner or "unassigned")
    end
    local homes_of, held_by, homeless = {}, {}, {}
    for _, suit in ipairs(suits) do
        if suit.home ~= nil then
            homes_of[suit.home] = homes_of[suit.home] or {}
            table.insert(homes_of[suit.home], suit)
        elseif suit.owner ~= nil and not suit.away then
            homeless[#homeless + 1] = suit
        end
        if suit.locker ~= nil then
            held_by[suit.locker] = held_by[suit.locker] or {}
            table.insert(held_by[suit.locker], suit)
        end
    end
    local lines, problems = {}, 0
    for index, locker in ipairs(lockers) do
        local capacity = own.try(function() return locker.OwnInventory.Capacity end)
        if type(capacity) ~= "number" then capacity = 1 end
        local label = own.item_display_name(locker)
        local hull = own.try(function() return tostring(locker.CurrentHull.DisplayName) end)
        if hull ~= nil then label = label .. " (" .. hull .. ")" end
        lines[#lines + 1] = "Locker " .. index .. ": " .. label .. ", " .. capacity
            .. (capacity == 1 and " slot" or " slots")
        local homes = homes_of[locker] or {}
        local assigned = {}
        for _, suit in ipairs(homes) do
            if suit.claim then assigned[#assigned + 1] = suit end -- an away suit needs no slot
        end
        if #homes > 0 then
            local names = {}
            for _, suit in ipairs(homes) do
                names[#names + 1] = describe(suit) .. (suit.away and " (not aboard)" or "")
            end
            local text = "   home of: " .. table.concat(names, "; ")
            if #assigned > capacity then
                text = text .. "  <-- PROBLEM: " .. #assigned .. " assigned suits share " .. capacity
                    .. (capacity == 1 and " slot" or " slots")
                problems = problems + 1
            end
            lines[#lines + 1] = text
        end
        for _, suit in ipairs(held_by[locker] or {}) do
            local text = "   holds now: " .. describe(suit) .. (suit.away and " (not aboard)" or "")
            if suit.claim and not same_item(suit.home, locker) then
                text = text .. "  <-- its home is Locker " .. number_of[suit.home]
                problems = problems + 1
            elseif in_way[suit] then
                text = text .. "  <-- in the way: this locker's own suits need the slot"
                problems = problems + 1
            end
            lines[#lines + 1] = text
        end
    end
    for _, suit in ipairs(homeless) do
        lines[#lines + 1] = "No home yet: " .. describe(suit) .. " (put it in its locker by hand once)"
        problems = problems + 1
    end
    lines[#lines + 1] = problems == 0 and "No mix-ups found." or (problems .. " things to sort out (marked above).")
    return lines
end

-- `assignedsuits tidy`: puts suits back where they belong, at once and without a bot (server or singleplayer).
--  * An assigned suit with a home that sits in another listed locker, or lies loose, on its home's sub goes home
--    when the home will have a slot for it once the suits this run takes out of it have left (so two suits in each
--    other's homes swap). One that can't is left where it is, and its line says its home is full.
--  * A no-claim suit that is in the way in a home (in_the_way) moves to a locker on the same sub that is no
--    aboard suit's home, or is dropped where it is when there is none.
-- Worn and carried suits, suits in other containers and suits on another sub than their home are left alone (one in
-- a listed locker there gets a line and counts as could not go home). A suit that is not aboard
-- (Ownership.away_reason) is left alone; an assigned one gets a line. One suit's failed move never stops the others:
-- that suit goes back where it came from, or stays on the floor and its line says so. Returns the lines to print and
-- the number of suits that changed place.
function HomeLocker.tidy()
    if not HomeLocker.authoritative then
        return { "Tidying only works on the server or in singleplayer." }, 0
    end
    local lockers, suits = survey()
    local number_of, claimed = {}, {}
    for index, locker in ipairs(lockers) do number_of[locker] = index end
    for _, suit in ipairs(suits) do
        if suit.claim then claimed[suit.home] = true end
    end
    local function where(locker)
        if locker == nil then return "the floor" end
        return "Locker " .. number_of[locker]
    end
    local function describe(suit)
        return suit.name .. " -> " .. (suit.owner or "unassigned")
    end
    local function by_id(x, y) return (tonumber(x.id) or 0) < (tonumber(y.id) or 0) end
    local in_way = in_the_way(lockers, suits)
    local movers, evicted, other_sub = {}, {}, {}
    for _, suit in ipairs(suits) do
        if not suit.away then
            local misplaced = suit.claim and not same_item(suit.locker, suit.home)
                and (suit.locker ~= nil or suit.loose)
            if misplaced and same_sub(suit.sub, suit.home.Submarine) then
                suit.going = true
                movers[#movers + 1] = suit
            elseif misplaced and suit.locker ~= nil then
                other_sub[#other_sub + 1] = suit -- in a listed locker on another sub: stays, with a line
            elseif in_way[suit] then
                evicted[#evicted + 1] = suit
            end
        end
    end
    table.sort(movers, by_id)
    table.sort(evicted, by_id)

    -- The plan, to a fixed point: a home takes movers (lowest item ID first) while it has room, its free slots plus
    -- the suits leaving it. A mover that doesn't fit stays put, so it no longer frees its own locker: plan again.
    local changed = true
    while changed do
        changed = false
        for _, home in ipairs(lockers) do
            local room = free_slots(home)
            for _, suit in ipairs(movers) do
                if suit.going and same_item(suit.locker, home) then room = room + 1 end
            end
            for _, suit in ipairs(evicted) do
                if same_item(suit.locker, home) then room = room + 1 end
            end
            for _, suit in ipairs(movers) do
                if suit.going and same_item(suit.home, home) then
                    if room > 0 then
                        room = room - 1
                    else
                        suit.going = false
                        changed = true
                    end
                end
            end
        end
    end

    local lines, moved, stuck, left = {}, 0, 0, 0
    -- Every suit that leaves a locker is taken out first, so the swaps have room.
    for _, list in ipairs({ movers, evicted }) do
        for _, suit in ipairs(list) do
            if suit.locker ~= nil and (list == evicted or suit.going) then
                local ok, err = pcall(function() suit.item.Drop(nil) end)
                if not ok then
                    suit.going, suit.failed = false, true
                    lines[#lines + 1] = describe(suit) .. ": could not take it out of " .. where(suit.locker)
                        .. " (" .. tostring(err) .. ")"
                end
            end
        end
    end
    local returning = {}
    for _, suit in ipairs(movers) do
        if suit.going then
            local ok, why = put(suit.home, suit.item)
            if ok then
                moved = moved + 1
                lines[#lines + 1] = describe(suit) .. ": " .. where(suit.locker) .. " to its home, " .. where(suit.home)
            else
                suit.why = why
                returning[#returning + 1] = suit
            end
        elseif not suit.failed then
            stuck = stuck + 1
            lines[#lines + 1] = describe(suit) .. ": stays "
                .. (suit.locker ~= nil and ("in " .. where(suit.locker)) or "on the floor")
                .. " (its home, " .. where(suit.home) .. ", is full)"
        end
    end
    for _, suit in ipairs(other_sub) do
        stuck = stuck + 1
        lines[#lines + 1] = describe(suit) .. ": stays in " .. where(suit.locker) .. " (its home, "
            .. where(suit.home) .. ", is on another sub)"
    end
    -- A suit whose put failed goes back where it came from (before any eviction can take that slot).
    for _, suit in ipairs(returning) do
        local text = describe(suit) .. ": could not go to its home, " .. where(suit.home) .. " (" .. suit.why .. ")"
        if suit.locker == nil then
            lines[#lines + 1] = text .. "; it stays on the floor"
        elseif put(suit.locker, suit.item) then
            lines[#lines + 1] = text .. "; put back in " .. where(suit.locker)
        else
            left = left + 1
            lines[#lines + 1] = text .. "; left on the floor (it did not go back in " .. where(suit.locker) .. ")"
        end
    end
    for _, suit in ipairs(evicted) do
        if not suit.failed then
            local target = nil
            for _, locker in ipairs(lockers) do
                if not claimed[locker] and same_sub(locker.Submarine, suit.locker.Submarine)
                    and put(locker, suit.item) then
                    target = locker
                    break
                end
            end
            moved = moved + 1
            lines[#lines + 1] = describe(suit) .. ": " .. where(suit.locker) .. " to " .. where(target)
        end
    end
    local away = 0
    for _, suit in ipairs(suits) do
        if suit.away and suit.owner ~= nil then
            away = away + 1
            lines[#lines + 1] = describe(suit) .. ": not aboard (" .. suit.away .. "), left alone"
        end
    end
    if #lines == 0 then return { "Nothing to tidy: every suit in a locker is where it belongs." }, 0 end
    local summary = "Tidied " .. moved .. (moved == 1 and " suit" or " suits")
    if stuck > 0 then summary = summary .. "; " .. stuck .. " could not go home (run assignedsuits homes)" end
    if left > 0 then summary = summary .. "; " .. left .. " left on the floor" end
    if away > 0 then summary = summary .. "; " .. away .. " not aboard" end
    lines[#lines + 1] = summary .. "."
    return lines, moved + left
end

-- Automatic tidy after an F8 dismiss (home lockers on): for AUTO_TIDY_WINDOW seconds, every AUTO_TIDY_INTERVAL
-- seconds, suits that bots took off and left in the wrong place are put back. A new suit-up cancels it.
HomeLocker.AUTO_TIDY_INTERVAL = 15
HomeLocker.AUTO_TIDY_WINDOW = 120
local auto_tidy = nil

function HomeLocker.schedule_tidy(AS)
    if HomeLocker.disabled or HomeLocker.auto_tidy_broken or not HomeLocker.authoritative or not enabled(AS) then
        return
    end
    local now = HomeLocker.clock()
    auto_tidy = { next = now + HomeLocker.AUTO_TIDY_INTERVAL, stop = now + HomeLocker.AUTO_TIDY_WINDOW }
end

function HomeLocker.cancel_tidy()
    auto_tidy = nil
end

function HomeLocker.tidy_pending()
    return auto_tidy ~= nil
end

-- The instance tags on `item` that start with `prefix` (the colon included), whatever follows it.
local function tags_with_prefix(item, prefix)
    local out = {}
    local tags = ownership().try(function() return item.Tags end)
    if type(tags) ~= "string" or not string.find(string.lower(tags), prefix, 1, true) then return out end
    for _, t in ipairs(ownership().get_instance_tags(item)) do
        if string.sub(string.lower(t), 1, #prefix) == prefix then out[#out + 1] = t end
    end
    return out
end

-- `assignedsuits reset`: forgets every home, on or off. Removes every suithome:<token> tag from every container and
-- every suithomeid:<token> tag from every item (unassigned suits that kept a home too), then drops the reserved-home
-- cache, the locker index and a pending auto-tidy. The homeLockers setting and the status keys stay as they are.
-- Returns the number of suits whose home was cleared.
function HomeLocker.clear_homes()
    local own = ownership()
    local containers = container_items()
    local items = _G.Item ~= nil and each(_G.Item.ItemList) or {}
    for _, container in ipairs(containers) do
        for _, tag in ipairs(tags_with_prefix(container, HomeLocker.LOCKER_PREFIX)) do
            own.remove_tag(container, tag)
        end
    end
    local cleared = 0
    for _, item in ipairs(items) do
        local removed = false
        for _, tag in ipairs(tags_with_prefix(item, HomeLocker.SUIT_PREFIX)) do
            if own.remove_tag(item, tag) then removed = true end
        end
        if removed then cleared = cleared + 1 end
    end
    HomeLocker.invalidate_locker_index()
    scan = nil
    HomeLocker.cancel_tidy()
    return cleared
end

-- Called every frame; does nothing but one comparison unless a tidy is due. Prints only when a suit moved.
function HomeLocker.auto_tidy_tick(AS)
    if auto_tidy == nil then return end
    local now = HomeLocker.clock()
    if now < auto_tidy.next then return end
    if now >= auto_tidy.stop or not enabled(AS) then
        auto_tidy = nil
    else
        auto_tidy.next = now + HomeLocker.AUTO_TIDY_INTERVAL
    end
    if not enabled(AS) then return end
    local lines, moved = HomeLocker.tidy()
    AS.Watch.tidy("auto", lines)
    if moved > 0 then
        for _, line in ipairs(lines) do AS.log("auto-tidy: " .. line) end
    end
end

-- Barotrauma runtime integration ------------------------------------------------------------------

-- A failure here only switches home lockers off; the bot suit preference and suit-up never depend on it.
function HomeLocker.install(AS, authoritative)
    HomeLocker.Ownership = AS.Ownership
    HomeLocker.disabled = false
    HomeLocker.authoritative = authoritative == true
    HomeLocker.path_broken = false
    HomeLocker.reserve_off = false
    HomeLocker.auto_tidy_broken = false
    HomeLocker.invalidate_locker_index()
    scan = nil
    AS.Ownership.register_index(2, locker_ix)
    AS.Ownership.register_worker(1, RESERVE_WORKER)
    if not authoritative then return end
    local patches = AS.patches

    local ok, err = pcall(function()
        Hook.Patch("AssignedSuits.HomeLockerContainer", "Barotrauma.HumanAIController", "FindSuitableContainer",
            function(_, ptable)
                if HomeLocker.disabled then return end
                local done, find_err = pcall(HomeLocker.after_find, ptable, AS)
                if not done then HomeLocker.disable(AS, "HomeLockerContainer", find_err) end
                AS.Watch.find_after(ptable)
            end, Hook.HookMethodType.After)
    end)
    patches["HomeLockerContainer"] = ok and "on" or ("FAILED: " .. tostring(err))
    if not ok then
        HomeLocker.disabled = true
        patches["HomeLockers"] = "OFF: FindSuitableContainer patch failed; bots use vanilla containers"
        AS.log("home lockers are off: could not patch HumanAIController.FindSuitableContainer: " .. tostring(err))
        return
    end

    local added, add_err = pcall(function()
        Hook.Add("inventoryPutItem", "AssignedSuits.HomeLockerPutItem", function(inventory, item, user)
            if not HomeLocker.disabled then
                local done, put_err = pcall(HomeLocker.on_put_item, inventory, item, user)
                if not done then HomeLocker.disable(AS, "HomeLockerPutItem", put_err) end
            end
            -- After on_put_item, so a player's put that moved the home reads as "its home".
            AS.Watch.put(inventory, item, user)
        end)
    end)
    patches["HomeLockerPutItem"] = added and "on" or ("FAILED: " .. tostring(add_err))
    if not added then
        HomeLocker.disabled = true
        patches["HomeLockers"] = "OFF: inventoryPutItem hook failed; bots use vanilla containers"
        AS.log("home lockers are off: could not add the inventoryPutItem hook: " .. tostring(add_err))
        return
    end
    patches["HomeLockers"] = "on"
    patches["HomeLockerPath"] = "on"

    -- Auto-tidy after an F8 dismiss; a round end cancels a pending one. An error stops only the automatic tidy, until
    -- the next install; the command keeps working.
    auto_tidy = nil
    local tidying, tidy_err = pcall(function()
        Hook.Add("roundEnd", "AssignedSuits.AutoTidyRoundEnd", function() HomeLocker.cancel_tidy() end)
        Hook.Add("think", "AssignedSuits.AutoTidy", function()
            if auto_tidy == nil or HomeLocker.disabled then return end
            local done, run_err = pcall(HomeLocker.auto_tidy_tick, AS)
            if not done then
                auto_tidy = nil
                HomeLocker.auto_tidy_broken = true
                AS.patches["HomeLockerAutoTidy"] = "OFF: " .. tostring(run_err)
                AS.log_once("AutoTidy", run_err)
            end
        end)
    end)
    patches["HomeLockerAutoTidy"] = tidying and "on" or ("FAILED: " .. tostring(tidy_err))
    if not tidying then
        HomeLocker.auto_tidy_broken = true
        AS.log("automatic tidy is off: could not add its hooks: " .. tostring(tidy_err))
    end

    -- Reserved homes: a throw or a failed install switches off only this; home lockers stay on. The scan hooks go
    -- first, so the patch is never on without them.
    local function reserve_failed(why)
        HomeLocker.reserve_off = true
        scan = nil
        AS.patches["HomeLockerReserve"] = "OFF: disabled after an error: " .. tostring(why)
        AS.log_once("HomeLockerReserve", why)
    end
    on_reserve_error = reserve_failed
    local reserving, reserve_err = pcall(function()
        Hook.Add("think", "AssignedSuits.HomeLockerScan", function()
            if scan == nil then return end
            local done, scan_err = pcall(HomeLocker.scan_tick, AS)
            if not done then reserve_failed(scan_err) end
        end)
        Hook.Add("roundEnd", "AssignedSuits.HomeLockerScanRoundEnd", function() scan = nil end)
        Hook.Patch("AssignedSuits.HomeLockerReserve", "Barotrauma.HumanAIController", "FindSuitableContainer",
            function(_, ptable)
                if HomeLocker.reserve_off then return end
                local done, find_err = pcall(HomeLocker.before_find, ptable, AS)
                if not done then reserve_failed(find_err) end
                AS.Watch.find_before(ptable)
            end, Hook.HookMethodType.Before)
    end)
    patches["HomeLockerReserve"] = reserving and "on" or ("FAILED: " .. tostring(reserve_err))
    if not reserving then
        AS.log("home locker reservation is off: could not add its scan hooks or patch "
            .. "HumanAIController.FindSuitableContainer: " .. tostring(reserve_err))
    end
end

return HomeLocker
