--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local modoptions = Spring.GetModOptions() or {}

--------------------------------------------------------------------------------
-- system

spawnSquare				= 150	   -- size of the chicken spawn square centered on the burrow
spawnSquareIncrement	= 1		 -- square size increase for each unit spawned
burrowName				= "roost"   -- burrow unit name
maxBurrows				= 50
minBaseDistance			= 700
maxBaseDistance			= 3500
maxAge					= 5*60	  -- chicken die at this age, seconds

alwaysVisible			= false	 -- chicken are always visible

alwaysEggs				= true			--spawn limited-lifespan eggs when not in Eggs mode?
eggDecayTime			= 180
burrowEggs				= 15	   -- number of eggs each burrow spawns

gameMode				= true
endlessMode				= false

tooltipMessage			= "Kill chickens and collect their eggs to get metal."

noTarget = {
	terraunit=true,
	wolverine_mine=true,
	roost=true,
}

modes = {
	[0] = 0,
	[1] = 'Chicken: Beginner',
	[2] = 'Chicken: Very Easy',
	[3] = 'Chicken: Easy',
	[4] = 'Chicken: Normal',
	[5] = 'Chicken: Hard',
	[6] = 'Chicken: Suicidal',
	[7] = 'Chicken: Custom',
	[8] = 'Chicken: Speed'
}
defaultDifficulty = modes[2]
testBuilding 	= UnitDefNames["energypylon"].id	--testing to place burrow
testBuildingQ 	= UnitDefNames["chicken_dragon"].id	--testing to place queen

--------------------------------------------------------------------------------
-- difficulty settings

playerMalus			= 1		 -- how much harder it becomes for each additional player, exponential (playercount^playerMalus = malus)	-- used only for burrow spawn rate and queen XP

queenName				= "chickenflyerqueen"
queenMorphName			= "chickenlandqueen"
miniQueenName			= "chicken_dragon"

burrowSpawnRate			= 45		-- faster in games with many players, seconds
chickenSpawnRate		= 50
waveRatio				= 0.6	   -- waves are composed by two types of chicken, waveRatio% of one and (1-waveRatio)% of the other
baseWaveSize			= 2.5		 -- multiplied by malus, 1 = 1 squadSize of chickens
waveSizeMult			= 1
--forceBurrowRespawn	 = false	-- burrows always respawn even if the modoption is set otherwise
queenSpawnMult			= 4		 -- how many times bigger is a queen hatch than a normal burrow hatch

defensePerWave			= 0.5	-- number of turrets added to defense pool every wave, multiplied by playercount
defensePerBurrowKill	= 0.5	-- number of turrets added to defense pool for each burrow killed

gracePeriod				= 180	   -- no chicken spawn in this period, seconds
gracePenalty			= 15		-- reduced grace per player over one, seconds
gracePeriodMin			= 90
rampUpTime				= 0	-- if current time < ramp up time, wave size is multiplied by currentTime/rampUpTime; seconds

queenTime				= 60*60	-- time at which the queen appears, seconds
queenMorphTime			= {60*30, 120*30}	--lower and upper bounds for delay between morphs, gameframes
queenHealthMod			= 1
miniQueenTime			= {}		-- times at which miniqueens are spawned (multiplier of queentime)
endMiniQueenWaves		= 7		-- waves per miniqueen in PvP endgame

burrowQueenTime			= 15		-- how much killing a burrow shaves off the queen timer, seconds
burrowWaveSize			= 1.2		-- size of contribution each burrow makes to wave size (1 = 1 squadSize of chickens)
burrowRespawnChance 	= 0.15
burrowRegressTime		= 30		-- direct tech time regress from killing a burrow, divided by playercount

humanAggroPerBurrow		= 1			-- divided by playercount
humanAggroDecay			= 0.25		-- linear rate at which aggro decreases
humanAggroMin			= -100
humanAggroMax			= 100
humanAggroWaveFactor	= 1
humanAggroWaveMax		= 5
humanAggroDefenseFactor	= 0.5	-- turrets issued per point of PAR every wave, multiplied by playercount
humanAggroTechTimeProgress	= 20	-- how much to increase chicken tech progress (* aggro), seconds
humanAggroTechTimeRegress	= 0	-- how much to reduce chicken tech progress (* aggro), seconds
humanAggroQueenTimeFactor	= 1	-- burrow queen time is multiplied by this and aggro (after clamping)
humanAggroQueenTimeMin	= 0	-- min value of aggro for queen time calc
humanAggroQueenTimeMax	= 8

