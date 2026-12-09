local T = wml.tag
local _ = wesnoth.textdomain "wesnoth-ctl"
local narration = wesnoth.require "~add-ons/Chasing_the_Light/lua/narration.lua"

--###########################################################################################################################################################
--                                                                    CONSTANTS
--###########################################################################################################################################################
local WIDGET_FILE = "~add-ons/Chasing_the_Light/gui/widget/dialogue.cfg"

local WIDGET_ORDER = {
	{ tag = "button_definition", kind = "button" },
	{ tag = "panel_definition",  kind = "panel" },
	{ tag = "window_definition", kind = "window" },
}

local CHOICE_BASE = 100
local CHOICE_RESHOWS = 32
local LEVEL_MAX_FAILURES = 3

local HINT_COLOR = "#8a8270"

local CHOICE_WRAP_CHARS   = 100

local BOX_MIN_HEIGHT = 58

local BEST_WIDTH = "(if(gamemap_width > 37.5, gamemap_width - 675, gamemap_width / 3))"
local SLOT_WIDTH = ("(clamp(%s, 250, 500))"):format(BEST_WIDTH)
local BOX_OFFSET = ("(floor(%s * 7 / 10))"):format(SLOT_WIDTH)

local LAYOUT = "underlay"
local UNDERLAY_TEXT_GAP = 16
local PANEL_SIDE_BORDER = 22
local BOX_MARGIN = 10

--###########################################################################################################################################################
--                                                                     LOGGING
--###########################################################################################################################################################
local logged = {}

local function log_once(severity, text)
	if logged[text] then return end
	logged[text] = true
	wesnoth.log(severity, "[CtL] " .. text)
end

--###########################################################################################################################################################
--                                                                   REGISTRATION
--###########################################################################################################################################################
local registered = nil
local available = {}

local function frame_shapes(cfg)
	local c = math.max(math.floor(tonumber(cfg.cut) or 0), 0)
	local open_left = (cfg.open == "left")
	local open_right = (cfg.open == "right")
	local cl = open_left and 0 or c
	local cr = open_right and 0 or c
	local ct = math.max(cl, cr)
	local fill, border = cfg.fill_color, cfg.border_color
	local shapes = {}

	local function from_right(n) return ("(width - %d)"):format(1 + n) end
	local function from_bottom(n) return ("(height - %d)"):format(1 + n) end

	local function line(x1, y1, x2, y2, color)
		table.insert(shapes, T.line { x1 = x1, y1 = y1, x2 = x2, y2 = y2, color = color, thickness = 1 })
	end

	if fill then
		table.insert(shapes, T.rectangle {
			x = 0,
			y = ct,
			w = "(width)",
			h = ("(height - %d)"):format(2 * ct),
			fill_color = fill,
		})
		for k = 0, ct - 1 do
			local x1 = (k < cl) and (cl - k) or 0
			local x2 = from_right((k < cr) and (cr - k) or 0)
			line(x1, k, x2, k, fill)
			line(x1, from_bottom(k), x2, from_bottom(k), fill)
		end
	end

	if border then
		line(cl, 0, from_right(cr), 0, border)
		line(cl, from_bottom(0), from_right(cr), from_bottom(0), border)
		if not open_left then
			local edge = math.max(cl, 1)
			line(0, edge, 0, from_bottom(edge), border)
		end
		if not open_right then
			local edge = math.max(cr, 1)
			line(from_right(0), edge, from_right(0), from_bottom(edge), border)
		end
		if cl >= 2 then
			line(cl - 1, 1, 1, cl - 1, border)
			line(1, from_bottom(cl - 1), cl - 1, from_bottom(1), border)
		end
		if cr >= 2 then
			line(from_right(cr - 1), 1, from_right(1), cr - 1, border)
			line(from_right(1), from_bottom(cr - 1), from_right(cr - 1), from_bottom(1), border)
		end
	end

	return shapes
end

local function expand_frames(cfg)
	local out = {}
	for k, v in pairs(cfg) do
		if type(k) ~= "number" then out[k] = v end
	end
	for _i, child in ipairs(cfg) do
		if child[1] == "ctl_frame" then
			for _j, shape in ipairs(frame_shapes(child[2])) do
				table.insert(out, shape)
			end
		else
			table.insert(out, { child[1], expand_frames(child[2]) })
		end
	end
	return out
end

