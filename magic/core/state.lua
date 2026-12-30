-- state.lua
-- Magic System — Layer 1: State
-- Responsible for reading/writing caster state from/to WML variables.
-- WML variables are the single source of truth for multiplayer sync.
-- This module never fires events, never touches units directly.

local CasterState = {}

---------------------------------------------------------------------------
-- Value kinds
---------------------------------------------------------------------------

function CasterState.parse_list(str)
    local t = {}
    for raw in tostring(str or ""):gmatch("[^,]+") do
        -- Trim surrounding whitespace so " skill_x" (from comma-lists written
        -- with spaces in scenario configs) matches the clean "skill_x" id.
        local item = raw:match("^%s*(.-)%s*$")
        if item ~= "" then t[#t + 1] = item end
    end
    return t
end

local parse_list = CasterState.parse_list

local TEXT = {
    read  = function(v) return v end,
    write = function(v) return v end,
}

local LIST = {
    read  = parse_list,
    write = function(v) return table.concat(v, ",") end,
}

local FLAG = {
    read  = function(v) return v == true or v == "yes" end,
    write = function(v) return v and true or nil end,
}

local DISABLED = {
    read  = function(v) return v == "disabled" end,
    write = function(v) return v and "disabled" or nil end,
}

local function number(default)
    return {
        read  = function(v) return tonumber(v) or default end,
        write = function(v) return (v or 0) > (default or 0) and v or nil end,
    }
end

-- "skill_a:5,skill_b:3" <-> { skill_a = 5, skill_b = 3 }
local TURNS = {
    read = function(v)
        local t = {}
        for id, turn in tostring(v or ""):gmatch("([^,:]+):([^,]+)") do t[id] = tonumber(turn) end
        return t
    end,
    write = function(v)
        local parts = {}
        for id, turn in pairs(v) do parts[#parts + 1] = id .. ":" .. turn end
        table.sort(parts)
        return #parts > 0 and table.concat(parts, ",") or nil
    end,
}

---------------------------------------------------------------------------
-- Fields
---------------------------------------------------------------------------

local FIELDS = {
    title_select          = { "u_title_select",             TEXT },
    title_cast            = { "u_title_cast",               TEXT },
    description           = { "u_description",              TEXT },
    unlocked              = { "spell_unlocked",             LIST },
    equipped              = { "spell_equipped",             LIST },
    spellcasting_disabled = { "utils_spellcasting_allowed", DISABLED },
    advancement_disabled  = { "utils_advancement_allowed",  DISABLED },
    targeting             = { "targeting",                  FLAG },
    wait_to_select        = { "wait_to_select_spells",      FLAG },
    xp_message_shown      = { "disable_xp_message",         FLAG },
    -- Upgrade: free spell reselect at any time.
    reselect_free         = { "reselect_free",              FLAG },
    -- Upgrade: multi-cast (how many spells can be cast per turn).
    max_casts             = { "max_casts",                  number(1) },
    casts_this_turn       = { "casts_this_turn",            number(0) },
    -- AI repeat-avoidance: spell_id -> turn it was last cast on (autonomous AI only).
    spell_last_cast       = { "spell_last_cast",            TURNS },
    -- Upgrade: free assign (pick any spell into any slot from a picker grid).
    free_assign           = { "free_assign",                FLAG },
    -- Upgrade: free pick — same picker UI as free assign, but the grid is
    -- restricted to the caster's UNLOCKED spells only.
    free_unlocked         = { "free_unlocked",              FLAG },
    -- Explicit slot count for free assign/pick. nil = derive it from the
    -- caster's groups (the default). Set by casters built from nothing —
    -- e.g. the magic modification, where the slot count is a game setting.
    free_slots            = { "free_slots",                 number(nil) },
    -- Casts cost nothing (XP/HP/gold/attack are neither required nor spent).
    -- Honoured by the cast dialog, the AI, and the command-cast tags.
    free_casting          = { "free_casting",               FLAG },
    -- Let this caster advance like a normal unit instead of being frozen at
    -- max XP - 1 (see the "pre advance" handler in _load.cfg).
    levels_normally       = { "levels_normally",            FLAG },
    -- Equipping a multi-skill (Summon, Astral Arms) unlocks all of its
    -- subskills at once, instead of earning them one by one as the campaign
    -- does. Set by the magic modification, where there is no campaign
    -- progression to earn them from.
    unlock_subskills      = { "unlock_subskills",           FLAG },
}

---------------------------------------------------------------------------
-- Private helpers
---------------------------------------------------------------------------

-- WML variable path segments only allow [A-Za-z0-9_] (config::valid_tag in the
-- engine). Engine-assigned ids (e.g. auto-generated MP leader ids like
-- "Bone Shooter-1") can contain spaces and hyphens; writing through such a
-- segment is silently discarded (invalid_variablename_exception, caught and
-- logged, never surfaced in-game). Replace anything outside that set with "_"
-- before using an id as a variable path segment.
local function sanitize_id(id)
    return (id or ""):gsub("_ctl_spectre$", ""):gsub("[^A-Za-z0-9_]", "_")
end

local function read_groups(prefix)
    local groups = {}
    while wml.variables[prefix .. #groups + 1] do
        groups[#groups + 1] = parse_list(wml.variables[prefix .. #groups + 1])
    end
    return groups
end

local function write_groups(prefix, groups)
    local i = 1
    while groups[i] or wml.variables[prefix .. i] do
        wml.variables[prefix .. i] = groups[i] and table.concat(groups[i], ",") or nil
        i = i + 1
    end
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- Builds the WML variable path for a caster's state container.
function CasterState.key(unit_id)
    return "caster_" .. sanitize_id(unit_id)
end

-- Returns true if a caster with this unit ID has been registered.
-- The caster's data lives in the [caster_<id>] container; reading the bare
-- variable is truthy whenever that container holds any sub-fields, so no separate
-- marker variable is needed.
function CasterState.exists(unit_id)
    return wml.variables[CasterState.key(unit_id)] ~= nil
end

function CasterState.get(unit_id, name)
    local suffix, kind = table.unpack(FIELDS[name])
    return kind.read(wml.variables[CasterState.key(unit_id) .. "." .. suffix])
end

function CasterState.set(unit_id, name, value)
    local suffix, kind = table.unpack(FIELDS[name])
    wml.variables[CasterState.key(unit_id) .. "." .. suffix] = kind.write(value)
end

function CasterState.set_list(data, name, list)
    local set = {}
    for _, id in ipairs(list) do set[id] = true end
    data[name], data[name .. "_set"] = list, set
end

function CasterState.blank(unit_id)
    local data = { id = unit_id, groups = {} }
    for name, field in pairs(FIELDS) do data[name] = field[2].read(nil) end
    CasterState.set_list(data, "unlocked", {})
    CasterState.set_list(data, "equipped", {})
    return data
end

-- Loads caster state from WML variables into a Lua table.
-- Returns nil if the caster does not exist.
function CasterState.load(unit_id)
    if not CasterState.exists(unit_id) then return nil end

    local data = { id = unit_id }
    for name in pairs(FIELDS) do data[name] = CasterState.get(unit_id, name) end
    CasterState.set_list(data, "unlocked", data.unlocked)
    CasterState.set_list(data, "equipped", data.equipped)

    -- groups[i] = { spell_id, ... }. groups_backup holds the original pools while
    -- the caster is in free mode (saved by CasterOps.select, restored by
    -- restore_groups) and is nil otherwise.
    local prefix = CasterState.key(unit_id)
    local backup = read_groups(prefix .. ".spell_group_backup_")
    data.groups        = read_groups(prefix .. ".spell_group_")
    data.groups_backup = #backup > 0 and backup or nil
    return data
end

-- Writes a caster data table back to WML variables.
function CasterState.save(data)
    for name in pairs(FIELDS) do CasterState.set(data.id, name, data[name]) end

    local prefix = CasterState.key(data.id)
    write_groups(prefix .. ".spell_group_", data.groups)
    write_groups(prefix .. ".spell_group_backup_", data.groups_backup or {})
end

-- Removes all WML variables for this caster.
function CasterState.delete(unit_id)
    wml.variables[CasterState.key(unit_id)] = nil
end

---------------------------------------------------------------------------
-- Caster registry
-- Tracks which unit IDs are currently registered as casters.
-- Lets caster_set_menu avoid scanning ALL units on the map every turn.
---------------------------------------------------------------------------

function CasterState.registered_ids()
    return parse_list(wml.variables["caster_registry"])
end

function CasterState.register(unit_id, active)
    local ids = {}
    for _, id in ipairs(CasterState.registered_ids()) do
        if id ~= unit_id then ids[#ids + 1] = id elseif active then return end
    end
    if active then ids[#ids + 1] = unit_id end
    wml.variables["caster_registry"] = table.concat(ids, ",")
end

return CasterState
