function widget:GetInfo()
	return {
		name      = "Chicken Creep",
		desc      = "Chicken Defense: draws the creep field around chicken burrows (Burrow Zone: Creep).",
		author    = "Chicken Defense mod",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = true,
	}
end

--------------------------------------------------------------------------------
-- The gadget publishes the creep sources once a second in the game rules
-- param "chicken_creep" as "x,z,r,rate;..." (rate in elmos per second, negative
-- while receding). Here the radii are interpolated per frame and the field is
-- drawn by a shader on a ground-following mesh (display list of
-- gl.DrawGroundQuad over the bounding box of the creep). The shader takes the
-- union of the source discs, roughens the edge with noise and draws organic
-- veins with a slow pulse. Without shaders only the minimap shows the creep.
--------------------------------------------------------------------------------

local MAX_SOURCES = 64
local EDGE_NOISE = 110		-- elmos the noisy edge may reach past the disc
local EDGE_MARGIN = 50		-- the drawn edge never comes inside the disc + this: the
							-- gadget counts 64-elmo cells by their centre, so anything
							-- it treats as creep must look covered
local BBOX_STEP = 512		-- bounding box is rounded to this, to rebuild the mesh rarely
local MESH_REFRESH = 20		-- seconds; rebuild anyway (terraform)

-- Creep Growth "night": the creep is a grid of cells ("chicken_creep_grid",
-- run lengths row by row starting with clean cells). It goes into a texture
-- (one texel per cell, bilinear) that the same shader reads; the sources then
-- only carry the burrows for the nest glow.
local gridMode = false
local gridTex, gridNX, gridNZ, gridCell
local gridString
local gridBox -- {x0, z0, x1, z1} in elmos

local spGetGameRulesParam = Spring.GetGameRulesParam
local spGetGameFrame = Spring.GetGameFrame

local sources = {}		-- {x, z, r, rate}
local sourcesAt = 0		-- game seconds when sources were read
local lastString

local shader, locSrc, locCount, locTime, locGridOn, locGridSize, locCellSize, locMargin
local meshList, meshBox, meshTime = nil, nil, -math.huge

local vertexShader = [[
varying vec3 worldPos;
void main() {
	worldPos = gl_Vertex.xyz;
	gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;
}
]]

local fragmentShader = [[
uniform float src[]] .. (MAX_SOURCES*4) .. [[];
uniform int count;
uniform float time;
uniform float gridOn;
uniform vec2 gridSize;
uniform float cellSize;
uniform float margin;
uniform sampler2D creepTex;
varying vec3 worldPos;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f*f*(3.0 - 2.0*f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
	           mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}
float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a*noise(p);
		p = p*2.03 + vec2(17.0, 9.0);
		a *= 0.5;
	}
	return v;
}