local function register()
	if registered ~= nil then return registered end

	local ok, defs = pcall(wml.load, WIDGET_FILE)
	if ok then
		ok, defs = pcall(expand_frames, defs)
	end
	if not ok then
		log_once("err", "dialogue widgets failed to load: " .. tostring(defs))
		registered = false
		return false
	end

	for _i, kind in ipairs(WIDGET_ORDER) do
		for def in wml.child_range(defs, kind.tag) do
			local added, err = pcall(gui.add_widget_definition, kind.kind, def.id, def)
			if added then
				available[def.id] = true
			else
				log_once("err", ("dialogue widget %s failed to register: %s"):format(tostring(def.id), tostring(err)))
			end
		end
	end

	registered = true
	return true
end

--###########################################################################################################################################################
--                                                                       TEXT
--###########################################################################################################################################################
local function colour(hex, s)
	return ("<span color='%s'>%s</span>"):format(hex, s)
end

local function soft_wrap(text, budget)
	local out = {}
	local visible, last_space, visible_at_space, in_tag = 0, nil, 0, false

	for i = 1, #text do
		local c = text:sub(i, i)
		out[i] = c

		if c == "<" then
			in_tag = true
		elseif c == ">" then
			in_tag = false
		elseif not in_tag then
			if c == "\n" then
				visible, last_space = 0, nil
			elseif c:byte() < 0x80 or c:byte() >= 0xC0 then
				visible = visible + 1
				if c == " " then
					last_space, visible_at_space = i, visible
				end
			end
		end

		if visible > budget and last_space then
			out[last_space] = "\n"
			visible = visible - visible_at_space
			last_space = nil
		end
	end

	return table.concat(out)
end

local function present_string(value)
	if value == nil then return nil end
	local s = tostring(value)
	if s == "" or s == "none" then return nil end
	return s
end

--###########################################################################################################################################################
--                                                                    PORTRAITS
--###########################################################################################################################################################
local function image_size(path)
	local ok, w, h = pcall(filesystem.image_size, path)
	if ok and w and h then return w, h end

	local base = path:match("^[^~]+")
	if base and base ~= path then
		ok, w, h = pcall(filesystem.image_size, base)
		if ok and w and h then return w, h end
	end

	return nil
end

local function image_width_formula(ow, oh)
	if ow <= 0 then return SLOT_WIDTH end

	local ratio = ("%.6f"):format(oh / ow)
	return ("(clamp(if((best_width * %s) > max_height, floor(max_height / %s), best_width), 250, 500) where best_width = %s, max_height = (gamemap_height - 30))")
		:format(ratio, ratio, BEST_WIDTH)
end

local function portrait_layer(path, mirror, side)
	local ow, oh = image_size(path)
	if not ow or ow <= 0 or oh <= 0 then
		log_once("warning", "dialogue portrait not found: " .. path)
		return nil
	end

	local width, height
	if ow < 300 and oh < 300 then
		width, height = tostring(ow), tostring(oh)
	else
		local scaled = image_width_formula(ow, oh)
		width  = ("(floor(as_decimal(%d * %s) / 500))"):format(ow, scaled)
		height = ("(floor(as_decimal(%d * %s) / 500))"):format(oh, scaled)
	end

	return width, T.layer {
		T.row {
			grow_factor = 1,
			T.column {
				horizontal_alignment = side,
				vertical_alignment = "bottom",
				T.drawing {
					width = width,
					height = height,
					T.draw {
						T.image {
							name = path,
							mirror = mirror and true or false,
							x = 0,
							y = 0,
							w = "(width)",
							h = "(height)",
						},
					},
				},
			},
		},
	}
end

--###########################################################################################################################################################
--                                                                      LAYOUT
--###########################################################################################################################################################
local function choice_row(i, option, level)
	local button = T.button {
		id = "ctl_choice_" .. i,
		definition = level.chrome and "ctl_dialogue_choice" or "default",
		return_value = CHOICE_BASE + i,
		label = soft_wrap(tostring(option.label or ""), CHOICE_WRAP_CHARS),
		tooltip = tostring(option.description or ""),
	}

	local icon = present_string(option.image)
	if not icon then return button end

	return T.grid {
		T.row {
			T.column {
				grow_factor = 0,
				vertical_alignment = "center",
				border = "right",
				border_size = 8,
				T.image { label = icon },
			},
			T.column {
				grow_factor = 1,
				horizontal_grow = true,
				vertical_alignment = "center",
				button,
			},
		},
	}
end

