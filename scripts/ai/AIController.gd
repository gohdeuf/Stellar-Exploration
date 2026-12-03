extends Node

const TRAINING_ENABLED: int = 1 # Set to 0 to disable behavior recording and offline training.
const UTILITY_SCRIPT_PATH := "res://scripts/ai/utility_ai.lua"
const TRAINER_SCRIPT_PATH := "res://scripts/ai/trainer.lua"
const TRAINING_GENERATIONS := 40
const SOL_FACTION_ID := "sol_accord"
const OUTER_FACTION_2_ID := "outer_faction_2"
const OUTER_FACTION_3_ID := "frontier_raiders"
const OUTER_FACTION_4_ID := "outer_faction_4"
const SECTOR_UTILS := preload("res://scripts/autoload/SectorUtils.gd")

var _lua_state: LuaState
var _utility: LuaTable
var _weights_by_faction: Dictionary = {}

func get_faction_for_sector(sector_id: String) -> String:
	var coords: Vector3i = SECTOR_UTILS.sector_id_to_coords(sector_id)
	var distance_from_sol := Vector3(coords.x, coords.y, coords.z).length()
	if distance_from_sol < 20.0:
		return SOL_FACTION_ID
	if distance_from_sol < 40.0:
		return OUTER_FACTION_2_ID
	if distance_from_sol < 60.0:
		return OUTER_FACTION_3_ID
	return OUTER_FACTION_4_ID

func get_faction_for_position(world_position: Vector3) -> String:
	var coords: Vector3i = SECTOR_UTILS.world_to_sector_coords(world_position)
	return get_faction_for_sector(SECTOR_UTILS.sector_coords_to_id(coords.x, coords.y, coords.z))

func get_factions() -> Array[Dictionary]:
	return [
		{
			"id": SOL_FACTION_ID,
			"name_key": "factions.sol_accord",
			"status_key": "factions.peaceful",
			"color": Color(0.25, 0.85, 0.62),
		},
		{
			"id": OUTER_FACTION_2_ID,
			"name_key": "factions.outer_2",
			"status_key": "factions.hostile",
			"color": Color(1.0, 0.58, 0.18),
		},
		{
			"id": OUTER_FACTION_3_ID,
			"name_key": "factions.outer_3",
			"status_key": "factions.hostile",
			"color": Color(0.95, 0.25, 0.28),
		},
		{
			"id": OUTER_FACTION_4_ID,
			"name_key": "factions.outer_4",
			"status_key": "factions.hostile",
			"color": Color(0.72, 0.36, 0.95),
		},
	]

func is_faction_peaceful(faction_id: String) -> bool:
	return faction_id == SOL_FACTION_ID

func get_faction_color(faction_id: String) -> Color:
	for faction in get_factions():
		if faction["id"] == faction_id:
			return faction["color"]
	return Color(0.95, 0.25, 0.28)

func _ready() -> void:
	if not ClassDB.can_instantiate("LuaState"):
		push_error("AISystem: Lua GDExtension is unavailable; AI utility evaluation cannot start.")
		return
	_lua_state = LuaState.new()
	_lua_state.open_libraries(
		LuaState.Library.LUA_BASE
		| LuaState.Library.LUA_MATH
		| LuaState.Library.LUA_TABLE
		| LuaState.Library.GODOT_VARIANT
		| LuaState.Library.GODOT_CLASSES
	)
	var loaded: Variant = _lua_state.do_file(UTILITY_SCRIPT_PATH)
	if loaded is LuaError:
		push_error("AISystem: Failed to load utility AI: %s" % loaded.message)
		_lua_state = null
		return
	if not loaded is LuaTable:
		push_error("AISystem: Utility AI script did not return a Lua table.")
		_lua_state = null
		return
	_utility = loaded

