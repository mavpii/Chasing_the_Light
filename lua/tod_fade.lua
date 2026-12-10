local on_event = wesnoth.require("on_event.lua")

local DURATION = 300
local STEPS = 10

local pending

local function skipping()
	return wesnoth.current.user_is_replaying or wesnoth.interface.is_skipping_messages(0x4149414E)
end

local function level_ending()
	local ok, data = pcall(function() return wesnoth.scenario.end_level_data end)
	return ok and data ~= nil
end

local function settle()
	local p = pending
	pending = nil
	if p then wesnoth.interface.color_adjust(p.r, p.g, p.b) end
end

on_event("prestart", function()
	pending = nil
end)

on_event("turn end", -1000, function()
	settle()
	if skipping() or level_ending() then return end
	local turn = wesnoth.current.turn
	local limit = wesnoth.scenario.turns
	if limit ~= -1 and turn >= limit then return end
	local old = wesnoth.schedule.get_time_of_day(nil, turn)
	local new = wesnoth.schedule.get_time_of_day(nil, turn + 1)
	local dr, dg, db = new.red - old.red, new.green - old.green, new.blue - old.blue
	if dr == 0 and dg == 0 and db == 0 then return end
	local r, g, b = wesnoth.interface.get_color_adjust()
	pending = { r = r, g = g, b = b }
	local step = DURATION // STEPS
	for i = 1, STEPS do
		local t = i / STEPS
		local k = t < 0.5 and 2 * t * t or 1 - (-2 * t + 2) ^ 2 / 2
		wesnoth.interface.color_adjust(
			r + math.floor(dr * k + 0.5),
			g + math.floor(dg * k + 0.5),
			b + math.floor(db * k + 0.5))
		wesnoth.interface.delay(step, true)
	end
end)

local turn_events = {}
for n = 2, 400 do turn_events[#turn_events + 1] = "turn " .. n end
on_event(table.concat(turn_events, ","), 100000, settle)
on_event("new turn", 100000, settle)
