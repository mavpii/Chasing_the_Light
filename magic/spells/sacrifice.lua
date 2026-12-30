-- sacrifice.lua
-- Magic System — Soulbound: damage dealt to a unit with [reflect_damage] is passed
-- on to its nearest ally. The spell's events and its object are in spells.cfg.

local T = wml.tag

local Sacrifice = {}

local ward_off, warded = false, {}

local function sacrifice_servants(u)
    return wesnoth.units.find_on_map{
        T.filter_side{ T.allied_with{ side = u.side } },
        T["not"]{ id = u.id },
        T["not"]{ status = "petrified" }
    }
end

function Sacrifice.shielded(u)
    if ward_off then return false end
    if not (u and u.valid == "map" and u:matches{ ability = "reflect_damage" }) then return false end
    return #sacrifice_servants(u) > 0
end

local function nearest_servant(u)
    local best, best_d
    for _, s in ipairs(sacrifice_servants(u)) do
        local d = wesnoth.map.distance_between(u.x, u.y, s.x, s.y)
        if not best_d or d < best_d then best, best_d = s, d end
    end
    return best
end

function Sacrifice.reflect(victim, damage, harmer)
    damage = tonumber(damage) or 0
    if damage <= 0 or not Sacrifice.shielded(victim) then return false end
    local target = nearest_servant(victim)
    local target_id = target.id

    target.facing = wesnoth.map.get_relative_dir(target.x, target.y, victim.x, victim.y)
    local animator = wesnoth.units.create_animator()
    animator:add(victim, "sacrifice_ward", "hit", {})
    animator:add(target, "defend", damage >= target.hitpoints and "kill" or "hit", { with_bars = true, text = tostring(damage), color = {255,0,0} })
    animator:run()
    animator:clear()

    target.hitpoints = target.hitpoints - damage
    if target.hitpoints <= 0 then
        local kill = { id = target_id, animate = true, fire_event = true, scroll = false }
        if harmer and harmer.valid == "map" then table.insert(kill, T.secondary_unit{ id = harmer.id }) end
        wesnoth.wml_actions.kill(kill)
    end

    wesnoth.wml_actions.fire_event{
        name = "sacrifice_redirect",
        T.primary_unit{ id = target_id },
        T.secondary_unit{ id = victim.id }
    }
    return true
end

local function weapon_index(u, w)
    if not (u and w) then return nil end
    for i, a in ipairs(u.attacks) do
        if a.name == w.name then return i end
    end
end

function Sacrifice.combat_hit(victim_attacks)
    if (tonumber(wml.variables["damage_inflicted"]) or 0) > 0 then return end
    local ctx = wesnoth.current.event_context
    local attacker = wesnoth.units.get(ctx.x1, ctx.y1)
    local defender = wesnoth.units.get(ctx.x2, ctx.y2)
    local victim = victim_attacks and attacker or defender
    local hitter = victim_attacks and defender or attacker
    if not Sacrifice.shielded(victim) then return end

    local att_index = weapon_index(attacker, ctx.weapon)
    local def_index = weapon_index(defender, ctx.second_weapon)
    if not att_index then return end
    ward_off = true
    local ok, _, _, att_weapon, def_weapon
    if def_index then
        ok, _, _, att_weapon, def_weapon = pcall(wesnoth.simulate_combat, attacker, att_index, defender, def_index)
    else
        ok, _, _, att_weapon, def_weapon = pcall(wesnoth.simulate_combat, attacker, att_index, defender)
    end
    ward_off = false
    if not ok then return end

    local weapon = victim_attacks and def_weapon or att_weapon
    if not weapon then return end
    warded[victim.id] = true
    Sacrifice.reflect(victim, math.min(victim.hitpoints, weapon.damage), hitter)
end

function Sacrifice.attack_end()
    for id in pairs(warded) do
        local u = wesnoth.units.get(id)
        if u then
            u.status.slowed = false
            u.status.petrified = false
        end
    end
    warded = {}
end

local base_harm = wesnoth.wml_actions.harm_unit

local function with_filter(lit, filter, overrides)
    local out = {}
    for k, v in pairs(lit) do
        if type(k) ~= "number" then out[k] = v end
    end
    for _, child in ipairs(lit) do
        if child[1] ~= "filter" then out[#out + 1] = child end
    end
    out[#out + 1] = T.filter(filter)
    if overrides then
        out.variable = nil
        for k, v in pairs(overrides) do out[k] = v end
    end
    return wml.tovconfig(out)
end

local function harm_damage(lit, u)
    local saved = wml.variables["this_unit"]
    wml.variables["this_unit"] = nil
    wml.variables["this_unit"] = u.__cfg
    local cfg = wml.tovconfig(lit)
    local amount = tonumber(cfg.amount) or 0
    local alignment = cfg.alignment or "neutral"
    local damage_type = cfg.damage_type or "dummy"
    local modifier = tonumber(cfg.resistance_multiplier) or 1
    wml.variables["this_unit"] = nil
    wml.variables["this_unit"] = saved

    if amount == 0 then return 0 end
    local tod_bonus = wesnoth.schedule.get_illumination(u).lawful_bonus
    local multiplier = 100
    if alignment == "lawful" then
        multiplier = multiplier + tod_bonus
    elseif alignment == "chaotic" then
        multiplier = multiplier - tod_bonus
    elseif alignment == "liminal" then
        multiplier = multiplier + math.max(0, wesnoth.current.schedule.liminal_bonus - math.abs(tod_bonus))
    end
    multiplier = multiplier * (100 - u:resistance_against(damage_type)) * modifier
    local rounding = (multiplier < 10000) and 5000 or 4999
    return math.max(1, math.floor((amount * multiplier + rounding) / 10000))
end

function wesnoth.wml_actions.harm_unit(cfg)
    local filter = wml.get_child(cfg, "filter")
    if not filter then return base_harm(cfg) end

    local shielded = {}
    for _, u in ipairs(wesnoth.units.find_on_map(filter)) do
        if Sacrifice.shielded(u) then shielded[#shielded + 1] = u end
    end
    if #shielded == 0 then return base_harm(cfg) end

    local lit = wml.literal(cfg)
    local lit_filter = wml.get_child(lit, "filter")
    local ids = {}
    for _, u in ipairs(shielded) do ids[#ids + 1] = u.id end

    base_harm(with_filter(lit, { T["and"](lit_filter), T["not"]{ id = table.concat(ids, ",") } }))

    local harmer_filter = wml.get_child(cfg, "filter_second")
    local harmer = harmer_filter and wesnoth.units.find_on_map(harmer_filter)[1]

    for _, u in ipairs(shielded) do
        if u.valid == "map" then
            if Sacrifice.shielded(u) then
                Sacrifice.reflect(u, math.min(u.hitpoints, harm_damage(lit, u)), harmer)
            else
                base_harm(with_filter(lit, { id = u.id }, {}))
            end
        end
    end
end

-- The object's [damage] filter calls it by name (lua_function).
ctl_sacrifice_shielded = Sacrifice.shielded

return Sacrifice
