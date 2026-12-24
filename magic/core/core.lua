-- core.lua
-- Magic System — Entry point
-- Registers all wml_actions and input handlers.
-- This file should contain NO business logic — only thin wrappers that delegate
-- to state.lua (data), ops.lua (pure functions), and dialog.lua (UI).

local _ = wesnoth.textdomain "wesnoth-ctl"
local CAST_SPELLS_LABEL = _"Cast Spells" -- cached before any loop can shadow _

local CasterState = wesnoth.require "state.lua"
local CasterOps   = wesnoth.require "ops.lua"
local Dialog      = wesnoth.require "dialog.lua"
local spell_data  = wesnoth.require "~add-ons/Chasing_the_Light/magic/spells/table.lua"

Dialog.init(spell_data) -- inject spell catalogue into dialog layer

local wml_actions = wesnoth.wml_actions

--###############################
-- MELEE FIRST
--###############################
function wesnoth.effects.ctl_melee_first(u)
    local list, order = {}, {}
    for i = 1, #u.attacks do list[i] = u.attacks[i] end
    for i, a in ipairs(list) do if a.range == "melee" then order[#order + 1] = i end end
    for i, a in ipairs(list) do if a.range ~= "melee" then order[#order + 1] = i end end
    for i, src in ipairs(order) do
        if src ~= i then u.attacks[i] = list[src] end
    end
end

-- spell id -> definition, INCLUDING subskills (skill_summon_mud, etc.), so the
-- command-cast tags can look up costs for both top-level spells and subskills.
local spell_index = (function()
    local idx = {}
    for _, s in pairs(spell_data.skill_set) do
        if type(s) == "table" and s.id then
            idx[s.id] = s
            if s.subskills then
                for _, sub in pairs(s.subskills) do
                    if type(sub) == "table" and sub.id then idx[sub.id] = sub end
                end
            end
        end
    end
    return idx
end)()

---------------------------------------------------------------------------
-- Caster registry
-- Tracks which unit IDs are currently registered as casters.
-- Lets caster_set_menu avoid scanning ALL units on the map every turn.
---------------------------------------------------------------------------

local function registry_add(unit_id)
    local reg = wml.variables["caster_registry"] or ""
    for existing in reg:gmatch("[^,]+") do
        if existing == unit_id then return end
    end
    wml.variables["caster_registry"] = reg == "" and unit_id or (reg .. "," .. unit_id)
end

local function registry_remove(unit_id)
    local ids = {}
    for id in (wml.variables["caster_registry"] or ""):gmatch("[^,]+") do
        if id ~= unit_id then table.insert(ids, id) end
    end
    wml.variables["caster_registry"] = table.concat(ids, ",")
end

local function registry_each()
    local ids = {}
    for id in (wml.variables["caster_registry"] or ""):gmatch("[^,]+") do
        table.insert(ids, id)
    end
    return ipairs(ids)
end

---------------------------------------------------------------------------
-- Helpers shared by wml_actions
---------------------------------------------------------------------------

local function require_filter(cfg, tag_name)
    return wml.get_child(cfg, "filter")
        or wml.error("[" .. tag_name .. "] missing required [filter] tag")
end

-- Splits a comma-separated id list into trimmed, non-empty ids.
-- Trimming matters: scenario macros may pass "skill_a, skill_b" with spaces.
local function split_ids(str)
    local t = {}
    for raw in (str or ""):gmatch("[^,]+") do
        local item = raw:match("^%s*(.-)%s*$")
        if item ~= "" then t[#t + 1] = item end
    end
    return t
end

-- Finds matching units both on the map and on the recall list, so casters can
-- be assigned/modified even while they are waiting on the recall list.
local function find_casters(filter)
    local units = wesnoth.units.find_on_map(filter)
    for _, u in ipairs(wesnoth.units.find_on_recall(filter)) do
        units[#units + 1] = u
    end
    return units
end

---------------------------------------------------------------------------
-- SKILL COST  (synced command — runs identically on all clients)
---------------------------------------------------------------------------

function wesnoth.custom_synced_commands.spellcasting_cost(t)
    local u = wesnoth.units.find_on_map({ id=t.id })[1]
    if not u then return end
    if t.xp_cost   then u.experience              = u.experience              - t.xp_cost   end
    if t.hp_cost   then u.hitpoints               = u.hitpoints               - t.hp_cost   end
    if t.gold_cost then wesnoth.sides[u.side].gold = wesnoth.sides[u.side].gold - t.gold_cost end
    if t.atk_cost  then u.attacks_left            = u.attacks_left            - t.atk_cost  end
    -- Multi-cast: increment the per-turn cast counter (synced so it persists in saves/replays).
    if t.casts_increment then
        local key = CasterState.key(u.id) .. ".casts_this_turn"
        local ct = tonumber(wml.variables[key]) or 0
        wml.variables[key] = ct + 1
    end
    -- Don't rely on a later invoke_command (e.g. magic_set_caster, called right
    -- after this in dialog.lua) to flush this command too — flush here directly,
    -- same as every other custom_synced_command in this file, so the deduction
    -- reaches other clients even if nothing else happens to run afterward.
    wml.fire.do_command({ wml.tag.fire_event{ raise="magic_sync_flush" }})
end

-- Legacy alias used by TRSS.cfg and some spells.
function spellcasting_cost(t)
    wesnoth.custom_synced_commands.spellcasting_cost(t)
end

-- Deducts a spell's catalogue costs (XP/HP/gold/attack) from a unit, the same way
-- the cast dialog does. No-op if the spell id is unknown or has no costs.
-- Used by [cast_spell]/[cast_targeted_spell].
local function apply_spell_cost(unit_id, spell_id)
    local spell = spell_index[spell_id]
    if not spell then return end
    spellcasting_cost({
        id        = unit_id,
        xp_cost   = spell.xp_cost,
        hp_cost   = spell.hp_cost,
        gold_cost = spell.gold_cost,
        atk_cost  = spell.atk_cost,
    })
end

-- Increments the per-turn cast counter directly, INDEPENDENT of cost. A free cast
-- must still count against max_casts — otherwise the adaptive AI (which casts free
-- by default) would loop forever, because can_cast() never flips to false.
local function increment_cast(unit_id)
    local k = CasterState.key(unit_id) .. ".casts_this_turn"
    wml.variables[k] = (tonumber(wml.variables[k]) or 0) + 1
end

---------------------------------------------------------------------------
-- SPELL EVENT HOOKS
-- Every spell event the system fires is bracketed by two optional hooks:
--   <event>_pre   — fired immediately before the spell's own event
--   <event>_post  — fired immediately after it
-- They are ordinary game events, so a scenario can hang setup/cleanup on any
-- spell (or on a TRSS "<spell>_cast" effect) without touching spells.cfg, and
-- cost nothing when no handler exists.
--
-- Global rather than local: TRSS.cfg's inline [lua] click handlers fire the
-- targeted spells' "_cast" events and call this too — same reason the legacy
-- spellcasting_cost alias below is global.
---------------------------------------------------------------------------

function magic_fire_spell_event(event_name, ...)
    wesnoth.game_events.fire(event_name .. "_pre", ...)
    wesnoth.game_events.fire(event_name, ...)
    wesnoth.game_events.fire(event_name .. "_post", ...)
end

-- Synced: set current_caster on ALL clients.
-- Called from dialog.lua button click handlers via wesnoth.sync.invoke_command.
-- Must be called from inside show_dialog button clicks (not after show_dialog returns).
function wesnoth.custom_synced_commands.magic_set_caster(t)
    wml.variables["current_caster"] = t.id
    wml.fire.do_command({ wml.tag.fire_event{ raise="magic_sync_flush" }})
end

-- Commits a spell selection on ALL clients. The chosen spells are passed as the
-- command's own parameters (t.equipped / t.wait), so the data travels inside the
-- synced packet — unlike the earlier do_command+[set_variable] hand-off, where the
-- variable set inside do_command was not visible to the fired event (equipped
-- arrived empty). Safe because the selection dialog is always opened from an
-- unsynced context (right-click menu, double-click, or the deferred RESELECT).
function wesnoth.custom_synced_commands.magic_commit(t)
    wml.variables["current_caster"] = t.id
    wesnoth.wml_actions.magic_apply_selection({ id = t.id, equipped = t.equipped, wait = t.wait })
    wml.fire.do_command({ wml.tag.fire_event{ raise="magic_sync_flush" }})
end

-- Applies a spell-selection result to a caster, then re-applies its abilities.
-- Invoked on every client by the `magic_commit` synced command (above), which the
-- dialog's Confirm / Choose Later button handlers call via wesnoth.sync.invoke_command.
-- The chosen spells travel as command PARAMETERS (id/equipped/wait), not through a
-- WML variable — the earlier do_command+[set_variable] hand-off delivered the spells
-- empty, because the variable set inside do_command was not visible to the fired event.
-- invoke_command is safe here because the dialog is always opened from an unsynced
-- context (right-click menu, double-click, or RESELECT deferred to a mouse move).
--
-- Parameters: id, equipped (comma-list, one spell per slot in free-assign mode),
--             wait ("yes" = "Choose Later").
-- Free-assign vs. standard is decided by the caster's own free_assign flag.
-- Unlocks every subskill of the caster's equipped multi-skills (Summon, Bend,
-- Astral Arms). Campaign casters earn those one at a time, so the
-- picker rightly shows the rest as "Locked"; a caster flagged unlock_subskills
-- (the magic modification, which has no campaign progression to earn them from)
-- gets the whole spell the moment it is equipped.
local function unlock_equipped_subskills(data)
    for _, spell_id in ipairs(data.equipped) do
        local spell = spell_index[spell_id]
        if spell and spell.subskills then
            for _, sub in pairs(spell.subskills) do
                if type(sub) == "table" and sub.id then CasterOps.unlock(data, sub.id) end
            end
        end
    end
end

wml_actions["magic_apply_selection"] = function(cfg)
    local id = cfg.id
    if not id then return end

    -- "Choose Later". NOTE: wait travels through wesnoth.sync.invoke_command, and
    -- Wesnoth coerces the WML attribute "yes" into the Lua boolean true on the way
    -- back, so the value arrives here as `true`, not the string "yes". Accept both
    -- so the flag is always set (this was silently a no-op when only "yes" matched).
    if cfg.wait == "yes" or cfg.wait == true then
        wml.variables[CasterState.key(id) .. ".wait_to_select_spells"] = "yes"
        return
    end

    local data = CasterState.load(id)
    if not data then return end

    local list = split_ids(cfg.equipped or "")
    -- Safety: a confirmed selection always has at least one spell (Confirm is disabled
    -- otherwise). An empty list here means something went wrong upstream — never wipe
    -- the caster's groups/equipped over it.
    if #list == 0 then return end

    if data.free_assign or data.free_unlocked then
        -- Free-assign / free-pick: each entry becomes a one-spell slot, unlocked
        -- + equipped. (In free-pick the spells are already unlocked, so the
        -- unlock step inside assign_free is just idempotent.)
        CasterOps.assign_free(data, list)
    else
        -- Standard: just replace the equipped list.
        data.equipped     = list
        data.equipped_set = {}
        for _, s in ipairs(list) do data.equipped_set[s] = true end
    end
    if data.unlock_subskills then unlock_equipped_subskills(data) end
    data.wait_to_select = nil
    CasterState.save(data)
    wml.fire("refresh_skills", { id = id })
end

---------------------------------------------------------------------------
-- ASSIGN CASTER
---------------------------------------------------------------------------

wml_actions["assign_caster"] = function(cfg)
    local units = find_casters(require_filter(cfg, "assign_caster"))
    for _, u in ipairs(units) do
        local data = CasterState.from_config(u, cfg)
        CasterState.save(data)
        registry_add(u.id)
        wml.fire("caster_set_menu")
        wml.fire("refresh_skills", { id=u.id })
        wml.variables["current_caster"] = u.id
        wml.fire.do_command({ wml.tag.fire_event{ raise="magic_system_add_animations" }})
    end
end

---------------------------------------------------------------------------
-- MODIFY CASTER  (updates existing caster or assigns a new one)
---------------------------------------------------------------------------

wml_actions["modify_caster"] = function(cfg)
    local units = find_casters(require_filter(cfg, "modify_caster"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.apply_config(data, cfg)
            CasterState.save(data)
            registry_add(u.id)
            wml.fire("caster_set_menu")
            wml.fire("refresh_skills", { id=u.id })
            wml.variables["current_caster"] = u.id
            wml.fire.do_command({ wml.tag.fire_event{ raise="magic_system_add_animations" }})
        else
            wml.fire("assign_caster", cfg)
        end
    end
end

---------------------------------------------------------------------------
-- REMOVE CASTER
---------------------------------------------------------------------------

wml_actions["remove_caster"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "remove_caster"))
    for _, u in ipairs(units) do
        if CasterState.exists(u.id) then
            CasterState.delete(u.id)
            registry_remove(u.id)
            wml.fire.remove_object({ id=u.id, object_id="magic_system_animations" })
            wml.fire("clear_menu_item", { id="spellcasting_object_" .. u.id })
        end
    end
end

---------------------------------------------------------------------------
-- UNLOCK / LOCK SPELL
---------------------------------------------------------------------------

wml_actions["unlock_spell"] = function(cfg)
    if not cfg.spell_id then return end
    local units = wesnoth.units.find_on_map(require_filter(cfg, "unlock_spell"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            for _, spell_id in ipairs(split_ids(cfg.spell_id)) do
                CasterOps.unlock(data, spell_id)
            end
            CasterState.save(data)
        end
    end
end

wml_actions["lock_spell"] = function(cfg)
    if not cfg.spell_id then return end
    local units = wesnoth.units.find_on_map(require_filter(cfg, "lock_spell"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            for _, spell_id in ipairs(split_ids(cfg.spell_id)) do
                CasterOps.lock(data, spell_id)
            end
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- EQUIP / UNEQUIP SPELL
---------------------------------------------------------------------------

wml_actions["equip_spell"] = function(cfg)
    if not cfg.spell_id then return end
    local units = wesnoth.units.find_on_map(require_filter(cfg, "equip_spell"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            for _, spell_id in ipairs(split_ids(cfg.spell_id)) do
                CasterOps.equip(data, spell_id)
            end
            if data.unlock_subskills then unlock_equipped_subskills(data) end
            CasterState.save(data)
            wml.fire("refresh_skills", { id=u.id })
        end
    end
end

wml_actions["unequip_spell"] = function(cfg)
    if not cfg.spell_id then return end
    local units = wesnoth.units.find_on_map(require_filter(cfg, "unequip_spell"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            for _, spell_id in ipairs(split_ids(cfg.spell_id)) do
                CasterOps.unequip(data, spell_id)
            end
            CasterState.save(data)
            wml.fire("refresh_skills", { id=u.id })
        end
    end
end

---------------------------------------------------------------------------
-- FIND EQUIPPED / UNLOCKED SPELL  (query → WML variable)
-- Both write to "equipped_spell_found" for backwards compatibility with spells.cfg.
---------------------------------------------------------------------------

wml_actions["find_equipped_spell"] = function(cfg)
    wml.variables["equipped_spell_found"] = false
    if not cfg.spell_id then return end
    local units = wesnoth.units.find_on_map(require_filter(cfg, "find_equipped_spell"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data and not u.status.hollow and CasterOps.is_equipped(data, cfg.spell_id) then
            wml.variables["equipped_spell_found"] = true
            return
        end
    end
end

wml_actions["find_unlocked_spell"] = function(cfg)
    wml.variables["equipped_spell_found"] = false
    if not cfg.spell_id then return end
    local units = wesnoth.units.find_on_map(require_filter(cfg, "find_unlocked_spell"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data and CasterOps.is_unlocked(data, cfg.spell_id) then
            wml.variables["equipped_spell_found"] = true
            return
        end
    end
end

---------------------------------------------------------------------------
-- CASTER STATUS / ADVANCE
---------------------------------------------------------------------------

wml_actions["caster_status"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_status"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.set_spellcasting(data, cfg.spellcasting_allowed == true)
            CasterState.save(data)
        end
    end
    wml.fire("caster_set_menu")
end

wml_actions["caster_advance"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_advance"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.set_advancement(data, cfg.advancement_allowed == true)
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- CASTER RESELECT
-- Enables/disables the "Change Spells" button inside the cast dialog.
-- Use: [caster_reselect] reselect_allowed=yes [filter]...[/filter] [/caster_reselect]
---------------------------------------------------------------------------

wml_actions["caster_reselect"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_reselect"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.set_reselect(data, cfg.reselect_allowed == true)
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- CASTER MAX CASTS
-- Sets how many spells the caster may cast per turn (default 1).
-- Use: [caster_max_casts] max_casts=2 [filter]...[/filter] [/caster_max_casts]
---------------------------------------------------------------------------

wml_actions["caster_max_casts"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_max_casts"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.set_max_casts(data, cfg.max_casts or 1)
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- CASTER REFUND
-- Gives back what a cast cost when it turned out to do nothing (no valid
-- target, no free hex) -- the counterpart of [caster_restore_casts], which gives
-- back the cast itself.
--
-- xp/hp/gold are catalogue costs, so a free-casting caster never paid them and
-- gets nothing back: refunding them unconditionally would MINT experience every
-- time a spell was cancelled. moves is not a catalogue cost (the spell's own
-- event spends it), so it is always returned.
--
-- Use: [caster_refund] xp=10 moves=1 [filter]...[/filter] [/caster_refund]
---------------------------------------------------------------------------

wml_actions["caster_refund"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_refund"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if not (data and data.free_casting) then
            if cfg.xp   then u.experience = u.experience + tonumber(cfg.xp) end
            if cfg.hp   then
                u.hitpoints = math.min(u.max_hitpoints, u.hitpoints + tonumber(cfg.hp))
            end
            if cfg.gold then
                wesnoth.sides[u.side].gold = wesnoth.sides[u.side].gold + tonumber(cfg.gold)
            end
        end
        if cfg.moves then
            u.moves = math.min(u.max_moves, u.moves + tonumber(cfg.moves))
        end
    end
end

---------------------------------------------------------------------------
-- CASTER RESTORE CASTS
-- Gives back casts already spent this turn -- e.g. after a scripted retry,
-- or to refund a cancelled targeted spell. With no `count`, fully restores
-- (back to 0 spent). With `count`, restores only that many.
-- Use: [caster_restore_casts] count=1 [filter]...[/filter] [/caster_restore_casts]
---------------------------------------------------------------------------

wml_actions["caster_restore_casts"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_restore_casts"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.restore_casts(data, cfg.count)
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- CASTER FREE ASSIGN
-- Enables/disables free-assign mode: the spell selection dialog lets the
-- player pick ANY spell into ANY slot through a picker grid.
-- Use: [caster_free_assign] free_assign_allowed=yes [filter]...[/filter] [/caster_free_assign]
---------------------------------------------------------------------------

wml_actions["caster_free_assign"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_free_assign"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.set_free_assign(data, cfg.free_assign_allowed == true)
            -- Leaving ALL free modes restores the original per-group pools that
            -- assign_free replaced with one-spell slots.
            local restored = false
            if not data.free_assign and not data.free_unlocked then
                restored = CasterOps.restore_groups(data)
            end
            CasterState.save(data)
            if restored then wml.fire("refresh_skills", { id=u.id }) end
        end
    end
end

---------------------------------------------------------------------------
-- CASTER FREE UNLOCKED (free-pick)
-- Enables/disables free-pick mode: same picker UI as free-assign, but the
-- grid is restricted to the caster's UNLOCKED spells only.
-- Use: [caster_free_unlocked] free_unlocked_allowed=yes [filter]...[/filter] [/caster_free_unlocked]
---------------------------------------------------------------------------

wml_actions["caster_free_unlocked"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_free_unlocked"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.set_free_unlocked(data, cfg.free_unlocked_allowed == true)
            -- Leaving ALL free modes restores the original per-group pools that
            -- assign_free replaced with one-spell slots.
            local restored = false
            if not data.free_assign and not data.free_unlocked then
                restored = CasterOps.restore_groups(data)
            end
            CasterState.save(data)
            if restored then wml.fire("refresh_skills", { id=u.id }) end
        end
    end
end

---------------------------------------------------------------------------
-- CASTER FREE SLOTS
-- Fixes how many slots the free-assign / free-pick picker offers, for casters
-- that have no groups to derive the count from (the magic modification builds
-- casters this way — its slot count is a game setting). 0 = derive from groups.
-- Use: [caster_free_slots] slots=4 [filter]...[/filter] [/caster_free_slots]
---------------------------------------------------------------------------

wml_actions["caster_free_slots"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_free_slots"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.set_free_slots(data, cfg.slots)
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- CASTER FREE CASTING
-- Spells cost this caster nothing: no XP/HP/gold/attack is required or spent,
-- by the cast dialog, the adaptive AI, or the command-cast tags below.
-- Use: [caster_free_casting] free_casting_allowed=yes [filter]...[/filter] [/caster_free_casting]
---------------------------------------------------------------------------

wml_actions["caster_free_casting"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_free_casting"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.set_free_casting(data, cfg.free_casting_allowed == true)
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- CASTER LEVELING
-- Lets a caster advance like a normal unit instead of being frozen one XP below
-- its advancement threshold (see the "pre advance" handler in utils.cfg).
-- Use: [caster_leveling] leveling_allowed=yes [filter]...[/filter] [/caster_leveling]
---------------------------------------------------------------------------

wml_actions["caster_leveling"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "caster_leveling"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if data then
            CasterOps.set_leveling(data, cfg.leveling_allowed == true)
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- REFRESH SKILLS
-- Sets current_caster and fires the refresh_skills WML event (defined in spells.cfg).
---------------------------------------------------------------------------

wml_actions["refresh_skills"] = function(cfg)
    local previous = wml.variables["current_caster"]
    wml.variables["current_caster"] = cfg.id
    wesnoth.game_events.fire("refresh_skills")
    wml.variables["current_caster"] = previous
end

---------------------------------------------------------------------------
-- REFRESH CASTER ANIMATIONS
---------------------------------------------------------------------------

wml_actions["refresh_caster_animations"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "refresh_caster_animations"))
    for _, u in ipairs(units) do
        if CasterState.exists(u.id) then
            wml.fire.remove_object({ id=u.id, object_id="magic_system_animations" })
            wml.variables["current_caster"] = u.id
            wml.fire.do_command({ wml.tag.fire_event{ raise="magic_system_add_animations" }})
        end
    end
end

---------------------------------------------------------------------------
-- CASTER SET MENU
-- Uses the registry instead of scanning all units.
---------------------------------------------------------------------------

wml_actions["caster_set_menu"] = function(_cfg)
    for _, unit_id in registry_each() do
        wml.fire("clear_menu_item", { id="spellcasting_object_" .. unit_id })

        local u = wesnoth.units.find_on_map{ id=unit_id }[1]
        if u and wml.variables["side_number"] == u.side then
            wml.fire("set_menu_item", {
                id          = "spellcasting_object_" .. unit_id,
                image       = "misc/staff-magic-wand.png",
                description = CAST_SPELLS_LABEL,
                synced      = false,
                wml.tag.filter_location{
                    wml.tag.filter{ id=unit_id, side=wml.variables["side_number"], wml.tag["not"]{ status="sealed" } }
                },
                wml.tag.command{
                    wml.tag.show_caster_skills{
                        wml.tag.filter{ id=unit_id }
                    }
                },
                wml.tag.show_if{
                    wml.tag.variable{
                        name       = CasterState.key(unit_id) .. ".utils_spellcasting_allowed",
                        not_equals = "disabled",
                    }
                },
            })
        end
    end
end

---------------------------------------------------------------------------
-- SELECT / SHOW CASTER SKILLS
---------------------------------------------------------------------------

local function dialog_owner(u)
    local side = wesnoth.sides[u.side]
    if not (side and side.controller == "human" and side.is_local) then return false end
    return true, wml.variables["side_number"] == u.side
end

local pending_select_ids = {}

local function open_for_unit(u, force_select, queue_if_early)
    if wml.variables["is_badly_timed"] then return end
    if u.status.hollow then u = ctl_spectre_twin(u) or u end
    local data = CasterState.load(u.id)
    if not data or data.spellcasting_disabled or u.status.sealed then return end

    local owned, now = dialog_owner(u)
    if not (owned and now) then
        if owned and queue_if_early then
            for _, id in ipairs(pending_select_ids) do
                if id == u.id then return end
            end
            pending_select_ids[#pending_select_ids + 1] = u.id
        end
        return
    end

    wml.variables["current_caster"] = u.id

    local selecting = force_select or (data.wait_to_select == "yes")
    local reselect = Dialog.open_dialog(u, data, selecting)

    -- Reselect upgrade: cast dialog requested switching to spell selection mode.
    if reselect then
        local fresh_data = CasterState.load(u.id)
        if fresh_data then
            Dialog.open_dialog(u, fresh_data, true)
        end
    end
end

-- Opening the selection dialog must happen from an UNSYNCED context — that's why
-- the right-click menu (registered synced=false) works. When [select_caster_skills]
-- / RESELECT_SKILLS is fired from a synced game event (e.g. moveto, mid-move),
-- open_dialog's evaluate_single + do_command commit can't run and the chosen spells
-- are silently dropped. So defer the open to the next mouse move — an unsynced
-- moment — the same approach RESELECT_SKILLS_AFTER_OBJECTIVES already relies on.
local deferred_select_ids = {}

local function schedule_deferred(ids)
    if #ids == 0 then return end

    local schedule = (#deferred_select_ids == 0) -- only install the handler once
    for _, id in ipairs(ids) do
        deferred_select_ids[#deferred_select_ids + 1] = id
    end
    if not schedule then return end

    local prev = wesnoth.game_events.on_mouse_move
    wesnoth.game_events.on_mouse_move = function(x, y)
        if wesnoth.current.synced_state ~= "unsynced" then
            if prev then return prev(x, y) end
            return
        end
        wesnoth.game_events.on_mouse_move = prev -- one-shot: restore previous handler
        local queue = deferred_select_ids
        deferred_select_ids = {}
        wesnoth.audio.play("miss-2.ogg")
        for _, id in ipairs(queue) do
            local u = wesnoth.units.find_on_map{ id = id }[1]
            if u then open_for_unit(u, true, true) end
        end
        if prev then return prev(x, y) end
    end
end

wml_actions["select_caster_skills"] = function(cfg)
    local units = wesnoth.units.find_on_map(require_filter(cfg, "select_caster_skills"))
    local ids = {}
    for _, u in ipairs(units) do ids[#ids + 1] = u.id end
    schedule_deferred(ids)
end

---------------------------------------------------------------------------
-- PENDING SELECTS
---------------------------------------------------------------------------

wml_actions["magic_flush_pending_selects"] = function(_cfg)
    if #pending_select_ids == 0 then return end

    local keep, ready = {}, {}
    for _, id in ipairs(pending_select_ids) do
        local u = wesnoth.units.find_on_map{ id = id }[1]
        if u then
            local owned, now = dialog_owner(u)
            if owned and now then
                ready[#ready + 1] = id
            elseif owned then
                keep[#keep + 1] = id
            end
        end
    end

    pending_select_ids = keep
    schedule_deferred(ready)
end

wml_actions["show_caster_skills"] = function(cfg)
    wesnoth.audio.play("miss-2.ogg")
    local units = wesnoth.units.find_on_map(require_filter(cfg, "show_caster_skills"))
    for _, u in ipairs(units) do open_for_unit(u, false, false) end
end

---------------------------------------------------------------------------
-- COMMAND-DRIVEN CASTING
-- Cast a spell from WML (cutscenes, AI, scripted events) without the dialog.
--
-- [cast_spell]    — fires a normal (self/automatic) spell's event directly.
-- [cast_targeted_spell] — fires a TRSS spell's "_cast" effect on a chosen hex,
--                         skipping the interactive click-to-target step.
--
-- Both deduct the spell's catalogue costs by default; add free=yes to skip
-- (a caster with free_casting set never pays either).
-- Optional gates: require_unlocked=yes / require_equipped=yes (skip if the caster
-- hasn't unlocked/equipped the spell). count_cast=yes also spends a per-turn cast.
---------------------------------------------------------------------------

-- Returns true when the caster passes the optional require_unlocked/require_equipped
-- gates in cfg (data may be nil for a non-registered unit, which fails any gate).
-- True when this cast must not be charged: either the caller said so (free=yes)
-- or the caster itself casts for free.
local function cast_is_free(cfg, data)
    return cfg.free == true or (data ~= nil and data.free_casting == true)
end

local function cast_gate_ok(cfg, data, spell_id)
    if cfg.require_unlocked and not (data and CasterOps.is_unlocked(data, spell_id)) then
        return false
    end
    if cfg.require_equipped and not (data and CasterOps.is_equipped(data, spell_id)) then
        return false
    end
    return true
end

wml_actions["cast_spell"] = function(cfg)
    local spell_id = cfg.spell_id or wml.error("[cast_spell] requires spell_id=")
    local units = wesnoth.units.find_on_map(require_filter(cfg, "cast_spell"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if cast_gate_ok(cfg, data, spell_id) then
            if not cast_is_free(cfg, data) then apply_spell_cost(u.id, spell_id) end
            if cfg.count_cast then increment_cast(u.id) end
            wml.variables["current_caster"] = u.id
            magic_fire_spell_event(spell_id)
        end
    end
end

wml_actions["cast_targeted_spell"] = function(cfg)
    local spell_id = cfg.spell_id or wml.error("[cast_targeted_spell] requires spell_id=")

    -- Target hex: explicit target_x/target_y, or the first unit matching a [target] filter.
    local tx, ty = tonumber(cfg.target_x), tonumber(cfg.target_y)
    if not (tx and ty) then
        local tf = wml.get_child(cfg, "target")
        local tu = tf and wesnoth.units.find_on_map(tf)[1]
        if tu then tx, ty = tu.x, tu.y end
    end
    if not (tx and ty) then
        wml.error("[cast_targeted_spell] requires target_x/target_y or a [target] filter")
    end

    -- The effect lives in the "<spell>_cast" event (override with cast_event=).
    local cast_event = cfg.cast_event or (spell_id .. "_cast")

    local units = wesnoth.units.find_on_map(require_filter(cfg, "cast_targeted_spell"))
    for _, u in ipairs(units) do
        local data = CasterState.load(u.id)
        if cast_gate_ok(cfg, data, spell_id) then
            if not cast_is_free(cfg, data) then apply_spell_cost(u.id, spell_id) end
            if cfg.count_cast then increment_cast(u.id) end
            -- Recreate the variables the TRSS click-handler would have set.
            wml.variables["current_caster"]        = u.id
            wml.variables["unit_to_modify_x"]      = u.x
            wml.variables["unit_to_modify_y"]      = u.y
            wml.variables["unit_to_cast_on_x"]     = tx
            wml.variables["unit_to_cast_on_y"]     = ty
            wml.variables["distance_between_units"] = wesnoth.map.distance_between(u.x, u.y, tx, ty) * 72
            magic_fire_spell_event(cast_event)
        end
    end
end

---------------------------------------------------------------------------
-- AI CAST  (synced command)
---------------------------------------------------------------------------

function wesnoth.custom_synced_commands.magic_ai_cast(t)
    if not wesnoth.units.find_on_map{ id = t.id }[1] then return end
    local tag = {
        spell_id = t.spell_id, free = t.free, count_cast = true,
        wml.tag.filter{ id = t.id },
    }
    if t.target_x and t.target_y then
        tag.target_x, tag.target_y = t.target_x, t.target_y
        wml.fire("cast_targeted_spell", tag)
    else
        wml.fire("cast_spell", tag)
    end
    if t.record then
        local data = CasterState.load(t.id)
        if data then
            CasterOps.record_cast(data, t.record, wesnoth.current.turn)
            CasterState.save(data)
        end
    end
    wml.fire.do_command({ wml.tag.fire_event{ raise="magic_sync_flush" }})
end

---------------------------------------------------------------------------
-- DOUBLE-CLICK DETECTION
-- Uses wesnoth.ms_since_init() (real wall-clock milliseconds) instead of
-- os.clock() which measured CPU time and misbehaved on slow/paused systems.
---------------------------------------------------------------------------

local last_click_ms  = 0
local DOUBLE_CLICK_MS = 250

register_mouse_handler(function(x, y)
    local clicked = wesnoth.units.find_on_map{ x=x, y=y }[1]
    if not clicked then return end
    if not CasterState.exists(clicked.id) then return end
    if wml.variables["is_badly_timed"] then return end

    wml.variables["current_caster"] = clicked.id

    local now = wesnoth.ms_since_init()
    if now - last_click_ms < DOUBLE_CLICK_MS then
        last_click_ms = 0 -- prevent triple-click re-trigger
        wesnoth.audio.play("miss-2.ogg")
        open_for_unit(clicked, false)
    else
        last_click_ms = now
    end
end)

---------------------------------------------------------------------------
-- MOUSEMOVE LISTENER  (used by RESELECT_SKILLS_AFTER_OBJECTIVES macro)
---------------------------------------------------------------------------

function wml_actions.listen_for_mousemove(_cfg)
    wesnoth.game_events.on_mouse_move = function(x, y)
        if wesnoth.current.synced_state ~= "unsynced" then return end
        -- Clear BEFORE firing, not after. The event chain this starts ends in
        -- [select_caster_skills], which installs its own one-shot on_mouse_move to
        -- defer the dialog to an unsynced moment; clearing afterwards wiped that
        -- handler out, so RESELECT_SKILLS_AFTER_OBJECTIVES never opened anything.
        wesnoth.game_events.on_mouse_move = nil -- trigger once only
        wesnoth.game_events.fire("mousemove_synced", x, y)
    end
end

---------------------------------------------------------------------------
-- TRSS click handler passthrough (used by TRSS.cfg adjacent spells)
---------------------------------------------------------------------------

function wesnoth.custom_synced_commands.on_click_spell_event(t)
    _G["on_click_spell_event" .. t.type](t)
    wml.fire.do_command({ wml.tag.fire_event{ raise="magic_sync_flush" }})
end

---------------------------------------------------------------------------
-- Status icons for spell-inflicted states, shown in the sidebar next to
-- poisoned/slowed. Wraps whatever handler is already installed rather than
-- replacing it, the way mainline's stun.lua does.
---------------------------------------------------------------------------

local _ = wesnoth.textdomain "wesnoth-ctl"
local previous_unit_status = wesnoth.interface.game_display.unit_status

function wesnoth.interface.game_display.unit_status()
    local u = wesnoth.interface.get_displayed_unit()
    if not u then return {} end
    local status = previous_unit_status()

    if u.status.blinded then
        table.insert(status, wml.tag.element{
            image   = "misc/eye.png",
            tooltip = _"blinded: This unit has its attacks disabled and cannot enforce a ZoC.",
        })
    end

    if u:matches{ wml.tag.filter_wml{ wml.tag.modifications{ wml.tag.object{ id = "skill_frostbite_frozen" } } } } then
        table.insert(status, wml.tag.element{
            image   = "misc/frozen.png",
            tooltip = _"frozen: This unit has no movement until the end of its next turn. It can still attack.",
        })
    end

    return status
end
