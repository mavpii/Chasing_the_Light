-- ai.lua
-- Magic System — Adaptive AI casting (Lua candidate action).
--
-- Lets an AI side use its casters' spells as part of its normal decision loop.
-- Autonomous mode ({CASTER_AI side score}): each caster looks at ITS OWN equipped
-- spells and, via the editable profiles in ai_profiles.lua, picks the most useful
-- one for the current board. Explicit mode ({CASTER_AI_SPELL...}) forces one spell.
-- The cast itself goes through the [cast_spell] / [cast_targeted_spell] WML tags.
--
-- Casts are CHARGED by default (xp/hp/gold/attack) — the AI never picks a spell it
-- cannot afford. Pass free=true in a hand-written candidate action to cast for free.
--
-- Full-path requires so this works no matter how it is loaded (it is required
-- lazily from the candidate-action eval/exec strings).

local CasterState = wesnoth.require "~add-ons/Chasing_the_Light/magic/core/state.lua"
local CasterOps   = wesnoth.require "~add-ons/Chasing_the_Light/magic/core/ops.lua"
local Catalogue   = wesnoth.require "~add-ons/Chasing_the_Light/magic/spells/catalogue.lua"
local PROFILES    = wesnoth.require "~add-ons/Chasing_the_Light/magic/ai/ai_profiles.lua"
local AH          = wesnoth.require "ai/lua/ai_helper.lua"

local M = {}

-- Spell-choice variety: a spell cast `age` turns ago has its utility scaled down
-- to REPEAT_MIN_FACTOR, ramping linearly back to 1 over REPEAT_WINDOW turns. Keeps
-- the AI from camping on one favorite spell when several are close in value, while
-- still letting a clear enough need (e.g. an urgent heal) win again immediately.
local REPEAT_WINDOW     = 3
local REPEAT_MIN_FACTOR = 0.5

M.EARLY_SCORE = 199000

-- `data` is the caster's state table; a free-casting caster can afford anything.
local function can_afford(u, id, data)
    local spell = Catalogue.find(id)
    return data.free_casting or not spell or not Catalogue.lacking(u, spell)
end

---------------------------------------------------------------------------
-- Geometry / unit helpers
---------------------------------------------------------------------------
local function same_team(a, b)
    return not wesnoth.sides.is_enemy(a.side, b.side)
end

local unit_snapshot

local function all_units()
    return unit_snapshot or wesnoth.units.find_on_map{}
end

local function with_snapshot(fn, ...)
    unit_snapshot = wesnoth.units.find_on_map{}
    local ok, a, b = pcall(fn, ...)
    unit_snapshot = nil
    if not ok then error(a, 0) end
    return a, b
end