techAccelPerPlayer		= 4		-- how much tech accel increases per player over one per wave, seconds
techTimeFloorFactor		= 0.5	-- tech timer can never be less than this * real time
techTimeMax				= 999999

scoreMult				= 1

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

VFS.Include("LuaRules/Utilities/tablefunctions.lua")

local function Copy(original)   -- Warning: circular table references lead to
	local copy = {}			   -- an infinite loop.
	for k, v in pairs(original) do
		if (type(v) == "table") then
			copy[k] = Copy(v)
		else
			copy[k] = v
		end
	end
	return copy
end


local function TimeModifier(d, mod)
	for chicken, t in pairs(d) do
		t.time = t.time*mod
		if (t.obsolete) then
			t.obsolete = t.obsolete*mod
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- times in minutes
local chickenTypes = Spring.Utilities.CustomKeyToUsefulTable(Spring.GetModOptions().campaign_chicken_types_offense) or {
	chicken				=  {time = -60,  squadSize = 3, obsolete = 25},
	chicken_pigeon		=  {time = 6,  squadSize = 1.4, obsolete = 35},
	chickens			=  {time = 12,  squadSize = 1, obsolete = 35},
	chickena			=  {time = 18,  squadSize = 0.5, obsolete = 40},
	chickenr			=  {time = 24,  squadSize = 1.2, obsolete = 45},
	--chicken_leaper	=  {time = 24,  squadSize = 2, obsolete = 45},
	chickenwurm			=  {time = 28,  squadSize = 0.7},
	chicken_roc			=  {time = 28,  squadSize = 0.4},
	chicken_sporeshooter=  {time = 32,  squadSize = 0.5},
	chickenf			=  {time = 32,  squadSize = 0.5},
	chickenc			=  {time = 40,  squadSize = 0.5},
	chickenblobber		=  {time = 40,  squadSize = 0.3},
	chicken_blimpy		=  {time = 48,  squadSize = 0.2},
	chicken_tiamat		=  {time = 55,  squadSize = 0.2},
}

local defenders = Spring.Utilities.CustomKeyToUsefulTable(Spring.GetModOptions().campaign_chicken_types_defense) or {
  chickend = {time = 10, squadSize = 0.6, cost = 1 },
  chicken_dodo = {time = 25,  squadSize = 2, cost = 1},
  chicken_rafflesia =  {time = 25, squadSize = 0.4, cost = 2 },
}

local supporters = Spring.Utilities.CustomKeyToUsefulTable(Spring.GetModOptions().campaign_chicken_types_support) or {
  --chickenspire =  {time = 50, squadSize = 0.1},
  chicken_shield =  {time = 30, squadSize = 0.4},
  chicken_dodo = {time = 25, squadSize = 2},
  chicken_spidermonkey =  {time = 20, squadSize = 0.6},
}

-- TODO
-- cooldown is in waves
local specialPowers = Spring.Utilities.CustomKeyToUsefulTable(Spring.GetModOptions().campaign_chicken_types_special) or {
	{name = "Digger Ambush", maxAggro = -2, time = 15, obsolete = 40, unit = "chicken_digger", burrowRatio = 1.25, minDist = 100, maxDist = 450, cooldown = 3, targetHuman = true},
	--{name = "Wurmsign", maxAggro = -3, time = 40, unit = "chickenwurm", burrowRatio = 0.2, cooldown = 4},
	{name = "Spire Sprout", maxAggro = -4.5, time = 20, unit = "chickenspire", burrowRatio = 0.15, tieToBurrow = true, cooldown = 3},
	{name = "Rising Dragon", maxAggro = -8, time = 30, unit = "chicken_dragon", burrowRatio = 1/12, minDist = 250, maxDist = 1200, cooldown = 5, targetHuman = true},
	--{name = "Dino Killer", maxAggro = -12, time = 40, unit = "chicken_silo", minDist = 1500},
}

local function SetCustomMiniQueenTime()
	local customTime = tonumber(modoptions.miniqueentime)
	if customTime then
		if customTime == 0 then return nil
		else return customTime end
	else
		return 0.6
	end
end
	
