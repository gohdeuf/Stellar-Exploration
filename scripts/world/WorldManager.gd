class_name WorldManager
extends Node3D

var star_scene:             PackedScene = preload("res://scenes/Star.tscn")
var planet_scene:           PackedScene = preload("res://scenes/Planet.tscn")
var moon_scene:             PackedScene = preload("res://scenes/Moon.tscn")
var station_scene:          PackedScene = preload("res://scenes/Station.tscn")
var main_station_scene:     PackedScene = preload("res://scenes/station_parts/MainStationPart.tscn")
var fusion_core_scene:      PackedScene = preload("res://scenes/station_parts/FusionCore.tscn")
var am_factory_small_scene: PackedScene = preload("res://scenes/station_parts/AntimatterFactorySmall.tscn")
var am_factory_big_scene:   PackedScene = preload("res://scenes/station_parts/AntimatterFactoryBig.tscn")
var mining_drill_scene:     PackedScene = preload("res://scenes/station_parts/MiningDrill.tscn")
var refinery_scene:         PackedScene = preload("res://scenes/station_parts/DurasteelRefinery.tscn")
var npc_ship_scene:         PackedScene = preload("res://scenes/NPCShip.tscn")
const SECTOR_UTILS := preload("res://scripts/autoload/SectorUtils.gd")

var player: Node3D
var nebula_shader: Shader
var _nebula_material: Material
var _current_sector_id: String = ""
var _loaded_sectors: Dictionary = {}

func set_player(node: Node3D) -> void: player = node
func set_nebula_shader(shader: Shader) -> void:
	nebula_shader = shader
	_nebula_material = null

func get_sector_container(sector_id: String) -> Node3D:
	return _loaded_sectors.get(sector_id, null)

func is_position_in_nebula(position: Vector3) -> bool:
	for sector_id in _loaded_sectors:
		var container: Node3D = _loaded_sectors[sector_id]
		for child in container.get_children():
			if not child is FogVolume:
				continue
			var volume := child as FogVolume
			var radii: Vector3 = volume.size * 0.5
			if radii.x <= 0.0 or radii.y <= 0.0 or radii.z <= 0.0:
				continue
			var local_position: Vector3 = volume.global_transform.affine_inverse() * position
			var normalized_position := Vector3(
				local_position.x / radii.x,
				local_position.y / radii.y,
				local_position.z / radii.z)
			if normalized_position.length_squared() <= 1.0:
				return true
	return false

func _process(_delta: float) -> void:
	if player == null: return
	var coords: Vector3i  = WorldCoordinates.to_sector_coords(player.global_position)
	var sector_id: String = SECTOR_UTILS.sector_coords_to_id(coords.x, coords.y, coords.z)
	if sector_id != _current_sector_id:
		_current_sector_id = sector_id; _on_sector_changed(sector_id)

func _on_sector_changed(center_sector_id: String) -> void:
	var needed: Array = SECTOR_UTILS.neighbor_sector_ids(center_sector_id)
	var needed_set := {}
	for id in needed:
		needed_set[id] = true
		if not _loaded_sectors.has(id): _load_sector(id)
	var to_unload: Array = []
	for id in _loaded_sectors.keys():
		if not needed_set.has(id): to_unload.append(id)
	for id in to_unload: _unload_sector(id)
	_ensure_faction_ship(center_sector_id)

