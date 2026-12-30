-- options.lua
-- Magic System — the modification's options, as declared in magic/_init.cfg.
-- Each [options] entry becomes a WML variable named after its id, inserted
-- straight into the scenario, so it is readable from prestart onwards. Every
-- read falls back to a default, so the system still works if a variable is
-- missing (an old save, or the mod driven by hand from a scenario).

local _ = wesnoth.textdomain "wesnoth-ctl"

local Options = {}

-- The ones the gear in the cast window edits, in the order it shows them.
Options.live = {
    { id = "ctl_magic_mod_slots",   kind = "number", min = 1, max = 8, default = 3,
      label = _"Spell slots per caster" },
    { id = "ctl_magic_mod_casts",   kind = "number", min = 1, max = 4, default = 1,
      label = _"Spells cast per turn" },
    -- The top stop means "no limit"; the slider's own [value_labels] spell that out.
    { id = "ctl_magic_mod_limit",   kind = "limit",  min = 1, max = 11, default = 3,
      label = _"Casters per side" },
    { id = "ctl_magic_mod_costs",   kind = "choice", values = { "free", "normal" }, default = "free",
      labels = { _"Free casting", _"Normal costs" },
      label = _"Casting cost" },
    { id = "ctl_magic_mod_advance", kind = "choice", values = { "default", "amla", "levels" }, default = "levels",
      labels = { _"Spells only", _"Spells + AMLAs", _"Spells + Level ups" },
      label = _"Experience is used for" },
    { id = "ctl_magic_mod_scaling", kind = "bool", default = true,
      label = _"Spell attacks grow with level" },
    { id = "ctl_magic_mod_change",  kind = "bool", default = true,
      label = _"Spells can be changed later" },
    { id = "ctl_magic_mod_ai",      kind = "bool", default = true,
      label = _"Computer players get casters" },
}

local by_id = {
    ctl_magic_mod_who  = { kind = "choice", default = "any" }, -- "any" | "leaders"
    ctl_magic_mod_xp   = { kind = "number", min = 0, max = 200, default = 40 },
    ctl_magic_mod_live = { kind = "bool", default = true },
}
for _, option in ipairs(Options.live) do by_id[option.id] = option end

function Options.get(id)
    local option, value = by_id[id], wml.variables[id]
    if value == nil or value == "" then return option.default end
    if option.kind == "bool" then return value == true or value == "yes" end
    if option.kind == "choice" then return tostring(value) end
    if value == "unlimited" then return math.huge end
    local number = tonumber(value)
    return number and math.max(option.min, math.min(option.max, math.floor(number))) or option.default
end

-- The gear shows when the modification is running (its options exist) and the
-- game was set up to allow changes. Whose turn it is needs no check here: the
-- cast window itself only opens for a local human side on its own turn.
function Options.editable()
    return wml.variables["ctl_magic_mod_slots"] ~= nil and Options.get("ctl_magic_mod_live")
end

return Options