difficulties = {
	['Chicken: Beginner'] = {
		chickenSpawnRate = 180,
		burrowSpawnRate  = 180,
		gracePeriod      = 450,
		rampUpTime       = 1200,
		waveSizeMult     = 0.5,
		timeSpawnBonus   = 0.010, -- how much each time level increases spawn size
		queenTime        = 60*60,
		queenName        = "chicken_dragon",
		queenMorphName   = '',
		miniQueenName    = "chicken_tiamat",
		maxBurrows       = 4,
		specialPowers    = {},
		techAccelPerPlayer = 1.3,
		techTimeFloorFactor = 0.2,
		scoreMult        = 0.12,
	},
	
	['Chicken: Very Easy'] = {
		chickenSpawnRate = 90,
		burrowSpawnRate  = 90,
		gracePeriod	  = 300,
		rampUpTime	   = 900,
		waveSizeMult	 = 0.6,
		timeSpawnBonus   = .025,	 -- how much each time level increases spawn size
		queenTime		 = 40*60,
		queenName		= "chicken_dragon",
		queenMorphName	 = '',
		miniQueenName	 = "chicken_tiamat",
		maxBurrows	   = 10,
		specialPowers	 = {},
		techAccelPerPlayer = 2,
		techTimeFloorFactor = 0.4,
		scoreMult		 = 0.25,
	},

	['Chicken: Easy'] = {
		chickenSpawnRate = 60,
		burrowSpawnRate  = 50,
		gracePeriod	  = 180,
		rampUpTime	   = 480,
		waveSizeMult	 = 0.8,
		timeSpawnBonus   = .03,
		queenHealthMod	 = 0.5,
		techAccelPerPlayer = 4,
		scoreMult		 = 0.66,
	},

	['Chicken: Normal'] = {
		chickenSpawnRate = 50,
		burrowSpawnRate  = 45,
		timeSpawnBonus   = .04,
		miniQueenTime	= {0.6},
	},

	['Chicken: Hard'] = {
		chickenSpawnRate = 45,
		burrowSpawnRate  = 45,
		waveSizeMult	 = 1.2,
		timeSpawnBonus   = .05,
		burrowWaveSize	 = 1.4,
		queenHealthMod	 = 1.5,
		queenSpawnMult   = 5,
		miniQueenTime	 = {0.5},
		techAccelPerPlayer	= 5,
		scoreMult		 = 1.25,
		timeModifier	 = 0.875,
	},
	
	['Chicken: Suicidal'] = {
		chickenSpawnRate = 45,
		burrowSpawnRate  = 40,
		waveSizeMult	 = 1.5,
		timeSpawnBonus   = .06,
		burrowWaveSize	 = 1.6,
		gracePeriod		 = 150,
		gracePeriodMin	 = 30,
		burrowRespawnChance = 0.25,
		--burrowRegressTime	= 25,
		queenSpawnMult   = 5,
		queenTime		 = 50*60,
		queenHealthMod	 = 2,
		miniQueenTime	 = {0.45}, --{0.37, 0.75},
		endMiniQueenWaves	= 6,
		techAccelPerPlayer	= 6,
		timeModifier	 = 0.75,
		scoreMult		 = 2,
	},

	['Chicken: Custom'] = {
		chickenSpawnRate = modoptions.chickenspawnrate or 50,
		burrowSpawnRate  = modoptions.burrowspawnrate or 45,
		waveSizeMult    = modoptions.wavesizemult or 1,
		timeSpawnBonus   = .04,
	--	chickenTypes	 = Copy(chickenTypes),
	--	defenders		= Copy(defenders),
		queenTime		= (modoptions.queentime or 60)*60,
		miniQueenTime	= { SetCustomMiniQueenTime() },
		gracePeriod		= (modoptions.graceperiod and modoptions.graceperiod * 60) or 180,
		gracePenalty	= 0,
		gracePeriodMin	= 30,
		burrowQueenTime	= (modoptions.burrowqueentime) or 15,
		queenHealthMod	= modoptions.queenhealthmod or 1,
		timeModifier	= modoptions.techtimemult or 1,
		scoreMult		= 0,
	},
}

-- minutes to seconds
TimeModifier(chickenTypes, 60)
TimeModifier(defenders, 60)
TimeModifier(supporters, 60)
TimeModifier(specialPowers, 60)

--[[
for chicken, t in pairs(chickenTypes) do
	t.timeBase = t.time
end
for chicken, t in pairs(supporters) do
	t.timeBase = t.time
end
for chicken, t in pairs(defenders) do
	t.timeBase = t.time
end
]]--

