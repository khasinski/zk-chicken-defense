-- Chicken Defense: waves from a Markov chain.
--
-- Every wave walks a freshly generated chain from START to STOP. The states are
-- the chicken types that are unlocked and not obsolete, hardest first. START
-- always leads to the hardest one; from every type the chain may go forward,
-- skip ahead, stay or go back; only the last (easiest) type leads to STOP.
-- Each visit of a type is one portion of that type in the wave.
--
-- The generator is our own (deterministic, synced): every game gets its own seed.

local Markov = {}

-- Wichmann-Hill generator: every product stays below 2^24, so it is exact even
-- if the engine's Lua numbers are single precision floats
function Markov.NewRNG(seed)
	seed = math.floor(math.abs(seed or 1))
	local s1 = seed % 30268 + 1
	local s2 = math.floor(seed/30268) % 30306 + 1
	local s3 = math.floor(seed/(30268*30306)) % 30322 + 1
	local rng = {}
	-- a float in [0, 1)
	function rng.Next()
		s1 = (171*s1) % 30269
		s2 = (172*s2) % 30307
		s3 = (170*s3) % 30323
		local r = (s1/30269 + s2/30307 + s3/30323) % 1
		if r >= 1 then
			r = 0
		end
		return r
	end
	return rng
end

-- hardest first: later unlock first, at a tie the smaller group (fewer, stronger
-- chickens) first, then the name so the order is the same everywhere
function Markov.SortTypes(names, defs)
	table.sort(names, function(a, b)
		local da, db = defs[a], defs[b]
		if da.time ~= db.time then
			return da.time > db.time
		end
		if da.squadSize ~= db.squadSize then
			return da.squadSize < db.squadSize
		end
		return a < b
	end)
	return names
end

-- rows[i] = list of {to, p}; to is a type index or "STOP"; rows[0] is START
function Markov.BuildChain(rng, m, cfg)
	local rows = {[0] = {{1, 1}}}
	if m == 1 then
		local loop = cfg.singleLoopMin + (cfg.singleLoopMax - cfg.singleLoopMin)*rng.Next()
		rows[1] = {{1, loop}, {"STOP", 1 - loop}}
		return rows
	end
	for i = 1, m do
		local w, sum = {}, 0
		for j = 1, m do
			local x
			if j > i then
				x = rng.Next()*((j == i + 1) and cfg.nextWeight or cfg.skipWeight)
			elseif j == i then
				x = rng.Next()*cfg.stayWeight
			else
				x = rng.Next()*cfg.backWeight
			end
			w[#w + 1] = {j, x}
			sum = sum + x
		end
		local keep = 1
		if i == m then
			local stop = cfg.stopMin + (cfg.stopMax - cfg.stopMin)*rng.Next()
			keep = 1 - stop
			w[#w + 1] = {"STOP", stop}
		end
		if sum <= 0 then
			sum = 1
		end
		for k = 1, #w do
			if w[k][1] ~= "STOP" then
				w[k][2] = w[k][2]/sum*keep
			end
		end
		rows[i] = w
	end
	return rows
end

-- the walk from START to STOP: a list of type indices, at most maxSteps long
function Markov.Walk(rng, rows, maxSteps)
	local visits = {}
	local cur = 0
	while #visits < maxSteps do
		local row = rows[cur]
		local u = rng.Next()
		local nextState = row[#row][1]
		local acc = 0
		for k = 1, #row do
			acc = acc + row[k][2]
			if u < acc then
				nextState = row[k][1]
				break
			end
		end
		if nextState == "STOP" then
			break
		end
		visits[#visits + 1] = nextState
		cur = nextState
	end
	return visits
end

-- names: available chicken types (any order), defs: their table (time,
-- squadSize). Returns the wave as a list of type names, one per portion.
function Markov.MakeWave(rng, names, defs, cfg)
	if not names[1] then
		return {}
	end
	local sorted = Markov.SortTypes(names, defs)
	local m = #sorted
	local rows = Markov.BuildChain(rng, m, cfg)
	local maxSteps = math.max(cfg.maxStepsMin, cfg.maxStepsPerType*m + 1)
	local visits = Markov.Walk(rng, rows, maxSteps)
	local wave = {}
	for k = 1, #visits do
		wave[k] = sorted[visits[k]]
	end
	return wave
end

-- a count with random rounding: 2.4 is 2, or 3 with 40% chance
function Markov.RoundRandom(rng, x)
	if x <= 0 then
		return 0
	end
	local whole = math.floor(x)
	if rng.Next() < x - whole then
		whole = whole + 1
	end
	return whole
end

return Markov
