-- mod.lua
-- Magic System — "Free Casters" modification glue.
--
-- Loaded only when the modification is enabled (see the CTL_MAGIC_MOD block in
-- _main.cfg). It adds NO new magic: the whole system — dialog, spells, TRSS
-- targeting, AI — is used exactly as the campaign uses it. All this file does is
--   * read the modification's [options] (they arrive as plain WML variables),
--   * turn ordinary units into blank free-assign casters on demand,
--   * keep the right-click menu items in sync,
--   * optionally arm AI sides with casters of their own.
--
-- Everything runs from a synced context (menu-item commands and prestart), so
-- every client builds the same caster state; the spell picker itself is opened
-- through [select_caster_skills], which defers it to an unsynced moment — see
-- core.lua's deferred_select_ids.

local _ = wesnoth.textdomain "wesnoth-ctl"

local CasterState = wesnoth.require "~add-ons/Chasing_the_Light/magic/core/state.lua"
local Options     = wesnoth.require "~add-ons/Chasing_the_Light/magic/mod/options.lua"

local M = {}

local AWAKEN_ITEM = "ctl_magic_mod_awaken"

-- Cached before any loop can shadow `_` (same reason as core.lua's CAST_SPELLS_LABEL).
local AWAKEN_LABEL = _"Awaken Magic"
local AWAKENED_MSG = _"Magic Awakened!"
local FULL_MSG     = _"No more casters"

---------------------------------------------------------------------------
-- Modification options
---------------------------------------------------------------------------

function M.settings()
    return {
        slots        = Options.get("ctl_magic_mod_slots"),
        casts        = Options.get("ctl_magic_mod_casts"),
        who          = Options.get("ctl_magic_mod_who"),
        limit        = Options.get("ctl_magic_mod_limit"), -- math.huge = unlimited
        costs        = Options.get("ctl_magic_mod_costs"),
        awaken_xp    = Options.get("ctl_magic_mod_xp"),
        allow_change = Options.get("ctl_magic_mod_change"),
        ai           = Options.get("ctl_magic_mod_ai"),
        -- One picker replaces the old pair of checkboxes: "default" freezes the
        -- caster one point short of advancing, "amla" additionally lets it take
        -- the repeatable bonuses, "levels" makes it advance like any other unit.
        advance      = Options.get("ctl_magic_mod_advance"),
    }
end

function M.amla_allowed() return M.settings().advance ~= "default" end

local function apply_settings(data, s)
    data.max_casts       = s.casts
    data.free_casting    = s.costs == "free"
    data.reselect_free   = s.allow_change
    data.levels_normally = s.advance == "levels"
end

-- Applies whatever the settings dialog wrote to every caster that already exists,
-- so a change takes effect immediately instead of only for casters made later.
function M.apply_live_settings()
    local s = M.settings()
    for _, id in ipairs(CasterState.registered_ids()) do
        local data = CasterState.load(id)
        if data then
            apply_settings(data, s)
            -- Slot count and advance button only apply to casters this modification
            -- built: a campaign caster's slots are its spell groups, not a
            -- free-pick size.
            if data.free_slots then
                data.free_slots = s.slots
                data.advancement_disabled = data.levels_normally
            end
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- Unit name for dialog titles. Falls back to the unit type's name, so unnamed
-- units (monsters, most non-leader recruits in some eras) don't produce a title
-- like "Cast 's Spells".
local function display_name(u)
    local n = tostring(u.name or "")
    if n ~= "" then return n end
    local ut = wesnoth.unit_types[u.type]
    return ut and tostring(ut.name) or tostring(u.type)
end

local function eligible(u, s)
    if not u then return false end
    if s.who == "leaders" and not u.canrecruit then return false end
    return true
end

-- Caster state is keyed by unit id, and the WML side of the system builds
-- variable NAMES out of that id ("caster_<id>"), and $-substitution stops at the first character
-- that cannot appear in a variable name. Scenario-authored casters (Haralin,
-- Mage_1) are fine; units that were never given an id are not, and in a
-- multiplayer game most units are exactly that. Give those a safe one, derived
-- from the engine's own unique number so every client computes the same id.
local function ensure_id(u)
    local id = tostring(u.id or "")
    if id ~= "" then return id end
    local safe = "ctl_caster_" .. tostring(u.underlying_id)
    wml.fire("modify_unit", { wml.tag.filter{ x = u.x, y = u.y }, id = safe })
    return safe
end

-- Live count of the side's casters (any caster, including ones a scenario
-- assigned). Counting units rather than a stored tally means a fallen caster
-- frees its place again.
local function caster_count(side)
    local n = 0
    for _, u in ipairs(wesnoth.units.find_on_map{ side = side }) do
        if CasterState.exists(u.id) and not u.status.spectre then n = n + 1 end
    end
    return n
