local M = {}
local held
local hidden_units

function M.hold()
	local save = not held
	if save then
		held = {}
		hidden_units = {}
		for _, u in ipairs(wesnoth.units.find_on_map({})) do
			if not u.hidden then
				u.hidden = true
				hidden_units[#hidden_units + 1] = u.id
			end
		end
	end
	for _, side in ipairs(wesnoth.sides) do
		if save then held[side.side] = { flag = side.shroud, data = side.shroud_data } end
		side.shroud = true
		wesnoth.sides.override_shroud(side.side, {})
	end
end

function M.release_shroud()
	if not held then return end
	local map = wesnoth.current.map
	for _, side in ipairs(wesnoth.sides) do
		local s = held[side.side]
		local revealed = {}
		for x = 1, map.playable_width do
			for y = 1, map.playable_height do
				if not wesnoth.sides.is_shrouded(side.side, { x, y }) then
					revealed[#revealed + 1] = { x, y }
				end
			end
		end
		side.shroud_data = s.data
		side.shroud = s.flag
		if #revealed > 0 then wesnoth.sides.remove_shroud(side.side, revealed) end
	end
	held = nil
	for _, side in ipairs(wesnoth.sides) do
		wml.fire("redraw", { side = side.side })
	end
end

function M.release_units()
	if not hidden_units then return end
	for _, id in ipairs(hidden_units) do
		local u = wesnoth.units.get(id)
		if u then u.hidden = false end
	end
	hidden_units = nil
end

function M.release()
	M.release_shroud()
	M.release_units()
end

return M
