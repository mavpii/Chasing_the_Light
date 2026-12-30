-- targeting.lua
-- Magic System — click-to-target casting
-- [target_spell] marks the hexes a spell may be cast on and waits for a click.
-- The chosen hex fires "<spell_id>_cast" (with its _pre/_post hooks), any other
-- click cancels the cast and refunds it.

local T = wml.tag

local CasterState = wesnoth.require "~add-ons/Chasing_the_Light/magic/core/state.lua"

local Targeting = {}

---------------------------------------------------------------------------
-- Spell events
-- Every spell event the system fires is bracketed by two optional hooks:
--   <event>_pre   — fired immediately before the spell's own event
--   <event>_post  — fired immediately after it
-- They are ordinary game events, so a scenario can hang setup/cleanup on any
-- spell without touching spells.cfg, and cost nothing when no handler exists.
---------------------------------------------------------------------------

function Targeting.fire_spell(caster_id, event)
    wml.variables["current_caster"] = caster_id
    wesnoth.game_events.fire(event .. "_pre")
    wesnoth.game_events.fire(event)
    wesnoth.game_events.fire(event .. "_post")
end

local function aim(hex)
    wml.variables["unit_to_cast_on_x"] = hex.x
    wml.variables["unit_to_cast_on_y"] = hex.y
end

function Targeting.fire_at(caster, event, path)
    wml.variables["current_caster"]   = caster.id
    wml.variables["unit_to_modify_x"] = caster.x
    wml.variables["unit_to_modify_y"] = caster.y
    aim(path[#path])
    wesnoth.game_events.fire(event .. "_pre")
    for _, hex in ipairs(path) do
        aim(hex)
        wesnoth.game_events.fire(event)
    end
    wesnoth.game_events.fire(event .. "_post")
end

---------------------------------------------------------------------------
-- Shapes: each returns the list of paths that may be clicked. The last hex of
-- a path is the one to click, the spell's event is fired on every hex of it.
---------------------------------------------------------------------------

local function hexes_around(caster, radius)
    local hexes = {}
    for x = caster.x - radius, caster.x + radius do
        for y = caster.y - radius, caster.y + radius do
            if wesnoth.current.map:on_board(x, y)
               and wesnoth.map.distance_between(caster.x, caster.y, x, y) <= radius then
                hexes[#hexes + 1] = { x = x, y = y }
            end
        end
    end
    return hexes
end

local SHAPES = {}

function SHAPES.adjacent(caster, cfg)
    local mover = (cfg.unit_type or "") ~= "" and wesnoth.units.create{
        type = cfg.unit_type, random_traits = false, generate_name = false,
    }
    local paths = {}
    for _, hex in ipairs(hexes_around(caster, cfg.radius)) do
        if not wesnoth.units.get(hex.x, hex.y)
           and (not mover or mover:movement_on(wesnoth.current.map[{ hex.x, hex.y }]) < 99) then
            paths[#paths + 1] = { hex }
        end
    end
    return paths
end

function SHAPES.ranged(caster, cfg)
    local filter = wml.get_child(cfg, "filter")
    local paths = {}
    for _, hex in ipairs(hexes_around(caster, cfg.radius)) do
        local u = wesnoth.units.get(hex.x, hex.y)
        if u and (cfg.self or u.id ~= caster.id)
           and (cfg.side == "any" or wesnoth.sides.is_enemy(u.side, caster.side) == (cfg.side == "enemy"))
           and (not filter or u:matches(filter)) then
            paths[#paths + 1] = { hex }
        end
    end
    return paths
end

function SHAPES.rose(caster, cfg)
    local paths = {}
    for _, direction in ipairs{ "n", "s", "ne", "nw", "sw", "se" } do
        local path = {}
        for step = 1, cfg.radius do
            local hex = wesnoth.map.get_direction(caster.loc, direction, step)
            if not wesnoth.current.map:on_board(hex.x, hex.y) then break end
            path[step] = { x = hex.x, y = hex.y }
            paths[#paths + 1] = { table.unpack(path) }
        end
    end
    return paths
end

---------------------------------------------------------------------------
-- Cast in progress
---------------------------------------------------------------------------

local active

local function finish(cast)
    local caster = cast.caster
    if CasterState.exists(cast.caster_id) then
        if caster.valid then caster.attacks_left, caster.moves = cast.attacks_left, cast.moves end
        CasterState.set(cast.caster_id, "targeting", false)
    end
end

function wesnoth.custom_synced_commands.on_click_spell_event(click)
    local cast = active
    if not cast then return end
    active = nil
    wesnoth.game_events.on_mouse_button = nil

    local chosen
    for _, path in ipairs(cast.paths) do
        local hex = path[#path]
        wesnoth.interface.remove_item(hex.x, hex.y, cast.image)
        if hex.x == click.x and hex.y == click.y then chosen = path end
    end
    wml.fire("redraw")

    if chosen then
        if cast.shape == "rose" then
            cast.caster.facing = wesnoth.map.get_relative_dir(cast.caster.x, cast.caster.y, click.x, click.y)
            local animator = wesnoth.units.create_animator()
            animator:add(cast.caster, "attack", "hit", { range = "ranged" })
            animator:run()
            animator:clear()
        end
        Targeting.fire_at(cast.caster, cast.spell_id .. "_cast", chosen)
        finish(cast)
    else
        finish(cast)
        wml.fire("caster_refund", { spell_id = cast.spell_id, T.filter{ id = cast.caster_id } })
    end

    wesnoth.interface.allow_end_turn(true)
    wesnoth.units.select()
    wml.fire.do_command({ T.fire_event{ raise = "magic_sync_flush" } })
end

function wesnoth.wml_actions.target_spell(cfg)
    cfg = wml.parsed(cfg)
    local caster = wesnoth.units.find_on_map{ id = wml.variables["current_caster"] }[1]
    if not caster then return end

    active = {
        spell_id = cfg.spell_id, shape = cfg.shape, image = cfg.image, paths = SHAPES[cfg.shape](caster, cfg),
        caster = caster, caster_id = caster.id, attacks_left = caster.attacks_left, moves = caster.moves,
    }
    wesnoth.interface.allow_end_turn(false)
    if CasterState.exists(caster.id) then CasterState.set(caster.id, "targeting", true) end
    caster.attacks_left, caster.moves = 0, 0

    for _, path in ipairs(active.paths) do
        local hex = path[#path]
        wesnoth.interface.add_item_image(hex.x, hex.y, cfg.image)
    end

    if wesnoth.sides[caster.side].is_local then
        wesnoth.game_events.on_mouse_button = function(x, y, button, event)
            if event and button == "left" then
                wesnoth.sync.invoke_command("on_click_spell_event", { x = x, y = y })
            end
        end
    end

    wesnoth.interface.delay(300)
    wesnoth.units.select()
    wesnoth.interface.deselect_hex()
    wml.fire("redraw")
end

return Targeting
