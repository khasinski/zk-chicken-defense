function widget:GetInfo()
	return {
		name      = "Chicken Labels",
		desc      = "Chicken Defense: MOTHER NEST, ELITE and BUILDER labels, a marker on the Mother Nest.",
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


function widget:Initialize()
	if not spGetGameRulesParam("difficulty") then
		widgetHandler:RemoveWidget(self)
		return
	end
end

-- a map marker on the Mother Nest, once
local nestMarked = false
function widget:GameFrame(n)
	if nestMarked or n % 30 ~= 0 then
		return
	end
	local x, z = spGetGameRulesParam("chicken_mothernest_x"), spGetGameRulesParam("chicken_mothernest_z")
	if x and z then
		Spring.MarkerAddPoint(x, Spring.GetGroundHeight(x, z), z, "Mother Nest: destroy it to bring the queen", true)
		nestMarked = true
	end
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

-- typed burrows (chicken_burrow_type: 1 air, 2 artillery, 3 heavy)
local typeLabel = {[1] = "AIR NEST", [2] = "ARTILLERY NEST", [3] = "HEAVY NEST"}
local typeName = {[1] = "air", [2] = "artillery", [3] = "heavy"}

local function UpdateVisibleElites()
	local n = 0
	local units = spGetVisibleUnits(-1, nil, false)
	for i = 1, #units do
		local unitID = units[i]
		if spGetUnitRulesParam(unitID, "chicken_mothernest") == 1 then
			n = n + 1
			visibleElites[n] = unitID
			visibleLabels[n] = "MOTHER NEST"
		elseif typeLabel[spGetUnitRulesParam(unitID, "chicken_burrow_type") or -1] and spGetUnitRulesParam(unitID, "chicken_builder") ~= 1 then
			n = n + 1
			visibleElites[n] = unitID
			visibleLabels[n] = typeLabel[spGetUnitRulesParam(unitID, "chicken_burrow_type")]
		elseif spGetUnitRulesParam(unitID, "chicken_elite") == 1 then
			n = n + 1
			visibleElites[n] = unitID
			visibleLabels[n] = "ELITE"
		elseif spGetUnitRulesParam(unitID, "chicken_builder") == 1 then
			n = n + 1
			visibleElites[n] = unitID
			visibleLabels[n] = "BUILDER" .. (typeName[spGetUnitRulesParam(unitID, "chicken_burrow_type") or -1] and (" (" .. typeName[spGetUnitRulesParam(unitID, "chicken_burrow_type")] .. ")") or "")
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
end
