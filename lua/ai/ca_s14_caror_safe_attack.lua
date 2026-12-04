local AH = wesnoth.require "ai/lua/ai_helper.lua"
local M = wesnoth.map

local plan

local function usable_hex(boss, x, y)
    if (x ~= boss.x or y ~= boss.y) and wesnoth.terrain_types[wesnoth.current.map[{ x, y }]].village then return false end
    local occ = wesnoth.units.get(x, y)
    return not occ or occ.id == boss.id
end

local function find_plan(cfg)
    local boss = wesnoth.units.find_on_map{
        side = wesnoth.current.side,
        wml.tag["and"](wml.get_child(cfg, "filter") or {})
    }[1]
    if not boss or boss.status.petrified or boss.attacks_left <= 0 then return nil end

    local enemies = {}
    for _, e in ipairs(wesnoth.units.find_on_map{}) do
        if wesnoth.sides.is_enemy(boss.side, e.side) and not e.status.petrified then
            enemies[#enemies + 1] = e
        end
    end
    if #enemies == 0 then return nil end

    local reach = (boss.moves > 0) and wesnoth.paths.find_reach(boss) or { { boss.x, boss.y, 0 } }

    local best, best_r
    for _, r in ipairs(reach) do
        local x, y = r[1], r[2]
        if usable_hex(boss, x, y) then
            for _, e in ipairs(enemies) do
                if M.distance_between(x, y, e.x, e.y) == 1 then
                    local probe = boss:clone()
                    probe.x, probe.y = x, y
                    for w = 1, #probe.attacks do
                        local att, def = wesnoth.simulate_combat(probe, w, e)
                        if att.hp_chance[0] == 0 then
                            local rating = 100 * def.hp_chance[0] + (e.hitpoints - def.average_hp) + 0.01 * (r[3] or 0)
                            if not best_r or rating > best_r then
                                best_r = rating
                                best = { src = { boss.x, boss.y }, dst = { x, y }, target = { e.x, e.y }, weapon = w }
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

local ca = {}

function ca:evaluation(cfg)
    plan = find_plan(cfg)
    if plan then return cfg.ca_score or 100010 end
    return 0
end

function ca:execution(cfg)
    local p = plan
    plan = nil
    if not p then return end
    AH.robust_move_and_attack(ai, p.src, p.dst, p.target, { weapon = p.weapon })
end

return ca