for _, d in pairs(difficulties) do
	d.timeSpawnBonus = (d.timeSpawnBonus or 0)/60
	d.chickenTypes = Copy(chickenTypes)
	d.defenders = Copy(defenders)
	d.supporters = Copy(supporters)
	d.specialPowers = d.specialPowers or Copy(specialPowers)

	if modoptions.speedchicken == "1" then
		d.timeModifier = (d.timeModifier or 1)*0.5
		d.waveSizeMult = (d.waveSizeMult or waveSizeMult)*0.85
		d.gracePeriod = (d.gracePeriod or gracePeriod)*0.5
		d.gracePenalty = (d.gracePenalty or gracePenalty)*0.5
		d.gracePeriodMin = (d.gracePeriodMin or gracePeriodMin)*0.5
		d.timeSpawnBonus = (d.timeSpawnBonus or 1)*1.5
		d.queenTime = (d.queenTime or queenTime)*0.5
		d.queenHealthMod = (d.queenHealthMod or 1)*0.4
		d.miniQueenTime = {}
		d.endMiniQueenWaves = (d.endMiniQueenWaves or endMiniQueenWaves) - 1
		d.burrowQueenTime = (d.burrowQueenTime or burrowQueenTime)*0.5
		d.techAccelPerPlayer = (d.techAccelPerPlayer or techAccelPerPlayer)*0.5
		d.humanAggroTechTimeProgress = (d.humanAggroTechTimeProgress or humanAggroTechTimeProgress)*0.5
		d.burrowRegressTime = (d.burrowRegressTime or burrowRegressTime)*0.5
		d.queenSpawnMult = (d.queenSpawnMult or queenSpawnMult)*0.4
	end

	TimeModifier(d.chickenTypes, d.timeModifier or 1)
	TimeModifier(d.defenders, d.timeModifier or 1)
	TimeModifier(d.supporters, d.timeModifier or 1)
end

difficulties['Chicken: Very Easy'].chickenTypes.chicken_pigeon.time = 8*60
difficulties['Chicken: Very Easy'].chickenTypes.chicken_tiamat.time = 999999

difficulties['Chicken: Beginner'].chickenTypes.chicken_pigeon.time = 11*60
difficulties['Chicken: Beginner'].chickenTypes.chicken_tiamat.time = 999999

defaultDifficulty = 'Chicken: Normal'

-- special config (used by campaign)
if modoptions.chicken_nominiqueen then
	for _, d in pairs(difficulties) do
		d.miniQueenTime = {}
	end
end
-- Chicken Defense: lobbies only send modoptions that were changed, so the
-- defaults from ModOptions.lua have to be repeated here.
humanAggroMin = tonumber(modoptions.chicken_minaggro) or 0
humanAggroMax = tonumber(modoptions.chicken_maxaggro) or 0
if humanAggroMax < humanAggroMin then
	humanAggroMax = humanAggroMin
end

burrowZone = modoptions.chicken_burrowzone or "box"
burrowZoneRadius = tonumber(modoptions.chicken_zoneradius) or 0.35
wavePreviewTime = tonumber(modoptions.chicken_wavepreview) or 30
eliteEvery = tonumber(modoptions.chicken_eliteevery) or 5
eliteHealthMult = tonumber(modoptions.chicken_elitehealth) or 3
eliteReloadMult = 1.5
eliteMoveMult = 1.25

-- fewer, bigger waves: interval and size are both multiplied
waveIntervalMult = tonumber(modoptions.chicken_waveinterval) or 2
for _, d in pairs(difficulties) do
	d.chickenSpawnRate = (d.chickenSpawnRate or chickenSpawnRate)*waveIntervalMult
end

-- An explicit lobby setting wins; the default 40 only caps the difficulty value
-- (so Easy / Very Easy keep their lower limits).
local maxBurrowsOverride = tonumber(modoptions.chicken_maxburrows)
for _, d in pairs(difficulties) do
	if maxBurrowsOverride then
		d.maxBurrows = maxBurrowsOverride
	else
		d.maxBurrows = math.min(d.maxBurrows or maxBurrows, 40)
	end
end
if modoptions.chicken_maxtech then
	techTimeMax = tonumber(modoptions.chicken_maxtech)
end
if modoptions.chicken_endless then
	endlessMode = Spring.Utilities.tobool(modoptions.chicken_endless)
end