local function enemies_within(u, range)
    local out = {}
    for _, e in ipairs(all_units()) do
        if e.id ~= u.id and not same_team(u, e)
           and wesnoth.map.distance_between(u.x, u.y, e.x, e.y) <= range then
            out[#out + 1] = e
        end
    end
    return out
end

local function allies_within(u, range, include_self)
    local out = {}
    for _, a in ipairs(all_units()) do
        if same_team(u, a) and (include_self or a.id ~= u.id)
           and wesnoth.map.distance_between(u.x, u.y, a.x, a.y) <= range then
            out[#out + 1] = a
        end
    end
    return out
end

-- power adjusted for the target's resistance to dtype (same formula spells.cfg's
-- own [harm_unit]/resistance_against handlers use). No dtype -> power unchanged.
local function adjusted_power(power, target, dtype)
    if not dtype then return power end
    return math.floor(power * (100 - target:resistance_against(dtype, false, target.x, target.y)) / 100)
end

-- An empty hex adjacent to the caster, closest to the nearest enemy (for summons).
local function empty_adjacent_toward_enemy(u)
    local foes = enemies_within(u, 999)
    local nf, nd
    for _, e in ipairs(foes) do
        local d = wesnoth.map.distance_between(u.x, u.y, e.x, e.y)
        if not nf or d < nd then nf, nd = e, d end
    end
    if not nf then return nil end
    local best, bestd
    for dx = -1, 1 do for dy = -1, 1 do
        local x, y = u.x + dx, u.y + dy
        if wesnoth.map.distance_between(u.x, u.y, x, y) == 1
           and #wesnoth.units.find_on_map{ x = x, y = y } == 0 then
            local d = wesnoth.map.distance_between(x, y, nf.x, nf.y)
            if not best or d < bestd then best, bestd = { x = x, y = y }, d end
        end
    end end
    return best
end

---------------------------------------------------------------------------
-- Per-kind valuation. Each returns { util=, target=unit|hex, self=bool } or nil.
---------------------------------------------------------------------------
local KINDS = {}

KINDS.damage = function(u, p)
    local best, bu
    for _, e in ipairs(enemies_within(u, p.range or 1)) do
        local v = (p.power or 10)
        local dmg = adjusted_power(p.power or 10, e, p.dtype)
        if dmg >= e.hitpoints then v = v + 50 end                     -- can finish it
        v = v + (e.max_hitpoints - e.hitpoints) * 0.2                 -- prefer wounded
        if not best or v > bu then best, bu = e, v end
    end
    if best then return { util = (p.base or 20) + bu, target = best } end
end

-- Damage that scales with the wounds the target already carries (Purge). It does
-- nothing to a fresh unit and finishes a broken one, so what is valued is the
-- kill, not the hit -- and `races` keeps the AI from spending a cast on something
-- the spell cannot touch at all.
KINDS.execute = function(u, p)
    local best, bv
    for _, e in ipairs(enemies_within(u, p.range or 1)) do
        if not p.races or p.races[e.race] then
            local dmg = adjusted_power(
                math.floor((e.max_hitpoints - e.hitpoints) * (p.share or 0.5)), e, p.dtype)
            local v = dmg
            if dmg >= e.hitpoints then v = v + 50 end                 -- can finish it
            if dmg > 0 and (not best or v > bv) then best, bv = e, v end
        end
    end
    if best then return { util = (p.base or 15) + bv, target = best } end
end

KINDS.aoe_self = function(u, p)
    local r = p.radius or 1
    local foes = #enemies_within(u, r)
    if foes < (p.min or 1) then return nil end
    local allies = #allies_within(u, r, false)
    local util = (p.base or 10) + (p.power or 10) * foes - (p.ally_penalty or 8) * allies
    if util <= 0 then return nil end
    return { util = util, self = true }
end

KINDS.heal_target = function(u, p)
    local best, bu
    for _, a in ipairs(allies_within(u, p.range or 1, true)) do
        local missing = a.max_hitpoints - a.hitpoints
        if missing > 0 and (not best or missing > bu) then best, bu = a, missing end
    end
    if best then return { util = (p.base or 15) + bu, target = best } end
end

KINDS.heal_self_aura = function(u, p)
    local total = 0
    for _, a in ipairs(allies_within(u, p.radius or 1, true)) do
        total = total + (a.max_hitpoints - a.hitpoints)
    end
    if total <= 0 then return nil end
    return { util = (p.base or 10) + total, self = true }
end

KINDS.buff_self = function(u, p)
    local n = #enemies_within(u, p.threat or 3)
    if n < (p.min or 1) then return nil end
    return { util = (p.base or 20) + (p.weight or 12) * n, self = true }
end

KINDS.debuff_aura = function(u, p)
    local foes = enemies_within(u, p.radius or 2)
    if #foes < (p.min or 1) then return nil end
    local util = (p.base or 15) + (p.weight or 8) * #foes
    if p.vs_casters then
        for _, e in ipairs(foes) do
            if CasterState.exists(e.id) then util = util + 40; break end
        end
    end
    return { util = util, self = true }
end

KINDS.buff_team = function(u, p)
    local allies = #allies_within(u, p.radius or 6, false)
    if allies < (p.min or 2) then return nil end
    return { util = (p.base or 10) + (p.weight or 8) * allies, self = true }
end

-- Обмін поточними HP з ціллю (Джев'янове "Обмін матерій"). Має сенс ТІЛЬКИ коли
-- кастер поранений, а ціль здоровіша за нього: інакше він добровільно віддає
-- власне здоров'я. Тому рахуємо реальний приріст і не повертаємо нічого, поки
-- він не перевищить min_gain. loss_weight -- наскільки цінна шкода, завдана цілі.
KINDS.hp_swap = function(u, p)
    local best, bv
    for _, e in ipairs(enemies_within(u, p.range or 1)) do
        local gain = math.min(e.hitpoints, u.max_hitpoints) - u.hitpoints
        local loss = e.hitpoints - math.min(u.hitpoints, e.max_hitpoints)
        if gain >= (p.min_gain or 8) then
            local v = gain + loss * (p.loss_weight or 0.5)
            if not best or v > bv then best, bv = e, v end
        end
    end
    if best then return { util = (p.base or 20) + bv, target = best } end
end

-- Переліпити сусіда на слабку копію себе ("Подоба"). Придатна лише дрібнота
-- (max_level), і серед неї беремо найдешевшу втрату -- найнижчий рівень.
KINDS.transmute_ally = function(u, p)
    if #enemies_within(u, p.threat or 4) < 1 then return nil end
    local best, bv
    for _, a in ipairs(allies_within(u, p.range or 1, false)) do
        if (a.level or 1) <= (p.max_level or 2) and (not p.races or p.races[a.race]) then
            local v = 20 - (a.level or 1) * 4
            if not best or v > bv then best, bv = a, v end
        end
    end
    if best then return { util = (p.base or 22) + bv, target = best } end
end

KINDS.summon = function(u, p)
    if #enemies_within(u, p.threat or 4) < 1 then return nil end
    local hex = empty_adjacent_toward_enemy(u)
    if not hex then return nil end
    return { util = (p.base or 15), target = hex }
end

---------------------------------------------------------------------------
-- Move-into-range: if a spell scores nothing from the caster's current hex,
-- search hexes it can reach this turn for a better spot. KINDS.* functions only
-- ever read u.id/u.side/u.x/u.y/u.hitpoints/u.max_hitpoints (no unit methods), so
-- a plain probe table stands in for a real unit at a hypothetical hex.
---------------------------------------------------------------------------
local function probe_at(u, x, y)
    return { side = u.side, x = x, y = y, id = u.id,
             hitpoints = u.hitpoints, max_hitpoints = u.max_hitpoints }
end

-- Returns the best (hex, result) for prof's kind, preferring u's current hex.
local function best_hex_for(u, prof)
    local handler = KINDS[prof.kind]
    if not handler then return nil end
    local res = handler(u, prof)
    if res then return { x = u.x, y = u.y }, res end

    local best_hex, best_res
    for _, r in ipairs(wesnoth.paths.find_reach(u, {})) do
        if not (r[1] == u.x and r[2] == u.y) then
            local hres = handler(probe_at(u, r[1], r[2]), prof)
            if hres and (not best_res or hres.util > best_res.util) then
                best_hex, best_res = { x = r[1], y = r[2] }, hres
            end
        end
    end
    return best_hex, best_res
end

---------------------------------------------------------------------------
-- Candidate casters: registered casters of the acting side that can still cast.
---------------------------------------------------------------------------
local function ready_casters()
    local out = {}
    for _, u in ipairs(wesnoth.units.find_on_map{ side = wesnoth.current.side }) do
        local data = CasterState.load(u.id)
        if data and not data.spellcasting_disabled and not u.status.petrified
           and not u.status.hollow and CasterOps.can_cast(data) then
            out[#out + 1] = { unit = u, data = data }
        end
    end
    return out
end

-- Issues the chosen cast through the WML tags. Charged unless cfg.free == true.
-- Moves the caster to pick.move_to first if the best casting hex isn't its current one.
local function do_cast(cfg, pick)
    local cmd = {
        id       = pick.caster.id,
        spell_id = pick.spell,
        free     = cfg.free == true,
        record   = not cfg.spell and pick.spell or nil,
    }
    if not pick.self then
        cmd.target_x, cmd.target_y = pick.target.x, pick.target.y
    end

    if pick.move_to and (pick.move_to.x ~= pick.caster.x or pick.move_to.y ~= pick.caster.y) then
        AH.movefull_stopunit(ai, pick.caster, pick.move_to.x, pick.move_to.y)
    end
    if not pick.caster.valid then return end

    wesnoth.sync.invoke_command("magic_ai_cast", cmd)
end

---------------------------------------------------------------------------
-- Autonomous mode: the caster picks the best of its own equipped spells.
---------------------------------------------------------------------------
local function choose_for(u, data)
    local best
    for _, spell_id in ipairs(data.equipped) do
        for _, cast_id in ipairs(Catalogue.castable_ids(spell_id)) do
            local prof = PROFILES[cast_id]
            if prof and can_afford(u, cast_id, data) then
                local hex, res = best_hex_for(u, prof)
                if res then
                    res.util = res.util * CasterOps.repeat_factor(
                        data, cast_id, wesnoth.current.turn, REPEAT_WINDOW, REPEAT_MIN_FACTOR)
                    if not best or res.util > best.util then
                        best = { caster = u, spell = cast_id,
                                 util = res.util, self = res.self, target = res.target,
                                 move_to = not prof.in_place and hex or nil,
                                 free = data.free_casting }
                    end
                end
            end
        end
    end
    return best
end

-- Best (caster, spell, target) across all of the side's ready casters.
local function choose_auto()
    local best
    for _, c in ipairs(ready_casters()) do
        local pick = choose_for(c.unit, c.data)
        if pick and (not best or pick.util > best.util) then best = pick end
    end
    return best
end

local function casts_early(pick)
    local m = pick.move_to
    if m and (m.x ~= pick.caster.x or m.y ~= pick.caster.y) then return false end
    local spell = Catalogue.find(pick.spell)
    return pick.free or not (spell and spell.gold_cost)
end

---------------------------------------------------------------------------
-- Explicit mode: cast one specific spell (used by CASTER_AI_SPELL macros).
-- cfg = { spell, range?, mode?, self?, score, free? }
---------------------------------------------------------------------------
local function pick_target(u, cfg)
    local best, bk
    for _, e in ipairs(enemies_within(u, cfg.range or 1)) do
        local key = (cfg.mode == "weakest")
            and -e.hitpoints
            or  -wesnoth.map.distance_between(u.x, u.y, e.x, e.y)
        if not best or key > bk then best, bk = e, key end
    end
    return best
end

local function choose_explicit(cfg)
    for _, c in ipairs(ready_casters()) do
        if can_afford(c.unit, cfg.spell, c.data) then
            local target = not cfg.self and pick_target(c.unit, cfg) or nil
            if cfg.self or target then
                return { caster = c.unit, spell = cfg.spell, self = cfg.self, target = target }
            end
        end
    end
end

---------------------------------------------------------------------------
-- Candidate action ([caster_ai] in core.lua). Stateless: the choice is made in
-- both eval and exec, so no cached state can go stale between them.
---------------------------------------------------------------------------
local function choose(cfg)
    return with_snapshot(cfg.spell and choose_explicit or choose_auto, cfg)
end

function M.eval(cfg)
    local pick = choose(cfg)
    if not pick then return 0 end
    return not cfg.spell and casts_early(pick) and M.EARLY_SCORE or cfg.score
end

function M.exec(cfg)
    local pick = choose(cfg)
    if pick then do_cast(cfg, pick) end
end

return M
