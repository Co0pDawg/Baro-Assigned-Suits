-- `assignedsuits watch`: records one F8 suit-up cycle on the server or in singleplayer (F8 presses, suit choices,
-- put-away decisions with their reasons, actual puts, tidy runs, errors, and every 5 seconds which bots wear a suit),
-- then reports what looks abnormal, followed by the timeline. While nothing is recorded every recording call returns
-- after one comparison. A recording call never changes what the calling feature decides: a throw inside the watch
-- stops the recording and switches the watch off until the next install. Events hold strings, numbers and booleans
-- only, never a game object.

local Watch = {}

Watch.MAX_SECONDS = 600
Watch.MAX_EVENTS = 2000
Watch.SAMPLE_SECONDS = 5
Watch.SUIT_UP_SECONDS = 60
Watch.SUIT_OFF_SECONDS = 120
-- An identical put-away decision (same bot, suit and outcome) within this many seconds of the first one is counted
-- on that first event: bots ask every frame while they walk.
Watch.COLLAPSE_SECONDS = 5
-- A bot's put with no put-away decision for that bot and suit in this many seconds before it did not go through
-- the game's container search (another mod placed the suit).
Watch.FIND_BEFORE_PUT_SECONDS = 30
Watch.FILE_NAME = "AssignedSuits-watch.txt"
-- Seconds; injectable as HomeLocker.clock is.
Watch.clock = os.clock

Watch.NO_RECORDING = "No watch recording yet. Type assignedsuits watch to start one."
Watch.BROKEN_TEXT = "Watch is off after an error until the Lua reloads (assignedsuits shows Watch as OFF)."

-- True while a recording runs: the one comparison each recording call makes.
Watch.active = false
-- Set after a throw inside the watch; until the next install no recording starts.
Watch.broken = false

local env = nil -- the mod's table, set at install and when a recording starts
local rec = nil -- the current or last recording
local next_sample = math.huge -- clock time of the next sample; math.huge while nothing is recorded

local TIER_WORDS = { own = "own", unassigned = "unassigned", other = "another's" }

local function try(fn)
    local ok, value = pcall(fn)
    if ok then return value end
    return nil
end

local function own()
    return env.Ownership
end

local function first_line(err)
    return tostring(err):match("^[^\r\n]*") or ""
end

local function stamp(t)
    if t < 0 then t = 0 end
    return string.format("[%02d:%02d]", math.floor(t / 60), math.floor(t % 60))
end

local function count_of(n, word)
    return n .. " " .. word .. (n == 1 and "" or "s")
end

local function id_of(item)
    return try(function() return item.ID end)
end

-- Same item: userdata equality, else the ID.
local function same(a, b)
    if a == nil or b == nil then return false end
    if a == b then return true end
    local id = id_of(a)
    return id ~= nil and id == id_of(b)
end

-- "<name> #<ID>": suit names repeat, the ID tells them apart for the length of a recording.
local function label(item)
    local name = own().item_display_name(item)
    local id = id_of(item)
    if id == nil then return name end
    return name .. " #" .. tostring(id)
end

local function place_label(container)
    local text = label(container)
    local hull = try(function() return tostring(container.CurrentHull.DisplayName) end)
    if hull ~= nil then text = text .. " (" .. hull .. ")" end
    return text
end

local function owner_text(owner)
    if owner == nil then return "unassigned" end
    return owner .. "'s"
end

-- Ends the recording (the report says why). The clock may be what failed, so it is read under pcall.
local function finish(reason)
    Watch.active = false
    next_sample = math.huge
    if rec == nil or rec.stop_reason ~= nil then return end
    rec.stop_reason = reason
    local ok, t = pcall(function() return Watch.clock() - rec.started end)
    rec.ended = ok and t or rec.last_t
    rec.pending = nil
    rec.searching = false
end

local function stop_by_itself(reason)
    finish(reason)
    env.log("watch stopped " .. reason .. "; type assignedsuits watch stop for the report.")
end

-- A throw inside the watch: stop, switch the watch off until the next install, log once.
local function fail(err)
    finish("after an error: " .. first_line(err))
    Watch.broken = true
    if env == nil then return end
    pcall(function() env.patches["Watch"] = "OFF: " .. tostring(err) end)
    pcall(env.log_once, "Watch", err)
end