end

-- Takes a hex, not a unit: the callers below fire events that can replace the
-- unit object, which leaves an old proxy dangling ("unit not found" on index).
local function floating(x, y, text, color)
    wml.fire("floating_text", {
        x = x, y = y,
        text = "<span color='" .. color .. "'>" .. tostring(text) .. "</span>",
    })
end

-- The caster dialog shows one of two descriptions: the first tells the player to
-- pick spells, the second is for a caster that already has them. The swap
-- happens in [magic_mod_refresh_description] once a selection is committed —
-- otherwise a fully equipped caster would still be told to choose its spells.
local function pick_description(name, slots)
    return string.format(tostring(
        _"%s has awakened to magic. Choose %d spells, then double-click %s (or use its right-click menu) to cast them."),
        name, slots, name)
end

local function ready_description(name, allow_change)
    if allow_change then
        return string.format(tostring(
            _"%s's magic is awake. Double-click %s (or use its right-click menu) to cast a spell, or press Change Spells to pick a different set."),
            name, name)
    end
    return string.format(tostring(
        _"%s's magic is awake. Double-click %s (or use its right-click menu) to cast a spell."),
        name, name)
end

---------------------------------------------------------------------------
-- Building a caster
---------------------------------------------------------------------------

-- Turns a unit into a caster configured from the modification's settings.
--   opts.spells — ordered list of spell ids to start with (AI casters). When
--                 omitted the caster starts blank in free-assign mode, i.e. the
--                 player picks all `slots` spells from the full catalogue.
function M.make_caster(u, s, opts)
    opts = opts or {}
    local name = display_name(u)

    local cfg = {
        wml.tag.filter{ x = u.x, y = u.y },
        title_select = tostring(_"Choose Spells") .. " — " .. name,
        title_cast   = tostring(_"Cast Spells")   .. " — " .. name,
        -- Equipping Summon/Astral Arms hands over all of its subskills at once:
        -- there is no campaign here to earn them from, so without this every
        -- multi-skill would sit in the cast window showing nothing but "Locked"
        -- buttons.
        unlock_subskills = true,
    }

    if opts.spells then
        -- Fixed loadout: one spell per group, already unlocked and equipped.
        for i, spell_id in ipairs(opts.spells) do cfg["spell_group_" .. i] = spell_id end
        cfg.unlocked_spells = table.concat(opts.spells, ",")
        cfg.equipped_spells = cfg.unlocked_spells
        cfg.description     = tostring(_"This unit casts spells on its own.")
    else
        -- Blank free-assign caster: one EMPTY group per slot. The picker offers
        -- `slots` slots (free_slots below states it outright, so the count holds
        -- even before any group exists), and CasterOps.select turns the confirmed
        -- picks into one-spell groups — from there on this is an ordinary caster.
        for i = 1, s.slots do cfg["spell_group_" .. i] = "" end
        cfg.free_assign = true
        cfg.free_slots  = s.slots
        cfg.description = pick_description(name, s.slots)
    end

    -- assign_caster fires refresh_skills, which can attach [object]s to the unit;
    -- re-fetch it afterwards so the writes below land on the live unit and not on
    -- a proxy the engine has replaced underneath us.
    local unit_id = u.id
    wml.fire("assign_caster", cfg)
    u = wesnoth.units.find_on_map{ id = unit_id }[1]
    if not u then return nil end

    local data = CasterState.load(u.id)
    if not data then return nil end

    apply_settings(data, s)
    -- A blank caster opens straight into the picker until a selection is
    -- confirmed, so closing the picker with Escape leaves a caster you can still
    -- equip instead of a cast window with nothing in it. magic_commit clears the
    -- flag on Confirm; "Choose Later" puts it back.
    data.wait_to_select = not opts.spells
    -- The cast dialog's own "advance" button (spend 90% of max XP for +6 HP and
    -- a bigger XP bar) is the alternative to levelling up. Show only one of the
    -- two: hide it whenever the unit advances the ordinary way.
    data.advancement_disabled = data.levels_normally
    CasterState.save(data)

    -- In "normal cost" games a fresh unit has no XP to spend, so awakening comes
    -- with a starting pool. Capped below the advancement threshold so the grant
    -- itself can never level the unit up.
    if s.costs ~= "free" and s.awaken_xp > 0 then
        u.experience = math.max(u.experience,
            math.min(u.experience + s.awaken_xp, u.max_experience - 1))
    end

    return data
