function widget:GetInfo()
	return {
		name      = "Chicken Day and Night",
		desc      = "Chicken Defense: darkens the screen at night (Creep Growth: Day and Night).",
		author    = "Chicken Defense mod",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = -10,
		enabled   = true,
	}
end

--------------------------------------------------------------------------------
-- The gadget publishes "chicken_night" (1 at night) and "chicken_daynight_switch"
-- (game seconds of the next dusk or dawn). Night is a dark blue overlay over the
-- world (under the UI), with a 20 s dusk before the night and a 15 s dawn.
--------------------------------------------------------------------------------

local MAX_ALPHA = 0.42
local DUSK = 20
local DAWN = 15

local nightLength = 180
local vsx, vsy = 1, 1

function widget:Initialize()
	if Spring.GetModOptions().chicken_creepgrowth ~= "night" or Spring.GetModOptions().chicken_burrowzone ~= "creep" then
		widgetHandler:RemoveWidget(self)
		return
	end
	nightLength = (tonumber(Spring.GetModOptions().chicken_nightlength) or 3)*60
	vsx, vsy = Spring.GetViewGeometry()
end

function widget:ViewResize(x, y)
	vsx, vsy = x, y
end

local function Darkness()
	local switch = Spring.GetGameRulesParam("chicken_daynight_switch")
	if not switch then
		return 0
	end
	local t = Spring.GetGameSeconds() + (Spring.GetFrameTimeOffset() or 0)/30
	local left = switch - t
	if Spring.GetGameRulesParam("chicken_night") == 1 then
		local elapsed = nightLength - left
		return math.max(0, math.min(1, elapsed/DUSK + 0.5, left/DAWN))
	end
	if left < DUSK then
		return math.max(0, 0.5*(1 - left/DUSK))
	end
	return 0
end

function widget:DrawScreenEffects()
	local d = Darkness()
	if d <= 0 then
		return
	end
	gl.Color(0.02, 0.03, 0.12, MAX_ALPHA*d)
	gl.Rect(0, 0, vsx, vsy)
	gl.Color(1, 1, 1, 1)
end