local function box_panel(msg, options, level, insets)
	local rows = {}

	local title = msg.title and tostring(msg.title) or ""
	if title ~= "" then
		table.insert(rows, T.row {
			grow_factor = 0,
			T.column {
				horizontal_alignment = "left",
				border = "bottom",
				border_size = 6,
				T.label {
					definition = "title",
					use_markup = true,
					label = title,
				},
			},
		})
	end

	table.insert(rows, T.row {
		grow_factor = 1,
		T.column {
			horizontal_grow = true,
			vertical_alignment = "top",
			T.label {
				use_markup = true,
				wrap = true,
				label = msg.message and tostring(msg.message) or "",
			},
		},
	})

	for i, option in ipairs(options) do
		table.insert(rows, T.row {
			grow_factor = 0,
			T.column {
				horizontal_grow = true,
				border = "top",
				border_size = (i == 1) and 14 or 5,
				choice_row(i, option, level),
			},
		})
	end

	if #options == 0 then
		table.insert(rows, T.row {
			grow_factor = 0,
			T.column {
				horizontal_alignment = "right",
				border = "top",
				border_size = 8,
				T.label {
					use_markup = true,
					label = colour(HINT_COLOR, ("<span size='small'>%s  &#9654;</span>")
						:format(tostring(_ "click to continue"))),
				},
			},
		})
	end

	local body = T.stacked_widget {
		T.layer {
			T.row {
				grow_factor = 1,
				T.column { T.spacer { width = 1, height = BOX_MIN_HEIGHT } },
			},
		},
		T.layer {
			T.row {
				grow_factor = 1,
				T.column {
					horizontal_grow = true,
					vertical_alignment = "top",
					T.grid(rows),
				},
			},
		},
	}

	local cells = { grow_factor = 1 }
	local function inset(side)
		if not side then return end
		local shift = UNDERLAY_TEXT_GAP - PANEL_SIDE_BORDER - side.margin
		table.insert(cells, T.column {
			grow_factor = 0,
			T.spacer { width = ("(max(%s %s %d, 0))"):format(side.width, shift < 0 and "-" or "+", math.abs(shift)), height = 1 },
		})
	end
	inset(insets.left)
	table.insert(cells, T.column { grow_factor = 1, horizontal_grow = true, vertical_grow = true, body })
	inset(insets.right)

	local content = T.grid { T.row(cells) }

	if not level.chrome then
		return content
	end

	return T.panel {
		definition = insets.frame or "ctl_dialogue_box",
		T.grid { T.row { T.column { horizontal_grow = true, content } } },
	}
end