-- Army scaling (off by default): every wave gets a metal budget of
-- armyScale % of the players' combat value (units and turrets that have a
-- weapon; economy, builders, Badger mines and drones do not count).
armyScale = tonumber(modoptions.chicken_armyscale) or 0
armyMaxPerWave = 300		-- above this many chickens per wave the budget buys health instead of numbers
armyMaxHealthMult = 4
armyTechDivisor = 1000		-- army scaling: chickens tech up 1 s per this much combat value
armyTechMax = 600			-- seconds
armyCounterWeight = 3		-- extra pick weight of a counter chicken at 100% share of the countered army type
armySmoothing = 60			-- seconds, averaging window of the army value
-- metalCost from the unit files (the engine reports 0 for chickens)
chickenMetalCost = {
	chicken = 25, chicken_pigeon = 40, chickens = 160, chickena = 300, chickenr = 200,
	chickenwurm = 350, chicken_roc = 1250, chicken_sporeshooter = 500, chickenf = 150,
	chickenc = 400, chickenblobber = 1200, chicken_blimpy = 550, chicken_tiamat = 1750,
	chicken_leaper = 100, chicken_digger = 40, chicken_dodo = 170, chicken_spidermonkey = 300,
	chicken_shield = 700, chickend = 120, chicken_rafflesia = 480,
}

-- Queen: random type, announced queenWarnTime seconds before she arrives
queenType = modoptions.chicken_queentype or "random"
queenWarnTime = 60
queenArmyHP = tonumber(modoptions.chicken_queenarmyhp) or 5	-- queen health per metal of the players' combat value; 0 = off
queenArmyHPMax = 10			-- at most this many times the normal queen health
queenEnrageAt = {0.66, 0.33}	-- health fractions at which the queen enrages
broodInterval = 12			-- seconds between Brood Mother hatches
siegeBurrowInterval = 60	-- seconds between burrows raised by the Siege Queen
queenTypeHealth = {classic = 1, brood = 0.6, twins = 0.55, digger = 0.8, siege = 1.5, sky = 1}
-- adaptive queen: shares of the players' combat value (smoothed), checked in this order
queenAdaptiveMobileMin = 0.25	-- less mobile army than this: Burrowing Queen
queenAdaptiveStaticMin = 0.25	-- fewer static defenses than this: Siege Queen
queenAdaptiveAntiAirMin = 0.05	-- less anti-air than this: Sky Queen
queenAdaptiveStaticBrood = 0.6	-- more static defenses than this: Brood Mother; otherwise Classic

-- Queen trigger: "time" (vanilla timer), "hive" (when no burrow and no builder
-- is left, but not before queenMinTime) or "either" (whichever comes first)
queenTrigger = modoptions.chicken_queentrigger or "time"
queenMinTime = (tonumber(modoptions.chicken_queenmintime) or 20)*60

-- Hive burrow zone: one nest on the far side that grows burrow by burrow
hiveSeedRadius = 600		-- the first burrow appears this close to the far point
hiveMinDist = 400			-- a new burrow appears this far from an existing one ...
hiveMaxDist = 900			-- ... and no further
hiveMetalReach = 1400		-- with burrows on metal: how far from the hive a metal spot may be
hiveMinPlayerDist = 1200	-- the hive does not grow closer than this to any player unit (vanilla: 700)

