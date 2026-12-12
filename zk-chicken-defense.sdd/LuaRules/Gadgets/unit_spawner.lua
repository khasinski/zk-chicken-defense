--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadget:GetInfo()
	return {
		name     = "Chicken Spawner",
		desc     = "Spawns burrows and chickens",
		author   = "quantum, improved by KingRaptor",
		date     = "April 29, 2008", --last update: Mei 7, 2014
		license  = "GNU GPL, v2 or later",
		layer    = 1000001,	-- must do the GameOver() thing only after gadget:awards.lua has finishes detect queen destroyed else queenKill award won't appear.
		enabled  = true --	loaded by default?
	}
end

include("LuaRules/Configs/customcmds.h.lua")

if (gadgetHandler:IsSyncedCode()) then
-- BEGIN SYNCED

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Speed-ups and upvalues
--

local Spring		= Spring
local math			= math
local Game			= Game
local table			= table
local ipairs		= ipairs
local pairs			= pairs

local random				= math.random

local CMD_FIGHT				= CMD.FIGHT
local CMD_ATTACK			= CMD.ATTACK
local CMD_STOP				= CMD.STOP
local spGiveOrderToUnit		= Spring.GiveOrderToUnit
local spGetTeamUnits		= Spring.GetTeamUnits
local spGetUnitTeam			= Spring.GetUnitTeam
local spGetUnitCommands		= Spring.GetUnitCommands
local spGetGameSeconds		= Spring.GetGameSeconds
local spGetGroundBlocked	= Spring.GetGroundBlocked
local spCreateUnit			= Spring.CreateUnit
local spGetUnitPosition		= Spring.GetUnitPosition
local spGetUnitDefID		= Spring.GetUnitDefID
local spGetUnitSeparation	= Spring.GetUnitSeparation
local spGetGameFrame		= Spring.GetGameFrame
local spSetUnitHealth		= Spring.SetUnitHealth
local spGetUnitsInCylinder	= Spring.GetUnitsInCylinder
local spValidUnitID			= Spring.ValidUnitID

local echo = Spring.Echo

local mexesUnitDefID = {}
local mexes = {}
for i = 1, #UnitDefs do
	local ud = UnitDefs[i]
	if ud.customParams.metal_extractor_mult then
		mexesUnitDefID[-i] = true
		mexes[ud.name] = true
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local CMD_MOVESTATE_ROAM = CMD.MOVESTATE_ROAM
local maxTries		= 500
local maxTriesSmall	= 100
local lava = (Game.waterDamage > 0)
local eggs = tobool(Spring.GetModOptions().eggs)
local pvp = false
local respawnBurrows = false	--the always respawn, not % respawn chance

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local luaAI
local chickenTeamID
local computerTeams	= {}
local humanTeams	= {}
local gameFrameOffset = 0

-- anything that needs saving goes in here
local data = {
	queenID = nil,
	miniQueenNum = 1,
	targetCache = nil,
	burrows	= {},
	chickenBirths = {},
	timeOfLastSpawn	= 0,	-- when the last burrow was spawned
	waveSchedule = math.huge,	-- wave spawns when this gameframe is reached
	waveNumber	= 0,
	
	eggDecay = {},	-- indexed by featureID, value = game second
	targets = {},	--indexed by unitID, value = teamID
	
	totalTechAccel = 0,
	defensePool = 0,
	defenseQuota = 0,
	
	humanAggro = 0,		-- decreases linearly
	humanAggroDelta = 0,	-- resets to zero every wave
	humanAggroPerWave = {},	-- for stats tracking
	
	endgame = false,
	victory = false,
	endMiniQueenNum = 0,
	
	morphFrame = -1,
	morphed = false,
	specialPowerCooldown = 0,

	queenTime = 0,

	-- Chicken Defense: army value (smoothed) and its make-up, 0..1 shares
	armyValue = 0,
	armyStatic = 0,
	armyAir = 0,
	armyAA = 0,
	armyGround = 0,
	armyAntiAir = 0,	-- anti-air only units and turrets, static or not
	lastWaveTotal = 0,

	-- Chicken Defense: queen variants
	queens = {},		-- set of live queen unitIDs (twins have two)
	queenPlan = nil,	-- {type, x, y, z}, rolled queenWarnTime before she arrives
	queenType = nil,
	queenPhase = 0,
	broodFrame = 0,
	siegeBurrowFrame = 0,

	-- Chicken Defense: hive, builders, queen trigger
	builders = {},		-- builder unitID -> {x, y, z, deadline}
	burrowsEver = false,	-- a burrow has existed (the hive trigger needs a hive first)
	hiveFallen = false,	-- the hive is destroyed and the queen is coming

	-- Chicken Defense: creep field (burrowZone "creep")
	creepSources = {},	-- list of {x, z, r, burrowID}; burrowID nil once the burrow is dead
	creepCount = {},	-- grid cell index -> number of sources covering it
	onCreep = {},		-- chicken unitID -> true while it has the creep speed bonus
	motherNestID = nil,	-- Mother Nest unitID while alive
	motherNestDead = false,
	growingBurrows = {},
	wasNight = false,		-- Creep Growth "night"
	nextNightPack = 0,
	nightTheme = nil,		-- theme of the current (or, by day, the coming) night
	lastTheme = nil,
	nightCount = 0,
	themeInit = false,
	burnedSpots = {},		-- {x, z, t}: no burrow grows here until game second t
	despawning = {},		-- unitID -> true: chickens going back into the creep at dawn	-- Creep Growth "metal": nanoframe unitID -> {x, z, progress}
}

_G.data = data
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Load Config
--

do -- load config file
	local CONFIG_FILE = "LuaRules/Configs/spawn_defs.lua"
	local VFSMODE = VFS.RAW_FIRST
	local s = assert(VFS.LoadFile(CONFIG_FILE, VFSMODE))
	local chunk = assert(loadstring(s, file))
	setfenv(chunk, gadget)
	chunk()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Utility
--

