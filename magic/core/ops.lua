-- ops.lua
-- Magic System — Layer 2: Operations
-- Pure functions that operate on caster data tables loaded by state.lua.
-- No WML access, no side effects, no unit lookups.
-- Every function takes a data table (from CasterState.load) and mutates it in place.
-- Caller is responsible for calling CasterState.save() afterwards.

local CasterState = wesnoth.require "~add-ons/Chasing_the_Light/magic/core/state.lua"
local Catalogue   = wesnoth.require "~add-ons/Chasing_the_Light/magic/spells/catalogue.lua"

local parse_list, set_list = CasterState.parse_list, CasterState.set_list

local CasterOps = {}

local function without(list, unwanted)
    local kept = {}
    for _, id in ipairs(list) do
        if not unwanted[id] then kept[#kept + 1] = id end
    end
    return kept
end

---------------------------------------------------------------------------
-- Unlock / Lock
---------------------------------------------------------------------------

-- Unlocks a spell. Idempotent.
function CasterOps.unlock(data, spell_id)
    if not data.unlocked_set[spell_id] then
        table.insert(data.unlocked, spell_id)
        data.unlocked_set[spell_id] = true
    end
end

-- Locks a spell and unequips it if currently equipped. Idempotent.
function CasterOps.lock(data, spell_id)
    set_list(data, "unlocked", without(data.unlocked, { [spell_id] = true }))
    CasterOps.unequip(data, spell_id)
end

local function unlock_equipped_subskills(data)
    if not data.unlock_subskills then return end
    for _, spell_id in ipairs(data.equipped) do
        for _, sub_id in ipairs(Catalogue.subskill_ids(spell_id)) do CasterOps.unlock(data, sub_id) end
    end
end

---------------------------------------------------------------------------
-- Equip / Unequip
---------------------------------------------------------------------------

-- Equips a spell, replacing whatever was previously equipped from the same group.
-- Does nothing if spell_id is not in any group.
function CasterOps.equip(data, spell_id)
    for _, group in ipairs(data.groups) do
        local same_group = {}
        for _, id in ipairs(group) do same_group[id] = true end
        if same_group[spell_id] then
            local list = without(data.equipped, same_group)
            list[#list + 1] = spell_id
            set_list(data, "equipped", list)
            unlock_equipped_subskills(data)
            return
        end
    end
end

-- Unequips a spell. Idempotent.
function CasterOps.unequip(data, spell_id)
    set_list(data, "equipped", without(data.equipped, { [spell_id] = true }))
end

---------------------------------------------------------------------------
-- Casts
---------------------------------------------------------------------------

-- Gives back casts already spent this turn. With no amount, fully restores
-- (back to 0 spent). With an amount, gives back only that many -- floored at
-- 0 spent, so it can never grant casts beyond what was actually used.
function CasterOps.restore_casts(data, amount)
    local n = amount == nil and data.casts_this_turn or math.max(0, math.floor(tonumber(amount) or 0))
    data.casts_this_turn = math.max(0, data.casts_this_turn - n)
end

-- Returns true when the caster still has casts left this turn.
function CasterOps.can_cast(data)
    return data.casts_this_turn < data.max_casts
end

-- Records that spell_id was cast on `turn` (AI repeat-avoidance scoring only).
function CasterOps.record_cast(data, spell_id, turn)
    data.spell_last_cast[spell_id] = turn
end

-- Utility multiplier in [min_factor, 1]: min_factor the same turn it was cast,
-- ramping linearly back to 1 over `window` turns. 1 if never cast / outside window.
function CasterOps.repeat_factor(data, spell_id, turn, window, min_factor)
    local last = data.spell_last_cast[spell_id]
    if not last then return 1 end
    local age = turn - last
    if age >= window then return 1 end
    return min_factor + (1 - min_factor) * (age / window)
end

---------------------------------------------------------------------------
-- Spell selection
---------------------------------------------------------------------------

-- Applies a confirmed selection. Free-assign / free-pick casters get their slots
-- rebuilt from the ordered list (one one-spell group per slot, unlocked and
-- equipped), which keeps cast mode and refresh_skills working unchanged, since
-- they read groups/equipped/unlocked exactly as before. Everybody else simply
-- has the equipped list replaced.
function CasterOps.select(data, spell_ids)
    if data.free_assign or data.free_unlocked then
        -- Preserve the original multi-spell group pools the FIRST time free mode
        -- rebuilds them into one-spell slots, so leaving free mode can restore the
        -- full per-group menus instead of leaving only the chosen spells behind.
        data.groups_backup = data.groups_backup or data.groups

        local equipped, seen = {}, {}
        data.groups = {}
        for i, spell_id in ipairs(spell_ids) do
            data.groups[i] = { spell_id }
            CasterOps.unlock(data, spell_id)
            if not seen[spell_id] then equipped[#equipped + 1] = spell_id end
            seen[spell_id] = true
        end
        set_list(data, "equipped", equipped)
    else
        set_list(data, "equipped", spell_ids)
    end
    unlock_equipped_subskills(data)
    data.wait_to_select = false
end

-- Restores the original group pools once the caster has left every free mode and
-- rebuilds a valid equipped list from them. Returns true if a restore actually
-- happened.
function CasterOps.restore_groups(data)
    if data.free_assign or data.free_unlocked or not data.groups_backup then return false end

    data.groups, data.groups_backup = data.groups_backup, nil

    -- Re-derive equipped from the restored groups: prefer a spell that is still
    -- equipped, else the first unlocked spell in the group. This keeps cast mode
    -- and the selection defaults valid after the one-spell free groups are dropped.
    local equipped, seen = {}, {}
    for _, group in ipairs(data.groups) do
        local chosen
        for _, set in ipairs{ data.equipped_set, data.unlocked_set } do
            for _, id in ipairs(group) do
                if not chosen and set[id] then chosen = id end
            end
        end
        if chosen and not seen[chosen] then
            equipped[#equipped + 1] = chosen
            seen[chosen] = true
        end
    end
    set_list(data, "equipped", equipped)
    return true
end

---------------------------------------------------------------------------
-- Configuration ([assign_caster] / [modify_caster])
---------------------------------------------------------------------------

local CONFIG_FLAGS = { "free_assign", "free_unlocked", "free_casting", "levels_normally", "unlock_subskills" }

-- Applies the attributes present in cfg onto an existing data table.
function CasterOps.apply_config(data, cfg)
    for _, name in ipairs{ "title_select", "title_cast", "description" } do
        data[name] = cfg[name] or data[name]
    end
    for _, name in ipairs(CONFIG_FLAGS) do
        if cfg[name] ~= nil then data[name] = cfg[name] == true end
    end
    if cfg.free_slots ~= nil then data.free_slots = tonumber(cfg.free_slots) end
    if cfg.spellcasting_allowed ~= nil then
        data.spellcasting_disabled = cfg.spellcasting_allowed == false
    end

    local i = 1
    while cfg["spell_group_" .. i] do
        data.groups[i] = parse_list(cfg["spell_group_" .. i])
        i = i + 1
    end
    if cfg.unlocked_spells then set_list(data, "unlocked", parse_list(cfg.unlocked_spells)) end
    if cfg.equipped_spells then set_list(data, "equipped", parse_list(cfg.equipped_spells)) end
    unlock_equipped_subskills(data)
end

-- Builds a new caster data table from a unit and an [assign_caster] config.
function CasterOps.new(unit, cfg)
    local data = CasterState.blank(unit.id)
    local pronoun = (unit.gender == "male") and "he" or "she"

    data.title_select = "Select " .. unit.name .. "'s Spells"
    data.title_cast   = "Cast "   .. unit.name .. "'s Spells"
    data.description  = unit.name
        .. " knows many useful spells, and will learn more as " .. pronoun
        .. " levels-up automatically throughout the campaign. " .. unit.name
        .. " does not use XP to level-up. Instead,\n" .. pronoun
        .. " uses XP to cast certain spells. If you select spells that cost XP,"
        .. " <b>double-click on " .. unit.name .. " to cast them</b>."
    CasterOps.apply_config(data, cfg)
    return data
end

return CasterOps
