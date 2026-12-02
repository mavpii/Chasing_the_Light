local AH = wesnoth.require "ai/lua/ai_helper.lua"
local BC = wesnoth.require "ai/lua/battle_calcs.lua"

local best_attack, avoid_map

local ca = {}

function ca:evaluation(cfg)
    best_attack, avoid_map = nil, nil
    local units = AH.get_units_with_attacks{
        side = wesnoth.current.side,
        wml.tag["and"](wml.get_child(cfg, "filter") or {})
    }
    if not units[1] then return 0 end

    local attacks = AH.get_attacks(units)
    if not attacks[1] then return 0 end

    avoid_map = AH.get_avoid_map(ai, nil, true)

    local max_rating = -math.huge
    for _, att in ipairs(attacks) do
        if not avoid_map:get(att.dst.x, att.dst.y) then
            local attacker = wesnoth.units.get(att.src.x, att.src.y)
            local enemy = wesnoth.units.get(att.target.x, att.target.y)
            local rating = BC.attack_rating(attacker, enemy, { att.dst.x, att.dst.y })
            if rating > max_rating then
                max_rating, best_attack = rating, att
            end
        end
    end

    if best_attack then return cfg.ca_score or 100000 end
    return 0
end

function ca:execution(cfg)
    local att = best_attack
    best_attack = nil
    if not att then return end
    AH.robust_move_and_attack(ai, att.src, att.dst, att.target, { avoid_map = avoid_map })
end

return ca
