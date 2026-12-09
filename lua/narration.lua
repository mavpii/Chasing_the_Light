local engine = gui.show_narration

local narration = {
	engine = engine,
	renderer = nil,
}

function narration.base(msg, options, text_input)
	local renderer = narration.renderer
	if renderer then
		return renderer(msg, options, text_input)
	end
	return engine(msg, options, text_input)
end

function narration.install()
	if gui.show_narration == engine then
		gui.show_narration = narration.base
	end
end

return narration