func run_headless_training_if_requested() -> bool:
	if "--train-ai" not in OS.get_cmdline_user_args():
		return false
	if DisplayServer.get_name() != "headless":
		return _fail_headless_training("Start training with the --headless option.")
	if TRAINING_ENABLED != 1:
		return _fail_headless_training("TRAINING_ENABLED is 0; enable it before training.")
	if _lua_state == null or _utility == null:
		return _fail_headless_training("Lua utility AI is not initialized.")

	var trainer_result: Variant = _lua_state.do_file(TRAINER_SCRIPT_PATH)
	if trainer_result is LuaError:
		return _fail_headless_training("Failed to load trainer.lua: %s" % trainer_result.message)
	if not trainer_result is LuaTable:
		return _fail_headless_training("trainer.lua did not return a Lua table.")
	var train_function: Variant = (trainer_result as LuaTable).get("train")
	if not train_function is LuaFunction:
		return _fail_headless_training("trainer.lua has no train function.")

	var factions := [OUTER_FACTION_2_ID, OUTER_FACTION_3_ID, OUTER_FACTION_4_ID]
	for index in range(factions.size()):
		var faction_id: String = factions[index]
		var training_seed := int(
			(GameDatabase.world_seed & 0x7fffffff) + index * 7919
		) % 2147483647
		var run_result: Variant = (train_function as LuaFunction).invoke(
			_utility,
			GameDatabase.get_ai_observations(faction_id),
			TRAINING_GENERATIONS,
			training_seed
		)
		if run_result is LuaError:
			return _fail_headless_training(
				"Training failed for %s: %s" % [faction_id, run_result.message]
			)
		if not run_result is LuaTable:
			return _fail_headless_training("Trainer returned invalid results for %s." % faction_id)

		var result_table := run_result as LuaTable
		var weights_result: Variant = result_table.get("weights")
		if not weights_result is LuaTable:
			return _fail_headless_training("Trainer returned invalid weights for %s." % faction_id)
		var weights := (weights_result as LuaTable).to_dictionary()
		var fitness := float(result_table.get("fitness", 0.0))
		if not GameDatabase.save_ai_weights(faction_id, weights, fitness):
			return _fail_headless_training("Could not save trained weights for %s." % faction_id)
		_weights_by_faction[faction_id] = weights
		print(
			"AI training complete: faction=%s fitness=%.4f generations=%d"
			% [faction_id, fitness, TRAINING_GENERATIONS]
		)

	get_tree().quit(0)
	return true

func _fail_headless_training(message: String) -> bool:
	push_error("AISystem: " + message)
	get_tree().quit(1)
	return true

func _get_faction_weights(faction_id: String) -> Dictionary:
	if not _weights_by_faction.has(faction_id):
		_weights_by_faction[faction_id] = GameDatabase.get_ai_weights(faction_id)
	return _weights_by_faction[faction_id]

func observe_player_behavior(behavior: String, player_position: Vector3) -> void:
	if TRAINING_ENABLED != 1:
		return
	for node in get_tree().get_nodes_in_group("npc_ships"):
		if not is_instance_valid(node) or not node is NPCShip:
			continue
		var observer := node as NPCShip
		var sensor_range := maxf(observer.sensor_range, 0.0)
		if sensor_range == 0.0:
			continue
		if observer.global_position.distance_squared_to(player_position) > sensor_range * sensor_range:
			continue
		GameDatabase.record_ai_observation(observer.faction_id, behavior)

func get_tactical_priorities(observer: Node3D) -> Dictionary:
	if not is_instance_valid(observer) or not observer is NPCShip:
		push_error("AISystem: Tactical priorities require a valid faction NPC observer.")
		return {}
	if _utility == null:
		push_error("AISystem: Lua utility AI is not initialized.")
		return {}
	var calculate: Variant = _utility.get("calculate_priorities")
	if not calculate is LuaFunction:
		push_error("AISystem: Lua utility AI has no calculate_priorities function.")
		return {}
	var faction_ship := observer as NPCShip
	var observations := GameDatabase.get_ai_observations(faction_ship.faction_id)
	var result: Variant = (calculate as LuaFunction).invoke(
		observer, observations, _get_faction_weights(faction_ship.faction_id)
	)
	if result is LuaError:
		push_error("AISystem: Utility evaluation failed: %s" % result.message)
		return {}
	if not result is LuaTable:
		push_error("AISystem: Utility AI returned an invalid priority table.")
		return {}
	return (result as LuaTable).to_dictionary()

func choose_tactic(observer: NPCShip, distance: float, alignment: float,
		target_shield_active: bool, target_hull_ratio: float, target_warping: bool) -> String:
	if not is_instance_valid(observer):
		push_error("AISystem: Tactical decisions require a valid NPC observer.")
		return "hold"
	if is_faction_peaceful(observer.faction_id):
		return "evade" if observer.is_under_attack() else "hold"
	if _utility == null:
		push_error("AISystem: Lua utility AI is not initialized.")
		return "hold"
	var choose: Variant = _utility.get("choose_tactic")
	if not choose is LuaFunction:
		push_error("AISystem: Lua utility AI has no choose_tactic function.")
		return "hold"
	var result: Variant = (choose as LuaFunction).invoke(
		observer,
		distance,
		alignment,
		target_shield_active,
		target_hull_ratio,
		target_warping,
		get_tactical_priorities(observer),
		_get_faction_weights(observer.faction_id)
	)
	if result is LuaError:
		push_error("AISystem: Tactical decision failed: %s" % result.message)
		return "hold"
	if not result is String:
		push_error("AISystem: Lua utility AI returned an invalid tactical decision.")
		return "hold"
	return result