local function scene(msg, options, level)
	local portrait = present_string(msg.portrait)
	local second = present_string(msg.second_portrait)

	local on_left = (msg.left_side ~= false) or (second ~= nil)
	local show_art = level.portrait
	local underlay = (LAYOUT == "underlay")

	local art_layers = {}
	local first_width, second_width
	if portrait and show_art then
		local width, layer = portrait_layer(portrait, msg.mirror, on_left and "left" or "right")
		if layer then
			first_width = width
			table.insert(art_layers, layer)
		end
	end
	if second and show_art then
		local width, layer = portrait_layer(second, msg.second_mirror, "right")
		if layer then
			second_width = width
			table.insert(art_layers, layer)
		end
	end

	local insets = {}
	local box_border = "all"
	if underlay then
		local open = on_left and "left" or "right"
		local frame = "ctl_dialogue_box_open_" .. open
		local left_margin, right_margin = BOX_MARGIN, BOX_MARGIN
		if available[frame] then
			insets.frame = frame
			box_border = on_left and "top,right,bottom" or "top,left,bottom"
			if on_left then left_margin = 0 else right_margin = 0 end
		end

		local function side(width, margin)
			if width then return { width = width, margin = margin } end
		end
		if on_left then
			insets.left = side(first_width, left_margin)
			insets.right = side(second_width, right_margin)
		else
			insets.right = side(first_width, right_margin)
		end
	end

	local box = T.column {
		grow_factor = 1,
		horizontal_grow = true,
		vertical_alignment = "bottom",
		border = box_border,
		border_size = BOX_MARGIN,
		box_panel(msg, options, level, insets),
	}

	local function slot()
		return T.column {
			grow_factor = 0,
			T.spacer { width = BOX_OFFSET, height = 1 },
		}
	end

	local cells = { grow_factor = 0 }
	if underlay then
		table.insert(cells, box)
	elseif on_left then
		table.insert(cells, slot())
		table.insert(cells, box)
		if second and show_art then
			table.insert(cells, slot())
		end
	else
		table.insert(cells, box)
		table.insert(cells, slot())
	end

	local box_layer = T.layer {
		T.row {
			grow_factor = 1,
			T.column {
				horizontal_grow = true,
				vertical_alignment = "bottom",
				T.grid { T.row(cells) },
			},
		},
	}

	local layers = {}
	if underlay then
		table.insert(layers, box_layer)
		for _i, layer in ipairs(art_layers) do table.insert(layers, layer) end
	else
		for _i, layer in ipairs(art_layers) do table.insert(layers, layer) end
		table.insert(layers, box_layer)
	end

	local dismissable = (#options == 0) and level.dismiss

	local dlg = {
		definition = level.chrome and (dismissable and "ctl_dialogue_dismiss" or "ctl_dialogue") or "default",
		automatic_placement = false,
		click_dismiss = dismissable and true or false,

		T.tooltip { id = "tooltip" },
		T.helptip { id = "tooltip" },

		T.grid {
			T.row {
				grow_factor = 1,
				T.column {
					horizontal_grow = true,
					vertical_grow = true,
					T.grid {
						T.row {
							grow_factor = 1,
							T.column { T.spacer { width = 1, height = 1 } },
						},
						T.row {
							grow_factor = 0,
							T.column {
								horizontal_grow = true,
								vertical_alignment = "bottom",
								T.stacked_widget(layers),
							},
						},
					},
				},
			},
		},
	}

	if level.placement == "map" then
		dlg.x = "(gamemap_x_offset)"
		dlg.y = 30
		dlg.width = "(gamemap_width)"
		dlg.height = "(screen_height - 30)"
	else
		dlg.x = 0
		dlg.y = 0
		dlg.width = "(screen_width)"
		dlg.height = "(screen_height)"
	end

	return dlg
end

--###########################################################################################################################################################
--                                                                      LEVELS
--###########################################################################################################################################################
local LEVELS = {
	{ name = "map+portrait+dismiss",    placement = "map",    portrait = true,  dismiss = true,  chrome = true },
	{ name = "screen+portrait+dismiss", placement = "screen", portrait = true,  dismiss = true,  chrome = true },
	{ name = "screen+portrait",         placement = "screen", portrait = true,  dismiss = false, chrome = true },
	{ name = "screen+panel",            placement = "screen", portrait = false, dismiss = false, chrome = true },
	{ name = "screen+plain",            placement = "screen", portrait = false, dismiss = false, chrome = false },
}

local disabled = {}
local failures = {}

local function level_ready(level, has_choices)
	if not level.chrome then return true end
	if not available.ctl_dialogue_box then return false end
	if has_choices then
		return available.ctl_dialogue and available.ctl_dialogue_choice
	end
	if level.dismiss then
		return available.ctl_dialogue_dismiss and available.ctl_dialogue_hotspot
	end
	return available.ctl_dialogue
end

local function present(msg, options)
	local has_choices = #options > 0

	for i, level in ipairs(LEVELS) do
		if not disabled[i] and level_ready(level, has_choices) then
			local built, dlg = pcall(scene, msg, options, level)
			if not built then
				disabled[i] = true
				log_once("err", ("dialogue level %s did not build: %s"):format(level.name, tostring(dlg)))
			else
				local shown, r = pcall(gui.show_dialog, dlg)
				if shown then
					return tonumber(r) or 0
				end

				failures[i] = (failures[i] or 0) + 1
				if failures[i] >= LEVEL_MAX_FAILURES then
					disabled[i] = true
				end
				log_once("err", ("dialogue level %s failed to show: %s"):format(level.name, tostring(r)))
			end
		end
	end

	return nil
end

--###########################################################################################################################################################
--                                                                    RENDERER
--###########################################################################################################################################################
local function render(msg, options, text_input)
	if text_input ~= nil or not register() then
		return narration.engine(msg, options, text_input)
	end

	local has_choices = #options > 0

	for _attempt = 1, CHOICE_RESHOWS do
		local retval = present(msg, options)
		if retval == nil then
			return narration.engine(msg, options, text_input)
		end

		if not has_choices then
			return (retval == -2) and -2 or 0
		end

		local picked = retval - CHOICE_BASE
		if picked >= 1 and picked <= #options then
			return picked
		end
	end

	return narration.engine(msg, options, text_input)
end

local function safe_render(msg, options, text_input)
	options = options or {}

	local ok, a, b = pcall(render, msg, options, text_input)
	if ok then
		return a, b
	end

	log_once("err", "dialogue renderer failed: " .. tostring(a))
	return narration.engine(msg, options, text_input)
end

local api_ready = type(gui.show_dialog) == "function"
	and type(gui.add_widget_definition) == "function"
	and type(wml.load) == "function"
	and type(filesystem) == "table"
	and type(filesystem.image_size) == "function"

if api_ready then
	narration.renderer = safe_render
	narration.install()
else
	log_once("err", "dialogue renderer disabled: missing GUI API")
end
