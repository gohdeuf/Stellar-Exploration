local POPULATION_SIZE = 48
local ELITE_COUNT = 8
local MUTATION_RATE = 0.25
local MUTATION_STEP = 0.12

local function copy_weights(defaults, source)
	local result = {}
	for key, default in pairs(defaults) do
		result[key] = source and tonumber(source[key]) or default
	end
	return result
end

local function clamp_weight(key, value)
	local maximum = key == "warp_intercept_threshold" and 1.0 or 1.5
	return math.max(0.0, math.min(maximum, value))
end

local function mutate_weights(base_weights, defaults)
	local child = {}
	for key, default in pairs(defaults) do
		local value = base_weights[key] or default
		if math.random() < MUTATION_RATE then
			value = value + (math.random() * 2 - 1) * MUTATION_STEP
		end
		child[key] = clamp_weight(key, value)
	end
	return child
end

local function crossover(parent_a, parent_b, defaults)
	local child = {}
	for key, default in pairs(defaults) do
		child[key] = math.random() < 0.5 and parent_a[key] or parent_b[key] or default
	end
	return mutate_weights(child, defaults)
end

local function observation_count(observations, key)
	return tonumber(observations[key]) or 0
end

local function make_scenarios(observations)
	local weapon_count = observation_count(observations, "weapon_pse")
		+ observation_count(observations, "weapon_cascade_torpedo")
		+ observation_count(observations, "weapon_antimatter_torpedo")
	local antimatter_ratio = weapon_count > 0
		and observation_count(observations, "weapon_antimatter_torpedo") / weapon_count
		or 0
	local warp_count = observation_count(observations, "warp_escape")
	local threat_response = antimatter_ratio > 0.25 and "evade" or "attack_torpedo"

	return {
		{
			observer = { health = 200, max_health = 200 },
			distance = 100,
			alignment = 1,
			shielded = false,
			target_hull = 0.9,
			warping = false,
			expected = "attack_pse",
		},
		{
			observer = { health = 200, max_health = 200 },
			distance = 100,
			alignment = 1,
			shielded = true,
			target_hull = 1,
			warping = false,
			expected = "attack_torpedo",
		},
		{
			observer = { health = 200, max_health = 200 },
			distance = 400,
			alignment = 0.2,
			shielded = true,
			target_hull = 1,
			warping = false,
			expected = "approach",
		},
		{
			observer = { health = 200, max_health = 200 },
			distance = 180,
			alignment = 0.1,
			shielded = true,
			target_hull = 1,
			warping = false,
			expected = "reposition",
		},
		{
			observer = { health = 20, max_health = 200 },
			distance = 400,
			alignment = 0.2,
			shielded = true,
			target_hull = 1,
			warping = false,
			expected = "evade",
		},
		{
			observer = { health = 130, max_health = 200 },
			distance = 200,
			alignment = 1,
			shielded = true,
			target_hull = 0.9,
			warping = false,
			expected = threat_response,
		},
		{
			observer = { health = 200, max_health = 200 },
			distance = 400,
			alignment = 1,
			shielded = true,
			target_hull = 1,
			warping = true,
			expected = warp_count > 0 and "intercept_warp" or "hold",
		},
	}
end

local function evaluate_candidate(ai, weights, observations, scenarios)
	local score = 0
	for _, scenario in ipairs(scenarios) do
		local priorities = ai.calculate_priorities(
			scenario.observer, observations, weights)
		local tactic = ai.choose_tactic(
			scenario.observer,
			scenario.distance,
			scenario.alignment,
			scenario.shielded,
			scenario.target_hull,
			scenario.warping,
			priorities,
			weights)
		if tactic == scenario.expected then
			score = score + 1
		end
	end

	local deviation = 0
	local weight_count = 0
	for key, default in pairs(ai.DEFAULT_WEIGHTS) do
		deviation = deviation + math.abs(weights[key] - default)
		weight_count = weight_count + 1
	end
	local consistency_penalty = deviation / math.max(weight_count, 1) * 0.02
	return score / #scenarios - consistency_penalty
end

local function create_population(defaults)
	local population = {}
	population[1] = { weights = copy_weights(defaults), fitness = 0 }
	for index = 2, POPULATION_SIZE do
		population[index] = {
			weights = mutate_weights(defaults, defaults),
			fitness = 0,
		}
	end
	return population
end

local function evolve_generation(population, defaults)
	table.sort(population, function(a, b)
		return a.fitness > b.fitness
	end)

	local next_generation = {}
	for index = 1, ELITE_COUNT do
		next_generation[index] = {
			weights = copy_weights(defaults, population[index].weights),
			fitness = 0,
		}
	end
	for index = ELITE_COUNT + 1, POPULATION_SIZE do
		local parent_a = population[math.random(1, ELITE_COUNT)].weights
		local parent_b = population[math.random(1, ELITE_COUNT)].weights
		next_generation[index] = {
			weights = crossover(parent_a, parent_b, defaults),
			fitness = 0,
		}
	end
	return next_generation
end

local function train(ai, observations, generations, seed)
	assert(type(ai) == "table", "trainer requires the utility AI table")
	assert(type(ai.calculate_priorities) == "function", "utility AI has no calculate_priorities")
	assert(type(ai.choose_tactic) == "function", "utility AI has no choose_tactic")
	assert(type(ai.DEFAULT_WEIGHTS) == "table", "utility AI has no default weights")

	math.randomseed(tonumber(seed) or os.time())
	observations = observations or {}
	generations = math.max(1, math.min(200, math.floor(tonumber(generations) or 30)))

	local defaults = ai.DEFAULT_WEIGHTS
	local scenarios = make_scenarios(observations)
	local population = create_population(defaults)
	for _ = 1, generations do
		for _, candidate in ipairs(population) do
			candidate.fitness = evaluate_candidate(
				ai, candidate.weights, observations, scenarios)
		end
		table.sort(population, function(a, b)
			return a.fitness > b.fitness
		end)
		population = evolve_generation(population, defaults)
	end

	for _, candidate in ipairs(population) do
		candidate.fitness = evaluate_candidate(
			ai, candidate.weights, observations, scenarios)
	end
	table.sort(population, function(a, b)
		return a.fitness > b.fitness
	end)
	return {
		weights = copy_weights(defaults, population[1].weights),
		fitness = population[1].fitness,
		generations = generations,
	}
end

return {
	train = train,
}