void main() {
	vec2 p = worldPos.xz;
	float field = -100000.0;	// > 0 inside the union of the discs
	float nest = 0.0;		// glow near living burrows
	for (int i = 0; i < ]] .. MAX_SOURCES .. [[; i++) {
		if (i >= count) break;
		vec2 c = vec2(src[i*4], src[i*4 + 1]);
		float r = src[i*4 + 2];
		float d = length(p - c);
		field = max(field, r - d);
		if (src[i*4 + 3] >= 0.0) {
			nest = max(nest, exp(-d/140.0));
		}
	}
	if (gridOn > 0.5) {
		// 0.25 = corner of a lone creep cell: the whole cell looks covered
		float g = texture2D(creepTex, p/gridSize).a;
		field = max(field, (g - 0.25)*cellSize*2.0);
	}
	// ragged, slowly crawling edge
	float edgeN = clamp(fbm(p*0.0045 + vec2(time*0.01, 0.0))*1.6 - 0.3, 0.0, 1.0);
	float f = field + margin + edgeN*]] .. ("%.1f"):format(EDGE_NOISE - EDGE_MARGIN) .. [[*(1.0 - 0.6*gridOn) + (fbm(p*0.03) - 0.5)*24.0;
	if (f < -8.0) discard;

	float inside = smoothstep(-8.0, 24.0, f);
	float rim = exp(-abs(f - 8.0)/14.0);

	// flesh: dark purple-brown with blotches
	float b = fbm(p*0.008);
	vec3 col = mix(vec3(0.16, 0.05, 0.12), vec3(0.32, 0.09, 0.22), b);
	col = mix(col, vec3(0.10, 0.03, 0.06), smoothstep(0.55, 0.75, fbm(p*0.02 + 3.0)));

	// veins: thin ridges of a noise field, pulsing outwards from the nests
	float v = abs(fbm(p*0.006 + vec2(4.0, 1.0)) - 0.5);
	float v2 = abs(fbm(p*0.017 + vec2(1.0, 7.0)) - 0.5);
	float veins = smoothstep(0.035, 0.0, v) + 0.6*smoothstep(0.025, 0.0, v2);
	float pulse = 0.55 + 0.45*sin(time*1.6 - field*0.02 + b*6.0);
	vec3 veinCol = vec3(0.85, 0.25, 0.45);
	col += veinCol*veins*pulse*0.55;

	// glowing rim and nest cores
	col += vec3(0.75, 0.20, 0.55)*rim*0.6;
	col += vec3(0.90, 0.45, 0.25)*nest*(0.35 + 0.25*sin(time*2.3));

	gl_FragColor = vec4(col, inside*0.82 + rim*0.15);
}
]]