-- Creep (chicken_burrowzone=creep): every burrow spreads a creep field around
-- it; new burrows only appear on creep, players cannot build on it and
-- chickens run faster on it. The field recedes when its burrow dies.
creepCell = 64				-- elmos per creep grid cell (4x4 building mask tiles)
creepStartRadius = 160		-- creep radius of a new burrow
creepMaxRadius = tonumber(modoptions.chicken_creepradius) or 700
creepGrowRate = 6*(tonumber(modoptions.chicken_creepspeed) or 1)	-- elmos per second
creepRecedeRate = 10		-- elmos per second once the burrow is dead
creepBurrowSpacing = 320	-- new burrows at least this far from other burrows
creepBlockBuild = modoptions.chicken_creepblock == nil or Spring.Utilities.tobool(modoptions.chicken_creepblock)
creepChickenSpeed = 1.25	-- chicken move speed multiplier on creep
-- Creep Growth "metal": no burrow timer; every free metal spot the creep
-- covers starts growing a burrow (a nanoframe that can be killed until done).
-- The creep spread speed takes over the role of the burrow spawn rate: it is
-- scaled by difficulty and player count like burrowSpawnRate was.
creepGrowth = modoptions.chicken_creepgrowth or "timer"
-- Mother Nest: the first burrow is a big one; with the hive queen trigger
-- killing it (not the last burrow) brings the queen
motherNest = modoptions.chicken_mothernest ~= nil and Spring.Utilities.tobool(modoptions.chicken_mothernest)
motherNestHealthMult = 15
motherNestWaveMult = 3
motherNestCreepMult = 1.5
creepMetalBuildTime = 45	-- seconds for a burrow to grow on a covered metal spot
creepMetalPlayerDist = 400	-- no burrow starts while player units are this close to the spot
creepMetalSpotDist = 120	-- a spot with a burrow (or a growing one) this close is taken
-- Creep Growth "night" (day and night, like Rise to Ruins): burrows grow on
-- covered metal as with "metal", but the creep is a grid of cells that spreads
-- unevenly and only at night, stays after its burrow dies and is cleansed by
-- day where your ground units stand. Waves only come at night, chickens also
-- crawl out of the creep itself, and at dawn chickens on the creep go back
-- into it (elites stay).
dayLength = (tonumber(modoptions.chicken_daylength) or 4)*60
nightLength = (tonumber(modoptions.chicken_nightlength) or 3)*60
nightSpawnInterval = 30		-- seconds between packs crawling out of the creep at night
nightSpawnCellsPerChicken = 20	-- pack size = creep cells / this
nightSpawnMax = 120			-- chickens per pack at most
-- in "night" the creep, not the burrow count, sets how hard the nights are
creepWaveCells = 800		-- waves get +100% for every this many creep cells past the first
creepTechPerCell = 0.25		-- seconds of chicken tech per creep cell
creepTechMax = 900			-- at most this many seconds
cleanseRadius = 160			-- by day your ground units cleanse creep edge cells this close
cleanseChance = 0.25		-- per cell and second

-- Night themes ("night"): each night has a theme, announced the day before and
-- weighted against your army; every bloodMoonEvery-th night (and the queen's
-- night) is a Blood Moon where every wave is elite
nightThemes = modoptions.chicken_nightthemes == nil or Spring.Utilities.tobool(modoptions.chicken_nightthemes)
bloodMoonEvery = tonumber(modoptions.chicken_bloodmoon) or 4
themeTechAhead = 2*60		-- theme chickens may come this many seconds before their usual time
themeWeightMax = 10		-- theme pools: a chicken's weight grows 1 per minute since it unlocked, up to this
techAheadMax = 6*60		-- "night" and army scaling: chickens are never more than this far ahead of the clock
nightThemeDefs = {
	siege = {name = "Siege Night", desc = "artillery chickens: your turrets will not hold alone",
		pool = {"chickens", "chickenr", "chickenwurm", "chicken_sporeshooter", "chickenblobber"}, sizeMult = 1},
	air = {name = "Night of Wings", desc = "flyers: build anti-air",
		pool = {"chicken_pigeon", "chicken_roc", "chickenf", "chicken_blimpy"}, sizeMult = 1},
	swarm = {name = "Swarm Night", desc = "a horde of fast chickens: hold your lines",
		pool = {"chicken", "chickena", "chickenc"}, sizeMult = 1.5},
	bloodmoon = {name = "Blood Moon", desc = "every wave is elite", sizeMult = 1},
}
-- metal spot burrows ("metal", "night"): they grow underground (no damage);
-- only your units standing next to one stop it, and after burrowBlockTime
-- seconds it collapses. A spot whose burrow died or collapsed is burned.
burrowBlockTime = 8
burnedSpotTime = 240
queenEscortSquads = 10		-- "night": the queen's elite escort, squads per player

-- Burrow spawn interval multiplier (> 1: burrows appear less often)
burrowRateMult = tonumber(modoptions.chicken_burrowrate) or 1

-- Burrows only on free metal spots; fewer burrows, so each is stronger
burrowMetal = Spring.Utilities.tobool(modoptions.chicken_burrowmetal)
metalBurrowHealthMult = 3
metalBurrowWaveMult = 2		-- chickens per burrow and wave
metalBurrowSpawnMult = 2	-- burrows appear this many times less often, so there are about half as many

-- Burrow builders: after the first burrow, new burrows are only made by a
-- builder chicken that walks out of a burrow and morphs into a new one
burrowBuilders = Spring.Utilities.tobool(modoptions.chicken_burrowbuilders)
builderName = "chicken_drone"
builderHealthMult = 6
builderTimeout = 180		-- seconds; then it digs in where it stands (or picks a new spot)
builderArriveDist = 120
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