func _load_sector(sector_id: String) -> void:
	var container := Node3D.new(); container.name = sector_id
	add_child(container); _loaded_sectors[sector_id] = container
	GameDatabase.mark_sector_discovered(sector_id)
	var system: Dictionary = SectorGenerator.ensure_sector_generated(sector_id)
	_add_sector_nebula(container, sector_id)
	if system.is_empty(): return

	var star := star_scene.instantiate(); container.add_child(star)
	star.global_position = WorldCoordinates.to_local_position(system["position"])
	star.set_system_name(system["name"])

	for pd in system["planets"]:
		var planet := planet_scene.instantiate(); container.add_child(planet)
		planet.setup(pd, star)
		for md in pd.get("moons", []):
			var moon := moon_scene.instantiate(); container.add_child(moon)
			moon.name = String(md["name"]).replace(" ", "_")
			moon.moon_display_name = String(md["name"])
			# Mondradius aus Daten – echte Proportionen (Erde=4.0, Luna=1.1, Ganymed=1.6 usw.)
			var moon_r: float = float(md.get("radius", 0.8))
			moon.setup(planet, float(md["orbit_radius"]), float(md["angular_speed_deg"]), moon_r)

	var sector_save := GameDatabase.load_sector_data(sector_id)

	for sd in sector_save.get("stations", []):
		var inst: Node3D = _instantiate_station_part(sd.get("type","station"))
		container.add_child(inst)
		var station_world_position := Vector3(
			float(sd.get("pos_x",0)), float(sd.get("pos_y",0)), float(sd.get("pos_z",0)))
		inst.global_position = WorldCoordinates.to_local_position(station_world_position)

	for os_data in sector_save.get("orbital_stations", []):
		var planet_name: String = str(os_data.get("planet_name",""))
		var planet_node: Node3D = _find_planet_by_name(container, planet_name)
		if planet_node == null: continue
		var orbiter := StationOrbiter.new(); container.add_child(orbiter)
		orbiter.orbit_id = str(os_data.get("orbit_id",""))
		orbiter.setup(
			planet_node,
			float(os_data.get("orbit_radius",   50.0)),
			float(os_data.get("orbit_angle_deg",  0.0)),
			float(os_data.get("orbit_speed_deg",  0.2)))
		for pd2 in os_data.get("parts", []):
			var part_inst: Node3D = _instantiate_station_part(pd2.get("type","station"))
			orbiter.add_child(part_inst)
			part_inst.position = Vector3(
				float(pd2.get("off_x",0.0)), float(pd2.get("off_y",0.0)), float(pd2.get("off_z",0.0)))

	var saved_ships: Array = sector_save.get("ships", [])
	var migrated_ships := false
	var territory_faction := AISystem.get_faction_for_sector(sector_id)
	for ship_index in range(saved_ships.size()):
		var sh: Dictionary = saved_ships[ship_index]
		if not sh.has("ship_id") or not sh.has("npc_role"):
			if not sh.has("ship_id"):
				sh["ship_id"] = "%s_npc_%d" % [sector_id, ship_index]
			sh["npc_role"] = "faction_ship"
			saved_ships[ship_index] = sh
			migrated_ships = true
		elif str(sh.get("npc_role", "")) == "hostile":
			sh["npc_role"] = "faction_ship"
			migrated_ships = true
		var saved_faction := str(sh.get("faction_id", ""))
		if saved_faction.is_empty() or (
			saved_faction == "frontier_raiders" and territory_faction != "frontier_raiders"
		):
			sh["faction_id"] = territory_faction
			migrated_ships = true
		saved_ships[ship_index] = sh
		if bool(sh.get("destroyed", false)):
			continue
		var npc := npc_ship_scene.instantiate() as NPCShip
		npc.faction_id = territory_faction if saved_faction.is_empty() else str(sh["faction_id"])
		npc.ship_id = str(sh.get("ship_id", "%s_npc_%d" % [sector_id, ship_index]))
		npc.sector_id = sector_id
		npc.sensor_range = float(sh.get("sensor_range", npc.sensor_range))
		npc.hull_type = int(sh.get("hull_type", npc.hull_type))
		npc.max_health = float(sh.get("max_health", npc.max_health))
		npc.health = float(sh.get("health", npc.health))
		container.add_child(npc)
		var npc_world_position := Vector3(
			float(sh.get("pos_x",0)), float(sh.get("pos_y",0)), float(sh.get("pos_z",0)))
		npc.global_position = WorldCoordinates.to_local_position(npc_world_position)
	if migrated_ships:
		sector_save["ships"] = saved_ships
		GameDatabase.save_sector_data(sector_id, sector_save)

