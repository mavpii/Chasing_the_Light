-- state.lua
-- Magic System — Layer 1: State
-- Responsible for reading/writing caster state from/to WML variables.
-- WML variables are the single source of truth for multiplayer sync.
-- This module never fires events, never touches units directly.

local CasterState = {}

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

local function parse_list(str)
    local t = {}
    for raw in (str or ""):gmatch("[^,]+") do
        -- Trim surrounding whitespace so " skill_x" (from comma-lists written
        -- with spaces in scenario configs) matches the clean "skill_x" id.
        local item = raw:match("^%s*(.-)%s*$")
        if item ~= "" then table.insert(t, item) end
    end
    return t
end

local function list_to_set(list)
    local set = {}
    for _, v in ipairs(list) do set[v] = true end
    return set
end

-- "skill_a:5,skill_b:3" <-> { skill_a = 5, skill_b = 3 }. Used for spell_last_cast
-- (AI repeat-avoidance scoring: which turn each spell was last cast on).
local function parse_kv_list(str)
    local t = {}
    for k, v in (str or ""):gmatch("([^,:]+):([^,]+)") do t[k] = tonumber(v) end
    return t
end

local function kv_list_to_str(t)
    local parts = {}
    for k, v in pairs(t) do parts[#parts + 1] = k .. ":" .. v end
    return table.concat(parts, ",")
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- Builds the WML variable path for a caster's state container. Exposed so the
-- handful of call sites outside this file that touch caster_<id> variables
-- directly (multi-cast counters, TRSS click-cast flags, etc.) build the exact
-- same key this module reads and writes — see sanitize_id above.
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

-- Loads caster state from WML variables into a Lua table.
-- Returns nil if the caster does not exist.
function CasterState.load(unit_id)
    local prefix = CasterState.key(unit_id)
    if not wml.variables[prefix] then return nil end

    local unlocked_list = parse_list(wml.variables[prefix .. ".spell_unlocked"])
    local equipped_list = parse_list(wml.variables[prefix .. ".spell_equipped"])

    local groups = {}
    local gi = 1
    while wml.variables[prefix .. ".spell_group_" .. gi] do
        groups[gi] = parse_list(wml.variables[prefix .. ".spell_group_" .. gi])
        gi = gi + 1
    end

    -- Backup of the original group pools — present only while the caster is in
    -- free mode (saved by assign_free, restored by restore_groups). Stays nil when
    -- there is none, so callers can test `groups_backup == nil`.
    local groups_backup
    local bi = 1
    while wml.variables[prefix .. ".spell_group_backup_" .. bi] do
        groups_backup = groups_backup or {}
        groups_backup[bi] = parse_list(wml.variables[prefix .. ".spell_group_backup_" .. bi])
        bi = bi + 1
    end

    -- Normalize the "wait to select" flag. It is stored as the string "yes", but
    -- Wesnoth coerces boolean-like attribute values ("yes"/"no") to Lua booleans
    -- on read, so wml.variables returns `true` here, not "yes". Collapse both forms
    -- to a consistent "yes"/nil so downstream `== "yes"` checks (open_for_unit) work.
    local wts = wml.variables[prefix .. ".wait_to_select_spells"]
    local wait_to_select = (wts == "yes" or wts == true) and "yes" or nil

    return {
        id            = unit_id,
        title_select  = wml.variables[prefix .. ".u_title_select"],
        title_cast    = wml.variables[prefix .. ".u_title_cast"],
        description   = wml.variables[prefix .. ".u_description"],

        unlocked      = unlocked_list,
        unlocked_set  = list_to_set(unlocked_list), -- O(1) lookup

        equipped      = equipped_list,
        equipped_set  = list_to_set(equipped_list), -- O(1) lookup

        groups        = groups, -- groups[i] = { spell_id, ... }
        groups_backup = groups_backup, -- original pools while in free mode, else nil

        spellcasting_disabled = wml.variables[prefix .. ".utils_spellcasting_allowed"] == "disabled",
        advancement_disabled  = wml.variables[prefix .. ".utils_advancement_allowed"]  == "disabled",
        in_guise              = wml.variables[prefix .. ".in_guise"],
        wait_to_select        = wait_to_select,

        -- Upgrade: free spell reselect at any time.
        reselect_free   = wml.variables[prefix .. ".reselect_free"] == true,
        -- Upgrade: multi-cast (how many spells can be cast per turn).
        max_casts       = tonumber(wml.variables[prefix .. ".max_casts"]) or 1,
        casts_this_turn = tonumber(wml.variables[prefix .. ".casts_this_turn"]) or 0,
        -- AI repeat-avoidance: spell_id -> turn it was last cast on (autonomous AI only).
        spell_last_cast = parse_kv_list(wml.variables[prefix .. ".spell_last_cast"]),
        -- Upgrade: free assign (pick any spell into any slot from a picker grid).
        free_assign     = wml.variables[prefix .. ".free_assign"] == true,
        -- Upgrade: free pick — same picker UI as free assign, but the grid is
        -- restricted to the caster's UNLOCKED spells only.
        free_unlocked   = wml.variables[prefix .. ".free_unlocked"] == true,
        -- Explicit slot count for free assign/pick. nil = derive it from the
        -- caster's groups (the default). Set by casters built from nothing —
        -- e.g. the magic modification, where the slot count is a game setting.
        free_slots      = tonumber(wml.variables[prefix .. ".free_slots"]),
        -- Casts cost nothing (XP/HP/gold/attack are neither required nor spent).
        -- Honoured by the cast dialog, the AI, and the command-cast tags.
        free_casting    = wml.variables[prefix .. ".free_casting"] == true,
        -- Let this caster advance like a normal unit instead of being frozen at
        -- max XP - 1 (see the "pre advance" handler in utils.cfg).
        levels_normally = wml.variables[prefix .. ".levels_normally"] == true,
        -- Equipping a multi-skill (Summon, Bend, Astral Arms) unlocks
        -- all of its subskills at once, instead of earning them one by one as the
        -- campaign does. Set by the magic modification, where there is no
        -- campaign progression to earn them from.
        unlock_subskills = wml.variables[prefix .. ".unlock_subskills"] == true,
    }
end

-- Writes a caster data table back to WML variables.
function CasterState.save(data)
    local prefix = CasterState.key(data.id)

    -- No separate existence marker: the [caster_<id>] container created by the
    -- sub-field writes below already makes wml.variables[prefix] truthy. See exists().
    wml.variables[prefix .. ".u_title_select"] = data.title_select
    wml.variables[prefix .. ".u_title_cast"]   = data.title_cast
    wml.variables[prefix .. ".u_description"]  = data.description
    wml.variables[prefix .. ".spell_unlocked"] = table.concat(data.unlocked, ",")
    wml.variables[prefix .. ".spell_equipped"] = table.concat(data.equipped, ",")

    -- Write every group, and clear any stale group variables left over from a
    -- previous (larger) group count. Scans until both data and WML run out.
    local gi = 1
    while data.groups[gi] or wml.variables[prefix .. ".spell_group_" .. gi] do
        local key = prefix .. ".spell_group_" .. gi
        if data.groups[gi] then
            wml.variables[key] = table.concat(data.groups[gi], ",")
        else
            wml.variables[key] = nil
        end
        gi = gi + 1
    end

    -- Write the backup group pools (present only in free mode), clearing any
    -- stale entries when the backup shrinks or is removed by restore_groups.
    local bi = 1
    while (data.groups_backup and data.groups_backup[bi])
        or wml.variables[prefix .. ".spell_group_backup_" .. bi] do
        local key = prefix .. ".spell_group_backup_" .. bi
        if data.groups_backup and data.groups_backup[bi] then
            wml.variables[key] = table.concat(data.groups_backup[bi], ",")
        else
            wml.variables[key] = nil
        end
        bi = bi + 1
    end

    wml.variables[prefix .. ".utils_spellcasting_allowed"] = data.spellcasting_disabled and "disabled" or nil
    wml.variables[prefix .. ".utils_advancement_allowed"]  = data.advancement_disabled  and "disabled" or nil
    wml.variables[prefix .. ".in_guise"]                   = data.in_guise
    wml.variables[prefix .. ".wait_to_select_spells"]      = data.wait_to_select

    wml.variables[prefix .. ".reselect_free"]   = data.reselect_free and true or nil
    wml.variables[prefix .. ".max_casts"]       = (data.max_casts ~= nil and data.max_casts > 1) and data.max_casts or nil
    wml.variables[prefix .. ".casts_this_turn"] = (data.casts_this_turn ~= nil and data.casts_this_turn > 0) and data.casts_this_turn or nil
    wml.variables[prefix .. ".spell_last_cast"] = next(data.spell_last_cast or {}) and kv_list_to_str(data.spell_last_cast) or nil
    wml.variables[prefix .. ".free_assign"]     = data.free_assign and true or nil
    wml.variables[prefix .. ".free_unlocked"]   = data.free_unlocked and true or nil
    wml.variables[prefix .. ".free_slots"]      = (tonumber(data.free_slots) or 0) > 0 and data.free_slots or nil
    wml.variables[prefix .. ".free_casting"]    = data.free_casting and true or nil
    wml.variables[prefix .. ".levels_normally"] = data.levels_normally and true or nil
    wml.variables[prefix .. ".unlock_subskills"] = data.unlock_subskills and true or nil
end

-- Removes all WML variables for this caster.
function CasterState.delete(unit_id)
    wml.variables[CasterState.key(unit_id)] = nil
end

-- Builds a new caster data table from a unit and an [assign_caster] config.
-- Does not write to WML — caller must call CasterState.save() afterwards.
function CasterState.from_config(unit, cfg)
    local pronoun = (unit.gender == "male") and "he" or "she"
    local default_desc = unit.name
        .. " knows many useful spells, and will learn more as " .. pronoun
        .. " levels-up automatically throughout the campaign. " .. unit.name
        .. " does not use XP to level-up. Instead,\n" .. pronoun
        .. " uses XP to cast certain spells. If you select spells that cost XP,"
        .. " <b>double-click on " .. unit.name .. " to cast them</b>."

    local groups = {}
    local gi = 1
    while cfg["spell_group_" .. gi] do
        groups[gi] = parse_list(cfg["spell_group_" .. gi])
        gi = gi + 1
    end

    local unlocked_list = parse_list(cfg.unlocked_spells or "")
    local equipped_list = parse_list(cfg.equipped_spells or "")

    return {
        id            = unit.id,
        title_select  = cfg.title_select or ("Select " .. unit.name .. "'s Spells"),
        title_cast    = cfg.title_cast   or ("Cast "   .. unit.name .. "'s Spells"),
        description   = cfg.description  or default_desc,

        unlocked      = unlocked_list,
        unlocked_set  = list_to_set(unlocked_list),

        equipped      = equipped_list,
        equipped_set  = list_to_set(equipped_list),

        groups        = groups,
        groups_backup = nil,

        spellcasting_disabled = (cfg.spellcasting_allowed == false),
        advancement_disabled  = false,
        in_guise              = nil,
        wait_to_select        = nil,

        reselect_free   = false,
        max_casts       = 1,
        casts_this_turn = 0,
        spell_last_cast = {},
        free_assign     = (cfg.free_assign == true),
        free_unlocked   = (cfg.free_unlocked == true),
        free_slots      = tonumber(cfg.free_slots),
        free_casting    = (cfg.free_casting == true),
        levels_normally = (cfg.levels_normally == true),
        unlock_subskills = (cfg.unlock_subskills == true),
    }
end

return CasterState
