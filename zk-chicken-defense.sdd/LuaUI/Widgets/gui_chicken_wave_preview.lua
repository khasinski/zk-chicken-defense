function widget:GetInfo()
	return {
		name      = "Chicken Wave Preview",
		desc      = "Chicken Defense: marks the burrow zone (and shows the next wave when the chicken panel is hidden).",
		author    = "Chicken Defense mod",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = true,
		handler   = true,
	}
end

local spGetGameRulesParam = Spring.GetGameRulesParam
local spGetGameFrame      = Spring.GetGameFrame

local font = gl.LoadFont("FreeSansBold.otf", 28, 6, 4)
local vsx, vsy = Spring.GetViewGeometry()

local zoneMarked = false

local function HumanName(unitName)
	local ud = unitName and UnitDefNames[unitName]
	if not ud then
		return tostring(unitName)
	end
	return Spring.Utilities.GetHumanName(ud)
end

function widget:Initialize()
	if not spGetGameRulesParam("difficulty") then
		widgetHandler:RemoveWidget(self)
		return
	end
end

function widget:ViewResize(x, y)
	vsx, vsy = x, y
end

local queenMarked = false

local function MarkQueen()
	local qx, qz = spGetGameRulesParam("chicken_queen_x"), spGetGameRulesParam("chicken_queen_z")
	local qType = spGetGameRulesParam("chicken_queen_type")
	if qx and qz and type(qType) == "string" then
		Spring.MarkerAddPoint(qx, Spring.GetGroundHeight(qx, qz), qz, qType, true)
		queenMarked = true
	end
end

function widget:GameFrame(n)
	if n % 30 ~= 0 then
		return
	end
	if not queenMarked then
		MarkQueen()
	end
	if zoneMarked then
		return
	end
	local mode = spGetGameRulesParam("chicken_zone_mode")
	if mode == "far" or mode == "rect" or mode == "hive" then
		local x, z = spGetGameRulesParam("chicken_zone_x"), spGetGameRulesParam("chicken_zone_z")
		if x and z then
			Spring.MarkerAddPoint(x, Spring.GetGroundHeight(x, z), z, mode == "hive" and "Chicken nest" or "Chicken burrow zone", true)
			zoneMarked = true
		end
	elseif mode == "box" then
		zoneMarked = true -- start box is already visible on the minimap during placement
	end
end

-- The countdown lives in the Chili Chicken Panel. Draw it on screen only when
-- the panel is hidden by the chicken_hidepanel modoption.
VFS.Include("LuaRules/Utilities/tobool.lua")
local panelHidden = Spring.Utilities.tobool(Spring.GetModOptions().chicken_hidepanel)

function widget:DrawScreen()
	if not panelHidden then
		return
	end
	local frame = spGetGameRulesParam("chicken_next_frame")
	if not frame or frame < 0 then
		return
	end
	local secondsLeft = math.max(0, math.ceil((frame - spGetGameFrame())/30))
	local c1 = HumanName(spGetGameRulesParam("chicken_next_1"))
	local c2 = HumanName(spGetGameRulesParam("chicken_next_2"))
	local what = (c1 == c2) and c1 or (c1 .. " + " .. c2)

	font:Begin()
	font:SetTextColor(1, 0.85, 0.3, 1)
	font:Print("Next wave in " .. secondsLeft .. " s: " .. what, vsx*0.5, vsy*0.80, 22, "con")
	font:End()
end

--------------------------------------------------------------------------------
-- ELITE label above elite chickens, BUILDER above burrow builders

local spGetVisibleUnits     = Spring.GetVisibleUnits
local spGetUnitRulesParam   = Spring.GetUnitRulesParam
local spGetUnitPosition     = Spring.GetUnitPosition
local spGetUnitDefID        = Spring.GetUnitDefID

local eliteFont = gl.LoadFont("FreeSansBold.otf", 40, 8, 6)
local visibleElites = {}
local visibleLabels = {}
local eliteCheckFrame = -1
local unitHeight = {}

local function UpdateVisibleElites()
	local n = 0
	local units = spGetVisibleUnits(-1, nil, false)
	for i = 1, #units do
		local unitID = units[i]
		if spGetUnitRulesParam(unitID, "chicken_mothernest") == 1 then
			n = n + 1
			visibleElites[n] = unitID
			visibleLabels[n] = "MOTHER NEST"
		elseif spGetUnitRulesParam(unitID, "chicken_elite") == 1 then
			n = n + 1
			visibleElites[n] = unitID
			visibleLabels[n] = "ELITE"
		elseif spGetUnitRulesParam(unitID, "chicken_builder") == 1 then
			n = n + 1
			visibleElites[n] = unitID
			visibleLabels[n] = "BUILDER"
		end
	end
	for i = n + 1, #visibleElites do
		visibleElites[i] = nil
		visibleLabels[i] = nil
	end
end

function widget:DrawWorld()
	local frame = spGetGameFrame()
	if frame ~= eliteCheckFrame and frame % 10 == 0 then
		eliteCheckFrame = frame
		UpdateVisibleElites()
	end
	if not visibleElites[1] then
		return
	end
	-- no font:Begin()/End() batching here: a batch is drawn with the matrix
	-- active at End(), which would put every label in the same place
	gl.DepthTest(false)
	for i = 1, #visibleElites do
		local unitID = visibleElites[i]
		local x, y, z = spGetUnitPosition(unitID)
		if x then
			local udid = spGetUnitDefID(unitID)
			local h = udid and unitHeight[udid]
			if udid and not h then
				h = (UnitDefs[udid].height or 30) + 14
				unitHeight[udid] = h
			end
			gl.PushMatrix()
			gl.Translate(x, y + (h or 44), z)
			gl.Billboard()
			if visibleLabels[i] == "BUILDER" then
				eliteFont:SetTextColor(1, 0.85, 0.2, 1)
			elseif visibleLabels[i] == "MOTHER NEST" then
				eliteFont:SetTextColor(0.95, 0.35, 0.85, 1)
			else
				eliteFont:SetTextColor(1, 0.2, 0.15, 1)
			end
			eliteFont:Print(visibleLabels[i] or "ELITE", 0, 0, 14, "cn")
			gl.PopMatrix()
		end
	end
end

function widget:Shutdown()
	if eliteFont then
		gl.DeleteFont(eliteFont)
	end
	if font then
		gl.DeleteFont(font)
	end
end