local function ReadSources()
	local s = spGetGameRulesParam("chicken_creep")
	if type(s) ~= "string" then
		return
	end
	if s == lastString then
		return
	end
	lastString = s
	sourcesAt = spGetGameFrame()/30
	sources = {}
	for x, z, r, rate in s:gmatch("([%-%d%.]+),([%-%d%.]+),([%-%d%.]+),([%-%d%.e]+)") do
		sources[#sources + 1] = {tonumber(x), tonumber(z), tonumber(r), tonumber(rate)}
	end
	-- the shader takes the biggest MAX_SOURCES
	if #sources > MAX_SOURCES then
		table.sort(sources, function(a, b) return a[3] > b[3] end)
		for i = #sources, MAX_SOURCES + 1, -1 do
			sources[i] = nil
		end
	end
end

local function UpdateGridTexture()
	local s = spGetGameRulesParam("chicken_creep_grid")
	if type(s) ~= "string" or s == gridString then
		return
	end
	gridString = s
	if not gridTex then
		gridTex = gl.CreateTexture(gridNX, gridNZ, {
			min_filter = GL.LINEAR, mag_filter = GL.LINEAR,
			wrap_s = GL.CLAMP_TO_EDGE, wrap_t = GL.CLAMP_TO_EDGE,
			fbo = true,
		})
		if not gridTex then
			return
		end
	end
	local rects = {}
	local i, on = 0, false
	local x0, z0, x1, z1
	for len in s:gmatch("%d+") do
		len = tonumber(len)
		if on and len > 0 then
			-- split the run into rows
			local a, b = i, i + len - 1
			while a <= b do
				local row = math.floor(a/gridNX)
				local rowEnd = math.min(b, row*gridNX + gridNX - 1)
				local cx0, cx1 = a - row*gridNX, rowEnd - row*gridNX + 1
				rects[#rects + 1] = {cx0, row, cx1, row + 1}
				x0 = math.min(x0 or math.huge, cx0)
				x1 = math.max(x1 or -math.huge, cx1)
				z0 = math.min(z0 or math.huge, row)
				z1 = math.max(z1 or -math.huge, row + 1)
				a = rowEnd + 1
			end
		end
		i = i + len
		on = not on
	end
	gridBox = x0 and {x0*gridCell, z0*gridCell, x1*gridCell, z1*gridCell} or nil
	gl.RenderToTexture(gridTex, function()
		gl.Clear(GL.COLOR_BUFFER_BIT, 0, 0, 0, 0)
		gl.Blending(false)
		gl.Color(1, 1, 1, 1)
		gl.BeginEnd(GL.QUADS, function()
			for k = 1, #rects do
				local r = rects[k]
				local ax, az = r[1]/gridNX*2 - 1, r[2]/gridNZ*2 - 1
				local bx, bz = r[3]/gridNX*2 - 1, r[4]/gridNZ*2 - 1
				gl.Vertex(ax, az, 0)
				gl.Vertex(bx, az, 0)
				gl.Vertex(bx, bz, 0)
				gl.Vertex(ax, bz, 0)
			end
		end)
		gl.Blending(true)
	end)
end

local maxRadius = 700
local function CurrentRadius(s, now)
	local r = s[3] + s[4]*math.min(now - sourcesAt, 1.5)
	return math.max(0, math.min(maxRadius, r))
end

local function NeededBox()
	local x0, z0, x1, z1
	if gridMode and gridBox then
		local m = EDGE_NOISE + 64
		x0, z0, x1, z1 = gridBox[1] - m, gridBox[2] - m, gridBox[3] + m, gridBox[4] + m
	end
	for i = 1, #sources do
		local s = sources[i]
		local r = math.max(s[3], 0) + EDGE_NOISE + 60
		if s[4] > 0 then
			r = r + s[4]*2
		end
		if s[3] + EDGE_NOISE > 0 then
			x0 = math.min(x0 or math.huge, s[1] - r)
			z0 = math.min(z0 or math.huge, s[2] - r)
			x1 = math.max(x1 or -math.huge, s[1] + r)
			z1 = math.max(z1 or -math.huge, s[2] + r)
		end
	end
	if not x0 then
		return nil
	end
	local function down(v) return math.max(0, math.floor(v/BBOX_STEP)*BBOX_STEP) end
	local function up(v, m) return math.min(m, math.ceil(v/BBOX_STEP)*BBOX_STEP) end
	return {down(x0), down(z0), up(x1, Game.mapSizeX), up(z1, Game.mapSizeZ)}
end

local function Contains(a, b)
	return a and b and a[1] <= b[1] and a[2] <= b[2] and a[3] >= b[3] and a[4] >= b[4]
end

local function UpdateMesh()
	local need = NeededBox()
	local now = spGetGameFrame()/30
	if not need then
		return
	end
	if Contains(meshBox, need) and now - meshTime < MESH_REFRESH then
		return
	end
	if meshList then
		gl.DeleteList(meshList)
	end
	meshBox, meshTime = need, now
	meshList = gl.CreateList(function()
		gl.DrawGroundQuad(need[1], need[2], need[3], need[4])
	end)
end

function widget:Initialize()
	if Spring.GetModOptions().chicken_burrowzone ~= "creep" then
		widgetHandler:RemoveWidget(self)
		return
	end
	maxRadius = tonumber(Spring.GetModOptions().chicken_creepradius) or 700
	gridMode = Spring.GetModOptions().chicken_creepgrowth == "night"
	local mother = Spring.GetModOptions().chicken_mothernest and Spring.Utilities.tobool(Spring.GetModOptions().chicken_mothernest)
	if Spring.GetModOptions().chicken_creepgrowth == "metal" then
		maxRadius = 2*maxRadius -- the creep may spread further while it has no metal to take
	elseif mother then
		maxRadius = 1.5*maxRadius -- the Mother Nest spreads further
	end
	if gl.CreateShader then
		shader = gl.CreateShader({vertex = vertexShader, fragment = fragmentShader, uniformInt = {creepTex = 0}})
		if shader then
			locGridOn = gl.GetUniformLocation(shader, "gridOn")
			locGridSize = gl.GetUniformLocation(shader, "gridSize")
			locCellSize = gl.GetUniformLocation(shader, "cellSize")
			locMargin = gl.GetUniformLocation(shader, "margin")
			locSrc = gl.GetUniformLocation(shader, "src")
			locCount = gl.GetUniformLocation(shader, "count")
			locTime = gl.GetUniformLocation(shader, "time")
		else
			Spring.Echo("Chicken Creep: shader failed, creep only on the minimap: " .. tostring(gl.GetShaderLog()))
		end
	end
end

function widget:Shutdown()
	if meshList then
		gl.DeleteList(meshList)
	end
	if gridTex then
		gl.DeleteTexture(gridTex)
	end
	if shader then
		gl.DeleteShader(shader)
	end
end

function widget:GameFrame(n)
	if n % 15 == 0 then
		ReadSources()
		if gridMode and not gridNX then
			gridNX = spGetGameRulesParam("chicken_creep_nx")
			gridNZ = spGetGameRulesParam("chicken_creep_nz")
			gridCell = spGetGameRulesParam("chicken_creep_cell")
		end
	end
end

function widget:DrawWorldPreUnit()
	if gridMode and shader and gridNX then
		UpdateGridTexture()
	end
	local hasGrid = gridMode and gridTex and gridBox
	if not shader or not (sources[1] or hasGrid) then
		return
	end
	local mode = Spring.GetMapDrawMode()
	if mode == "height" or mode == "path" then
		return
	end
	UpdateMesh()
	if not meshList then
		return
	end
	local now = (spGetGameFrame() + (Spring.GetFrameTimeOffset() or 0))/30
	local arr = {}
	local count = 0
	for i = 1, #sources do
		local s = sources[i]
		local r = CurrentRadius(s, now)
		if r + EDGE_NOISE > 0 then
			arr[count*4 + 1] = s[1]
			arr[count*4 + 2] = s[2]
			arr[count*4 + 3] = r
			arr[count*4 + 4] = s[4]
			count = count + 1
		end
	end
	if count == 0 and not hasGrid then
		return
	end
	gl.UseShader(shader)
	gl.Uniform(locGridOn, hasGrid and 1 or 0)
	gl.Uniform(locMargin, hasGrid and 10 or EDGE_MARGIN)
	if hasGrid then
		gl.Uniform(locGridSize, gridNX*gridCell, gridNZ*gridCell)
		gl.Uniform(locCellSize, gridCell)
		gl.Texture(0, gridTex)
	end
	if count > 0 then
		gl.UniformArray(locSrc, 2, arr)
	end
	gl.UniformInt(locCount, count)
	gl.Uniform(locTime, Spring.GetGameSeconds() + (Spring.GetFrameTimeOffset() or 0)/30)
	gl.DepthTest(true)
	gl.DepthMask(false)
	gl.PolygonOffset(-25, -2)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.CallList(meshList)
	gl.PolygonOffset(false)
	gl.DepthMask(true)
	gl.UseShader(0)
	if hasGrid then
		gl.Texture(0, false)
	end
end

local function Disc(x, z, r)
	local n = 28
	gl.BeginEnd(GL.TRIANGLE_FAN, function()
		gl.Vertex(x, z, 0)
		for i = 0, n do
			local a = i/n*2*math.pi
			gl.Vertex(x + r*math.cos(a), z + r*math.sin(a), 0)
		end
	end)
end

function widget:DrawInMiniMap(sx, sy)
	if gridMode then
		if gridTex and gridBox then
			gl.PushMatrix()
			gl.Translate(0, sy, 0)
			gl.Scale(sx/Game.mapSizeX, -sy/Game.mapSizeZ, 1)
			gl.Color(0.55, 0.12, 0.42, 0.55)
			gl.Texture(gridTex)
			gl.TexRect(0, 0, gridNX*gridCell, gridNZ*gridCell, 0, 0, 1, 1)
			gl.Texture(false)
			gl.Color(1, 1, 1, 1)
			gl.PopMatrix()
		end
		return
	end
	if not sources[1] then
		return
	end
	local now = (spGetGameFrame() + (Spring.GetFrameTimeOffset() or 0))/30
	gl.PushMatrix()
	gl.Translate(0, sy, 0)
	gl.Scale(sx/Game.mapSizeX, -sy/Game.mapSizeZ, 1)
	gl.Color(0.55, 0.12, 0.42, 0.45)
	for i = 1, #sources do
		local r = CurrentRadius(sources[i], now)
		if r > 0 then
			Disc(sources[i][1], sources[i][2], r)
		end
	end
	gl.Color(1, 1, 1, 1)
	gl.PopMatrix()
end