local function guard(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then fail(err) end
end

local function now()
    return Watch.clock() - rec.started
end

-- Adds an event. collapse_key: an identical one within COLLAPSE_SECONDS of the first counts on that first event.
local function add(kind, who, what, fields, collapse_key)
    if not Watch.active then return nil end -- a limit may have stopped the recording part-way through a call
    local t = now()
    if t >= Watch.MAX_SECONDS then
        stop_by_itself("at the time limit (" .. Watch.MAX_SECONDS .. " seconds)")
        return nil
    end
    if collapse_key ~= nil then
        local first = rec.recent[collapse_key]
        if first ~= nil and t - first.t < Watch.COLLAPSE_SECONDS then
            first.count = first.count + 1
            return first
        end
    end
    local event = { t = t, kind = kind, who = who, what = what, count = 1 }
    for key, value in pairs(fields or {}) do event[key] = value end
    rec.events[#rec.events + 1] = event
    rec.last_t = t
    if collapse_key ~= nil then rec.recent[collapse_key] = event end
    if #rec.events >= Watch.MAX_EVENTS then
        stop_by_itself("at the event limit (" .. Watch.MAX_EVENTS .. " events)")
    end
    return event
end

-- Bots and suits ------------------------------------------------------------------------------------------

local function state_of(name)
    local state = rec.bots[name]
    if state == nil then
        state = { wear = {} }
        rec.bots[name] = state
    end
    return state
end

-- The diving suit the bot wears: its label and the item, or false.
local function worn_suit(bot)
    local slot = try(function() return _G.InvSlotType.OuterClothes end) or "OuterClothes"
    local worn = try(function() return bot.Inventory.GetItemInLimbSlot(slot) end)
    if worn == nil or not own().is_diving_suit(worn) then return false, nil end
    return label(worn), worn
end

-- Why a bot wearing another crew member's suit is odd: its own or an unassigned suit was usable on its sub.
local function spare_note(bot)
    local available = try(function()
        return env.AI.scan_available(env.AI.deepdiving_on_sub(bot.Submarine, own()), bot, own())
    end)
    if available == nil then return nil end
    if available.own then return "its own suit was on the sub" end
    if available.unassigned then return "an unassigned suit was on the sub" end
    return nil
end

-- Looks at the bot's suit: an event when it changed since the last look; the first look only notes it.
local function look(bot, name)
    local worn_label, worn = worn_suit(bot)
    local state = state_of(name)
    local t = now()
    -- Whether a player controls it, on every look (the report's rules skip a character while it is controlled).
    local controlled = try(function() return _G.Character.Controlled end) == bot
    if state.controlled ~= controlled then
        state.controlled = controlled
        state.control = state.control or {}
        state.control[#state.control + 1] = { t = t, controlled = controlled }
    end
    if #state.wear > 0 and state.worn == worn_label then return state end
    local first_look = #state.wear == 0
    state.worn = worn_label
    state.wear[#state.wear + 1] = { t = t, worn = worn_label }
    if first_look then return state end
    if worn_label == false then
        add("suit", name, "took its suit off")
        return state
    end
    local owner = own().get_suit_owner(worn)
    local what, fields = "now wears " .. worn_label .. " (" .. owner_text(owner) .. ")", nil
    if owner ~= nil and not own().same_owner(owner, name) then
        local note = spare_note(bot)
        if note ~= nil then
            what = what .. "; " .. note
            fields = { took_other = true }
        end
    end
    add("suit", name, what, fields)
    return state
end

local function skip_reason(character)
    local controlled = try(function() return _G.Character.Controlled end)
    if character == controlled or try(function() return character.IsBot end) ~= true then
        return "player-controlled"
    end
    if try(function() return character.IsDead end) == true then return "not eligible: dead" end
    if try(function() return character.IsHuman end) == false then return "not eligible: not human" end
    return "not eligible: unknown"
end

-- Recording calls ---------------------------------------------------------------------------------------

local function record_f8(action, entries, text)
    add("f8", "F8", action .. ": " .. tostring(text))
    local seen = {}
    for _, entry in ipairs(entries) do
        local name = own().character_name(entry.bot) or "?"
        seen[name] = true
        local state = look(entry.bot, name)
        local mark = entry.controlled and " (player-controlled)" or ""
        if action == "dismiss" and entry.state == "mod" then
            state.order = false
            add("order", name, "lost the suit-up order" .. mark, { order = "lost" })
        elseif action == "issue" and entry.state == "none" then
            state.order = true
            add("order", name, "got the suit-up order" .. mark, { order = "got" })
        elseif entry.state == "vanilla" then
            add("order", name, "skipped: has a hand-given order")
        else
            add("order", name, "skipped: has no suit-up order")
        end
    end
    local team = env.SuitUp.crew_team and env.SuitUp.crew_team() or nil
    for _, character in ipairs(own().to_array(try(function() return _G.Character.CharacterList end))) do
        if own().on_crew_team(character, team) then
            local name = own().character_name(character) or "?"
            if not seen[name] then add("order", name, "skipped: " .. skip_reason(character)) end
        end
    end
end

-- SuitUp.toggle: the press, each bot that got or lost the order, and each crew member skipped with the reason.
function Watch.f8(action, entries, text)
    if not Watch.active then return end
    guard(record_f8, action, entries, text)
end

local function record_f8_text(text, sender)
    local who = "F8"
    local name = sender ~= nil and try(function() return tostring(sender.Name) end) or nil
    if name ~= nil then who = "F8 by " .. name end
    add("f8", who, tostring(text))
end

-- An F8 press that was refused or failed, with the text it showed.
function Watch.f8_text(text, sender)
    if not Watch.active then return end
    guard(record_f8_text, text, sender)
end

local function record_choice(objective, new_tier)
    local name = own().character_name(objective.character) or "?"
    if new_tier ~= nil then
        add("choice", name, "found no reachable suit in its tier; now trying " .. (TIER_WORDS[new_tier] or new_tier)
            .. " suits")
        return
    end
    local target = objective.targetItem
    if target == nil or not own().is_diving_suit(target) or env.AI.state_for(objective) == nil then return end
    local suit = label(target)
    local tier = env.AI.classify_suit(target, name, own())
    add("choice", name, "chose " .. suit .. " (" .. owner_text(own().get_suit_owner(target)) .. ", tier "
        .. (TIER_WORDS[tier] or tier) .. ")", nil, "choice|" .. name .. "|" .. suit)
end

-- AIObjectiveGetItem.HandlePotentialItems After: a steered search that settled on a suit, and each tier escalation.
function Watch.suit_choice(objective, new_tier)
    if not Watch.active then return end
    guard(record_choice, objective, new_tier)
end

local function record_find_before(ptable)
    rec.hooks.before = rec.hooks.before + 1
    rec.pending = nil
    rec.searching = false
    if try(function() return ptable.PreventExecution end) ~= true then return end
    -- False is "still searching" (the reservation's scan runs on): only its final answer is recorded, once, so
    -- record_find_after skips this call too.
    if try(function() return ptable.ReturnValue end) ~= true then
        rec.searching = true
        return
    end
    local slot = ptable["suitableContainer"]
    rec.pending = { id = id_of(ptable["containableItem"]), to = slot ~= nil and place_label(slot) or false }
end

-- FindSuitableContainer Before, after the reservation ran: whether it diverted or dropped the item.
function Watch.find_before(ptable)
    if not Watch.active then return end
    guard(record_find_before, ptable)
end

-- The outcome of one FindSuitableContainer call for an assigned suit with a home token.
local function home_outcome(item, ptable)
    local HL = env.HomeLocker
    local home = HL.find_home(item)
    if home == nil or home.Removed == true then return "vanilla pick: home unusable (gone)" end
    if same(ptable["suitableContainer"], home) then return "home: " .. place_label(home) end
    local why = HL.why_unusable(home, item, ptable["character"], ptable["ignoredItems"])
    if why == nil then
        -- The cheap filters pass, so the After hook's path check said no (it is not run a second time here).
        why = (HL.path_broken or HL.disabled) and "unknown" or "no path"
    end
    return "vanilla pick: home unusable (" .. why .. ")"
end

local function record_find_after(ptable)
    rec.hooks.after = rec.hooks.after + 1
    local pending, searching = rec.pending, rec.searching
    rec.pending, rec.searching = nil, false
    local item = ptable["containableItem"]
    if item == nil then return end
    local is_suit = own().is_diving_suit(item)
    if is_suit then rec.hooks.suits = rec.hooks.suits + 1 end
    if searching then return end
    if pending ~= nil and pending.id ~= id_of(item) then pending = nil end
    local owner = is_suit and own().get_suit_owner(item) or nil
    local outcome
    local fields = nil
    if is_suit and env.Config.homeLockers ~= true then
        outcome = "setting off"
    elseif owner ~= nil and env.HomeLocker.get_token(item) ~= nil then
        outcome = home_outcome(item, ptable)
    elseif pending ~= nil and pending.to then
        outcome = "diverted from a reserved home to " .. pending.to
    elseif pending ~= nil then
        outcome = "no container: left out of a reserved home"
        fields = { dropped = true }
    elseif owner ~= nil then
        outcome = "no home yet"
    elseif is_suit then
        outcome = "vanilla pick: unassigned"
    else
        return -- other items only when a reservation diverted or dropped them
    end
    local who = own().character_name(ptable["character"]) or "?"
    local suit = label(item)
    fields = fields or {}
    fields.suit, fields.outcome = suit, outcome
    add("find", who, suit .. ": " .. outcome, fields, "find|" .. who .. "|" .. suit .. "|" .. outcome)
end

-- FindSuitableContainer After, after the home override ran: one event per answered call on a diving
-- suit (none while the reservation's scan is still searching).
function Watch.find_after(ptable)
    if not Watch.active then return end
    guard(record_find_after, ptable)
end

-- True when `who` asked the container search about `suit` (a find event) in the FIND_BEFORE_PUT_SECONDS before t.
local function searched_before(who, suit, t)
    for i = #rec.events, 1, -1 do
        local event = rec.events[i]
        if event.t < t - Watch.FIND_BEFORE_PUT_SECONDS then return false end
        if event.kind == "find" and event.who == who and event.suit == suit then return true end
    end
    return false
end

local function record_put(inventory, item, user)
    if item == nil or not own().is_diving_suit(item) then return end
    local container = try(function() return inventory.Owner end)
    -- A character's inventory (a bot picking the suit up or wearing it) is not a container.
    if container == nil or try(function() return container.Info end) ~= nil then return end
    local who
    if user == nil then
        who = "tidy"
    elseif try(function() return user.IsPlayer end) == true then
        who = "player"
    else
        who = own().character_name(user) or "?"
    end
    local suit = label(item)
    local owner = own().get_suit_owner(item)
    local home = env.HomeLocker ~= nil and env.HomeLocker.find_home(item) or nil
    local where = place_label(container)
    local what = "put " .. suit .. " (" .. owner_text(owner) .. ") in " .. where
    local fields = { suit = suit, place = where }
    if home == nil then
        what = what .. "; it has no home"
    elseif same(home, container) then
        what = what .. ", its home"
    else
        fields.home = place_label(home)
        what = what .. ", not its home (" .. fields.home .. ")"
        fields.misplaced = owner ~= nil
    end
    -- A bot's put that no container search led to: another mod put the suit there.
    if who ~= "tidy" and who ~= "player" and not searched_before(who, suit, now()) then
        what = what .. "; not through the game's container search (another mod placed it)"
        fields.bypassed = true
    end
    add("put", who, what, fields)
end

-- inventoryPutItem: a suit landing in a container, who put it there, and whether that is its home.
function Watch.put(inventory, item, user)
    if not Watch.active then return end
    guard(record_put, inventory, item, user)
end

local function record_tidy(kind, lines)
    local list = {}
    for _, line in ipairs(lines) do list[#list + 1] = tostring(line) end
    if #list == 0 or (#list == 1 and string.find(list[1], "^Nothing to tidy")) then return end
    -- Nor when all it did was say which suits are not aboard (the automatic one runs every 15 seconds).
    if string.find(list[#list], "^Tidied 0 suits; %d+ not aboard%.$") then return end
    add("tidy", kind .. " tidy", list[#list], { lines = list })
end

-- A manual (`assignedsuits tidy`) or automatic tidy run that moved or could not move something.
function Watch.tidy(kind, lines)
    if not Watch.active then return end
    guard(record_tidy, kind, lines)
end

local function record_indoor_off(name, suit, locker)
    add("indoor", tostring(name), "indoor suit " .. label(suit) .. " put in " .. place_label(locker)
        .. " after the dismiss")
end

-- SuitUp's indoor suits: a suit wearable indoors that the mod took off a bot and put in a locker after a dismiss.
function Watch.indoor_off(name, suit, locker)
    if not Watch.active then return end
    guard(record_indoor_off, name, suit, locker)
end

local function record_error(context, err)
    local msg = tostring(context) .. ": " .. first_line(err)
    if rec.errors[msg] then return end
    rec.errors[msg] = true
    add("error", "error", msg)
end

-- Every AS.log_once while recording (each feature's disable logs through it), once per message.
function Watch.error(context, err)
    if not Watch.active then return end
    guard(record_error, context, err)
end

-- The first sample of a recording: one event per bot that already wears a diving suit.
local function note_baseline(bot, name)
    local worn_label, worn = worn_suit(bot)
    if not worn_label then return end
    local what = "already wears " .. worn_label .. " (" .. owner_text(own().get_suit_owner(worn)) .. ")"
    if env.SuitUp.is_wearable_indoors(worn, own()) then what = what .. "; wearable indoors" end
    add("suit", name, what)
end

-- Every crew bot: whether it holds the mod's order and wears a diving suit; changes become events. baseline: the
-- first sample of a recording, which also notes each suit already worn.
local function sample(baseline)
    if now() >= Watch.MAX_SECONDS then
        stop_by_itself("at the time limit (" .. Watch.MAX_SECONDS .. " seconds)")
        return
    end
    next_sample = Watch.clock() + Watch.SAMPLE_SECONDS
    for _, bot in ipairs(env.SuitUp.eligible_bots(env, env.SuitUp.crew_team and env.SuitUp.crew_team() or nil)) do
        local name = own().character_name(bot) or "?"
        local state = state_of(name)
        local has = env.SuitUp.order_state(bot, own()) == "mod"
        if state.order == nil then
            state.order = has
        elseif state.order ~= has then
            state.order = has
            add("order", name, has and "now has the suit-up order" or "no longer has the suit-up order",
                { order = has and "got" or "lost" })
        end
        if not Watch.active then return end
        look(bot, name)
        if baseline then note_baseline(bot, name) end
        if not Watch.active then return end
    end
end

-- think: one comparison while nothing is recorded; while recording, one clock read unless a sample is due.
function Watch.tick()
    if not Watch.active or Watch.clock() < next_sample then return end
    guard(sample)
end

function Watch.round_end()
    if not Watch.active then return end
    guard(stop_by_itself, "at round end")
end

-- The report ---------------------------------------------------------------------------------------------

-- The suit the bot wore at time t, from the looks so far: its label, false for none, nil when never looked at.
local function worn_at(name, t)
    local state = rec.bots[name]
    if state == nil then return nil end
    local worn = nil
    for _, entry in ipairs(state.wear) do
        if entry.t > t then break end
        worn = entry.worn
    end
    return worn
end

-- The time the bot's order next changed to `change` ("got" or "lost") after event `index`, or nil.
local function order_change_at(name, index, change)
    for i = index + 1, #rec.events do
        local event = rec.events[i]
        if event.who == name and event.order == change then return event.t end
    end
    return nil
end

-- True when a player controlled the character at its last look at or before time t.
local function controlled_at(name, t)
    local state = rec.bots[name]
    if state == nil then return false end
    local controlled = false
    for _, entry in ipairs(state.control or {}) do
        if entry.t > t then break end
        controlled = entry.controlled
    end
    return controlled
end

-- True when the bot's order changed to `change` after event `index` and by time t.
local function order_changed(name, index, t, change)
    local at = order_change_at(name, index, change)
    return at ~= nil and at <= t
end

-- The first time after `from` and by `to` that the bot took off a suit it wore in that span (or wore at `from`),
-- or nil. A take-off while a player controlled the character does not count.
local function took_off_between(name, from, to)
    local state = rec.bots[name]
    if state == nil then return nil end
    local wore = worn_at(name, from) and true or false
    for _, entry in ipairs(state.wear) do
        if entry.t > to then break end
        if entry.t > from then
            if entry.worn then
                wore = true
            elseif wore then
                if not controlled_at(name, entry.t) then return entry.t end
            end
        end
    end
    return nil
end

-- The last put-away decision for the suit before event `index`, or nil.
local function last_decision(suit, index)
    for i = index - 1, 1, -1 do
        local event = rec.events[i]
        if event.kind == "find" and event.suit == suit then return event.outcome end
    end
    return nil
end

local function abnormal_lines(t_end)
    local out = {}
    -- The automatic tidy repeats the same line every run: the first one counts the rest.
    local tidy_seen = {}
    local function tidy_line(who, at, line)
        local key = who .. "|" .. line
        local seen = tidy_seen[key]
        if seen ~= nil then
            seen.count = seen.count + 1
            out[seen.index] = seen.text .. " (x" .. seen.count .. ")"
            return
        end
        local text = who .. " at " .. at .. ": " .. line
        out[#out + 1] = text
        tidy_seen[key] = { index = #out, text = text, count = 1 }
    end
    for index, event in ipairs(rec.events) do
        local at = stamp(event.t)
        if event.order == "got" then
            local due = event.t + Watch.SUIT_UP_SECONDS
            local lost = order_change_at(event.who, index, "lost")
            local off = took_off_between(event.who, event.t, lost or t_end)
            if off ~= nil then
                out[#out + 1] = event.who .. " took its suit off at " .. stamp(off) .. " while it still had the"
                    .. " suit-up order (another mod or the game removed it)."
            elseif t_end >= due and not (lost ~= nil and lost <= due) and not worn_at(event.who, due)
                and not controlled_at(event.who, due) then
                out[#out + 1] = event.who .. " got the suit-up order at " .. at .. " and was not wearing a suit "
                    .. Watch.SUIT_UP_SECONDS .. " seconds later."
            end
        elseif event.order == "lost" and worn_at(event.who, event.t) then
            local due = event.t + Watch.SUIT_OFF_SECONDS
            local still = t_end >= due and worn_at(event.who, due) or false
            if still and not order_changed(event.who, index, due, "got") and not controlled_at(event.who, due) then
                out[#out + 1] = event.who .. " still suited: lost the suit-up order at " .. at .. " and still wore "
                    .. still .. " " .. Watch.SUIT_OFF_SECONDS .. " seconds later (it may be in a wet or unsafe room)."
            end
        elseif event.took_other then
            out[#out + 1] = event.who .. " took another crew member's suit at " .. at .. ": " .. event.what .. "."
        elseif event.misplaced then
            local decision = last_decision(event.suit, index)
            local why
            if decision == nil and event.bypassed then
                why = "placed by another mod, not through the game's container search"
            else
                why = "last decision: " .. (decision or "no put-away decision recorded")
            end
            out[#out + 1] = event.suit .. " went to " .. event.place .. ", not its home " .. event.home .. " (put by "
                .. event.who .. " at " .. at .. "); " .. why .. "."
        elseif event.dropped then
            out[#out + 1] = event.suit .. " was dropped by a reservation at " .. at .. " (" .. event.who .. ")."
        elseif event.kind == "tidy" then
            for _, line in ipairs(event.lines) do
                if string.find(line, "could not", 1, true) or string.find(line, "stays", 1, true)
                    or string.find(line, "left on the floor", 1, true) then
                    tidy_line(event.who, at, line)
                end
            end
        elseif event.kind == "error" then
            out[#out + 1] = "Error at " .. at .. ": " .. event.what
        end
    end
    local HL = env.HomeLocker
    if env.Config.homeLockers == true and HL ~= nil and not HL.disabled then
        local ok, lines = pcall(HL.report)
        if not ok then
            out[#out + 1] = "Could not read the home lockers: " .. first_line(lines)
        else
            for _, line in ipairs(lines) do
                if string.find(line, "<--", 1, true) or string.find(line, "^No home yet:") then
                    out[#out + 1] = "Mix-up now: " .. (string.gsub(line, "^%s+", ""))
                end
            end
        end
    end
    return out
end

local function build_report()
    local t_end = rec.ended
    if t_end == nil then t_end = now() end
    local lines = {
        "Assigned Suits watch: " .. string.sub(stamp(t_end), 2, -2) .. " recorded, "
            .. count_of(#rec.events, "event") .. ".",
        rec.stop_reason ~= nil and ("Stopped " .. rec.stop_reason .. ".") or "Still recording.",
        "homeLockers=" .. tostring(env.Config.homeLockers == true),
    }
    local off = {}
    for name, status in pairs(env.patches or {}) do
        local text = tostring(status)
        if string.sub(text, 1, 3) == "OFF" or string.sub(text, 1, 6) == "FAILED" then
            off[#off + 1] = name .. "=" .. text
        end
    end
    table.sort(off)
    lines[#lines + 1] = #off == 0 and "Every feature is on." or ("Off: " .. table.concat(off, ", "))
    lines[#lines + 1] = "Container search hooks: before " .. rec.hooks.before .. ", after " .. rec.hooks.after
        .. ", for suits " .. rec.hooks.suits .. "."
    local bypassed = 0
    for _, event in ipairs(rec.events) do
        if event.bypassed then bypassed = bypassed + 1 end
    end
    if bypassed > 0 then
        lines[#lines + 1] = count_of(bypassed, "put-away") .. " bypassed the game's container search, so home"
            .. " lockers and reservations could not act on them."
    end
    lines[#lines + 1] = "Abnormal:"
    local abnormal = abnormal_lines(t_end)
    if #abnormal == 0 then lines[#lines + 1] = "Nothing abnormal." end
    for _, line in ipairs(abnormal) do lines[#lines + 1] = line end
    lines[#lines + 1] = "Timeline:"
    if #rec.events == 0 then lines[#lines + 1] = "No events." end
    for _, event in ipairs(rec.events) do
        local at = stamp(event.t)
        if event.lines ~= nil then
            for _, line in ipairs(event.lines) do lines[#lines + 1] = at .. " " .. event.who .. ": " .. line end
        else
            lines[#lines + 1] = at .. " " .. event.who .. ": " .. event.what
                .. (event.count > 1 and (" (x" .. event.count .. ")") or "")
        end
    end
    return lines
end

-- Commands -----------------------------------------------------------------------------------------------

-- `assignedsuits watch`: starts a recording, or restarts the one running. Returns the lines to print.
function Watch.start(AS)
    if Watch.broken then return { Watch.BROKEN_TEXT } end
    env = AS
    local restarted = Watch.active
    finish("restarted")
    local ok, err = pcall(function()
        rec = {
            started = Watch.clock(), events = {}, recent = {}, errors = {}, bots = {}, last_t = 0,
            hooks = { before = 0, after = 0, suits = 0 },
        }
        Watch.active = true
        sample(true) -- the first look at every bot, at 00:00
    end)
    if not ok then
        fail(err)
        return { "Could not start the watch: " .. first_line(err) }
    end
    return {
        restarted and "Watch restarted; the earlier recording is dropped." or "Watch started.",
        "Press F8, wait for the bots to suit up, press F8 again and wait about two minutes, then type"
            .. " assignedsuits watch stop. It stops by itself after " .. math.floor(Watch.MAX_SECONDS / 60)
            .. " minutes, "
            .. Watch.MAX_EVENTS .. " events or at round end.",
    }
end

-- `assignedsuits watch report`: the report of the current or last recording; the recording goes on.
function Watch.report()
    if rec == nil then return { Watch.NO_RECORDING } end
    local ok, lines = pcall(build_report)
    if ok then return lines, true end
    fail(lines)
    return { "Could not build the watch report: " .. first_line(lines) }, false
end

-- Writes the report next to the config. Returns the line to print.
local function write_file(lines)
    local path = nil
    local ok, err = pcall(function()
        path = Game.SaveFolder .. "/" .. Watch.FILE_NAME
        File.Write(path, table.concat(lines, "\n") .. "\n")
    end)
    if ok then return "Watch report written to " .. path end
    return "Could not write the watch report: " .. first_line(err)
end

-- `assignedsuits watch stop`: stops the recording, returns the report and writes it to the save folder.
function Watch.stop()
    if rec == nil then return { Watch.NO_RECORDING } end
    if Watch.active then finish("with assignedsuits watch stop") end
    local lines, built = Watch.report()
    local out = {}
    for _, line in ipairs(lines) do out[#out + 1] = line end
    -- A report that could not be built is not written: an earlier good file stays.
    if built then out[#out + 1] = write_file(lines) end
    return out
end

-- Barotrauma runtime integration ------------------------------------------------------------------

-- Drops any recording. On the server or in singleplayer: AS.log_once also records (wrapped once per AS), and the
-- sampler and round-end hooks go in.
function Watch.install(AS, authoritative)
    Watch.active = false
    Watch.broken = false
    next_sample = math.huge
    rec = nil
    env = AS
    if not authoritative then return end
    if AS.log_once_unwatched == nil then
        local inner = AS.log_once
        AS.log_once_unwatched = inner
        AS.log_once = function(context, err)
            inner(context, err)
            Watch.error(context, err)
        end
    end
    local ok, err = pcall(function()
        Hook.Add("think", "AssignedSuits.WatchSample", function() Watch.tick() end)
        Hook.Add("roundEnd", "AssignedSuits.WatchRoundEnd", function() Watch.round_end() end)
    end)
    AS.patches["Watch"] = ok and "on" or ("FAILED: " .. tostring(err))
    if not ok then
        Watch.broken = true
        AS.log("watch is off: could not add its hooks: " .. tostring(err))
    end
end

return Watch
