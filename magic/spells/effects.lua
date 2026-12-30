-- effects.lua
-- Magic System — Lua shared by the spell events in spells.cfg.

local T = wml.tag

local Sacrifice = wesnoth.require "~add-ons/Chasing_the_Light/magic/spells/sacrifice.lua"

local Effects = {}

---------------------------------------------------------------------------
-- STRIKE
-- Hits every target at the same moment and plays out the deaths.
--   damage, type — base damage, reduced by each target's own resistance
--   experience   — true if the attacker earns XP for its kills
--   animator     — animations to play together with the hit (optional)
--   after_hit    — called once the hit has been shown (optional)
---------------------------------------------------------------------------

local function fallen(u) return u.valid == "map" and u.hitpoints <= 0 end

function Effects.strike(attacker, targets, cfg)
    local from = attacker.loc
    local animator = cfg.animator or wesnoth.units.create_animator()
    local function play()
        animator:run()
        animator:clear()
    end

    local shielded = {}
    for _, u in ipairs(targets) do
        local resistance = u:resistance_against(cfg.type, false, u.x, u.y)
        local damage = math.max(0, math.floor(cfg.damage * (100 - resistance) / 100))
        if Sacrifice.shielded(u) then
            shielded[#shielded + 1] = { unit = u, damage = damage }
        else
            u.facing = wesnoth.map.get_relative_dir(u.x, u.y, attacker.x, attacker.y)
            animator:add(u, "defend", "hit", { with_bars = true, text = tostring(damage), color = { 255, 0, 0 } })
            u.hitpoints = u.hitpoints - damage
        end
    end
    play()
    if cfg.after_hit then cfg.after_hit() end

    for _, s in ipairs(shielded) do
        local u = s.unit
        if u.valid == "map" and not Sacrifice.reflect(u, math.min(u.hitpoints, s.damage), attacker) then
            u.hitpoints = u.hitpoints - s.damage
        end
    end

    local kill_experience = wesnoth.game_config.kill_experience
    local dying, xp = {}, 0
    for _, u in ipairs(targets) do
        if fallen(u) then
            xp = xp + (u.level == 0 and math.ceil(kill_experience / 2) or u.level * kill_experience)
            wesnoth.game_events.fire("last breath", u.loc, from)
        end
        if fallen(u) then
            dying[#dying + 1] = u
            animator:add(u, "death", "kill", {})
        end
    end
    if #dying > 0 then play() end

    for _, u in ipairs(dying) do
        if fallen(u) then
            wesnoth.game_events.fire("die", u.loc, from)
            if u.valid == "map" then u:erase() end
        end
    end

    if cfg.experience and xp > 0 and attacker.valid == "map" then
        attacker.experience = attacker.experience + xp
        attacker:advance(true, true)
    end
end

---------------------------------------------------------------------------
-- SCORCH  (Braziers: 20 arcane damage to adjacent enemy undead every turn)
---------------------------------------------------------------------------

function Effects.scorch(cfg)
    local spared = {}
    for id in (cfg.spares or ""):gmatch("[^,]+") do spared[id] = true end

    for _, brazier in ipairs(wesnoth.units.find_on_map{ ability = cfg.ability }) do
        if brazier.valid == "map" then
            local undead = {}
            for _, u in ipairs(wesnoth.units.find_on_map{
                race = "undead",
                T.filter_adjacent{ id = brazier.id },
                T.filter_side{ T.enemy_of{ side = brazier.side } },
            }) do
                if not spared[u.id] then undead[#undead + 1] = u end
            end
            if cfg.scroll then wml.fire("scroll_to_unit", { id = brazier.id }) end
            Effects.strike(brazier, undead, { damage = 20, type = "arcane" })
            if brazier.valid == "map" then brazier.resting = false end
            wml.fire("redraw")
        end
    end
end

---------------------------------------------------------------------------
-- STRANDED
-- Kills a unit that a spell left over a chasm or over water it cannot swim in.
---------------------------------------------------------------------------

function Effects.fall_if_stranded(u, over_chasm, over_water)
    local terrain = wesnoth.current.map[{ u.x, u.y }]
    local chasm = not u.flying and not terrain:find("%^B")
        and (terrain:find("^Q") or terrain:find("%^Qhux"))
    local water = terrain:find("^Wo") and u:defense_on(terrain) == 0
    if not (chasm or water) then return end

    wml.fire("message", { speaker = u.id, message = chasm and over_chasm or over_water })
    wml.fire("kill", { id = u.id, animate = true, fire_event = true })
end

---------------------------------------------------------------------------
-- TIMED EFFECTS
-- An effect that lasts for a while is marked by a variable on the unit:
--   "side turn"     — ends when the side stored in the variable starts its turn
--   "side turn end" — ends when the unit's own side finishes its turn
-- Victory ends all of them.
---------------------------------------------------------------------------

local TIMED = {
    { variable = "ctl_invincible_side", ends = "side turn", finish = function(u)
        u.status.invulnerable = false
    end },
    { variable = "ctl_sacrifice_side", ends = "side turn", finish = function() end },
    { variable = "ctl_mark_side", ends = "side turn", finish = function(u)
        u:remove_modifications({ id = "skill_mark_target" }, "object")
    end },
    { variable = "ctl_seal_side", ends = "side turn", finish = function(u, _, victory)
        u.status.sealed = false
        if not victory or not wesnoth.sides.is_enemy(1, u.side) then
            wml.fire("unpetrify", { id = u.id })
        end
    end },
    { variable = "ctl_possess_side", ends = "side turn end", finish = function(u, home)
        u.side = home
    end },
    { variable = "ctl_provoked", ends = "side turn end", finish = function(u)
        u:remove_modifications({ id = "skill_provoke_target" }, "object")
    end },
}

local function expire(units, is_over, victory)
    for _, u in ipairs(units) do
        for _, effect in ipairs(TIMED) do
            local value = u.variables[effect.variable]
            if value and is_over(u, effect, value) then
                u.variables[effect.variable] = nil
                effect.finish(u, value, victory)
            end
        end
    end
end

function Effects.expire(moment)
    local side = wesnoth.current.side
    expire(wesnoth.units.find_on_map{}, function(u, effect, value)
        return effect.ends == moment and side == (moment == "side turn" and value or u.side)
    end, false)
end

function Effects.expire_all()
    local function always() return true end
    expire(wesnoth.units.find_on_map{}, always, true)
    expire(wesnoth.units.find_on_recall{}, always, true)
end

function Effects.seal(u, side)
    wml.fire("sound", { name = "petrified.ogg" })
    u.variables.ctl_seal_side = side
    u.status.sealed = true
    u.status.uncovered = true
    wml.fire("petrify", { id = u.id })
end

return Effects