end

---------------------------------------------------------------------------
-- Right-click menu
-- Rebuilt every turn: the playing side is baked into the filter when the item
-- is created, exactly like core.lua's caster_set_menu.
---------------------------------------------------------------------------

function M.refresh_menu()
    local s    = M.settings()
    local side = wml.variables["side_number"]

    local awaken_filter = { side = side }
    if s.who == "leaders" then awaken_filter.canrecruit = true end

    -- Keep the item off units that already have magic. The caster registry is the
    -- authority on that, which also covers casters a
    -- scenario assigned itself — in the campaign, "Awaken Magic" must not appear
    -- on Haralin or Daeola, who are casters already.
    --
    -- [not] holds filter conditions DIRECTLY. Wrapping them in a nested [filter]
    -- makes it an empty [not], i.e. "not everything" — which matched no unit at
    -- all and made the whole item vanish the moment the first caster registered.
    local registered = CasterState.registered_ids()
    if #registered > 0 then
        table.insert(awaken_filter, wml.tag["not"]{ id = table.concat(registered, ",") })
    end

    wml.fire("clear_menu_item", { id = AWAKEN_ITEM })
    wml.fire("set_menu_item", {
        id          = AWAKEN_ITEM,
        image       = "misc/staff-magic-wand.png",
        description = AWAKEN_LABEL,
        -- Synced: awakening writes caster state, so it must run on every client.
        -- (The spell picker it opens is deferred to an unsynced moment instead.)
        synced      = true,
        wml.tag.filter_location{ wml.tag.filter(awaken_filter) },
        wml.tag.command{
            wml.tag.magic_mod_awaken{ x = "$x1", y = "$y1" },
            -- Same reason as the magic_sync_flush event: caster state written by
            -- a synced command sits in the undo stack until something clears it,
            -- so push it out to the other clients right away.
            wml.tag.disallow_undo{},
        },
    })
end

---------------------------------------------------------------------------
-- AI sides
---------------------------------------------------------------------------

-- Loadout pool for AI casters, in priority order. Every id here has an entry in
-- ai_profiles.lua (Summon through its subskills), which is what makes the
-- adaptive AI able to use it at all — edit that file to change how they are used.
local AI_LOADOUT = {
    "skill_disattack",    -- ranged damage
    "skill_shield",       -- defensive buff
    "skill_disheal",      -- heal an ally
    "skill_smite",        -- adjacent burst
    "skill_summon",       -- elemental bodies
    "skill_massheal",     -- aura heal
    "skill_blizzard",     -- wide area damage
    "skill_counterspell", -- suppress enemy casters
}