local function SetToList(set)
	local list = {}
	for k in pairs(set) do
		list[#list+1] = k
	end
	return list
end


local function SetCount(set)
	local count = 0
	for k in pairs(set) do
		count = count + 1
	end
	return count
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Teams
--

for i, v in ipairs(modes) do -- make it bi-directional
	modes[v] = i
end


local function CompareDifficulty(...)
	level = 1
	for _, difficulty in ipairs{...} do
		if (modes[difficulty] > level) then
			level = modes[difficulty]
		end
	end
	return modes[level]
end


if (not gameMode) then -- set human and computer teams
	humanTeams[0]		= true
	computerTeams[1]	= true
	chickenTeamID		= 1
	luaAI			= 0 --defaultDifficulty
else
	local teams = Spring.GetTeamList()
	local lastChickenTeam = nil
	-- the problem is with human controlled chickens, otherwise it counts them as robot-players and difficulty increases very much
	-- probably, ideally this needs to be taught to differentiate between human chickens and human robots...
	for _, teamID in pairs(teams) do
		local teamLuaAI = Spring.GetTeamLuaAI(teamID)
		if teamLuaAI and string.find(string.lower(teamLuaAI), "chicken") then
			lastChickenTeam = teamID
			--break
		end
	end
	local highestLevel = 0
	for _, teamID in pairs(teams) do
		local teamLuaAI = Spring.GetTeamLuaAI(teamID)
		-- check only for chicken AI teams
		if (teamLuaAI and teamLuaAI ~= "" and modes[teamLuaAI]) then
			luaAI = teamLuaAI
			highestLevel = CompareDifficulty(teamLuaAI, highestLevel)
			chickenTeamID = teamID
			computerTeams[teamID] = true
		elseif lastChickenTeam and Spring.AreTeamsAllied(teamID,lastChickenTeam) then
			computerTeams[teamID] = true -- count as computer
		else --if not (chickenTeamID and Spring.AreTeamsAllied(teamID, chickenTeamID))
	--then -- well as far as I understood this means to check whether team is chicken enemy then do next
			humanTeams[teamID] = true
		end
	end
	if chickenTeamID then
		Spring.SetGameRulesParam("chickenTeamID", chickenTeamID)
	end
	luaAI = highestLevel
end

local gaiaTeamID = Spring.GetGaiaTeamID()
computerTeams[gaiaTeamID] = nil
humanTeams[gaiaTeamID] = nil

local humanTeamsOrdered = {}
for id in pairs(humanTeams) do humanTeamsOrdered[#humanTeamsOrdered+1] = id end
table.sort(humanTeamsOrdered)
for i=1, #humanTeamsOrdered do
	if humanTeamsOrdered[i+1] and not Spring.AreTeamsAllied(humanTeamsOrdered[i], humanTeamsOrdered[i+1]) then
		pvp = true
		Spring.Log(gadget:GetInfo().name, LOG.INFO, "Chicken: PvP mode detected")
		break
	end
end

if (luaAI == 0) then
	return false	-- nothing to do here, go home
end

GG.Chicken = {}
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Difficulty
--


local function SetGlobals(difficulty)
	for key, value in pairs(gadget.difficulties[difficulty]) do
		gadget[key] = value
	end
	gadget.difficulties = nil
end

SetGlobals(luaAI or defaultDifficulty) -- set difficulty

-- adjust for player and chicken bot count
local playerCount = SetCount(humanTeams)
local malus = playerCount^playerMalus

burrowRegressTime = burrowRegressTime/playerCount
humanAggroPerBurrow = humanAggroPerBurrow/playerCount
humanAggroDefenseFactor = humanAggroDefenseFactor*playerCount
defensePerWave	= defensePerWave*playerCount

echo("Chicken configured for "..playerCount.." players")

burrowSpawnRate = burrowSpawnRate/(malus*0.8 + 0.2)/SetCount(computerTeams)
-- Creep Growth "metal": the creep speed replaces the burrow spawn rate
-- (45 s = Normal difficulty with one player = speed 1)
-- "night" grows burrows on metal too (see creepNightMode for the rest)
local creepMetalMode = (burrowZone == "creep") and (creepGrowth == "metal" or creepGrowth == "night")
local creepNightMode = (burrowZone == "creep") and creepGrowth == "night"
if creepMetalMode then
	local aggression = math.max(0.3, math.min(3, 45/burrowSpawnRate/burrowRateMult))
	creepGrowRate = creepGrowRate*aggression
	echo(("Chicken Defense: creep grows %.1f elmos/s (aggression %.2f)"):format(creepGrowRate, aggression))
end
gracePeriod = math.max(gracePeriod - gracePenalty*(playerCount - 1), gracePeriodMin)
--humanAggroDecay = humanAggroDecay/playerCount

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Chicken Defense: army value of the human teams
-- Counts finished units and turrets that have a weapon. Economy, builders
-- without weapons, Badger mines, terraform and drones are left out.
--

local combatDefs = {}
for i = 1, #UnitDefs do
	local ud = UnitDefs[i]
	local n = ud.name
	if #ud.weapons > 0 and n ~= "wolverine_mine" and n ~= "terraunit" and n ~= burrowName
			and not n:find("^drone") and not n:find("^chicken") then
		local hitsGround = false
		for _, w in ipairs(ud.weapons) do
			if w.onlyTargets and w.onlyTargets.land then
				hitsGround = true
			end
		end
		combatDefs[i] = {
			value = ud.metalCost or 0,
			static = ud.isImmobile and true or false,
			air = ud.canFly and true or false,
			aaOnly = not hitsGround,
		}
	end
end

local function UpdateArmyValue()
	local total, static, air, aa, ground, antiAir = 0, 0, 0, 0, 0, 0
	for teamID in pairs(humanTeams) do
		local units = spGetTeamUnits(teamID)
		for i = 1, #units do
			local unitID = units[i]
			local d = combatDefs[spGetUnitDefID(unitID)]
			if d then
				local _, _, _, _, build = Spring.GetUnitHealth(unitID)
				if build and build >= 1 then
					total = total + d.value
					if d.aaOnly then
						antiAir = antiAir + d.value
					end
					if d.static then
						static = static + d.value
					elseif d.air then
						air = air + d.value
					elseif d.aaOnly then
						aa = aa + d.value
					else
						ground = ground + d.value
					end
				end
			end
		end
	end
	-- once a second, exponential average over armySmoothing seconds
	local k = 1/armySmoothing
	data.armyValue = data.armyValue + (total - data.armyValue)*k
	if total > 0 then
		data.armyStatic = data.armyStatic + (static/total - data.armyStatic)*k
		data.armyAir = data.armyAir + (air/total - data.armyAir)*k
		data.armyAA = data.armyAA + (aa/total - data.armyAA)*k
		data.armyGround = data.armyGround + (ground/total - data.armyGround)*k
		data.armyAntiAir = data.armyAntiAir + (antiAir/total - data.armyAntiAir)*k
	end
	Spring.SetGameRulesParam("chicken_army_value", math.floor(data.armyValue))
	if armyScale > 0 then
		Spring.SetGameRulesParam("chicken_army_budget", math.floor(data.armyValue*armyScale/100))
		Spring.SetGameRulesParam("chicken_army_tech", math.floor(math.min(data.armyValue/armyTechDivisor, armyTechMax)))
	end
end

-- chickens that counter each kind of army
local counterOf = {
	static = {chickenr = true, chickenblobber = true, chickens = true, chicken_sporeshooter = true, chickenwurm = true},
	air = {chicken_sporeshooter = true},
	aa = {chicken = true, chickena = true, chickenc = true, chickenwurm = true, chicken_tiamat = true},
	ground = {chicken_pigeon = true, chickenf = true, chicken_roc = true, chicken_blimpy = true},
}

local function CounterWeight(chickenName)
	local w = 1
	if counterOf.static[chickenName] then w = w + armyCounterWeight*data.armyStatic end
	if counterOf.air[chickenName] then w = w + armyCounterWeight*data.armyAir end
	if counterOf.aa[chickenName] then w = w + armyCounterWeight*data.armyAA end
	if counterOf.ground[chickenName] then w = w + armyCounterWeight*data.armyGround end
	return w
end

local function DisableBuildButtons(unitID, buildNames)
	for _, unitName in ipairs(buildNames) do
		if (UnitDefNames[unitName]) then
			local cmdDescID = Spring.FindUnitCmdDesc(unitID, -UnitDefNames[unitName].id)
			if (cmdDescID) then
				local cmdArray = {disabled = true, tooltip = tooltipMessage}
				Spring.EditUnitCmdDesc(unitID, cmdDescID, cmdArray)
			end
		end
	end
end


--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Game Rules
--


local function SetupUnit(unitName)
	Spring.SetGameRulesParam(unitName.."Count", 0)
	Spring.SetGameRulesParam(unitName.."Kills", 0)
end

local baseQueenTime = queenTime
data.queenTime = queenTime


local difficulty = modes[luaAI or defaultDifficulty]

--if tobool(Spring.GetModOptions().burrowrespawn) or forceBurrowRespawn then respawnBurrows = true end

local function UpdateUnitCount()
	local teamUnitCounts = Spring.GetTeamUnitsCounts(chickenTeamID)

	--[[ if there are no more chickens of one type, the counter for this type
			 is not updated anymore -> counter keeps last known quantity
			 that's why we force to set all counters to zero first ]]
	for id, type in pairs(chickenTypes) do
		Spring.SetGameRulesParam(id.."Count", 0)
	end
	for id, type in pairs(defenders) do
		Spring.SetGameRulesParam(id.."Count", 0)
	end
	for unitDefID, count in pairs(teamUnitCounts) do
		if (unitDefID ~= "n") then
			Spring.SetGameRulesParam(UnitDefs[unitDefID].name.."Count", count)
		end
	end
end

local function KillOldChicken()
	local now = spGetGameSeconds()
	if data.chickenBirths then
		for unitID, birthDate in pairs(data.chickenBirths) do
			local age = now - birthDate
			if (age > maxAge + random(10)) then
				Spring.DestroyUnit(unitID)
			end
		end
	end
end


--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Game End Stuff
--

local function KillAllComputerUnits()
	data.victory = true
	Spring.SetGameRulesParam("chicken_next_frame", -1)
	Spring.SetGameRulesParam("chicken_wave_frame", -1)

	local ggDestroyAlliance = GG.DestroyAlliance
	if not ggDestroyAlliance then
		return
	end

	
	local allyteamsToKill = {}
	local count = 0
	local spGetTeamInfo = Spring.GetTeamInfo
	for teamID in pairs(computerTeams) do
		local _, _, _, _, _, allyTeam = spGetTeamInfo(teamID, false)
		count = count + 1
		allyteamsToKill[count] = allyTeam
	end

	for i = 1, count do
		-- not destroyed directly in the previous loop
		-- because removal breaks the pairs iterator
		ggDestroyAlliance(allyteamsToKill[i])
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Spawn Dynamics
--

local function IsPlayerUnitNear(x, z, r)
	for teamID in pairs(humanTeams) do
		if (spGetUnitsInCylinder(x, z, r, teamID)[1]) then
			return true
		end
	end
end

-- used to generate eggs from burrows
local function SpawnEggs(x, y, z)
	local choices,choisesN = {},0
	local now = spGetGameSeconds() + math.floor(gameFrameOffset/30)

	for name in pairs(chickenTypes) do
		if (not chickenTypes[name].noegg and chickenTypes[name].time <= now) then
			choisesN = choisesN + 1
			choices[choisesN] = name
		end
	end
	for name in pairs(defenders) do
		if (not defenders[name].noegg and defenders[name].time <= now) then
			choisesN = choisesN + 1
			choices[choisesN] = name
		end
	end
	if choisesN <= 0 then return end
	for i=1, burrowEggs do
		local choice = choices[random(choisesN)]
		local rx, rz = random(-30, 30), random(-30, 30)
		local eggID = Spring.CreateFeature(choice.."_egg", x+rx, y, z+rz, random(-32000, 32000))
		--if (eggID and (not eggs)) then data.eggDecay[eggID] = spGetGameSeconds() + eggDecayTime end
	end
end

--cleans up old eggs
local function DecayEggs()
	if eggs then return end
	for eggID, decayTime in pairs(data.eggDecay) do
		if spGetGameSeconds() >= decayTime then
			Spring.DestroyFeature(eggID)
			data.eggDecay[eggID] = nil
		end
	end
end

--[[
HOW BURROW TARGETING WORKS
In normal mode, burrows will send chickens after a random unit of the owner of the enemy unit closest to the burrow.
In PvP mode, each burrow caches a target ID: that of the nearest enemy structure (but not mines or terraform). This cache is updated every UnitCreated and UnitDestroyed.
	The chickens will attack a random unit belonging to cached target owner.
Idle chickens are automatically set to attack a random target (in GameFrame).
]]--

local function UpdateBurrowTarget(burrowID, targetArg)
	local targetData = data.burrows[burrowID]
	local oldTarget = targetData.targetID
	if not targetArg then
		for id,_ in pairs(data.targets) do
			local testDistance = spGetUnitSeparation(burrowID, id, true) or 100000
			if testDistance < targetData.targetDistance then
				targetData.targetDistance = testDistance
				targetData.targetID = id
			end
		end
	else
		local testDistance = spGetUnitSeparation(burrowID, targetArg, true) or targetData.targetDistance
		if testDistance < targetData.targetDistance then
			targetData.targetDistance = testDistance
			targetData.targetID = targetArg
		end
	end
	--echo("Final selected target ID: "..data.targetID)
	local validUnitID = spValidUnitID(data.targetID) --in case multiple UnitDestroyed() is called at same frame and burrow happen to choose a target before all Destroyed unit is registered.
	if validUnitID and targetData.targetID ~= oldTarget then
		targetData.targetTeam = spGetUnitTeam(data.targets[data.targetID])
		--spGiveOrderToUnit(burrowID, CMD_ATTACK, data.targetID, 0)
		--echo("Target for burrow ID ".. burrowID .." updated to target ID " .. data.targetID)
	elseif not validUnitID then
		targetData.targetID = nil
		--spGiveOrderToUnit(burrowID, CMD_STOP, 0, 0)
		--echo("Target for burrow ID ".. burrowID .." lost, waiting")
	end
end

local function AttackNearestEnemy(unitID)
	local targetID = Spring.GetUnitNearestEnemy(unitID)
	if (targetID) then
		local tx, ty, tz = spGetUnitPosition(targetID)
		spGiveOrderToUnit(unitID, CMD_FIGHT, {tx, ty, tz}, 0)
	end
end

local function ChooseTarget(unitID)
	local tries = 0
	local units = {}
	if (not unitID) or (spGetUnitTeam(unitID) == gaiaTeamID) then
		--makes chicken go for random unit belonging to owner of random player if unitID is NIL
		local humanTeamList = SetToList(humanTeams)
		if (not humanTeamList[1]) then
			return
		end
		repeat
			local teamID = humanTeamList[random(#humanTeamList)]
			units	= spGetTeamUnits(teamID)
			tries = tries + 1
		until (#units > 0 or tries >= 100)
	else
		--makes chicken go for random unit belonging to owner of closest enemy
		local teamID = spGetUnitTeam(unitID)
		units = spGetTeamUnits(teamID)
	end
	tries = 0
	local targetID
	if (units[2]) then
		repeat
		targetID = units[random(1,#units)]
			tries = tries + 1
		until (targetID and not (noTarget[UnitDefs[Spring.GetUnitDefID(targetID)].name]) or tries>=100)
	else
		targetID = units[1]
	end
	if not targetID then return end
	return {spGetUnitPosition(targetID)}
end

local function IsChickenTechAvailable(chickenName, chickenDef, time, techMod, keepObsolete)
	local currTech = time + techMod
	local min = time * techTimeFloorFactor
	if currTech < min then
		currTech = min
	end
	if currTech > techTimeMax then	-- note max may be lower than min, max takes priority
		currTech = techTimeMax
	end
	
	if currTech < chickenDef.time then
		return false
	end
	if chickenDef.obsolete and (chickenDef.obsolete < currTech) and not keepObsolete then
		return false
	end
	return true
end

local CreepCellCount -- Creep Growth "night", defined with the creep grid

local function ChooseChicken(units, useTech, extraTech)
	local s = spGetGameSeconds() + math.floor(gameFrameOffset/30)
	units = units or chickenTypes
	local choices,choisesN = {},0
	local techMod = 0
	if useTech then
		techMod = data.totalTechAccel
		if creepNightMode then
			-- Creep Growth "night": the tech never goes behind the clock and
			-- the creep pushes it forward
			techMod = math.max(techMod, 0) + math.min(CreepCellCount()*creepTechPerCell, creepTechMax)
		end
		if armyScale > 0 then
			-- Chicken Defense: killing burrows cannot push the chickens behind the
			-- clock, and a big army makes them tech up faster
			techMod = math.max(techMod, 0) + math.min(data.armyValue/armyTechDivisor, armyTechMax)
		end
		techMod = techMod + (extraTech or 0)
		if creepNightMode or armyScale > 0 then
			-- creep, army and theme bonuses together stay within techAheadMax
			techMod = math.min(techMod, techAheadMax)
		end
	end
	local counters = useTech and armyScale > 0
	local weightSum = 0
	for chickenName, c in pairs(units) do
		-- Night Themes: a small pool keeps its cheap (obsolete) chickens as filler
		if IsChickenTechAvailable(chickenName, c, s, techMod, extraTech ~= nil) then
			local chance = math.floor((c.initialChance or 1) + (s - (c.time/60)) * (c.timeChanceMult or 0))
			if chance > 0 then
				local w = chance
				if extraTech then
					-- Night Themes: a theme pool is small, so a newly unlocked
					-- (strong) chicken would come often at once; weight each one
					-- by the minutes it has been available instead
					local currTech = math.max(s + techMod, s*techTimeFloorFactor)
					w = w*math.min(themeWeightMax, 1 + math.max(0, currTech - c.time)/60)
				end
				if counters then
					w = w*CounterWeight(chickenName)
				end
				choisesN = choisesN + 1
				choices[choisesN] = {chickenName, w}
				weightSum = weightSum + w
			end
		end
	end
	if (choisesN==0) then
		return
	end
	local function Pick()
		local r = random()*weightSum
		for i = 1, choisesN do
			r = r - choices[i][2]
			if r <= 0 then
				return choices[i][1]
			end
		end
		return choices[choisesN][1]
	end
	return Pick(), Pick()
end

-- Chicken Defense: night themes (Creep Growth "night"). A theme narrows the
-- wave chickens to its pool, which may come up to themeTechAhead early.
local function ThemeUnits(theme)
	local def = theme and nightThemeDefs[theme]
	if not (def and def.pool) then
		return nil
	end
	if not def.units then
		def.units = {}
		for _, name in ipairs(def.pool) do
			if chickenTypes[name] then
				def.units[name] = chickenTypes[name]
			end
		end
	end
	return def.units
end

local function ChooseWaveChickens()
	local units = creepNightMode and ThemeUnits(data.nightTheme)
	if units then
		local c1, c2 = ChooseChicken(units, true, themeTechAhead)
		if c1 then
			return c1, c2
		end
	end
	return ChooseChicken(chickenTypes, true)
end

-- the theme that counters the players' army best (queen escort)
local function BestCounterTheme()
	if data.armyStatic > 0.35 then
		return "siege"
	elseif data.armyAntiAir < 0.2 then
		return "air"
	end
	return "swarm"
end


-- Chicken Defense: elite waves
local function IsEliteWave(waveNumber)
	return eliteEvery > 0 and waveNumber > 0 and waveNumber % eliteEvery == 0
end

local function MakeElite(unitID)
	if GG.Attributes then
		GG.Attributes.AddEffect(unitID, "chicken_elite", {healthMult = eliteHealthMult, reload = eliteReloadMult, move = eliteMoveMult})
	end
	Spring.SetUnitRulesParam(unitID, "chicken_elite", 1, {inlos = true})
end

local function SpawnChicken(burrowID, spawnNumber, chickenName, elite, healthMult)
	if Spring.IsGameOver() then return end
	
	local x, z
	local bx, by, bz = spGetUnitPosition(burrowID)
	if (not bx or not by or not bz) then
		return
	end
	local tries		 = 0
	local s			= spawnSquare
	local now		= spGetGameSeconds()
	local burrowTarget	= Spring.GetUnitNearestEnemy(burrowID, 100000, false)
	local tloc = data.targetCache
	if (burrowTarget) then tloc = ChooseTarget(burrowTarget) end
	if pvp and data.burrows[burrowID].targetID then
	local tx, ty, tz = spGetUnitPosition(data.burrows[burrowID].targetID)
	tloc = {tx, ty, tz}
	end

	for i=1, spawnNumber do
		repeat
			x = random(bx - s, bx + s)
			z = random(bz - s, bz + s)
			s = s + spawnSquareIncrement
			tries = tries + 1
		until (not spGetGroundBlocked(x, z) or tries > spawnNumber + maxTriesSmall)
		local unitID = spCreateUnit(chickenName, x, by, z, "n", chickenTeamID)
		if unitID then
			spGiveOrderToUnit(unitID, CMD.MOVE_STATE, CMD_MOVESTATE_ROAM, 0)
			if (tloc) then spGiveOrderToUnit(unitID, CMD_FIGHT, tloc, 0) end
			data.chickenBirths[unitID] = now
			if elite then MakeElite(unitID) end
			if healthMult and healthMult > 1 and GG.Attributes then
				GG.Attributes.AddEffect(unitID, "chicken_army", {healthMult = healthMult})
			end
		end
	end
end

local function SpawnTurret(burrowID, turret, number, force)
	if (not turret) or Spring.GetUnitIsDead(burrowID) then return end
	if data.victory or Spring.IsGameOver() then
		return
	end
	
	local cost = (defenders[turret] and defenders[turret].cost) or 1
	local squadSize = (defenders[turret] and defenders[turret].squadSize) or 1
	squadSize = squadSize*data.defenseQuota/cost * random(75, 125)/100
	
	if ((not force) and random() > squadSize) then
		return
	end
	
	local x, z
	local bx, by, bz = spGetUnitPosition(burrowID)
	if not bx then return end
	local tries = 0
	local s	 = spawnSquare
	local spawnNumber = number or math.max(squadSize, 1)
	local now = spGetGameSeconds()
	local turretDef

	if not force then
		data.defensePool = data.defensePool - cost*spawnNumber
	end
	
	for i=1, spawnNumber do
		repeat
			x = random(bx - s, bx + s)
			z = random(bz - s, bz + s)
			s = s + spawnSquareIncrement
			tries = tries + 1
		until (not spGetGroundBlocked(x, z) or tries > spawnNumber + maxTriesSmall)
		
		local unitID = spCreateUnit(turret, x, by, z, "n", chickenTeamID) -- FIXME
		turretDef = unitID and UnitDefs[spGetUnitDefID(unitID)]
		if turretDef and turretDef.canMove then
			local burrowTarget = Spring.GetUnitNearestEnemy(burrowID, 100000, false)
			if (burrowTarget) then
				local tloc = ChooseTarget(burrowTarget)
				if tloc then
					spGiveOrderToUnit(unitID, CMD_FIGHT, tloc, 0)
				end
			end
		--else
		--	Spring.SetUnitBlocking(unitID, false)
		end
	end
end

local function SpawnSupport(burrowID, support, number, force)
	if (not support) or Spring.GetUnitIsDead(burrowID) then return end
	if Spring.IsGameOver() then return end
	local squadSize = (supporters[support] and supporters[support].squadSize) or 1
	squadSize = squadSize * waveSizeMult * random(75, 125)/100
	
	local t = spGetGameSeconds()
	if (t < rampUpTime) then
		squadSize = squadSize * t/rampUpTime
	end
	
	if ((not force) and random() > squadSize)	then
		return
	end
	
	local x, z
	local bx, by, bz = spGetUnitPosition(burrowID)
	if not bx then return end
	local tries = 0
	local s = spawnSquare
	local spawnNumber = number or math.max(math.floor(squadSize), 1)

	for i=1, spawnNumber do
		repeat
			x = random(bx - s, bx + s)
			z = random(bz - s, bz + s)
			s = s + spawnSquareIncrement
			tries = tries + 1
		until (not spGetGroundBlocked(x, z) or tries > spawnNumber + maxTriesSmall)
		
		local unitID = spCreateUnit(support, x, by, z, "n", chickenTeamID) -- FIXME
		local burrowTarget	= Spring.GetUnitNearestEnemy(burrowID, 100000, false)
		if unitID and (burrowTarget) then
			local tloc = ChooseTarget(burrowTarget)
			if tloc then
				spGiveOrderToUnit(unitID, CMD_FIGHT, tloc, 0)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Chicken Defense: burrow zones
--
-- burrowZone (from spawn_defs/modoptions):
--   "box"      - inside the chicken team's start box: the box drawn in the
--                lobby for the chickens' ally team (startscript StartRect),
--                else the Zero-K map config box, else fallback to "far"
--   "far"      - inside a disc on the side of the map furthest from all human
--                start positions
--   "anywhere" - vanilla behaviour

local zone -- lazily computed: {mode = "rect", x1, z1, x2, z2}, {mode = "box", boxID = n} or {mode = "far", x, z, r}

-- Start box drawn in the lobby for the chickens' ally team. The engine reports
-- the whole map when no box was drawn, so treat (nearly) the whole map as unset.
local function GetLobbyStartRect()
	if not (chickenTeamID and Spring.GetAllyTeamStartBox) then
		return nil
	end
	local _, _, _, _, _, allyTeamID = Spring.GetTeamInfo(chickenTeamID, false)
	if not allyTeamID then
		return nil
	end
	local x1, z1, x2, z2 = Spring.GetAllyTeamStartBox(allyTeamID)
	if not (x1 and z1 and x2 and z2) or x2 <= x1 or z2 <= z1 then
		return nil
	end
	if (x2 - x1)*(z2 - z1) >= 0.95*Game.mapSizeX*Game.mapSizeZ then
		return nil
	end
	return {mode = "rect", x1 = x1, z1 = z1, x2 = x2, z2 = z2}
end

local function GetHumanStartPositions()
	local starts = {}
	for i = 1, #humanTeamsOrdered do
		local x, _, z = Spring.GetTeamStartPosition(humanTeamsOrdered[i])
		if x and x > 0 and z > 0 then
			starts[#starts + 1] = {x, z}
		end
	end
	if #starts == 0 then
		-- no start positions (yet); use current human units instead
		for i = 1, #humanTeamsOrdered do
			local units = spGetTeamUnits(humanTeamsOrdered[i])
			for j = 1, #units do
				local x, _, z = spGetUnitPosition(units[j])
				if x then
					starts[#starts + 1] = {x, z}
				end
			end
		end
	end
	return starts
end

local function ComputeFarZone()
	local starts = GetHumanStartPositions()
	if #starts == 0 then
		return nil
	end
	local N = 24
	local bestScore, bestX, bestZ = -1, nil, nil
	for i = 0, N do
		for j = 0, N do
			local x = spawnSquare + (Game.mapSizeX - 2*spawnSquare)*i/N
			local z = spawnSquare + (Game.mapSizeZ - 2*spawnSquare)*j/N
			local score = math.huge
			for k = 1, #starts do
				local dx, dz = x - starts[k][1], z - starts[k][2]
				local d = dx*dx + dz*dz
				if d < score then
					score = d
				end
			end
			if score > bestScore then
				bestScore, bestX, bestZ = score, x, z
			end
		end
	end
	local r = math.max(1000, burrowZoneRadius*math.min(Game.mapSizeX, Game.mapSizeZ))
	return {mode = "far", x = bestX, z = bestZ, r = r}
end

local function GetZone()
	if zone ~= nil then
		return zone
	end
	if burrowZone == "box" then
		zone = GetLobbyStartRect()
	end
	if burrowZone == "hive" or burrowZone == "creep" then
		local far = ComputeFarZone()
		if far then
			zone = {mode = burrowZone, x = far.x, z = far.z, r = hiveSeedRadius}
		else
			return nil -- no start positions yet: try again later
		end
	end
	if (not zone) and burrowZone == "box" and chickenTeamID and GG.CheckStartbox then
		local boxID = Spring.GetTeamRulesParam(chickenTeamID, "start_box_id")
		if boxID then
			zone = {mode = "box", boxID = boxID}
		end
	end
	if not zone and burrowZone ~= "anywhere" then
		zone = ComputeFarZone()
	end
	if zone then
		Spring.SetGameRulesParam("chicken_zone_mode", zone.mode)
		if zone.mode == "rect" then
			Spring.SetGameRulesParam("chicken_zone_x", (zone.x1 + zone.x2)/2)
			Spring.SetGameRulesParam("chicken_zone_z", (zone.z1 + zone.z2)/2)
			echo(("Chicken Defense: burrows in the lobby start box %d,%d - %d,%d"):format(zone.x1, zone.z1, zone.x2, zone.z2))
		elseif zone.mode == "far" or zone.mode == "hive" or zone.mode == "creep" then
			Spring.SetGameRulesParam("chicken_zone_x", zone.x)
			Spring.SetGameRulesParam("chicken_zone_z", zone.z)
			Spring.SetGameRulesParam("chicken_zone_r", zone.r)
		else
			Spring.SetGameRulesParam("chicken_zone_box", zone.boxID)
		end
		echo("Chicken Defense: burrow zone " .. zone.mode)
	else
		zone = false -- vanilla
	end
	return zone
end

local function RandomPointInZone(z)
	if z.mode == "far" or z.mode == "hive" or z.mode == "creep" then
		local x = random(math.max(spawnSquare, math.floor(z.x - z.r)), math.min(Game.mapSizeX - spawnSquare, math.ceil(z.x + z.r)))
		local zz = random(math.max(spawnSquare, math.floor(z.z - z.r)), math.min(Game.mapSizeZ - spawnSquare, math.ceil(z.z + z.r)))
		local dx, dz = x - z.x, zz - z.z
		if dx*dx + dz*dz > z.r*z.r then
			return nil
		end
		return x, zz
	end
	if z.mode == "rect" then
		local x1, x2 = math.max(spawnSquare, math.floor(z.x1)), math.min(Game.mapSizeX - spawnSquare, math.ceil(z.x2))
		local z1, z2 = math.max(spawnSquare, math.floor(z.z1)), math.min(Game.mapSizeZ - spawnSquare, math.ceil(z.z2))
		if x2 < x1 or z2 < z1 then
			return nil
		end
		return random(x1, x2), random(z1, z2)
	end
	local x = random(spawnSquare, Game.mapSizeX - spawnSquare)
	local zz = random(spawnSquare, Game.mapSizeZ - spawnSquare)
	if not GG.CheckStartbox(z.boxID, x, zz, true) then
		return nil
	end
	return x, zz
end

--------------------------------------------------------------------------------
-- Chicken Defense: creep field. Every burrow is a source whose radius grows to
-- creepMaxRadius and shrinks to 0 after the burrow dies. A grid cell is creep
-- while any source covers its centre. Creep cells block building through the
-- engine building mask (and extractors through AllowCommand).

local creepMode = (burrowZone == "creep")
local CREEP_NX = math.ceil(Game.mapSizeX/creepCell)
local CREEP_NZ = math.ceil(Game.mapSizeZ/creepCell)
local MASK_TILE = 2*Game.squareSize	-- 16 elmos
local TILES_PER_CELL = creepCell/MASK_TILE
local metalTiles -- tile key -> true for tiles Zero-K gave mask 2 (around metal spots)

local function CreepCellIndex(x, z)
	local cx = math.floor(x/creepCell)
	local cz = math.floor(z/creepCell)
	if cx < 0 or cz < 0 or cx >= CREEP_NX or cz >= CREEP_NZ then
		return nil
	end
	return cx + cz*CREEP_NX
end

local function CreepAt(x, z)
	local i = CreepCellIndex(x, z)
	return i and (data.creepCount[i] or 0) > 0 or false
end
GG.Chicken.CreepAt = CreepAt

local function SetCellMask(i, creep)
	if not creepBlockBuild then
		return
	end
	if not metalTiles then
		-- same tiles as mex_placement.lua marks with mask 2
		metalTiles = {}
		local spots = GG.metalSpots or {}
		for k = 1, #spots do
			local tx, tz = math.floor(spots[k].x/MASK_TILE), math.floor(spots[k].z/MASK_TILE)
			for dx = -1, 1 do
				for dz = -1, 1 do
					metalTiles[(tx + dx) .. "," .. (tz + dz)] = true
				end
			end
		end
	end
	local cx, cz = i % CREEP_NX, math.floor(i/CREEP_NX)
	local maxTX, maxTZ = Game.mapSizeX/MASK_TILE - 1, Game.mapSizeZ/MASK_TILE - 1
	for dx = 0, TILES_PER_CELL - 1 do
		for dz = 0, TILES_PER_CELL - 1 do
			local tx, tz = cx*TILES_PER_CELL + dx, cz*TILES_PER_CELL + dz
			if tx <= maxTX and tz <= maxTZ then
				local mask = 0
				if not creep then
					mask = metalTiles[tx .. "," .. tz] and 2 or 1
				end
				Spring.SetSquareBuildingMask(tx, tz, mask)
			end
		end
	end
end

-- cells whose centre lies between the old and the new radius change by +-1
local function ApplyCreepRadius(src, oldR, newR)
	if oldR == newR then
		return
	end
	local outer = math.max(oldR, newR)
	local cx0 = math.max(0, math.floor((src.x - outer)/creepCell))
	local cx1 = math.min(CREEP_NX - 1, math.floor((src.x + outer)/creepCell))
	local cz0 = math.max(0, math.floor((src.z - outer)/creepCell))
	local cz1 = math.min(CREEP_NZ - 1, math.floor((src.z + outer)/creepCell))
	local oldSq, newSq = oldR*oldR, newR*newR
	local counts = data.creepCount
	for cx = cx0, cx1 do
		local dx = (cx + 0.5)*creepCell - src.x
		for cz = cz0, cz1 do
			local dz = (cz + 0.5)*creepCell - src.z
			local d = dx*dx + dz*dz
			local wasIn, isIn = d <= oldSq, d <= newSq
			if wasIn ~= isIn then
				local i = cx + cz*CREEP_NX
				local c = (counts[i] or 0) + (isIn and 1 or -1)
				if c <= 0 then
					counts[i] = nil
					SetCellMask(i, false)
				else
					if c == 1 and isIn then
						SetCellMask(i, true)
					end
					counts[i] = c
				end
			end
		end
	end
end

local function AddCreepSource(burrowID)
	local x, _, z = spGetUnitPosition(burrowID)
	if not x then
		return
	end
	local maxR = (burrowID == data.motherNestID) and creepMaxRadius*motherNestCreepMult or creepMaxRadius
	local src = {x = math.floor(x), z = math.floor(z), r = 0, burrowID = burrowID, maxR = maxR}
	data.creepSources[#data.creepSources + 1] = src
	ApplyCreepRadius(src, 0, creepStartRadius)
	src.r = creepStartRadius
end

--------------------------------------------------------------------------------
-- Creep Growth "night": the creep is a set of grid cells (data.creepCount[i] = 1)

-- night?, seconds until the next switch. The first night comes after a full
-- day (or the grace period, if that is longer: Zero-K shortens the grace
-- period with more players), then night and day alternate.
local firstNight = math.max(gracePeriod, dayLength)
local function NightInfo(t)
	if not creepNightMode then
		return false, math.huge
	end
	if t < firstNight then
		return false, firstNight - t
	end
	local c = (t - firstNight) % (nightLength + dayLength)
	if c < nightLength then
		return true, nightLength - c
	end
	return false, nightLength + dayLength - c
end
GG.Chicken.NightInfo = NightInfo

-- the queen comes at the start of a night (not in the second half of one)
local function AlignToNight(t)
	local night, left = NightInfo(t)
	if night then
		if left >= nightLength*0.5 then
			return t
		end
		return t + left + dayLength + 1
	end
	return t + left + 1
end

local gridDirty = true

local function SetCorrupt(i, on)
	if on then
		if not data.creepCount[i] then
			data.creepCount[i] = 1
			SetCellMask(i, true)
			gridDirty = true
		end
	elseif data.creepCount[i] then
		data.creepCount[i] = nil
		SetCellMask(i, false)
		gridDirty = true
	end
end

local function CellCentre(i)
	return (i % CREEP_NX + 0.5)*creepCell, (math.floor(i/CREEP_NX) + 0.5)*creepCell
end

local function ForCellsInRadius(x, z, r, fn)
	local cx0 = math.max(0, math.floor((x - r)/creepCell))
	local cx1 = math.min(CREEP_NX - 1, math.floor((x + r)/creepCell))
	local cz0 = math.max(0, math.floor((z - r)/creepCell))
	local cz1 = math.min(CREEP_NZ - 1, math.floor((z + r)/creepCell))
	local r2 = r*r
	for cz = cz0, cz1 do
		local dz = (cz + 0.5)*creepCell - z
		for cx = cx0, cx1 do
			local dx = (cx + 0.5)*creepCell - x
			if dx*dx + dz*dz <= r2 then
				fn(cx + cz*CREEP_NX)
			end
		end
	end
end

local function Neighbours(i)
	local cx, cz = i % CREEP_NX, math.floor(i/CREEP_NX)
	local n = {}
	if cx > 0 then n[#n + 1] = i - 1 end
	if cx < CREEP_NX - 1 then n[#n + 1] = i + 1 end
	if cz > 0 then n[#n + 1] = i - CREEP_NX end
	if cz < CREEP_NZ - 1 then n[#n + 1] = i + CREEP_NX end
	return n
end

local function IsEdgeCell(i)
	local n = Neighbours(i)
	for k = 1, #n do
		if not data.creepCount[n[k]] then
			return true
		end
	end
	return false
end

-- living burrows: {x, z, reach}
local function BurrowReach()
	local list = {}
	for unitID in pairs(data.burrows) do
		local x, _, z = spGetUnitPosition(unitID)
		if x then
			local r = (unitID == data.motherNestID) and creepMaxRadius*motherNestCreepMult or creepMaxRadius
			if data.creepStalled then
				r = math.max(r, 2*creepMaxRadius) -- no free metal under the creep: reach further
			end
			list[#list + 1] = {x, z, r}
		end
	end
	return list
end

local function CorruptCore(unitID)
	local x, _, z = spGetUnitPosition(unitID)
	if x then
		ForCellsInRadius(x, z, creepStartRadius, function(i) SetCorrupt(i, true) end)
	end
end

local function SpreadCorruption(burrows)
	local p = math.min(1, creepGrowRate/creepCell)
	local new = {}
	-- sorted, so every client walks the cells in the same order
	local cells = {}
	for i in pairs(data.creepCount) do
		cells[#cells + 1] = i
	end
	table.sort(cells)
	for k = 1, #cells do
		local n = Neighbours(cells[k])
		for j = 1, #n do
			local c = n[j]
			if not data.creepCount[c] and not new[c] and random() < p then
				local x, z = CellCentre(c)
				for b = 1, #burrows do
					local dx, dz = x - burrows[b][1], z - burrows[b][2]
					if dx*dx + dz*dz <= burrows[b][3]*burrows[b][3] then
						new[c] = true
						break
					end
				end
			end
		end
	end
	local list = {}
	for c in pairs(new) do
		list[#list + 1] = c
	end
	table.sort(list)
	for k = 1, #list do
		SetCorrupt(list[k], true)
	end
end

-- by day ground units of the players clean creep edge cells around them,
-- except right next to living (or growing) burrows
local function CleanseCorruption()
	local protect = {}
	for _, set in ipairs({data.burrows, data.growingBurrows}) do
		for unitID in pairs(set) do
			local x, _, z = spGetUnitPosition(unitID)
			if x then
				protect[#protect + 1] = {x, z}
			end
		end
	end
	local protectR2 = (creepStartRadius + creepCell)^2
	local cleaned = {}
	for teamID in pairs(humanTeams) do
		local units = spGetTeamUnits(teamID)
		for u = 1, #units do
			local unitID = units[u]
			local ud = UnitDefs[spGetUnitDefID(unitID)]
			if ud and not ud.canFly then
				local x, _, z = spGetUnitPosition(unitID)
				if x and CreepAt(x, z) or (x and CreepAt(x + cleanseRadius, z)) or (x and CreepAt(x - cleanseRadius, z))
						or (x and CreepAt(x, z + cleanseRadius)) or (x and CreepAt(x, z - cleanseRadius)) then
					ForCellsInRadius(x, z, cleanseRadius, function(i)
						if data.creepCount[i] and not cleaned[i] and random() < cleanseChance and IsEdgeCell(i) then
							local cx, cz = CellCentre(i)
							for b = 1, #protect do
								local dx, dz = cx - protect[b][1], cz - protect[b][2]
								if dx*dx + dz*dz < protectR2 then
									return
								end
							end
							cleaned[i] = true
						end
					end)
				end
			end
		end
	end
	local list = {}
	for c in pairs(cleaned) do
		list[#list + 1] = c
	end
	table.sort(list)
	for k = 1, #list do
		SetCorrupt(list[k], false)
	end
end

-- run lengths of the grid row by row, starting with a run of clean cells
local function PublishGrid()
	if not gridDirty then
		return
	end
	gridDirty = false
	local runs = {}
	local cur, len = false, 0
	for i = 0, CREEP_NX*CREEP_NZ - 1 do
		local v = data.creepCount[i] ~= nil
		if v == cur then
			len = len + 1
		else
			runs[#runs + 1] = len
			cur, len = v, 1
		end
	end
	runs[#runs + 1] = len
	Spring.SetGameRulesParam("chicken_creep_grid", table.concat(runs, ","))
end

CreepCellCount = function()
	return SetCount(data.creepCount)
end

local function PublishCreep()
	local parts = {}
	if creepNightMode then
		for unitID in pairs(data.burrows) do
			local x, _, z = spGetUnitPosition(unitID)
			if x then
				parts[#parts + 1] = ("%d,%d,0,0"):format(x, z)
			end
		end
		Spring.SetGameRulesParam("chicken_creep", table.concat(parts, ";"))
		return
	end
	for i = 1, #data.creepSources do
		local src = data.creepSources[i]
		local srcMax = src.maxR or creepMaxRadius
		local cap = data.creepStalled and math.max(2*creepMaxRadius, srcMax) or srcMax
		local rate = src.burrowID and ((src.r < cap) and creepGrowRate or 0) or -creepRecedeRate
		parts[i] = ("%d,%d,%d,%g"):format(src.x, src.z, src.r, rate)
	end
	Spring.SetGameRulesParam("chicken_creep", table.concat(parts, ";"))
end

local function UpdateCreepSpeed(unitID, onCreep)
	if not GG.Attributes then
		return
	end
	if onCreep and not data.onCreep[unitID] then
		data.onCreep[unitID] = true
		GG.Attributes.AddEffect(unitID, "chicken_creep", {move = creepChickenSpeed})
	elseif data.onCreep[unitID] and not onCreep then
		data.onCreep[unitID] = nil
		GG.Attributes.RemoveEffect(unitID, "chicken_creep")
	end
end

-- Creep Growth "metal": burrows grow on the metal spots covered by creep
local creatingGrowingBurrow = false
local function GrowingBurrowCount()
	return SetCount(data.growingBurrows)
end

local function BurnSpot(x, z)
	if x then
		data.burnedSpots[#data.burnedSpots + 1] = {x = x, z = z, t = spGetGameSeconds() + burnedSpotTime}
	end
end

local function SpotTaken(x, z)
	local d2 = creepMetalSpotDist*creepMetalSpotDist
	local now = spGetGameSeconds()
	for i = #data.burnedSpots, 1, -1 do
		local b = data.burnedSpots[i]
		if b.t <= now then
			table.remove(data.burnedSpots, i)
		elseif (b.x - x)^2 + (b.z - z)^2 < d2 then
			return true
		end
	end
	for _, list in ipairs({data.burrows, data.growingBurrows}) do
		for unitID in pairs(list) do
			local bx, _, bz = spGetUnitPosition(unitID)
			if bx and (bx - x)^2 + (bz - z)^2 < d2 then
				return true
			end
		end
	end
	return false
end

local function StartGrowingBurrows()
	local spots = GG.metalSpots
	if not spots or data.victory or data.endgame or data.hiveFallen or Spring.IsGameOver() then
		return
	end
	if SetCount(data.burrows) + GrowingBurrowCount() >= maxBurrows then
		return
	end
	local mexDefID = UnitDefNames.staticmex and UnitDefNames.staticmex.id
	-- no free metal under the creep and nothing growing: the creep keeps
	-- spreading past its radius (up to twice) until it reaches some
	data.creepStalled = not next(data.growingBurrows)
	for i = 1, #spots do
		local x, z = spots[i].x, spots[i].z
		if CreepAt(x, z) and not SpotTaken(x, z) then
			local y = Spring.GetGroundHeight(x, z)
			-- TestBuildOrder fails on a spot with an extractor
			if (not mexDefID or Spring.TestBuildOrder(mexDefID, x, y, z, 1) == 2) and not (lava and y <= 0) then
				local free = true
				local near = spGetUnitsInCylinder(x, z, creepMetalPlayerDist)
				for j = 1, #near do
					if spGetUnitTeam(near[j]) ~= chickenTeamID then
						free = false
						break
					end
				end
				data.creepStalled = false
				if free then
					creatingGrowingBurrow = true
					local unitID = spCreateUnit(burrowName, x, y, z, "n", chickenTeamID, true)
					creatingGrowingBurrow = false
					if unitID then
						data.growingBurrows[unitID] = {x = x, z = z, progress = 0, blocked = 0}
						spSetUnitHealth(unitID, {build = 0.01})
						-- grows underground: not targeted, takes no damage (UnitPreDamaged);
						-- only player units standing next to it stop it
						Spring.SetUnitNeutral(unitID, true)
						Spring.SpawnCEG("dirt", x, y, z)
					end
					return -- one per second
				end
			end
		end
	end
end

local RegisterBurrow -- defined with the call-ins

local function UpdateGrowingBurrows()
	local step = 1/creepMetalBuildTime
	for unitID, g in pairs(data.growingBurrows) do
		if not Spring.ValidUnitID(unitID) or Spring.GetUnitIsDead(unitID) then
			data.growingBurrows[unitID] = nil
		elseif IsPlayerUnitNear(g.x, g.z, creepMetalPlayerDist) then
			-- your units stand on it: it stops growing, and after
			-- burrowBlockTime seconds it collapses and the spot burns
			g.blocked = (g.blocked or 0) + 1
			if g.blocked >= burrowBlockTime then
				data.growingBurrows[unitID] = nil
				data.despawning[unitID] = true
				BurnSpot(g.x, g.z)
				Spring.SpawnCEG("dirt", g.x, Spring.GetGroundHeight(g.x, g.z), g.z)
				Spring.DestroyUnit(unitID, false, true)
				echo("Chicken Defense: a growing burrow collapsed under your units")
			end
		else
			g.blocked = 0
			g.progress = math.min(1, g.progress + step)
			local _, maxHealth = Spring.GetUnitHealth(unitID)
			if g.progress >= 1 then
				data.growingBurrows[unitID] = nil
				Spring.SetUnitNeutral(unitID, false)
				spSetUnitHealth(unitID, {build = 1})
				if maxHealth then
					spSetUnitHealth(unitID, maxHealth)
				end
				RegisterBurrow(unitID)
				_G.chickenEventArgs = {type="burrowSpawn"}
				SendToUnsynced("ChickenEvent")
				_G.chickenEventArgs = nil
			else
				spSetUnitHealth(unitID, {build = g.progress})
			end
		end
	end
end

-- once a second
local function UpdateCreep()
	if creepNightMode then
		local night = NightInfo(spGetGameSeconds())
		local burrows = BurrowReach()
		for unitID in pairs(data.burrows) do
			CorruptCore(unitID)
		end
		if night then
			SpreadCorruption(burrows)
		else
			CleanseCorruption()
		end
		PublishGrid()
		PublishCreep()
		local units = spGetTeamUnits(chickenTeamID)
		for i = 1, #units do
			local unitID = units[i]
			local x, _, z = spGetUnitPosition(unitID)
			if x then
				UpdateCreepSpeed(unitID, CreepAt(x, z) and not data.queens[unitID])
			end
		end
		return
	end
	local sources = data.creepSources
	local keep = {}
	for i = 1, #sources do
		local src = sources[i]
		if src.burrowID and not data.burrows[src.burrowID] then
			src.burrowID = nil
		end
		local newR
		if src.burrowID then
			local srcMax = src.maxR or creepMaxRadius
			local cap = data.creepStalled and math.max(2*creepMaxRadius, srcMax) or srcMax
			newR = math.max(math.min(src.r, math.max(2*creepMaxRadius, srcMax)), math.min(cap, src.r + creepGrowRate))
		else
			newR = math.max(0, src.r - creepRecedeRate)
		end
		ApplyCreepRadius(src, src.r, newR)
		src.r = newR
		if newR > 0 or src.burrowID then
			keep[#keep + 1] = src
		end
	end
	data.creepSources = keep
	PublishCreep()
	-- chickens are faster on creep
	local units = spGetTeamUnits(chickenTeamID)
	for i = 1, #units do
		local unitID = units[i]
		local x, _, z = spGetUnitPosition(unitID)
		if x then
			UpdateCreepSpeed(unitID, CreepAt(x, z) and not data.queens[unitID])
		end
	end
end

-- testDefID: metal spots only accept extractors, so they are tested with one
local function IsGoodBurrowSpot(x, y, z, testDefID)
	if creepMode and not testDefID and CreepAt(x, z) then
		-- creep tiles block normal buildings; an extractor ignores the mask
		testDefID = UnitDefNames.staticmex and UnitDefNames.staticmex.id
	end
	if Spring.TestBuildOrder(testDefID or testBuilding, x, y, z, 1) ~= 2 then
		return false
	end
	if lava and y <= 0 then
		return false
	end
	-- the hive keeps more room around the players than vanilla placement
	local r = (zone and (zone.mode == "hive" or zone.mode == "creep")) and hiveMinPlayerDist or minBaseDistance
	local proximity = spGetUnitsInCylinder(x, z, r)
	for j = 1, #proximity do
		if spGetUnitTeam(proximity[j]) ~= chickenTeamID then
			return false
		end
	end
	return true
end

-- Spread burrows over the whole zone: out of a few good random spots take the
-- one furthest from the existing burrows.
local BURROW_SPREAD_CANDIDATES = 8
local function FindZoneBurrowSpot(z)
	local bestX, bestY, bestZ, bestScore
	local found = 0
	for tries = 1, maxTries do
		local x, zz = RandomPointInZone(z)
		if x then
			local y = Spring.GetGroundHeight(x, zz)
			if IsGoodBurrowSpot(x, y, zz) then
				local score = math.huge
				for burrowID in pairs(data.burrows) do
					local bx, _, bz = spGetUnitPosition(burrowID)
					if bx then
						local dx, dz = bx - x, bz - zz
						score = math.min(score, dx*dx + dz*dz)
					end
				end
				if (not bestScore) or score > bestScore then
					bestX, bestY, bestZ, bestScore = x, y, zz, score
				end
				found = found + 1
				if found >= BURROW_SPREAD_CANDIDATES then
					break
				end
			end
		end
	end
	return bestX, bestY, bestZ
end

local zoneFallbackWarned = false

-- Zone first, then a 1.5x wider zone, then nil (caller falls back to vanilla
-- placement). Covers zones in water/cliffs and players blocking the zone.
local function FindBurrowSpotNearZone(z)
	local x, y, zz = FindZoneBurrowSpot(z)
	if (not x) and (z.mode == "far" or z.mode == "hive" or z.mode == "creep") then
		x, y, zz = FindZoneBurrowSpot({mode = "far", x = z.x, z = z.z, r = z.r*1.5})
	end
	if x then
		zoneFallbackWarned = false
		return x, y, zz
	end
	-- Last resort: the free spot furthest from human start positions out of
	-- a random sample. Vanilla placement would put the burrow next to a base.
	local starts = GetHumanStartPositions()
	local bestScore = -1
	for tries = 1, maxTries do
		local cx = random(spawnSquare, Game.mapSizeX - spawnSquare)
		local cz = random(spawnSquare, Game.mapSizeZ - spawnSquare)
		local cy = Spring.GetGroundHeight(cx, cz)
		if IsGoodBurrowSpot(cx, cy, cz) then
			local score = math.huge
			for k = 1, #starts do
				local dx, dz = cx - starts[k][1], cz - starts[k][2]
				score = math.min(score, dx*dx + dz*dz)
			end
			if score > bestScore then
				bestScore, x, y, zz = score, cx, cy, cz
			end
		end
	end
	if not zoneFallbackWarned then
		zoneFallbackWarned = true
		echo("Chicken Defense: burrow zone is blocked (water, cliffs or units nearby), burrow placed elsewhere")
	end
	return x, y, zz -- nil if the whole map is blocked: vanilla placement
end

-- vanilla placement: 700-3500 elmos from player units
local function FindVanillaBurrowSpot()
	local x, y, z
	local tries = 0
	repeat
		x = random(spawnSquare, Game.mapSizeX - spawnSquare)
		z = random(spawnSquare, Game.mapSizeZ - spawnSquare)
		y = Spring.GetGroundHeight(x, z)
		tries = tries + 1
		local blocking = Spring.TestBuildOrder(testBuilding, x, y, z, 1)
		if (blocking == 2) then
			if (lava and Spring.GetGroundHeight(x,z) <= 0) then
				blocking = 1
			end
			
			local proximity = spGetUnitsInCylinder(x, z, minBaseDistance)
			local vicinity = spGetUnitsInCylinder(x, z, maxBaseDistance)
			local humanUnitsInVicinity = false
			local humanUnitsInProximity = false
			for j=1, #vicinity, 1 do
				if (spGetUnitTeam(vicinity[j]) ~= chickenTeamID) then
					humanUnitsInVicinity = true
					break
				end
			end
		
			for j=1, #proximity, 1 do
				if (spGetUnitTeam(proximity[j]) ~= chickenTeamID) then
					humanUnitsInProximity = true
					break
				end
			end
		
			if (humanUnitsInProximity or not humanUnitsInVicinity) then
				blocking = 1
			end
		end
	until (blocking == 2 or tries > maxTriesSmall)
	return x, y, z
end

local function BurrowPositions()
	local list = {}
	for burrowID in pairs(data.burrows) do
		local x, _, z = spGetUnitPosition(burrowID)
		if x then
			list[#list + 1] = {x, z, burrowID}
		end
	end
	return list
end

local function MinDistSq(x, z, list)
	local best = math.huge
	for i = 1, #list do
		local dx, dz = list[i][1] - x, list[i][2] - z
		local d = dx*dx + dz*dz
		if d < best then
			best = d
		end
	end
	return best
end

-- Hive: a new burrow 400-900 elmos from an existing one (fromID if given),
-- out of a few good spots the one furthest from the other burrows
local HIVE_CANDIDATES = 6
local function FindHiveSpot(fromID)
	local burrows = BurrowPositions()
	if not burrows[1] then
		return nil
	end
	local sources = {}
	local fx, fz
	if fromID then
		local x, _, z = spGetUnitPosition(fromID)
		fx, fz = x, z
	end
	if fx then
		sources[1] = {fx, fz}
	end
	for i = 1, 4 do
		sources[#sources + 1] = burrows[random(#burrows)]
	end
	for s = 1, #sources do
		local sx, sz = sources[s][1], sources[s][2]
		local bestX, bestY, bestZ, bestScore
		local found = 0
		for tries = 1, 40 do
			local angle = random()*2*math.pi
			local dist = random(hiveMinDist, hiveMaxDist)
			local x = math.floor(math.max(spawnSquare, math.min(Game.mapSizeX - spawnSquare, sx + dist*math.cos(angle))))
			local z = math.floor(math.max(spawnSquare, math.min(Game.mapSizeZ - spawnSquare, sz + dist*math.sin(angle))))
			local y = Spring.GetGroundHeight(x, z)
			if IsGoodBurrowSpot(x, y, z) then
				local score = MinDistSq(x, z, burrows)
				if (not bestScore) or score > bestScore then
					bestX, bestY, bestZ, bestScore = x, y, z, score
				end
				found = found + 1
				if found >= HIVE_CANDIDATES then
					break
				end
			end
		end
		if bestX then
			return bestX, bestY, bestZ
		end
	end
	return nil
end

local function InZone(z, x, zz, radiusMult)
	if not z then
		return true
	end
	if z.mode == "creep" then
		return CreepAt(x, zz)
	end
	if z.mode == "far" or z.mode == "hive" then
		local dx, dz = x - z.x, zz - z.z
		local r = z.r*(radiusMult or 1)
		return dx*dx + dz*dz <= r*r
	elseif z.mode == "rect" then
		return x >= z.x1 and x <= z.x2 and zz >= z.z1 and zz <= z.z2
	end
	return GG.CheckStartbox(z.boxID, x, zz, true) and true or false
end

-- Burrows on metal: a free metal spot (no player unit within minBaseDistance,
-- nothing built on it). Hive: the spot nearest to the hive (to fromID if
-- given) within hiveMetalReach, or nearest to the nest point while there is
-- no burrow. Other zones: inside the zone (Far side also 1.5x), the spot
-- furthest from the existing burrows. Returns noMetalMap = true when the map
-- has no discrete metal spots.
local testMex = UnitDefNames.staticmex and UnitDefNames.staticmex.id
local function FindMetalBurrowSpot(z, fromID)
	local spots = GG.metalSpots
	if not spots then
		return nil, nil, nil, true
	end
	local burrows = BurrowPositions()
	local fromPos
	if fromID then
		local fx, _, fz = spGetUnitPosition(fromID)
		if fx then
			fromPos = {{fx, fz}}
		end
	end
	local reachSq = hiveMetalReach*hiveMetalReach
	local bestX, bestY, bestZ, bestScore
	for i = 1, #spots do
		local x, zz = spots[i].x, spots[i].z
		local score
		if z and z.mode == "creep" then
			if next(data.creepSources) then
				if CreepAt(x, zz) then
					score = math.min(MinDistSq(x, zz, burrows), 1e12)
				end
			else
				local dx, dz = x - z.x, zz - z.z
				score = -(dx*dx + dz*dz)
			end
		elseif z and z.mode == "hive" then
			if burrows[1] then
				local d = MinDistSq(x, zz, burrows)
				if d <= reachSq then
					score = -MinDistSq(x, zz, fromPos or burrows)
				end
			else
				local dx, dz = x - z.x, zz - z.z
				score = -(dx*dx + dz*dz)
			end
		elseif InZone(z, x, zz) then
			score = math.min(MinDistSq(x, zz, burrows), 1e12) + 1e13
		elseif z and z.mode == "far" and InZone(z, x, zz, 1.5) then
			score = math.min(MinDistSq(x, zz, burrows), 1e12)
		end
		if score then
			score = score + random()	-- tie break
			if (not bestScore) or score > bestScore then
				local y = Spring.GetGroundHeight(x, zz)
				if IsGoodBurrowSpot(x, y, zz, testMex) then
					bestX, bestY, bestZ, bestScore = x, y, zz, score
				end
			end
		end
	end
	return bestX, bestY, bestZ
end

-- Creep: a free spot on creep at least creepBurrowSpacing from other burrows;
-- out of a few candidates the one furthest from the burrows, which is near the
-- edge of the field, so the hive spreads as the creep does.
local function FindCreepSpot()
	local sources = data.creepSources
	if not sources[1] then
		return nil
	end
	local burrows = BurrowPositions()
	local spacingSq = creepBurrowSpacing*creepBurrowSpacing
	local bestX, bestY, bestZ, bestScore
	local found = 0
	for tries = 1, 80 do
		local src = sources[random(#sources)]
		if src.r > 0 then
			local angle = random()*2*math.pi
			local dist = src.r*math.sqrt(random())
			local x = math.floor(math.max(spawnSquare, math.min(Game.mapSizeX - spawnSquare, src.x + dist*math.cos(angle))))
			local z = math.floor(math.max(spawnSquare, math.min(Game.mapSizeZ - spawnSquare, src.z + dist*math.sin(angle))))
			if CreepAt(x, z) then
				local score = MinDistSq(x, z, burrows)
				if score >= spacingSq then
					local y = Spring.GetGroundHeight(x, z)
					if IsGoodBurrowSpot(x, y, z) then
						if (not bestScore) or score > bestScore then
							bestX, bestY, bestZ, bestScore = x, y, z, score
						end
						found = found + 1
						if found >= 8 then
							break
						end
					end
				end
			end
		end
	end
	return bestX, bestY, bestZ
end

-- Where the next burrow goes. skip = true: no burrow now (no free metal spot).
local function FindNewBurrowSpot(fromID)
	local z = GetZone()
	if z and z.mode == "creep" and creepMetalMode and GG.metalSpots then
		-- Creep Growth "metal": burrows only grow on covered metal; the timer
		-- only seeds a nest while there is no hive (anything else, e.g. the
		-- respawn of a killed burrow, does not place a burrow)
		if next(data.burrows) or next(data.growingBurrows) then
			return nil, nil, nil, true
		end
		-- the seed goes on the free metal spot closest to the nest, so its
		-- creep has metal to spread to
		local bestX, bestY, bestZ, bestD
		local spots = GG.metalSpots
		for i = 1, #spots do
			local x, zz = spots[i].x, spots[i].z
			local d = (x - z.x)^2 + (zz - z.z)^2 + random()
			if (not bestD) or d < bestD then
				local y = Spring.GetGroundHeight(x, zz)
				if IsGoodBurrowSpot(x, y, zz, testMex) then
					bestX, bestY, bestZ, bestD = x, y, zz, d
				end
			end
		end
		if bestX then
			return bestX, bestY, bestZ
		end
	end
	if z and z.mode == "creep" then
		-- burrows only on creep; the first one (or after the creep is gone) at the nest
		local hasCreep = next(data.creepSources) ~= nil
		if burrowMetal then
			local x, y, zz, noMetalMap = FindMetalBurrowSpot(z, fromID)
			if x then
				return x, y, zz
			end
			if not noMetalMap then
				return nil, nil, nil, true
			end
		end
		if hasCreep then
			local x, y, zz = FindCreepSpot()
			if x then
				return x, y, zz
			end
			return nil, nil, nil, true -- wait for the creep to grow
		end
		local x, y, zz = FindBurrowSpotNearZone(z)
		if x then
			return x, y, zz
		end
		return FindVanillaBurrowSpot()
	end
	if burrowMetal then
		local x, y, zz, noMetalMap = FindMetalBurrowSpot(z, fromID)
		if x then
			return x, y, zz
		end
		if not noMetalMap then
			return nil, nil, nil, true
		end
	end
	if z and z.mode == "hive" and next(data.burrows) then
		local x, y, zz = FindHiveSpot(fromID)
		if x then
			return x, y, zz
		end
	end
	if z then
		local x, y, zz = FindBurrowSpotNearZone(z)
		if x then
			return x, y, zz
		end
	end
	return FindVanillaBurrowSpot()
end

local function SpawnBurrow(number, loc, burrowLevel, force)
	if data.victory or ((data.endgame or data.hiveFallen) and not force) then return end
	if Spring.IsGameOver() then return end

	local unitID
	for i=1, (number or 1) do
		local x, y, z, skip
		if loc then
			x, y, z = unpack(loc)
		else
			x, y, z, skip = FindNewBurrowSpot()
		end
		if skip or not x then
			return unitID
		end

		unitID = spCreateUnit(burrowName, x, y, z, "n", chickenTeamID)
		-- handled in UnitCreated()
	end
	return unitID
end
GG.Chicken.SpawnBurrow = SpawnBurrow

--------------------------------------------------------------------------------
-- Chicken Defense: burrow builders. A builder walks out of a random burrow to
-- the spot picked for the next burrow and morphs into it there. Kill it on the
-- way and the hive does not grow.

local function BuilderCount()
	return SetCount(data.builders)
end

local function SpawnBuilder()
	if data.victory or data.endgame or data.hiveFallen or Spring.IsGameOver() then
		return false
	end
	local burrows = SetToList(data.burrows)
	if not burrows[1] then
		return false
	end
	local fromID = burrows[random(#burrows)]
	local bx, by, bz = spGetUnitPosition(fromID)
	if not bx then
		return false
	end
	local tx, ty, tz, skip = FindNewBurrowSpot(fromID)
	if skip or not tx then
		return false
	end
	local unitID = spCreateUnit(builderName, bx + random(-60, 60), by, bz + random(-60, 60), "n", chickenTeamID)
	if not unitID then
		return false
	end
	local _, maxHealth = Spring.GetUnitHealth(unitID)
	if maxHealth then
		Spring.SetUnitMaxHealth(unitID, maxHealth*builderHealthMult)
		spSetUnitHealth(unitID, maxHealth*builderHealthMult)
	end
	Spring.SetUnitRulesParam(unitID, "chicken_builder", 1, {inlos = true})
	spGiveOrderToUnit(unitID, CMD.MOVE, {tx, ty, tz}, 0)
	data.builders[unitID] = {x = tx, y = ty, z = tz, deadline = spGetGameFrame() + builderTimeout*30}
	return true
end

local function UpdateBuilders(n)
	if not next(data.builders) then
		Spring.SetGameRulesParam("chicken_builders", 0)
		return
	end
	local done = {}
	for unitID, b in pairs(data.builders) do
		local x, y, z = spGetUnitPosition(unitID)
		if x and not data.endgame then
			local dx, dz = b.x - x, b.z - z
			local arrived = dx*dx + dz*dz < builderArriveDist*builderArriveDist
			if arrived or n >= b.deadline then
				local bx, by, bz
				if IsGoodBurrowSpot(b.x, b.y, b.z, burrowMetal and GG.metalSpots and testMex or nil) then
					bx, by, bz = b.x, b.y, b.z
				elseif (not burrowMetal) and IsGoodBurrowSpot(x, y, z) then
					bx, by, bz = x, y, z
				end
				if bx then
					done[#done + 1] = {unitID, bx, by, bz}
				else
					-- spot taken or players nearby: go somewhere else
					local tx, ty, tz, skip = FindNewBurrowSpot(unitID)
					if tx and not skip then
						b.x, b.y, b.z = tx, ty, tz
						spGiveOrderToUnit(unitID, CMD.MOVE, {tx, ty, tz}, 0)
					end
					b.deadline = n + builderTimeout*30
				end
			elseif not Spring.GetUnitCurrentCommand(unitID) then
				spGiveOrderToUnit(unitID, CMD.MOVE, {b.x, b.y, b.z}, 0)
			end
		end
	end
	for i = 1, #done do
		local unitID, x, y, z = done[i][1], done[i][2], done[i][3], done[i][4]
		data.builders[unitID] = nil
		Spring.DestroyUnit(unitID, false, true)
		Spring.SpawnCEG("dirt", x, y, z)
		SpawnBurrow(1, {x, y, z})
	end
	Spring.SetGameRulesParam("chicken_builders", BuilderCount())
end

-- spawns arbitrary unit(s) obeying min and max distance from human units
-- supports spawning in batches
local function SpawnUnit(unitName, number, minDist, maxDist, target)
	if data.victory then return end
	minDist = minDist or minBaseDistance
	maxDist = maxDist or maxBaseDistance

	local x, y, z
	local tries = 0
	local block = false
	
	repeat
		if not target then
			x = random(spawnSquare, Game.mapSizeX - spawnSquare)
			z = random(spawnSquare, Game.mapSizeZ - spawnSquare)
		else
			x = random(target[1] - maxDist, target[1] + maxDist)
			z = random(target[3] - maxDist, target[3] + maxDist)
		end
		y = Spring.GetGroundHeight(x, z)
		tries = tries + 1
		block = false
		
		local proximity = spGetUnitsInCylinder(x, z, minDist)
		local vicinity = spGetUnitsInCylinder(x, z, maxDist)
		local humanUnitsInVicinity = false
		local humanUnitsInProximity = false
		for i=1, #vicinity, 1 do
			if (spGetUnitTeam(vicinity[i]) ~= chickenTeamID) then
				humanUnitsInVicinity = true
				break
			end
		end
		
		for i=1, #proximity, 1 do
			if (spGetUnitTeam(proximity[i]) ~= chickenTeamID) then
				humanUnitsInProximity = true
				break
			end
		end
		
		if (humanUnitsInProximity or not humanUnitsInVicinity) then
			block = true
		end
	until (not spGetGroundBlocked(x, z) or (not block) or (tries > number + maxTries))
	
	for i=1, (number or 1) do
		local unitID = spCreateUnit(unitName, x + random(-spawnSquare, spawnSquare), y, z + random(-spawnSquare, spawnSquare), "n", chickenTeamID)
		if unitID then
			spGiveOrderToUnit(unitID, CMD.MOVE_STATE, CMD_MOVESTATE_ROAM, 0)
		end
	end
end

local function SetMorphFrame()
	data.morphFrame = spGetGameFrame() + random(queenMorphTime[1], queenMorphTime[2])
	--Spring.Echo("Morph frame set to: " .. data.morphFrame)
	Spring.Echo("Next morph in: " .. math.ceil((data.morphFrame - spGetGameFrame())/30) .. " seconds")
end

local QUEEN_TYPES = {"classic", "brood", "twins", "digger", "siege", "sky"}
local QUEEN_TYPE_NAMES = {
	classic = "Classic Queen",
	brood = "Brood Mother",
	twins = "Twin Queens",
	digger = "Burrowing Queen",
	siege = "Siege Queen",
	sky = "Sky Queen",
}

-- adaptive queen: picked against the weak spot of the players' army
local function AdaptiveQueenType()
	local static = data.armyStatic
	local mobile = data.armyAir + data.armyAA + data.armyGround
	if mobile < queenAdaptiveMobileMin then
		return "digger", "you have almost no mobile army"
	elseif static < queenAdaptiveStaticMin then
		return "siege", "your static defenses are thin"
	elseif data.armyAntiAir < queenAdaptiveAntiAirMin then
		return "sky", "you have almost no anti-air"
	elseif static > queenAdaptiveStaticBrood then
		return "brood", "you sit behind your turrets"
	end
	return "classic", "your army is balanced"
end

-- vanilla placement: a free spot away from human units
local function FindQueenSpot()
	local x, y, z
	local tries = 0
	repeat
		x = random(0, Game.mapSizeX)
		z = random(0, Game.mapSizeZ)
		y = Spring.GetGroundHeight(x, z)
		tries = tries + 1
		local blocking = Spring.TestBuildOrder(testBuildingQ, x, y, z, 1)
		if (blocking == 2) then
			local proximity = spGetUnitsInCylinder(x, z, minBaseDistance)
			for i=1, #proximity, 1 do
				if (spGetUnitTeam(proximity[i]) ~= chickenTeamID) then
					blocking = 1
					break
				end
			end
		end
	until (blocking == 2 or tries > maxTries)
	return x, y, z
end

-- next to a random human building
local function FindDiggerSpot()
	local buildings = {}
	for unitID in pairs(data.targets) do
		buildings[#buildings + 1] = unitID
	end
	table.sort(buildings)
	if not buildings[1] then
		return FindQueenSpot()
	end
	local fx, fy, fz
	for tries = 1, 60 do
		local bx, _, bz = spGetUnitPosition(buildings[random(#buildings)])
		if bx then
			local angle = random()*2*math.pi
			local dist = random(250, 550)
			local x = math.max(64, math.min(Game.mapSizeX - 64, bx + dist*math.cos(angle)))
			local z = math.max(64, math.min(Game.mapSizeZ - 64, bz + dist*math.sin(angle)))
			local y = Spring.GetGroundHeight(x, z)
			if y > -20 and Spring.TestBuildOrder(testBuildingQ, x, y, z, 1) == 2 then
				return x, y, z
			end
			if (not fx) and y > -20 then
				fx, fy, fz = x, y, z
			end
		end
	end
	if fx then
		return fx, fy, fz
	end
	return FindQueenSpot()
end

local function FindSiegeSpot()
	local zoneDef = GetZone()
	if zoneDef then
		local x, y, z = FindBurrowSpotNearZone(zoneDef)
		if x then
			return x, y, z
		end
	end
	return FindQueenSpot()
end

local function PlanQueen()
	local qt = queenType
	local reason
	if creepNightMode then
		-- the queen comes with a night, picked against your army
		data.queenTime = AlignToNight(data.queenTime)
		Spring.SetGameRulesParam("queenTime", data.queenTime)
		if qt == "random" then
			qt = "adaptive"
		end
	end
	if qt == "adaptive" then
		qt, reason = AdaptiveQueenType()
		echo(("Chicken Defense: adaptive queen %s (static %.0f%%, mobile %.0f%%, anti-air %.0f%%)"):format(qt,
			100*data.armyStatic, 100*(data.armyAir + data.armyAA + data.armyGround), 100*data.armyAntiAir))
	elseif not QUEEN_TYPE_NAMES[qt] then
		qt = QUEEN_TYPES[random(#QUEEN_TYPES)]
	end
	local x, y, z
	if qt == "digger" then
		x, y, z = nil, nil, nil -- chosen when she digs up, next to the base as it is then
	elseif qt == "siege" then
		x, y, z = FindSiegeSpot()
	else
		x, y, z = FindQueenSpot()
	end
	data.queenPlan = {type = qt, x = x, y = y, z = z}
	Spring.SetGameRulesParam("chicken_queen_type", QUEEN_TYPE_NAMES[qt])
	Spring.SetGameRulesParam("chicken_queen_frame", math.floor(data.queenTime*30))
	if x then
		Spring.SetGameRulesParam("chicken_queen_x", math.floor(x))
		Spring.SetGameRulesParam("chicken_queen_z", math.floor(z))
	end
	echo("Chicken Defense: the " .. QUEEN_TYPE_NAMES[qt] .. " is coming!" .. (reason and (" (" .. reason .. ")") or ""))
	_G.chickenEventArgs = {type = "queenWarn", QUEEN_TYPE_NAMES[qt], reason, math.max(0, math.floor(data.queenTime - spGetGameSeconds() + 0.5))}
	SendToUnsynced("ChickenEvent")
	_G.chickenEventArgs = nil
	return data.queenPlan
end

local function CreateQueen(unitName, x, y, z, healthMult)
	local unitID = spCreateUnit(unitName, x, y, z, "n", chickenTeamID)
	if unitID then
		data.queens[unitID] = true
		local _, maxHealth = Spring.GetUnitHealth(unitID)
		maxHealth = maxHealth*healthMult
		Spring.SetUnitMaxHealth(unitID, maxHealth)
		spSetUnitHealth(unitID, maxHealth)
	end
	return unitID
end

local function SpawnQueen()
	local plan = data.queenPlan or PlanQueen()
	local qt = plan.type
	local x, y, z = plan.x, plan.y, plan.z
	if qt == "digger" then
		x, y, z = FindDiggerSpot()
	end
	data.queenType = qt
	
	queenHealthMod = queenHealthMod * (0.5*(data.queenTime/baseQueenTime) + 0.5) * ((playerCount/2) + 0.5)
	-- Chicken Defense: at least queenArmyHP health per metal of combat value
	if queenArmyHP > 0 then
		local normalHealth = UnitDefNames[queenName].health*queenHealthMod
		local armyMult = math.max(1, math.min(data.armyValue*queenArmyHP/normalHealth, queenArmyHPMax))
		queenHealthMod = queenHealthMod*armyMult
	end
	queenHealthMod = queenHealthMod*(queenTypeHealth[qt] or 1)
	-- queenHealthMod stays applied on morphs (MorphQueen)
	
	echo("Chicken Defense: the " .. QUEEN_TYPE_NAMES[qt] .. " arrives")
	local queenID
	if qt == "twins" then
		local landID = CreateQueen(queenMorphName, x + 150, y, z, queenHealthMod)
		local flyID = CreateQueen(queenName, x - 150, y, z, queenHealthMod)
		queenID = landID or flyID
		data.morphFrame = -1
	elseif qt == "sky" then
		-- stays in the air
		data.morphFrame = -1
		queenID = CreateQueen(queenName, x, y, z, queenHealthMod)
	elseif qt == "classic" then
		SetMorphFrame()
		-- the classic queen starts in a random form
		if random() < 0.5 then
			data.morphed = true
			echo("Chicken Defense: the queen arrives on foot")
			queenID = CreateQueen(queenMorphName, x, y, z, queenHealthMod)
		else
			echo("Chicken Defense: the queen arrives flying")
			queenID = CreateQueen(queenName, x, y, z, queenHealthMod)
		end
	else
		-- brood, digger and siege start on foot
		data.morphed = true
		queenID = CreateQueen(queenMorphName, x, y, z, queenHealthMod)
		if qt == "siege" then
			data.morphFrame = -1
			if queenID then
				if GG.Attributes then
					GG.Attributes.AddEffect(queenID, "chicken_siege", {move = 0})
				end
				-- shield chickens guarding her
				for i = 1, 3*playerCount do
					local angle = random()*2*math.pi
					local sx = x + 180*math.cos(angle)
					local sz = z + 180*math.sin(angle)
					local shieldID = spCreateUnit("chicken_shield", sx, Spring.GetGroundHeight(sx, sz), sz, "n", chickenTeamID)
					if shieldID then
						spGiveOrderToUnit(shieldID, CMD.GUARD, queenID, 0)
					end
				end
			end
			data.siegeBurrowFrame = spGetGameFrame() + siegeBurrowInterval*30
		else
			SetMorphFrame()
		end
		if qt == "brood" then
			data.broodFrame = spGetGameFrame() + broodInterval*30
		elseif qt == "digger" and queenID then
			Spring.SpawnCEG("dirt", x, y, z)
			SpawnChicken(queenID, 8*playerCount, "chicken_digger")
		end
	end
	
	-- Creep Growth "night": an elite escort that counters your army
	if creepNightMode and queenID and queenEscortSquads > 0 then
		local c1, c2 = ChooseChicken(ThemeUnits(BestCounterTheme()), true, themeTechAhead)
		if not c1 then
			c1, c2 = ChooseChicken(chickenTypes, true)
		end
		if c1 then
			for _, name in ipairs({c1, c2}) do
				SpawnChicken(queenID, math.ceil(queenEscortSquads*playerCount*chickenTypes[name].squadSize), name, true)
			end
			echo("Chicken Defense: the queen brings an elite escort (" .. c1 .. ", " .. c2 .. ")")
		end
	end

	Spring.SetGameRulesParam("chicken_queen_frame", -1)
	return queenID
end

-- Chicken Defense: the queen enrages at queenEnrageAt health fractions:
-- an elite hatch around every queen, new burrows next to her, and the
-- classic forms change form at once.
local function QueenEnrage(n)
	data.queenPhase = data.queenPhase + 1
	echo("Chicken Defense: the queen is enraged!")
	local queenCount = 0
	for _ in pairs(data.queens) do
		queenCount = queenCount + 1
	end
	local count = math.max(6, math.min(150, math.ceil(data.lastWaveTotal*0.5/math.max(queenCount, 1))))
	for queenID in pairs(data.queens) do
		local chickenName = ChooseChicken(chickenTypes, true)
		if chickenName then
			SpawnChicken(queenID, count, chickenName, true)
		end
		local x, _, z = spGetUnitPosition(queenID)
		if x then
			for i = 1, 2 do
				local bx = math.max(64, math.min(Game.mapSizeX - 64, x + random(-400, 400)))
				local bz = math.max(64, math.min(Game.mapSizeZ - 64, z + random(-400, 400)))
				local by = Spring.GetGroundHeight(bx, bz)
				if by > -10 and SetCount(data.burrows) < maxBurrows then
					SpawnBurrow(1, {bx, by, bz}, nil, true)
				end
			end
		end
	end
	if data.morphFrame > n then
		data.morphFrame = n + 15
	end
	_G.chickenEventArgs = {type = "queenEnrage"}
	SendToUnsynced("ChickenEvent")
	_G.chickenEventArgs = nil
end

local function UpdateQueen(n)
	if not next(data.queens) then
		return
	end
	-- enrage
	if data.queenPhase < #queenEnrageAt then
		local health, maxHealth = 0, 0
		for queenID in pairs(data.queens) do
			local h, mh = Spring.GetUnitHealth(queenID)
			if h then
				health, maxHealth = health + h, maxHealth + mh
			end
		end
		if maxHealth > 0 and health/maxHealth < queenEnrageAt[data.queenPhase + 1] then
			QueenEnrage(n)
		end
	end
	-- Brood Mother hatches
	if data.queenType == "brood" and data.queenID and n >= data.broodFrame then
		data.broodFrame = n + broodInterval*30
		local chickenName = ChooseChicken(chickenTypes, true)
		if chickenName then
			local count = math.max(4, math.min(80, math.ceil(data.lastWaveTotal*broodInterval/chickenSpawnRate)))
			SpawnChicken(data.queenID, count, chickenName)
		end
	end
	-- Siege Queen raises burrows
	if data.queenType == "siege" and data.queenID and n >= data.siegeBurrowFrame then
		data.siegeBurrowFrame = n + siegeBurrowInterval*30
		local x, _, z = spGetUnitPosition(data.queenID)
		if x and SetCount(data.burrows) < maxBurrows then
			local bx = math.max(64, math.min(Game.mapSizeX - 64, x + random(-500, 500)))
			local bz = math.max(64, math.min(Game.mapSizeZ - 64, z + random(-500, 500)))
			local by = Spring.GetGroundHeight(bx, bz)
			if by > -10 then
				SpawnBurrow(1, {bx, by, bz}, nil, true)
			end
		end
	end
end

local function SpawnMiniQueen()
	local x, y, z
	local tries = 0
	 
	repeat
		x = random(0, Game.mapSizeX)
		z = random(0, Game.mapSizeZ)
		y = Spring.GetGroundHeight(x, z)
		tries = tries + 1
		local blocking = Spring.TestBuildOrder(testBuildingQ, x, y, z, 1)
		if (blocking == 2) then
			local proximity = spGetUnitsInCylinder(x, z, minBaseDistance)
			for i=1, #proximity, 1 do
				if (spGetUnitTeam(proximity[i]) ~= chickenTeamID) then
					blocking = 1
					break
				end
			end
		end
	until (blocking == 2 or tries > maxTries)
	local unitID = spCreateUnit(miniQueenName, x, y, z, "n", chickenTeamID)
	
	if unitID then
		local miniQueenTarget	= Spring.GetUnitNearestEnemy(unitID, 20000, false)
		local tloc
		if (miniQueenTarget) then tloc = ChooseTarget(miniQueenTarget) end
		if (tloc) then spGiveOrderToUnit(unitID, CMD_RAW_MOVE, tloc, 0) end
	end
end


local function ProcessSpecialPowers()
	if data.specialPowerCooldown > 0 then
		return
	end
	local selection
	local time = spGetGameSeconds()
	for i=#specialPowers, 1, -1 do
		--Spring.Echo(specialPowers[i].name)
		if (specialPowers[i].time < time) and ((specialPowers[i].obsolete or math.huge) > time) and (specialPowers[i].maxAggro > data.humanAggro) then
			selection = specialPowers[i]
			break
		end
	end
	if not selection then
		return
	end
	--Spring.Echo(selection.name .. " selected")
	local count = selection.count or (selection.burrowRatio and (selection.burrowRatio * SetCount(data.burrows))) or 1
	count = math.ceil(count)
	
	if selection.tieToBurrow then
		local burrowsOrdered = {}
		local burrowsOrderedCount = 0
		for id in pairs(data.burrows) do
			burrowsOrderedCount = burrowsOrderedCount + 1
			burrowsOrdered[burrowsOrderedCount] = id
		end
		if burrowsOrderedCount > 0 then
			local burrowID = burrowsOrdered[math.random(burrowsOrderedCount)]
			SpawnTurret(burrowID, selection.unit, count, true)
		end
	else
		local target = selection.targetHuman and ChooseTarget()
		SpawnUnit(selection.unit, count, selection.minDist, selection.maxDist, target)
	end
	data.specialPowerCooldown = selection.cooldown or 1
	Spring.Echo("Chickens unleashing plot: "..selection.name.."!!")
end


local function Wave()
	local t = spGetGameSeconds()
	Spring.SetGameRulesParam("chicken_next_frame", -1)
	
	if data.victory or Spring.IsGameOver() then
		return
	end
	
	if data.endgame and pvp then
		data.endMiniQueenNum = data.endMiniQueenNum + 1
		if data.endMiniQueenNum == endMiniQueenWaves then
			for i=1,playerCount do SpawnMiniQueen() end
			data.endMiniQueenNum = 0
		end
	end
	data.specialPowerCooldown = data.specialPowerCooldown - 1
	ProcessSpecialPowers()
	
	data.waveNumber = data.waveNumber + 1
	data.humanAggroPerWave[data.waveNumber] = data.humanAggro
	local elite = IsEliteWave(data.waveNumber) or (creepNightMode and data.nightTheme == "bloodmoon")
	Spring.SetGameRulesParam("chicken_wave_number", data.waveNumber)
	
	local burrowCount = SetCount(data.burrows)
	--echo("Wave bonus delta this round: "..data.humanAggroDelta)
	--echo("Wave bonus this round: "..humanAggro)
	--reduce all chicken appearance times
	local techDecel = 0
	if data.humanAggro > 0 then
		techDecel = data.humanAggro * humanAggroTechTimeRegress
	else
		techDecel = data.humanAggro * humanAggroTechTimeProgress
	end
	data.totalTechAccel = data.totalTechAccel - techDecel + techAccelPerPlayer*(playerCount-1)
	Spring.SetGameRulesParam("techAccel", data.totalTechAccel)
	
	--[[
	for chickenName, c in pairs(chickenTypes) do
		c.time = c.time + techDecel
		if c.obsolete then c.obsolete = c.obsolete + techDecel end
	end
	for chickenName, c in pairs(supporters) do
		c.time = c.time + techDecel
		if c.obsolete then c.obsolete = c.obsolete + techDecel end
	end
	]]--
	--echo(burrowCount .. " burrows have reduced tech time by " .. math.ceil(timeReduction) .. " seconds")
	--echo("Lifetime tech time reduction: " .. math.ceil(data.totalTechAccel) .. " seconds")
	
	local chicken1Name, chicken2Name
	if data.nextWave then
		-- Chicken Defense: use the composition announced by the wave preview
		chicken1Name, chicken2Name = data.nextWave[1], data.nextWave[2]
		data.nextWave = nil
	else
		chicken1Name, chicken2Name = ChooseWaveChickens()
	end
	local turret = ChooseChicken(defenders)
	local support = ChooseChicken(supporters, true)
	local squadNumber = (t*timeSpawnBonus+waveSizeMult) * (baseWaveSize + math.min(math.max(data.humanAggro*humanAggroWaveFactor, 0), humanAggroWaveMax)	+ burrowCount*burrowWaveSize) / math.max(burrowCount, 1)
	if (t < rampUpTime) then
		local oldNumber = squadNumber
		squadNumber = squadNumber * t/rampUpTime
		Spring.Echo("Ramping up", oldNumber, squadNumber, t, rampUpTime)
	end
	
	squadNumber = squadNumber * waveIntervalMult -- Chicken Defense: fewer, bigger waves
	if creepNightMode and data.nightTheme and nightThemeDefs[data.nightTheme] then
		squadNumber = squadNumber * (nightThemeDefs[data.nightTheme].sizeMult or 1)
	end
	if creepNightMode then
		-- Creep Growth "night": the bigger the creep, the bigger the waves
		local cells = CreepCellCount()
		squadNumber = squadNumber * (1 + math.max(0, cells - creepWaveCells)/creepWaveCells)
	end
	if burrowMetal then
		squadNumber = squadNumber * metalBurrowWaveMult -- fewer burrows, each one stronger
	end
	--if data.queenID then squadNumber = squadNumber/2 end
	local chicken1Number = math.ceil(waveRatio * squadNumber * chickenTypes[chicken1Name].squadSize)
	local chicken2Number = math.floor((1-waveRatio) * squadNumber * chickenTypes[chicken2Name].squadSize)

	-- Chicken Defense: army scaling. The wave costs at least armyScale % of the
	-- players' combat value; past armyMaxPerWave chickens the rest buys health.
	local armyHealthMult = 1
	-- every burrow spawns the wave once, every queen queenSpawnMult times
	local spawners = burrowCount
	if data.queenID then
		for _ in pairs(data.queens) do spawners = spawners + queenSpawnMult end
	end
	if armyScale > 0 and spawners > 0 then
		-- the engine reports 0 cost for chickens, so use the unit files' costs
		local cost1 = chickenMetalCost[chicken1Name] or 100
		local cost2 = chickenMetalCost[chicken2Name] or 100
		local baseCount = (chicken1Number + chicken2Number)*spawners
		local baseValue = (chicken1Number*cost1 + chicken2Number*cost2)*spawners
		local target = data.armyValue*armyScale/100
		if baseValue > 0 and target > baseValue then
			local factor = target/baseValue
			local countFactor = factor
			if baseCount*countFactor > armyMaxPerWave then
				countFactor = math.max(1, armyMaxPerWave/math.max(baseCount, 1))
			end
			armyHealthMult = math.min(factor/countFactor, armyMaxHealthMult)
			chicken1Number = math.ceil(chicken1Number*countFactor)
			chicken2Number = math.floor(chicken2Number*countFactor + 0.5)
			echo(("Chicken Defense: army scaling wave %d: x%.1f count, x%.1f health (budget %d metal)"):format(data.waveNumber, countFactor, armyHealthMult, target))
		end
	end
	data.lastWaveTotal = (chicken1Number + chicken2Number)*math.max(burrowCount, 1)

	if (data.queenID) then
		for queenID in pairs(data.queens) do
			SpawnChicken(queenID, chicken1Number*queenSpawnMult, chicken1Name, elite, armyHealthMult)
			SpawnChicken(queenID, chicken2Number*queenSpawnMult, chicken2Name, elite, armyHealthMult)
		end
	end

	-- some code for defenses
	local defensePoolDelta = data.humanAggro * humanAggroDefenseFactor
	if turret then
		defensePoolDelta = defensePoolDelta + defensePerWave	-- don't add defensePerWave for the waves where no turrets can be spawned anyway
	end
	if defensePoolDelta < 0 then defensePoolDelta = 0 end
	data.defensePool = data.defensePool + defensePoolDelta
	data.defenseQuota = data.defensePool/burrowCount
	
	local spawnDef = false
	local cost = (defenders[turret] and defenders[turret].cost) or 1
	if turret and cost < data.defenseQuota then
		spawnDef = true
		--Spring.Echo("Defense pool/quota: " .. data.defensePool .. " / " .. data.defenseQuota)
	end
	
 
	
	for burrowID in pairs(data.burrows) do
		local mult = (burrowID == data.motherNestID) and motherNestWaveMult or 1
		SpawnChicken(burrowID, chicken1Number*mult, chicken1Name, elite, armyHealthMult)
		SpawnChicken(burrowID, chicken2Number*mult, chicken2Name, elite, armyHealthMult)
		
		if spawnDef and not data.endgame then SpawnTurret(burrowID, turret) end
		SpawnSupport(burrowID, support)
	end
	data.humanAggro = data.humanAggro - humanAggroDecay
	if data.humanAggro > humanAggroMax then
		data.humanAggro = humanAggroMax
	elseif data.humanAggro < humanAggroMin then
		data.humanAggro = humanAggroMin
	end
	
	data.humanAggroDelta = 0
	Spring.SetGameRulesParam("humanAggro", data.humanAggro)
	if elite then
		echo("Chicken Defense: elite wave " .. data.waveNumber .. "!")
	end
	return chicken1Name, chicken2Name, chicken1Number, chicken2Number, elite
end

local function MorphQueen()
	-- store values to be copied
	local tempID = data.queenID
	local x, y, z = spGetUnitPosition(tempID)
	if not (x and y and z) then	-- invalid position somehow, try again in a bit
		data.morphFrame = data.morphFrame + 60
		return
	end
	
	local oldHealth,oldMaxHealth,paralyzeDamage,captureProgress,buildProgress = Spring.GetUnitHealth(tempID)
	local xp = Spring.GetUnitExperience(tempID)
	local heading = Spring.GetUnitHeading(tempID)
	local cmdQueue = spGetUnitCommands(tempID, -1)
	local queenOwner = spGetUnitTeam(tempID)
	
	if Spring.GetUnitIsStunned(tempID) or (Spring.GetUnitRulesParam(tempID, "disarmed") == 1) then	-- postpone morph
		data.morphFrame = data.morphFrame + 60
		return
	end
	
	-- perform switcheroo
	data.queenID = nil
	data.queens[tempID] = nil
	Spring.DestroyUnit(tempID, false, true, tempID, true)
	if data.morphed == true then
		data.queenID = spCreateUnit(queenName, x, y, z, "n", queenOwner)
	else
		data.queenID = spCreateUnit(queenMorphName, x, y, z, "n", queenOwner)
	end
	if data.queenID then
		data.queens[data.queenID] = true
	end

	if not data.queenID then
		Spring.Echo("LUA_ERRRUN chicken queen was not recreated correctly, chicken team unit count / total unit count / maxunits ", Spring.GetTeamUnitCount(queenOwner), #Spring.GetAllUnits(), Spring.GetModOptions().maxunits or 10000)
		return
	end

	data.morphed = not data.morphed
	SetMorphFrame()
	
	-- copy values
	-- position
	Spring.MoveCtrl.Enable(data.queenID)
	--Spring.MoveCtrl.SetPosition(data.queenID, x, y, z)	--needed to reset y-axis position
	--Spring.SpawnCEG("dirt", x, y, z)	--helps mask the transition
	Spring.MoveCtrl.SetHeading(data.queenID, heading)
	Spring.MoveCtrl.Disable(data.queenID)
	local env = Spring.UnitScript.GetScriptEnv(data.queenID)
	Spring.UnitScript.CallAsUnit(data.queenID, env.MorphFunc)
	--health handling
	local _,newMaxHealth				 = Spring.GetUnitHealth(data.queenID)
	newMaxHealth = newMaxHealth * queenHealthMod
	local newHealth = (oldHealth / oldMaxHealth) * newMaxHealth
	-- if newHealth >= 1 then newHealth = 1 end
	Spring.SetUnitMaxHealth(data.queenID, newMaxHealth)
	spSetUnitHealth(data.queenID, {health = newHealth, capture = captureProgress, paralyze = paralyzeDamage, build = buildProgress, })
	-- orders, XP
	Spring.SetUnitExperience(data.queenID, xp)
	if (cmdQueue and cmdQueue[1]) then		--copy order queue
		for i=1,#cmdQueue do
			spGiveOrderToUnit(data.queenID, cmdQueue[i].id, cmdQueue[i].params, cmdQueue[i].options.coded)
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--
-- Call-ins
--

RegisterBurrow = function(unitID)
	if motherNest and not data.burrowsEver then
		data.motherNestID = unitID
		local _, maxHealth = Spring.GetUnitHealth(unitID)
		if maxHealth then
			Spring.SetUnitMaxHealth(unitID, maxHealth*motherNestHealthMult)
			spSetUnitHealth(unitID, maxHealth*motherNestHealthMult)
		end
		Spring.SetUnitRulesParam(unitID, "chicken_mothernest", 1, {inlos = true})
		Spring.SetGameRulesParam("chicken_mothernest", unitID)
		echo("Chicken Defense: the Mother Nest has appeared")
	end
	data.burrows[unitID] = {targetID = unitID, targetDistance = 100000}
	UpdateBurrowTarget(unitID, nil)
	data.burrowsEver = true
	if creepNightMode then
		CorruptCore(unitID)
	elseif creepMode then
		AddCreepSource(unitID)
	end
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	local name = UnitDefs[unitDefID].name
	if ( chickenTeamID == unitTeam ) then
		if name == burrowName then
			if burrowMetal then
				local _, maxHealth = Spring.GetUnitHealth(unitID)
				if maxHealth then
					Spring.SetUnitMaxHealth(unitID, maxHealth*metalBurrowHealthMult)
					spSetUnitHealth(unitID, maxHealth*metalBurrowHealthMult)
				end
			end
			-- a growing burrow (nanoframe) becomes a burrow when it is done
			if not creatingGrowingBurrow then
				RegisterBurrow(unitID)
			end
		end
		local n = Spring.GetGameRulesParam(name.."Count") or 0
		Spring.SetGameRulesParam(name.."Count", n+1)
	end
	if (alwaysVisible and unitTeam == chickenTeamID) then
		Spring.SetUnitAlwaysVisible(unitID, true)
	end
	if (eggs) then
		DisableBuildButtons(unitID, mexes)
	end
end

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	--burrow targetting
	local name = UnitDefs[unitDefID].name
	if (humanTeams[unitTeam]) and UnitDefs[unitDefID].isImmobile and (not noTarget.name) then
		--echo("Building ID "..unitID .." added to target array")
		local x, y, z = spGetUnitPosition(unitID)
		data.targets[unitID] = unitTeam
		--distance check for existing burrows goes here
		for burrow, burrowdata in pairs(data.burrows) do
			UpdateBurrowTarget(burrow, unitID)
		end
	end
end

function gadget:GameStart()
	if pvp then Spring.Echo("Chicken: PvP mode initialized") end
	--data.waveSchedule[gracePeriod*30] = true	-- schedule first wave
	data.waveSchedule = gracePeriod * 30
	Spring.SetGameRulesParam("chicken_wave_frame", data.waveSchedule)
	Spring.SetGameRulesParam("chicken_elite_every", eliteEvery)
end

--------------------------------------------------------------------------------
-- Creep Growth "night": packs crawling out of the creep, dawn

local function NightPack()
	if data.victory or data.endgame or Spring.IsGameOver() then
		return
	end
	local total = CreepCellCount()
	local count = math.min(nightSpawnMax, math.floor(total/nightSpawnCellsPerChicken))
	if count < 1 then
		return
	end
	local edge = {}
	local cells = {}
	for i in pairs(data.creepCount) do
		cells[#cells + 1] = i
	end
	table.sort(cells)
	for k = 1, #cells do
		if IsEdgeCell(cells[k]) then
			edge[#edge + 1] = cells[k]
		end
	end
	if not edge[1] then
		return
	end
	local name = (data.nextWave and data.nextWave[1]) or ChooseWaveChickens()
	if not name then
		return
	end
	local groups = math.min(4, count)
	local now = spGetGameSeconds()
	for g = 1, groups do
		local x, z = CellCentre(edge[random(#edge)])
		for c = 1, math.floor(count/groups) do
			local sx = x + random(-48, 48)
			local sz = z + random(-48, 48)
			local unitID = spCreateUnit(name, sx, Spring.GetGroundHeight(sx, sz), sz, "n", chickenTeamID)
			if unitID then
				spGiveOrderToUnit(unitID, CMD.MOVE_STATE, CMD_MOVESTATE_ROAM, 0)
				if data.targetCache then
					spGiveOrderToUnit(unitID, CMD_FIGHT, data.targetCache, 0)
				end
				data.chickenBirths[unitID] = now
			end
		end
	end
end

-- at dawn the chickens on the creep go back into it (not elites, queens,
-- burrows, turrets or builders)
local function Dawn()
	local units = spGetTeamUnits(chickenTeamID)
	local gone = 0
	for i = 1, #units do
		local unitID = units[i]
		local name = UnitDefs[spGetUnitDefID(unitID)].name
		if chickenTypes[name] and not data.queens[unitID] and not data.builders[unitID]
				and Spring.GetUnitRulesParam(unitID, "chicken_elite") ~= 1 then
			local x, _, z = spGetUnitPosition(unitID)
			if x and CreepAt(x, z) then
				data.despawning[unitID] = true
				Spring.DestroyUnit(unitID, false, true)
				gone = gone + 1
			end
		end
	end
	echo("Chicken Defense: dawn. " .. gone .. " chickens went back into the creep")
end

local THEME_KEYS = {"siege", "air", "swarm"}

-- picked by day (so the panel can announce it), weighted by your army
local function PickNightTheme(nightIndex)
	if not nightThemes then
		return nil
	end
	if bloodMoonEvery > 0 and nightIndex % bloodMoonEvery == 0 then
		return "bloodmoon"
	end
	local w = {
		siege = 0.1 + data.armyStatic,
		air = 0.1 + math.max(0, 0.4 - data.armyAntiAir),
		swarm = 0.1 + math.max(0, 0.6 - data.armyStatic),
	}
	if data.lastTheme and w[data.lastTheme] then
		w[data.lastTheme] = w[data.lastTheme]*0.3
	end
	local sum, list = 0, {}
	for _, k in ipairs(THEME_KEYS) do
		if ChooseChicken(ThemeUnits(k), true, themeTechAhead) then
			sum = sum + w[k]
			list[#list + 1] = k
		end
	end
	if sum <= 0 then
		return nil
	end
	local r = random()*sum
	for _, k in ipairs(list) do
		r = r - w[k]
		if r <= 0 then
			return k
		end
	end
	return list[#list]
end

local function SetNightTheme(theme)
	data.nightTheme = theme
	if theme then
		data.lastTheme = theme
	end
	local def = theme and nightThemeDefs[theme]
	Spring.SetGameRulesParam("chicken_night_theme", theme or "")
	Spring.SetGameRulesParam("chicken_night_theme_name", def and def.name or "")
	Spring.SetGameRulesParam("chicken_night_theme_desc", def and def.desc or "")
end

local function UpdateDayNight(t)
	local night, left = NightInfo(t)
	Spring.SetGameRulesParam("chicken_night", night and 1 or 0)
	Spring.SetGameRulesParam("chicken_daynight_switch", t + left)
	if not data.themeInit then
		data.themeInit = true
		SetNightTheme(PickNightTheme(1))
	end
	if night and not data.wasNight then
		data.nightCount = data.nightCount + 1
		-- the queen's night is a Blood Moon
		if nightThemes and data.queenPlan and not data.endgame then
			SetNightTheme("bloodmoon")
		end
		local def = data.nightTheme and nightThemeDefs[data.nightTheme]
		echo("Chicken Defense: night falls" .. (def and (": " .. def.name) or ""))
		if def then
			_G.chickenEventArgs = {type = "nightTheme", def.name, def.desc}
			SendToUnsynced("ChickenEvent")
			_G.chickenEventArgs = nil
		end
		data.nextNightPack = t + nightSpawnInterval
	elseif data.wasNight and not night then
		Dawn()
		SetNightTheme(PickNightTheme(data.nightCount + 1))
		local def = data.nightTheme and nightThemeDefs[data.nightTheme]
		-- roll the first wave of the coming night now, so the panel shows it
		-- all day and you can prepare
		if not data.victory then
			data.waveSchedule = math.max(data.waveSchedule, math.ceil((t + left)*30) + 1)
			Spring.SetGameRulesParam("chicken_wave_frame", data.waveSchedule)
			local c1, c2 = ChooseWaveChickens()
			if c1 then
				data.nextWave = {c1, c2}
				Spring.SetGameRulesParam("chicken_next_1", c1)
				Spring.SetGameRulesParam("chicken_next_2", c2)
				Spring.SetGameRulesParam("chicken_next_elite", (IsEliteWave(data.waveNumber + 1) or data.nightTheme == "bloodmoon") and 1 or 0)
				Spring.SetGameRulesParam("chicken_next_frame", data.waveSchedule)
			end
		end
		echo("Chicken Defense: the coming night: " .. (def and def.name or "plain") .. (data.nextWave and (" (" .. data.nextWave[1] .. ", " .. data.nextWave[2] .. ")") or ""))
	end
	data.wasNight = night
	if night and t >= data.nextNightPack then
		data.nextNightPack = t + nightSpawnInterval
		NightPack()
	end
end

function gadget:GameFrame(n)
	-- Chicken Defense: Creep Growth "night": waves wait for the night
	if creepNightMode and n > data.waveSchedule and not data.victory then
		local night, left = NightInfo(n/30)
		if not night then
			data.waveSchedule = n + math.ceil(left*30) + 1
			Spring.SetGameRulesParam("chicken_wave_frame", data.waveSchedule)
			if data.nextWave then
				Spring.SetGameRulesParam("chicken_next_frame", data.waveSchedule)
			end
		end
	end
	--if ((n+19 - gracePeriod*30) % (30 * chickenSpawnRate) < 0.1) and (n - gracePeriod*30 > 0) then
	--if data.waveSchedule[n] then
	-- Chicken Defense: pre-roll the next wave and announce it
	if wavePreviewTime > 0 and (not data.nextWave) and (not data.victory) and (not Spring.IsGameOver()) and n > data.waveSchedule - wavePreviewTime*30 and n <= data.waveSchedule then
		local c1, c2 = ChooseWaveChickens()
		if c1 then
			data.nextWave = {c1, c2}
			Spring.SetGameRulesParam("chicken_next_1", c1)
			Spring.SetGameRulesParam("chicken_next_2", c2)
			Spring.SetGameRulesParam("chicken_next_elite", (IsEliteWave(data.waveNumber + 1) or (creepNightMode and data.nightTheme == "bloodmoon")) and 1 or 0)
			Spring.SetGameRulesParam("chicken_next_frame", data.waveSchedule)
		end
	end

	if n > data.waveSchedule then
		--data.waveSchedule[n + (30 * chickenSpawnRate)] = true
		data.waveSchedule = n + (30 * chickenSpawnRate)
		Spring.SetGameRulesParam("chicken_wave_frame", data.victory and -1 or data.waveSchedule)
		--Spring.Echo(data.waveSchedule)
		local args = {Wave()}
		if (args[1]) then
			_G.chickenEventArgs = {type="wave", unpack(args)}
			SendToUnsynced("ChickenEvent")
			_G.chickenEventArgs = nil
		end
	--data.waveSchedule[n] = nil	-- just to be sure
	end

	if ((n+17) % 30 < 0.1) then
		UpdateUnitCount()
		local burrowCount = SetCount(data.burrows)
		
		local t = spGetGameSeconds()

		-- Chicken Defense: queen trigger "hive"/"either": the hive is gone
		local hiveGone
		if motherNest then
			hiveGone = data.motherNestDead
		else
			hiveGone = data.burrowsEver and burrowCount == 0 and not next(data.builders) and not next(data.growingBurrows)
		end
		if queenTrigger ~= "time" and hiveGone
				and (not data.hiveFallen) and (not data.endgame) and (not endlessMode) and (not pvp) and t >= queenMinTime then
			data.hiveFallen = true
			if not data.queenPlan then
				data.queenTime = t + queenWarnTime
				Spring.SetGameRulesParam("queenTime", data.queenTime)
			end
			echo("Chicken Defense: the hive has fallen. The queen comes for revenge!")
			if not data.queenPlan then
				PlanQueen()
			end
		end

		local timeSinceLastSpawn = t - data.timeOfLastSpawn
		local burrowSpawnTime = burrowSpawnRate*0.25*(burrowCount+1)*burrowRateMult*(burrowMetal and metalBurrowSpawnMult or 1)
		local builderCount = burrowBuilders and BuilderCount() or 0
		-- Creep Growth "metal": the timer only seeds a nest while there is no hive
		local timerOff = creepMetalMode and (burrowCount > 0 or next(data.growingBurrows) ~= nil)
		
		if (not timerOff) and (burrowSpawnTime < timeSinceLastSpawn and burrowCount + builderCount < maxBurrows) then
			-- with builders, burrows only appear by themselves while there is none
			-- (the first nest, or after the hive was wiped out)
			if burrowBuilders and (burrowCount > 0 or builderCount > 0) then
				SpawnBuilder()
			else
				SpawnBurrow()
			end
			data.timeOfLastSpawn = t
			_G.chickenEventArgs = {type="burrowSpawn"}
			SendToUnsynced("ChickenEvent")
			_G.chickenEventArgs = nil
		end
		if burrowBuilders then
			UpdateBuilders(n)
		end
		if creepMode then
			UpdateCreep()
			if creepMetalMode and not (creepNightMode and not NightInfo(t)) then
				UpdateGrowingBurrows()
				StartGrowingBurrows()
			end
			if creepNightMode then
				UpdateDayNight(t)
			end
		end
	
		UpdateArmyValue()
		
		-- Creep Growth "night": the queen comes with a night
		if creepNightMode and (not data.queenPlan) and (not data.endgame) then
			local q = AlignToNight(data.queenTime)
			if q ~= data.queenTime then
				data.queenTime = q
				Spring.SetGameRulesParam("queenTime", q)
			end
		end

		-- Chicken Defense: announce the queen type queenWarnTime before she comes
		if (not data.queenPlan) and (not data.endgame) and (not endlessMode) and (not pvp) and queenTrigger ~= "hive" and (t >= data.queenTime - queenWarnTime) then
			PlanQueen()
		end
		
		if (t >= data.queenTime) and (not endlessMode) and (queenTrigger ~= "hive" or data.hiveFallen or pvp) then
			if (not data.endgame) then
				_G.chickenEventArgs = {type="queen", data.queenPlan and QUEEN_TYPE_NAMES[data.queenPlan.type]}
				SendToUnsynced("ChickenEvent")
				_G.chickenEventArgs = nil
				if not pvp then
					local queenID = SpawnQueen()
					if queenID then
						data.queenID = queenID
					end
				else
					--chickenSpawnRate = chickenSpawnRate/2
					for i=1,playerCount do
						SpawnMiniQueen()
					end
				end
				data.endgame = true
			end
		end
		
		if data.miniQueenNum <= #miniQueenTime and (t >= (miniQueenTime[data.miniQueenNum]*data.queenTime)) then
			_G.chickenEventArgs = {type="miniQueen"}
			SendToUnsynced("ChickenEvent")
			_G.chickenEventArgs = nil
			for i=1,playerCount do
				SpawnMiniQueen()
			end
			data.miniQueenNum = data.miniQueenNum + 1
		end
		
		UpdateQueen(n)
	end
	
	if ((n+29) % 90) < 0.1 then
		KillOldChicken()
		DecayEggs()
	
		data.targetCache = ChooseTarget()

		if (data.targetCache) then
			local chickens = spGetTeamUnits(chickenTeamID)
			for i=1,#chickens do
				local unitID = chickens[i]
				if not Spring.GetUnitCurrentCommand(unitID) and not data.builders[unitID] then
					--AttackNearestEnemy(unitID)
					if (difficulty > 1) and (unitID == data.queenID) then
						spGiveOrderToUnit(unitID, CMD_RAW_MOVE, data.targetCache, CMD.OPT_SHIFT)
					else
						spGiveOrderToUnit(unitID, CMD_FIGHT, data.targetCache, CMD.OPT_SHIFT)
					end
				end
			end
		end
		-- FIXME: don't make chickens lose if they won
		--if (not data.victory) and Spring.IsGameOver() then
		--	KillAllComputerUnits()
		--end
	end
	
	--morphs queen
	if n == data.morphFrame then
		--Spring.Echo("Morphing queen")
		MorphQueen()
	end
end


-- Chicken Defense: burrows growing underground take no damage
function gadget:UnitPreDamaged(unitID, unitDefID, unitTeam, damage, paralyzer, weaponDefID, attackerID, attackerDefID, attackerTeam)
	if data.growingBurrows[unitID] then
		return 0, 0
	end
	return damage
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam)
	data.chickenBirths[unitID] = nil
	if data.despawning[unitID] then
		-- went back into the creep at dawn: not a kill, no egg
		data.despawning[unitID] = nil
		data.onCreep[unitID] = nil
		return
	end
	data.builders[unitID] = nil
	data.onCreep[unitID] = nil
	data.growingBurrows[unitID] = nil
	if unitID == data.motherNestID then
		data.motherNestID = nil
		data.motherNestDead = true
		Spring.SetGameRulesParam("chicken_mothernest", -1)
		echo("Chicken Defense: the Mother Nest is destroyed!")
	end
	if data.targets[unitID] then
		data.targets[unitID] = nil
		for burrow, burrowdata in pairs(data.burrows) do
			if burrowdata.targetID == unitID then		--retarget burrows if needed
				burrowdata.targetID = burrow
				burrowdata.targetDistance = 1000000
				UpdateBurrowTarget(burrow, nil)
			end
		end
	end
	if data.queens[unitID] then
		data.queens[unitID] = nil
		if unitID == data.queenID then
			data.queenID = next(data.queens)
		end
		if not next(data.queens) then
			KillAllComputerUnits()
		end
	end
	local name = UnitDefs[unitDefID].name
	if (unitTeam == chickenTeamID) then
		if (chickenTypes[name] or (name == burrowName)) then
			local kills = Spring.GetGameRulesParam(name.."Kills")
			Spring.SetGameRulesParam(name.."Kills", kills + 1)
		end
	end
	if (data.burrows[unitID]) then
		data.burrows[unitID] = nil
		if creepMetalMode then
			local bx, _, bz = spGetUnitPosition(unitID)
			BurnSpot(bx, bz)
		end
		local count = 0
		local burrowsOrdered = {}
		for _,id in pairs(data.burrows) do
			burrowsOrdered[#burrowsOrdered + 1] = id
			count = count + 1
		end
		
		local aggro = math.max(data.humanAggro, humanAggroQueenTimeMin)
		aggro = math.min(aggro, humanAggroQueenTimeMax)
		local reduction = burrowQueenTime*humanAggroQueenTimeFactor*aggro
		reduction = math.max(reduction, 0)
		data.queenTime = math.max(data.queenTime - reduction, 1)
		
		local oldAggro = data.humanAggro
		data.humanAggro = data.humanAggro + humanAggroPerBurrow
		if data.humanAggro > humanAggroMax then
			data.humanAggro = humanAggroMax
		end
		data.humanAggroDelta = data.humanAggroDelta + data.humanAggro - oldAggro
		Spring.SetGameRulesParam("queenTime", data.queenTime)
		Spring.SetGameRulesParam("humanAggro", data.humanAggro)
		
		local techDecel = burrowRegressTime
		data.totalTechAccel = data.totalTechAccel - techDecel
		Spring.SetGameRulesParam("techAccel", data.totalTechAccel)
		
		data.defensePool = data.defensePool + defensePerBurrowKill
		
		-- spawn turrets
		--[[
		if not data.endgame then
			local turret = ChooseChicken(defenders)
			local burrowToDefend = burrowsOrdered[(random(#burrowsOrdered))]
			SpawnTurret(burrowToDefend, turret)
		end
		]]--
	
		if alwaysEggs then SpawnEggs(spGetUnitPosition(unitID)) end
		if (eggs) then SpawnEggs(spGetUnitPosition(unitID)) end
		-- Chicken Defense: no free respawn with builders, nor of the last burrow
		-- when killing the hive brings the queen
		local hiveTrigger = queenTrigger ~= "time" and spGetGameSeconds() >= queenMinTime and (count == 0 or data.motherNestDead)
		if (not burrowBuilders) and (not hiveTrigger) and ((respawnBurrows) or (random() < burrowRespawnChance)) then
			--echo("Respawning burrow")
			SpawnBurrow()
		end
	
		if pvp and data.endgame then
			if count == 0 then KillAllComputerUnits() end
		end
	end
	if (chickenTypes[name] and not chickenTypes[name].noegg) or (defenders[name] and not defenders[name].noegg) or (miniQueenName == name) then
		local x, y, z = spGetUnitPosition(unitID)
		if alwaysEggs then
		local eggID = Spring.CreateFeature(name.."_egg", x, y, z, random(-32000, 32000))
		if eggDecayTime > 0 and not eggs then data.eggDecay[eggID] = spGetGameSeconds() + eggDecayTime end
	end
	if eggs then Spring.CreateFeature(name.."_egg", x, y, z, random(-32000, 32000)) end
	end
end

--capturing a chicken counts as killing it
function gadget:AllowUnitTransfer(unitID, unitDefID, oldTeam, newTeam, capture)
	if capture then gadget:UnitDestroyed(unitID, unitDefID, oldTeam) end
	return true
end

function gadget:TeamDied(teamID)
	humanTeams[teamID] = nil
	computerTeams[teamID] = nil
end

function gadget:AllowCommand_GetWantedCommand()
	return mexesUnitDefID
end

function gadget:AllowCommand_GetWantedUnitDefID()
	return true
end

function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions)
	if (eggs) then
		if (mexesUnitDefID[cmdID]) then
			return false -- command was used
		end
	end
	-- Chicken Defense: no extractors on creep (other buildings are blocked by the building mask)
	if creepMode and creepBlockBuild and mexesUnitDefID[cmdID] and cmdParams[3] and humanTeams[teamID] and CreepAt(cmdParams[1], cmdParams[3]) then
		return false
	end
	return true	-- command was not used
end

function gadget:FeatureDestroyed(featureID, allyTeam)
	data.eggDecay[featureID] = nil
end

function gadget:GameOver()
	Spring.SetGameRulesParam("chicken_next_frame", -1)
	Spring.SetGameRulesParam("chicken_wave_frame", -1)

	data.morphFrame = -1

	local function ExceedsOne(num)
		num = tonumber(num) or 1
		return num > 1
	end
	local modopts = Spring.GetModOptions()
	local metalmult = tonumber(Spring.GetModOptions().metalmult) or 1
	local energymult = tonumber(Spring.GetModOptions().energymult) or 1
	if ExceedsOne(modopts.metalmult) or ExceedsOne(modopts.metalmult) or (not ExceedsOne((modopts.terracostmult or 1) + 0.001)) then
		Spring.Log(gadget:GetInfo().name, LOG.INFO, "<Chicken> Cheating modoptions, no score sent")
		return
	end
	
	--Spring.Echo("<Chicken> AGGRO STATS")
	--for waveNum,aggro in ipairs(data.humanAggroPerWave) do
	--	Spring.Echo(waveNum, aggro)
	--end
	
	local time = Spring.GetGameSeconds()
	local score = math.min(time/data.queenTime, 1) * 1000	-- 1000 points * queen anger %
	if data.endgame then
		score = score + 250	-- +250 points for making it to endgame
	end
	if data.victory then
		score = score + math.max(60*60 - time, 0) + 250	-- +250 points for winning, +1 point for each second under par
	end
	score = math.floor(score * scoreMult)	-- multiply by mult
	Spring.SendCommands("wbynum 255 SPRINGIE:score,ID: "..Spring.Utilities.Base64Encode(tostring(spGetGameFrame() + gameFrameOffset).."/"..tostring(math.floor(score))))
end

function gadget:Initialize()
	Spring.SetGameRulesParam("malus", malus)
	Spring.SetGameRulesParam("lagging", 0)
	Spring.SetGameRulesParam("techAccel", 0)
	Spring.SetGameRulesParam("queenTime", data.queenTime)
	Spring.SetGameRulesParam("humanAggro", 0)
	Spring.SetGameRulesParam("difficulty", difficulty)
	Spring.SetGameRulesParam("chicken_queen_trigger", queenTrigger)
	Spring.SetGameRulesParam("chicken_queen_mintime", queenMinTime)
	if creepMode then
		Spring.SetGameRulesParam("chicken_creep", "")
		Spring.SetGameRulesParam("chicken_creep_max", creepMaxRadius)
		Spring.SetGameRulesParam("chicken_creep_nx", CREEP_NX)
		Spring.SetGameRulesParam("chicken_creep_nz", CREEP_NZ)
		Spring.SetGameRulesParam("chicken_creep_cell", creepCell)
	end

	for unitName in pairs(chickenTypes) do
		SetupUnit(unitName)
	end

	for unitName in pairs(defenders) do
		SetupUnit(unitName)
	end

	for unitName in pairs(supporters) do
		SetupUnit(unitName)
	end

	SetupUnit(burrowName)
	SetupUnit(queenName)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
else
-- END SYNCED
-- BEGIN UNSYNCED
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function WrapToLuaUI()
	if (Script.LuaUI('ChickenEvent')) then
		local chickenEventArgs = {}
		for k, v in pairs(SYNCED.chickenEventArgs) do
			chickenEventArgs[k] = v
		end
		Script.LuaUI.ChickenEvent(chickenEventArgs)
	end
end


function gadget:Initialize()
	gadgetHandler:AddSyncAction('ChickenEvent', WrapToLuaUI)
end

end
-- END UNSYNCED
--------------------------------------------------------------------------------