func _ensure_faction_ship(sector_id: String) -> void:
	var system := SectorGenerator.ensure_sector_generated(sector_id)
	if system.is_empty():
		return
	var sector_data := GameDatabase.load_sector_data(sector_id)
	for saved_ship in sector_data.get("ships", []):
		if str(saved_ship.get("npc_role", "")) in ["hostile", "faction_ship"]:
			return
	var container := _loaded_sectors.get(sector_id) as Node3D
	if container == null:
		return

	var ship_id := "patrol_%s" % sector_id
	var faction_id := AISystem.get_faction_for_sector(sector_id)
	var hull_type := posmod(SECTOR_UTILS.seed_for_sector(GameDatabase.world_seed, ship_id), 3)
	var spawn_position: Vector3 = system.get("position", Vector3.ZERO) + Vector3(700.0, 300.0, 0.0)
	var npc := npc_ship_scene.instantiate() as NPCShip
	npc.faction_id = faction_id
	npc.ship_id = ship_id
	npc.sector_id = sector_id
	npc.hull_type = hull_type
	npc.sensor_range = NPCShip.SENSOR_RANGE_DEFAULT
	container.add_child(npc)
	npc.global_position = WorldCoordinates.to_local_position(spawn_position)
	GameDatabase.add_ship(sector_id, {
		"ship_id": ship_id,
		"npc_role": "faction_ship",
		"faction_id": npc.faction_id,
		"sensor_range": npc.sensor_range,
		"hull_type": npc.hull_type,
		"health": npc.health,
		"max_health": npc.max_health,
		"pos_x": spawn_position.x,
		"pos_y": spawn_position.y,
		"pos_z": spawn_position.z,
	})

func _add_sector_nebula(container: Node3D, sector_id: String) -> void:
	var nebulae: Array[Dictionary] = SectorGenerator.get_sector_nebulae(sector_id)
	for index in range(nebulae.size()):
		var nebula: Dictionary = nebulae[index]
		var volume := FogVolume.new()
		volume.name = "NebulaFogVolume_%d" % index
		volume.shape = RenderingServer.FOG_VOLUME_SHAPE_ELLIPSOID
		volume.size = nebula["size"]
		volume.material = _get_nebula_material()
		container.add_child(volume)
		volume.global_position = WorldCoordinates.to_local_position(nebula["position"])

func _get_nebula_material() -> Material:
	if _nebula_material != null:
		return _nebula_material

	if nebula_shader != null:
		var shader_material := ShaderMaterial.new()
		shader_material.shader = nebula_shader
		_nebula_material = shader_material
	else:
		var fog_material := FogMaterial.new()
		fog_material.albedo = Color(0.42, 0.52, 0.72)
		fog_material.density = 0.04
		_nebula_material = fog_material

	return _nebula_material

func _find_planet_by_name(container: Node3D, planet_name: String) -> Node3D:
	for child in container.get_children():
		if not child is Planet: continue
		if (child as Planet).planet_data.get("name","") == planet_name: return child
	return null

func _instantiate_station_part(part_type: String) -> Node3D:
	var scene := station_scene
	match part_type:
		"main_station":     scene = main_station_scene
		"fusion_core":      scene = fusion_core_scene
		"am_factory_small": scene = am_factory_small_scene
		"am_factory_big":   scene = am_factory_big_scene
		"mining_drill":     scene = mining_drill_scene
		"refinery":         scene = refinery_scene
	return scene.instantiate()

func _unload_sector(sector_id: String) -> void:
	var container: Node3D = _loaded_sectors.get(sector_id)
	if container == null: return
	_save_sector_npc_ships(container)
	_save_sector_planet_resources(sector_id, container)
	_save_orbital_station_angles(sector_id, container)
	container.queue_free(); _loaded_sectors.erase(sector_id)

func _save_sector_planet_resources(sector_id: String, container: Node3D) -> void:
	for child in container.get_children():
		if not child is Planet: continue
		var p: Planet = child as Planet
		GameDatabase.save_planet_state(sector_id, p.planet_data["name"],
			p.planet_data["resources"]["current"],
			p.planet_data.get("deuterium",{}).get("current",0.0))

func _save_orbital_station_angles(sector_id: String, container: Node3D) -> void:
	for child in container.get_children():
		if not child.is_in_group("station_orbiters"): continue
		GameDatabase.save_orbital_station_angle(
			sector_id, str(child.get("orbit_id")), float(child.get("orbit_angle_deg")))

func save_all_sector_resources() -> void:
	for sector_id in _loaded_sectors.keys():
		var container: Node3D = _loaded_sectors[sector_id]
		if container == null: continue
		_save_sector_npc_ships(container)
		_save_sector_planet_resources(sector_id, container)
		_save_orbital_station_angles(sector_id, container)

func _save_sector_npc_ships(container: Node3D) -> void:
	for child in container.get_children():
		if child is NPCShip:
			(child as NPCShip).save_state()