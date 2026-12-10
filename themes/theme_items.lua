local _ = wesnoth.textdomain "wesnoth-ctl"

local REPLACED = {
	[""] = "CtL",
	["default"] = "CtL",
	["cutscene"] = "CtL_Cutscene",
}

function ctl_campaign_theme(id)
	return REPLACED[string.lower(id or "")] or id
end

local engine_change_theme = wesnoth.wml_actions.change_theme

function wesnoth.wml_actions.change_theme(cfg)
	local theme = ctl_campaign_theme(cfg.theme)
	if theme ~= (cfg.theme or "") then
		wesnoth.game_config.theme = theme
	else
		engine_change_theme(cfg)
	end
end

wesnoth.require("on_event.lua")("preload", function()
	local current = wesnoth.game_config.theme
	local wanted = ctl_campaign_theme(current)
	if wanted ~= current then
		pcall(function() wesnoth.game_config.theme = wanted end)
	end
end)

function wesnoth.interface.game_display.stormvale_quests()
	local val = wml.variables["stormvale_quests_completed"] or 0
	local val2 = wml.variables["stormvale_quests_max"] or 0
	local str = val.."/"..val2

	return { { 'element', {
		text = str
	} } }

end

function wesnoth.interface.game_display.stormvale_gold()

	return { { 'element', {
		text = wml.variables["stormvale_gold"] or 0
	} } }

end