-- Deterministic (never random — every client must build the same loadout) but
-- varied: each side starts at a different point in the pool.
local function ai_spells(side_num, count)
    local out = {}
    for i = 1, math.min(count, #AI_LOADOUT) do
        out[i] = AI_LOADOUT[((side_num - 1) * 2 + i - 1) % #AI_LOADOUT + 1]
    end
    return out
end

function M.arm_ai_side(side_num, s)
    for _, u in ipairs(wesnoth.units.find_on_map{ side = side_num, canrecruit = true }) do
        if not CasterState.exists(u.id) then
            M.make_caster(u, s, { spells = ai_spells(side_num, s.slots) })
        end
    end

    -- Register the casting brain if the side has ANY caster, not just one we
    -- built: a scenario may have assigned one itself, and without the candidate
    -- action that caster would sit on its spells all game.
    if caster_count(side_num) == 0 then return end

    wml.fire("caster_ai", { side = side_num, score = 95000 })
end

---------------------------------------------------------------------------
-- WML actions
---------------------------------------------------------------------------

-- [magic_mod_arm_ai] — fired on `start`, not prestart: a scenario places its own
-- units in ITS prestart handler, and event handlers run in registration order, so
-- at prestart the modification may still be looking at an empty map and find no
-- leader to arm. By `start` everything is on the board.
wesnoth.wml_actions.magic_mod_arm_ai = function(_cfg)
    local s = M.settings()
    if not s.ai then return end
    for i = 1, #wesnoth.sides do
        local side = wesnoth.sides[i]
        -- `controller` is the side's kind, not the per-client ownership (that is
        -- `is_local`), so every client arms the same sides. Matched loosely so a
        -- remotely-run AI ("network_ai") counts too.
        if tostring(side.controller or ""):find("ai") then
            M.arm_ai_side(side.side, s)
        end
    end
end

-- [magic_mod_menu] — rebuild the menu items for the side now playing.
wesnoth.wml_actions.magic_mod_menu = function(_cfg)
    M.refresh_menu()
end

-- [magic_mod_refresh_description] — fired on refresh_skills, which runs on every
-- client right after a selection is committed (and whenever a caster's abilities
-- are rebuilt). Swaps the "choose your spells" text for the "here is how to cast
-- them" one as soon as the caster actually has spells.
wesnoth.wml_actions.magic_mod_refresh_description = function(_cfg)
    local id = wml.variables["current_caster"]
    if not id then return end

    local data = CasterState.load(id)
    -- free_slots is what marks a caster this modification built, so a scenario's
    -- own casters (Haralin, Daeola) keep the description their script gave them
    -- even when the modification is running alongside the campaign.
    if not data or not data.free_slots then return end
    -- No spells yet (awakened, picker cancelled): keep telling the player to choose.
    if #data.equipped == 0 then return end

    local u = wesnoth.units.find_on_map{ id = id }[1]
        or wesnoth.units.find_on_recall{ id = id }[1]
    if not u then return end

    local desc = ready_description(display_name(u), M.settings().allow_change)
    if tostring(data.description or "") ~= desc then
        data.description = desc
        CasterState.save(data)
    end
end

-- [magic_mod_awaken] x,y — make the unit on that hex a caster and open the picker.
wesnoth.wml_actions.magic_mod_awaken = function(cfg)
    local x, y = tonumber(cfg.x), tonumber(cfg.y)
    if not (x and y) then return end
    local u = wesnoth.units.get(x, y)
    if not u then return end

    local s = M.settings()
    if u.side ~= wesnoth.current.side then return end
    if CasterState.exists(u.id) then return end
    if not eligible(u, s) then return end

    -- Must happen before any caster state is written: the state is keyed by id.
    local had_id = tostring(u.id or "") ~= ""
    ensure_id(u)
    if not had_id then
        u = wesnoth.units.get(x, y)   -- [modify_unit] may have replaced the unit
        if not u then return end
    end

    if s.limit ~= math.huge and caster_count(u.side) >= s.limit then
        floating(x, y, FULL_MSG, "#d85a5a")
        return
    end

    local unit_id = u.id
    if not M.make_caster(u, s) then return end

    wesnoth.audio.play("heal.wav")
    floating(x, y, AWAKENED_MSG, "#a308b8")
    M.refresh_menu()

    -- Deferred to the next mouse move by [select_caster_skills], because the
    -- picker must open from an unsynced context (this command is synced).
    wml.fire("select_caster_skills", { wml.tag.filter{ id = unit_id } })
end



---------------------------------------------------------------------------
-- Live settings, written by the gear in the cast window (dialog.lua builds it).
-- Applied through a synced command so every client stores the same values and
-- re-applies them to the casters that already exist.
---------------------------------------------------------------------------

function wesnoth.custom_synced_commands.magic_mod_settings(t)
    for id, value in pairs(t) do
        if tostring(id):match("^ctl_magic_mod_") then wml.variables[id] = value end
    end
    M.apply_live_settings()
    wml.fire("caster_set_menu")
end

return M
