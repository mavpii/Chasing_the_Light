-- core.lua
-- Magic System — Entry point
-- Registers all wml_actions and input handlers.
-- This file should contain NO business logic — only thin wrappers that delegate
-- to state.lua (data), ops.lua (pure functions), targeting.lua (click-to-target
-- casting) and dialog.lua (UI).

local _ = wesnoth.textdomain "wesnoth-ctl"
local T = wml.tag

local CasterState = wesnoth.require "~add-ons/Chasing_the_Light/magic/core/state.lua"
local CasterOps   = wesnoth.require "~add-ons/Chasing_the_Light/magic/core/ops.lua"
local Targeting   = wesnoth.require "~add-ons/Chasing_the_Light/magic/core/targeting.lua"
local Dialog      = wesnoth.require "~add-ons/Chasing_the_Light/magic/core/dialog.lua"
local Catalogue   = wesnoth.require "~add-ons/Chasing_the_Light/magic/spells/catalogue.lua"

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

---------------------------------------------------------------------------
-- Helpers shared by wml_actions
---------------------------------------------------------------------------

local function require_filter(cfg, tag_name)
    return wml.get_child(cfg, "filter")
        or wml.error("[" .. tag_name .. "] missing required [filter] tag")
end

local function units_of(cfg, tag_name)
    return wesnoth.units.find_on_map(require_filter(cfg, tag_name))
end

