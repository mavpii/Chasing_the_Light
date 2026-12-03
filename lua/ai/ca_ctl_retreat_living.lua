local AH = wesnoth.require "ai/lua/ai_helper.lua"
local LS = wesnoth.require "location_set"
local R = wesnoth.require "ai/lua/retreat.lua"

local retreat_unit, retreat_loc

local function kill_available()
    local attackers = AH.get_units_with_attacks { side = wesnoth.current.side }
    if not attackers[1] then return false end
    for _, att in ipairs(AH.get_attacks(attackers, { simulate_combat = true })) do
        if att.def_stats.hp_chance[0] > 0.5 then return true end
    end
    return false
end

local ca = {}

function ca:evaluation(cfg)
    retreat_unit, retreat_loc = nil, nil
    if ai.aspects.retreat_factor <= 0 then return 0 end

    local units = AH.get_units_with_moves({
        side = wesnoth.current.side,
        wml.tag["and"](wml.get_child(cfg, "filter") or {})
    }, true)
    if not units[1] then return 0 end

    local unit, loc = R.retreat_injured_units(units, LS.of_pairs(ai.aspects.avoid))
    if not unit then return 0 end

    retreat_unit, retreat_loc = unit, loc
    if kill_available() then return 95000 end
    return cfg.ca_score or 192000
end

function ca:execution(cfg)
    local u, l = retreat_unit, retreat_loc
    retreat_unit, retreat_loc = nil, nil
    if u and l then AH.robust_move_and_attack(ai, u, l) end
end

return ca
