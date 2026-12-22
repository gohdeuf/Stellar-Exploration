local function count(observations, behavior)
	return observations[behavior] or 0
end

local function ratio(value, total)
	if total == 0 then
		return 0
	end
	return value / total
end

local function clamp(value)
	return math.max(0, math.min(1, value))
end

-- Standard-Gewichte (diese Werte werden im Training mutiert und optimiert)
local DEFAULT_WEIGHTS = {
	attack_base = 0.55,
	attack_hull_factor = 0.15,
	attack_antimatter_penalty = 0.10,
	evade_base = 0.20,
	evade_antimatter_factor = 0.45,
	evade_warp_factor = 0.20,
	counter_pse_base = 0.35,
	counter_pse_factor = 0.50,
	pressure_unshielded_base = 0.30,
	pressure_unshielded_factor = 0.60,
	intercept_warp_base = 0.25,
	intercept_warp_factor = 0.65,
	score_in_position = 0.35,
	score_vuln_weight = 0.48,
	score_strength_weight = 0.10,
	score_priority_attack = 0.10,
	score_unshielded_bonus = 0.20,
	score_evade_hull = 0.75,
	score_evade_priority = 0.20,
	warp_intercept_threshold = 0.60,
}

local function normalize_weights(weights)
	local result = {}
	for key, default in pairs(DEFAULT_WEIGHTS) do
		local value = weights and tonumber(weights[key]) or default
		local maximum = key == "warp_intercept_threshold" and 1.0 or 1.5
		result[key] = math.max(0.0, math.min(maximum, value))
	end
	return result
end

local function calculate_priorities(observer, observations, weights)
	local w = normalize_weights(weights)
	local total_weapons = count(observations, "weapon_pse")
		+ count(observations, "weapon_cascade_torpedo")
		+ count(observations, "weapon_antimatter_torpedo")
	local antimatter_ratio = ratio(count(observations, "weapon_antimatter_torpedo"), total_weapons)
	local pse_ratio = ratio(count(observations, "weapon_pse"), total_weapons)
	local warp_count = count(observations, "warp_escape")
	local shield_disabled = count(observations, "shield_disabled")
	local shield_total = shield_disabled + count(observations, "shield_enabled")
	local mining_total = count(observations, "mine_planet") + count(observations, "mine_nebula")
	local hull_ratio = 1 - clamp(observer.health / observer.max_health)

	return {
		attack = clamp(w.attack_base + hull_ratio * w.attack_hull_factor - antimatter_ratio * w.attack_antimatter_penalty),
		evasive_maneuver = clamp(w.evade_base + antimatter_ratio * w.evade_antimatter_factor + ratio(warp_count, total_weapons + warp_count) * w.evade_warp_factor),
		counter_pse = clamp(w.counter_pse_base + pse_ratio * w.counter_pse_factor),
		pressure_unshielded_target = clamp(w.pressure_unshielded_base + ratio(shield_disabled, shield_total) * w.pressure_unshielded_factor),
		intercept_warp = clamp(w.intercept_warp_base + ratio(warp_count, total_weapons + warp_count) * w.intercept_warp_factor),
		disrupt_planet_mining = clamp(0.25 + ratio(count(observations, "mine_planet"), mining_total) * 0.6),
		disrupt_nebula_mining = clamp(0.25 + ratio(count(observations, "mine_nebula"), mining_total) * 0.6),
	}
end

local function choose_tactic(observer, distance, alignment, target_shield_active,
		target_hull_ratio, target_warping, priorities, weights)
	local w = normalize_weights(weights)

	-- Warp-Abfang-Logik statt blindem Warten
	if target_warping then
		if (priorities.intercept_warp or 0) >= w.warp_intercept_threshold then
			return "intercept_warp"
		end
		return "hold"
	end

	local own_hull_ratio = clamp(observer.health / observer.max_health)
	local in_attack_position = distance <= 250 and alignment >= 0.94
	local target_vulnerability = math.max(
		1 - target_hull_ratio,
		target_shield_active and 0 or 0.65
	)
	local strength_advantage = math.max(0, own_hull_ratio - target_hull_ratio)

	local attack_score = 0.05
	if in_attack_position then
		attack_score = attack_score + w.score_in_position
	end
	attack_score = attack_score
		+ target_vulnerability * w.score_vuln_weight
		+ strength_advantage * w.score_strength_weight
		+ (priorities.attack or 0.5) * w.score_priority_attack

	if not target_shield_active then
		attack_score = attack_score + (priorities.pressure_unshielded_target or 0) * w.score_unshielded_bonus
	end

	local approach_score = 0.25
	if not in_attack_position then
		approach_score = approach_score + 0.35
	end
	approach_score = approach_score + (1 - target_vulnerability) * 0.3

	local evade_score = 0.08
		+ (1 - own_hull_ratio) * w.score_evade_hull
		+ (priorities.evasive_maneuver or 0) * w.score_evade_priority

	if attack_score > approach_score and attack_score > evade_score then
		return target_shield_active and "attack_torpedo" or "attack_pse"
	end
	if evade_score > approach_score then
		return "evade"
	end
	if distance > 250 then
		return "approach"
	end
	return "reposition"
end

return {
	DEFAULT_WEIGHTS = DEFAULT_WEIGHTS,
	calculate_priorities = calculate_priorities,
	choose_tactic = choose_tactic,
}