-- Finds matching units both on the map and on the recall list, so casters can
-- be assigned/modified even while they are waiting on the recall list.
local function units_anywhere(cfg, tag_name)
    local filter = require_filter(cfg, tag_name)
    local units = wesnoth.units.find_on_map(filter)
    for _, u in ipairs(wesnoth.units.find_on_recall(filter)) do
        units[#units + 1] = u
    end
    return units
end

local function flush()
    wml.fire.do_command({ T.fire_event{ raise = "magic_sync_flush" } })
end

local function refresh_animations(u)
    wml.fire.remove_object({ id = u.id, object_id = "magic_system_animations" })
    wml.variables["current_caster"] = u.id
    wml.fire.do_command({ T.fire_event{ raise = "magic_system_add_animations" } })
end

-- Registers a tag that loads every matching caster, changes its data and saves
-- it. The caster's abilities are rebuilt when change() returns true.
local function caster_tag(tag_name, change, after)
    wml_actions[tag_name] = function(cfg)
        for _, u in ipairs(units_of(cfg, tag_name)) do
            local data = CasterState.load(u.id)
            if data then
                local refresh = change(data, cfg)
                CasterState.save(data)
                if refresh then wml.fire("refresh_skills", { id = u.id }) end
            end
        end
        if after then after() end
    end
end

---------------------------------------------------------------------------
-- COSTS AND SELECTION  (synced commands — run identically on all clients)
---------------------------------------------------------------------------

local function charge(u, spell_id)
    local spell = Catalogue.find(spell_id)
    if spell and not CasterState.get(u.id, "free_casting") then Catalogue.pay(u, spell) end
end

-- Counted INDEPENDENTLY of cost. A free cast must still count against max_casts —
-- otherwise the adaptive AI would loop forever, because can_cast() never flips
-- to false.
local function count_cast(u)
    CasterState.set(u.id, "casts_this_turn", CasterState.get(u.id, "casts_this_turn") + 1)
end

-- Every custom_synced_command here flushes itself, so its effect reaches other
-- clients even if nothing else happens to run afterward.
function wesnoth.custom_synced_commands.spellcasting_cost(t)
    local u = wesnoth.units.find_on_map({ id = t.id })[1]
    if not u then return end
    if t.spell_id then
        charge(u, t.spell_id)
        count_cast(u)
    else
        Catalogue.pay(u, t)
    end
    flush()
end

-- Called from dialog.lua button click handlers via wesnoth.sync.invoke_command.
-- Must be called from inside show_dialog button clicks (not after show_dialog returns).
function wesnoth.custom_synced_commands.magic_set_caster(t)
    wml.variables["current_caster"] = t.id
    flush()
end

-- Commits a spell selection. The chosen spells are passed as the command's own
-- parameters, so the data travels inside the synced packet: [set_variable] inside
-- [do_command] is dropped by the engine. invoke_command is safe here because the
-- selection dialog is always opened from an unsynced context (right-click menu,
-- double-click, or the deferred RESELECT).
--
-- Parameters: id, equipped (comma-list, one spell per slot in free-assign mode),
--             wait (true = "Choose Later").
function wesnoth.custom_synced_commands.magic_commit(t)
    wml.variables["current_caster"] = t.id
    local data = CasterState.load(t.id)
    local spells = CasterState.parse_list(t.equipped)
    if data and t.wait then
        CasterState.set(t.id, "wait_to_select", true)
    elseif data and #spells > 0 then
        CasterOps.select(data, spells)
        CasterState.save(data)
        wml.fire("refresh_skills", { id = t.id })
    end
    flush()
end

---------------------------------------------------------------------------
-- ASSIGN / MODIFY / REMOVE CASTER
---------------------------------------------------------------------------

local function set_up_caster(u, data)
    CasterState.save(data)
    CasterState.register(u.id, true)
    wml.fire("caster_set_menu")
    wml.fire("refresh_skills", { id = u.id })
    refresh_animations(u)
end

function wml_actions.assign_caster(cfg)
    for _, u in ipairs(units_anywhere(cfg, "assign_caster")) do
        set_up_caster(u, CasterOps.new(u, cfg))
    end
end

-- Updates an existing caster or assigns a new one.
function wml_actions.modify_caster(cfg)
    for _, u in ipairs(units_anywhere(cfg, "modify_caster")) do
        local data = CasterState.load(u.id)
        if data then CasterOps.apply_config(data, cfg) end
        set_up_caster(u, data or CasterOps.new(u, cfg))
    end
end

function wml_actions.remove_caster(cfg)
    for _, u in ipairs(units_of(cfg, "remove_caster")) do
        if CasterState.exists(u.id) then
            CasterState.delete(u.id)
            CasterState.register(u.id, false)
            wml.fire.remove_object({ id = u.id, object_id = "magic_system_animations" })
            wml.fire("clear_menu_item", { id = "spellcasting_object_" .. u.id })
        end
    end
end

---------------------------------------------------------------------------
-- UNLOCK / LOCK / EQUIP / UNEQUIP SPELL
---------------------------------------------------------------------------

for tag_name, spec in pairs{
    unlock_spell  = { CasterOps.unlock },
    lock_spell    = { CasterOps.lock },
    equip_spell   = { CasterOps.equip,   refresh = true },
    unequip_spell = { CasterOps.unequip, refresh = true },
} do
    caster_tag(tag_name, function(data, cfg)
        for _, spell_id in ipairs(CasterState.parse_list(cfg.spell_id)) do spec[1](data, spell_id) end
        return spec.refresh
    end)
end

---------------------------------------------------------------------------
-- FIND EQUIPPED / UNLOCKED SPELL  (query → WML variable)
-- Both write to "equipped_spell_found" for backwards compatibility with spells.cfg.
---------------------------------------------------------------------------

local function query_tag(tag_name, knows)
    wml_actions[tag_name] = function(cfg)
        local found = false
        for _, u in ipairs(units_of(cfg, tag_name)) do
            local data = CasterState.load(u.id)
            found = found or (data ~= nil and knows(data, cfg.spell_id, u) == true)
        end
        wml.variables["equipped_spell_found"] = found
    end
end

query_tag("find_equipped_spell", function(data, spell_id, u)
    return not u.status.hollow and data.equipped_set[spell_id]
end)

query_tag("find_unlocked_spell", function(data, spell_id)
    return data.unlocked_set[spell_id]
end)

---------------------------------------------------------------------------
-- CASTER SETTINGS
--   [caster_status]        spellcasting_allowed — shows/hides the right-click menu
--   [caster_advance]       advancement_allowed — the cast dialog's advance button
--   [caster_reselect]      reselect_allowed — the "Change Spells" button inside
--                          the cast dialog
--   [caster_max_casts]     max_casts — spells per turn (default 1)
--   [caster_free_assign]   free_assign_allowed — the spell selection dialog lets
--                          the player pick ANY spell into ANY slot
--   [caster_free_unlocked] free_unlocked_allowed — same picker, restricted to the
--                          caster's UNLOCKED spells
--   [caster_free_slots]    slots — how many slots the picker offers, for casters
--                          that have no groups to derive the count from
--                          (0 = derive from groups)
--   [caster_free_casting]  free_casting_allowed — spells cost nothing in the cast
--                          dialog, the adaptive AI and the command-cast tags
--   [caster_leveling]      leveling_allowed — the caster advances like a normal
--                          unit instead of being frozen one XP below its threshold
--                          (see the "pre advance" handler in _load.cfg)
---------------------------------------------------------------------------

caster_tag("caster_status", function(data, cfg)
    data.spellcasting_disabled = cfg.spellcasting_allowed ~= true
end, function() wml.fire("caster_set_menu") end)

caster_tag("caster_advance", function(data, cfg)
    data.advancement_disabled = cfg.advancement_allowed ~= true
end)

caster_tag("caster_reselect", function(data, cfg)
    data.reselect_free = cfg.reselect_allowed == true
end)

caster_tag("caster_max_casts", function(data, cfg)
    data.max_casts = math.max(1, math.floor(tonumber(cfg.max_casts) or 1))
end)

-- Leaving ALL free modes restores the original per-group pools that the free
-- selection replaced with one-spell slots.
caster_tag("caster_free_assign", function(data, cfg)
    data.free_assign = cfg.free_assign_allowed == true
    return CasterOps.restore_groups(data)
end)

caster_tag("caster_free_unlocked", function(data, cfg)
    data.free_unlocked = cfg.free_unlocked_allowed == true
    return CasterOps.restore_groups(data)
end)

caster_tag("caster_free_slots", function(data, cfg)
    data.free_slots = math.floor(tonumber(cfg.slots) or 0)
end)

caster_tag("caster_free_casting", function(data, cfg)
    data.free_casting = cfg.free_casting_allowed == true
end)

caster_tag("caster_leveling", function(data, cfg)
    data.levels_normally = cfg.leveling_allowed == true
end)

---------------------------------------------------------------------------
-- CASTER RESTORE CASTS
-- Gives back casts already spent this turn, e.g. after a scripted retry. With no
-- `count`, fully restores (back to 0 spent). With `count`, restores only that many.
-- Use: [caster_restore_casts] count=1 [filter]...[/filter] [/caster_restore_casts]
---------------------------------------------------------------------------

caster_tag("caster_restore_casts", function(data, cfg)
    CasterOps.restore_casts(data, cfg.count)
end)

---------------------------------------------------------------------------
-- CASTER REFUND
-- Takes a cast back when it turned out to do nothing (cancelled, no valid target,
-- no free hex): the catalogue cost of the spell, unless the caster casts for free
-- and so never paid it, and the cast itself.
-- Use: [caster_refund] spell_id=skill_swap [filter]...[/filter] [/caster_refund]
---------------------------------------------------------------------------

function wml_actions.caster_refund(cfg)
    local spell = Catalogue.find(cfg.spell_id)
        or wml.error("[caster_refund] unknown spell_id=" .. tostring(cfg.spell_id))
    for _, u in ipairs(units_of(cfg, "caster_refund")) do
        local data = CasterState.load(u.id)
        if data then
            if not data.free_casting then Catalogue.give_back(u, spell) end
            CasterOps.restore_casts(data, 1)
            CasterState.save(data)
        end
    end
end

---------------------------------------------------------------------------
-- REFRESH SKILLS
-- Sets current_caster and fires the refresh_skills WML event (defined in spells.cfg).
---------------------------------------------------------------------------

function wml_actions.refresh_skills(cfg)
    local previous = wml.variables["current_caster"]
    wml.variables["current_caster"] = cfg.id
    wesnoth.game_events.fire("refresh_skills")
    wml.variables["current_caster"] = previous
end

---------------------------------------------------------------------------
-- REFRESH CASTER ANIMATIONS
---------------------------------------------------------------------------

function wml_actions.refresh_caster_animations(cfg)
    for _, u in ipairs(units_of(cfg, "refresh_caster_animations")) do
        if CasterState.exists(u.id) then refresh_animations(u) end
    end
end

---------------------------------------------------------------------------
-- CASTER SET MENU
-- Uses the registry instead of scanning all units.
---------------------------------------------------------------------------

local CAST_SPELLS_LABEL = _"Cast Spells"

function wml_actions.caster_set_menu(_cfg)
    local side = wml.variables["side_number"]
    for _, unit_id in ipairs(CasterState.registered_ids()) do
        wml.fire("clear_menu_item", { id = "spellcasting_object_" .. unit_id })

        local u = wesnoth.units.find_on_map{ id = unit_id }[1]
        if u and side == u.side then
            local key = CasterState.key(unit_id)
            wml.fire("set_menu_item", {
                id          = "spellcasting_object_" .. unit_id,
                image       = "misc/staff-magic-wand.png",
                description = CAST_SPELLS_LABEL,
                synced      = false,
                T.filter_location{
                    T.filter{ id = unit_id, side = side, T["not"]{ status = "sealed" } }
                },
                T.command{
                    T.show_caster_skills{ T.filter{ id = unit_id } }
                },
                T.show_if{
                    T.variable{ name = key .. ".utils_spellcasting_allowed", not_equals = "disabled" },
                    T.variable{ name = key .. ".targeting", boolean_not_equals = true },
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
    if not data or data.spellcasting_disabled or data.targeting or u.status.sealed then return end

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

    local selecting = force_select or data.wait_to_select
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

function wml_actions.select_caster_skills(cfg)
    local ids = {}
    for _, u in ipairs(units_of(cfg, "select_caster_skills")) do ids[#ids + 1] = u.id end
    schedule_deferred(ids)
end

---------------------------------------------------------------------------
-- PENDING SELECTS
---------------------------------------------------------------------------

function wml_actions.magic_flush_pending_selects(_cfg)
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

function wml_actions.show_caster_skills(cfg)
    wesnoth.audio.play("miss-2.ogg")
    for _, u in ipairs(units_of(cfg, "show_caster_skills")) do open_for_unit(u, false, false) end
end

---------------------------------------------------------------------------
-- COMMAND-DRIVEN CASTING
-- Cast a spell from WML (cutscenes, AI, scripted events) without the dialog.
--
-- [cast_spell]    — fires a normal (self/automatic) spell's event directly.
-- [cast_targeted_spell] — fires a targeted spell's "_cast" effect on a chosen hex,
--                         skipping the interactive click-to-target step.
--
-- Both deduct the spell's catalogue costs by default; add free=yes to skip
-- (a caster with free_casting set never pays either).
-- Optional gates: require_unlocked=yes / require_equipped=yes (skip if the caster
-- hasn't unlocked/equipped the spell). count_cast=yes also spends a per-turn cast.
---------------------------------------------------------------------------

local function command_cast(tag_name, cfg, fire)
    local spell_id = cfg.spell_id or wml.error("[" .. tag_name .. "] requires spell_id=")
    for _, u in ipairs(units_of(cfg, tag_name)) do
        local data = CasterState.load(u.id)
        local knows = not cfg.require_unlocked or data and data.unlocked_set[spell_id]
        local ready = not cfg.require_equipped or data and data.equipped_set[spell_id]
        if knows and ready then
            if not cfg.free then charge(u, spell_id) end
            if cfg.count_cast then count_cast(u) end
            fire(u, spell_id)
        end
    end
end

function wml_actions.cast_spell(cfg)
    command_cast("cast_spell", cfg, function(u, spell_id)
        Targeting.fire_spell(u.id, spell_id)
    end)
end

function wml_actions.cast_targeted_spell(cfg)
    -- Target hex: explicit target_x/target_y, or the first unit matching a [target] filter.
    local hex = { x = tonumber(cfg.target_x), y = tonumber(cfg.target_y) }
    if not (hex.x and hex.y) then
        local target = wml.get_child(cfg, "target")
        hex = target and wesnoth.units.find_on_map(target)[1]
            or wml.error("[cast_targeted_spell] requires target_x/target_y or a [target] filter")
        hex = { x = hex.x, y = hex.y }
    end

    command_cast("cast_targeted_spell", cfg, function(u, spell_id)
        Targeting.fire_at(u, cfg.cast_event or (spell_id .. "_cast"), { hex })
    end)
end

---------------------------------------------------------------------------
-- ADAPTIVE AI
-- [caster_ai] — adds the candidate action of ai.lua to an AI side.
--   side, score          — every caster picks the best of its own equipped spells
--   + spell, range, mode — cast this targeted spell at the best enemy in range
--                          (mode = nearest | weakest)
--   + spell, self=yes    — cast this spell on the caster itself
---------------------------------------------------------------------------

function wml_actions.caster_ai(cfg)
    cfg = wml.parsed(cfg)
    local id = "ctl_ai_" .. cfg.side .. "_" .. (cfg.spell or "auto")
    local AI_FILE = 'local _, args = ... return wesnoth.require("~add-ons/Chasing_the_Light/magic/ai/ai.lua")'
    wml.fire("modify_ai", {
        side = cfg.side, action = "add", path = "stage[main_loop].candidate_action",
        T.candidate_action{
            id = id, engine = "lua", name = id,
            max_score  = cfg.spell and cfg.score or wesnoth.require("~add-ons/Chasing_the_Light/magic/ai/ai.lua").EARLY_SCORE,
            evaluation = AI_FILE .. ".eval(args)",
            execution  = AI_FILE .. ".exec(args)",
            T.args(cfg),
        },
    })
end

---------------------------------------------------------------------------
-- AI CAST  (synced command)
---------------------------------------------------------------------------

function wesnoth.custom_synced_commands.magic_ai_cast(t)
    local tag = {
        spell_id = t.spell_id, free = t.free, count_cast = true,
        target_x = t.target_x, target_y = t.target_y,
        T.filter{ id = t.id },
    }
    wml.fire(t.target_x and "cast_targeted_spell" or "cast_spell", tag)
    local data = t.record and CasterState.load(t.id)
    if data then
        CasterOps.record_cast(data, t.record, wesnoth.current.turn)
        CasterState.save(data)
    end
    flush()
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
-- Status icons for spell-inflicted states, shown in the sidebar next to
-- poisoned/slowed. Wraps whatever handler is already installed rather than
-- replacing it, the way mainline's stun.lua does.
---------------------------------------------------------------------------

local previous_unit_status = wesnoth.interface.game_display.unit_status

function wesnoth.interface.game_display.unit_status()
    local u = wesnoth.interface.get_displayed_unit()
    if not u then return {} end
    local status = previous_unit_status()

    if u.status.blinded then
        table.insert(status, T.element{
            image   = "misc/eye.png",
            tooltip = _"blinded: This unit has its attacks disabled and cannot enforce a ZoC.",
        })
    end

    if u:matches{ T.filter_wml{ T.modifications{ T.object{ id = "skill_frostbite_frozen" } } } } then
        table.insert(status, T.element{
            image   = "misc/frozen.png",
            tooltip = _"frozen: This unit has no movement until the end of its next turn. It can still attack.",
        })
    end

    return status
end
