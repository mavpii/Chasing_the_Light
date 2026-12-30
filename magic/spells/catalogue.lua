-- catalogue.lua
-- Magic System — read access to the spell table (table.lua) and spell costs.

local Table = wesnoth.require "~add-ons/Chasing_the_Light/magic/spells/table.lua"

local Catalogue = { locked = Table.locked }

local ordered, by_id, parents = {}, {}, {}

do
    local keys = {}
    for key in pairs(Table.skill_set) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local spell = Table.skill_set[key]
        ordered[#ordered + 1] = spell
        by_id[spell.id] = spell
        for _, sub in ipairs(spell.subskills or {}) do
            by_id[sub.id]   = sub
            parents[sub.id] = spell.id
        end
    end
end

---------------------------------------------------------------------------
-- Lookup
---------------------------------------------------------------------------

function Catalogue.all() return ordered end

function Catalogue.find(id) return by_id[id] end

function Catalogue.parent(id) return parents[id] end

function Catalogue.subskill_ids(id)
    local ids = {}
    for _, sub in ipairs(by_id[id] and by_id[id].subskills or {}) do ids[#ids + 1] = sub.id end
    return ids
end

function Catalogue.castable_ids(id)
    local ids = Catalogue.subskill_ids(id)
    return #ids > 0 and ids or { id }
end

---------------------------------------------------------------------------
-- Costs
---------------------------------------------------------------------------

function Catalogue.has_cost(spell)
    return (spell.xp_cost or spell.hp_cost or spell.gold_cost or spell.atk_cost) ~= nil
end

function Catalogue.lacking(u, spell)
    if spell.xp_cost   and spell.xp_cost   >  u.experience               then return "xp"   end
    if spell.hp_cost   and spell.hp_cost   >= u.hitpoints                then return "hp"   end
    if spell.gold_cost and spell.gold_cost >  wesnoth.sides[u.side].gold then return "gold" end
    if spell.atk_cost  and spell.atk_cost  >  u.attacks_left             then return "atk"  end
end

function Catalogue.pay(u, spell)
    local side = wesnoth.sides[u.side]
    if spell.xp_cost   then u.experience   = u.experience   - spell.xp_cost   end
    if spell.hp_cost   then u.hitpoints    = u.hitpoints    - spell.hp_cost   end
    if spell.gold_cost then side.gold      = side.gold      - spell.gold_cost end
    if spell.atk_cost  then u.attacks_left = u.attacks_left - spell.atk_cost  end
end

function Catalogue.give_back(u, spell)
    local side = wesnoth.sides[u.side]
    if spell.xp_cost   then u.experience   = u.experience   + spell.xp_cost   end
    if spell.hp_cost   then u.hitpoints    = math.min(u.max_hitpoints, u.hitpoints + spell.hp_cost) end
    if spell.gold_cost then side.gold      = side.gold      + spell.gold_cost end
    if spell.atk_cost  then u.attacks_left = u.attacks_left + spell.atk_cost  end
end

return Catalogue
