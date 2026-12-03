class_name GalaxyMap
extends Control

const MAP_SCALE := 0.05
const DEFAULT_CAMERA_DISTANCE := 260.0
const GRID_SPACING := 25.0
const GRID_HALF_SIZE := 250.0

enum DragMode { NONE, ORBIT, PAN }

signal course_selected(target_name: String, world_position: Vector3)

@export var refresh_interval: float = 5.0

@onready var _viewport_container: SubViewportContainer = $ViewportContainer
@onready var _subviewport: SubViewport = $ViewportContainer/SubViewport
@onready var _map_world: Node3D = $ViewportContainer/SubViewport/MapWorld
@onready var _camera: Camera3D = $ViewportContainer/SubViewport/MapWorld/Camera3D

var player: Node3D
var _systems: Array = []
var _systems_by_id: Dictionary = {}
var _systems_revision: String = ""
var _discovered_sector_ids: Array[String] = []
var _discovered_sector_revision := -1
var _zoom: float = 1.0
var _camera_base_distance: float = DEFAULT_CAMERA_DISTANCE
var _camera_target: Vector3 = Vector3.ZERO
var _last_map_origin: Vector3 = Vector3.ZERO
var _map_origin_initialized := false
var _camera_yaw: float = deg_to_rad(35.0)
var _camera_pitch: float = deg_to_rad(28.0)
var _drag_mode: int = DragMode.NONE
var _refresh_timer: float = 0.0
var _planet_refresh_timer: float = 0.0
var _last_height_reference: float = INF
var _last_planet_cache_position: Vector3 = Vector3.ZERO

var _map_content: Node3D
var _system_root: Node3D
var _nebula_root: Node3D
var _station_root: Node3D
var _planet_root: Node3D
var _enemy_root: Node3D
var _reference_grid: MeshInstance3D
var _axis_root: Node3D
var _height_guides: MeshInstance3D
var _player_marker: Node3D
var _planet_markers: Array = []
var _station_markers: Array = []
var _system_markers: Array = []
var _enemy_markers: Dictionary = {}
var _readout: Label
var _nebula_toggle_button: Button
var _enemy_toggle_button: Button
var _search_line_edit: LineEdit
var _search_button: Button
var _search_results_panel: PanelContainer
var _search_results_list: VBoxContainer
var _faction_legend_labels: Array[Label] = []
var _nebula_markers_visible := true
var _enemy_markers_visible := false
var _course_root: Node3D
var _course_marker: MeshInstance3D
var _course_line: MeshInstance3D
var _course_world_position := Vector3.ZERO
var _has_course := false
var _enemy_refresh_timer := 0.0

func _ready() -> void:
	_set_map_visible(false)
	mouse_filter = Control.MOUSE_FILTER_PASS
	_map_content = Node3D.new()
	_map_content.name = "MapContent"
	_map_world.add_child(_map_content)
	_system_root = Node3D.new(); _system_root.name = "Systems"
	_nebula_root = Node3D.new(); _nebula_root.name = "Nebulae"
	_station_root = Node3D.new(); _station_root.name = "Stations"
	_planet_root = Node3D.new(); _planet_root.name = "Planets"
	_enemy_root = Node3D.new(); _enemy_root.name = "Enemies"
	_map_content.add_child(_system_root)
	_map_content.add_child(_nebula_root)
	_map_content.add_child(_station_root)
	_map_content.add_child(_planet_root)
	_map_content.add_child(_enemy_root)
	_build_course_marker()
	_build_reference_grid()
	_build_axes()
	_build_player_marker()
	_camera.fov = 55.0
	_camera.near = 0.1
	_camera.far = 100000.0
	_create_hud()
	resized.connect(_sync_viewport_size)
	_sync_viewport_size()
	SectorGenerator.system_updated.connect(_on_system_updated)
	_refresh_systems(true)
	_update_camera()

func set_player(node: Node3D) -> void:
	player = node
	_update_map_origin()
	_rebuild_nebula_markers()
	_rebuild_station_markers()
	_rebuild_planet_markers()
	_rebuild_height_guides()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_map"):
		_set_map_visible(not visible)
		get_viewport().set_input_as_handled()
		return
	if not visible or not event is InputEventKey:
		return
	var key_event := event as InputEventKey
	if key_event.pressed and not key_event.echo and key_event.keycode == KEY_HOME:
		_fit_map_to_discovered()
		_camera_yaw = deg_to_rad(35.0)
		_camera_pitch = deg_to_rad(28.0)
		_update_camera()
		get_viewport().set_input_as_handled()

func _set_map_visible(map_visible: bool) -> void:
	visible = map_visible
	_viewport_container.visible = map_visible
	_subviewport.render_target_update_mode = (
		SubViewport.UPDATE_ALWAYS if map_visible else SubViewport.UPDATE_DISABLED)
	if map_visible:
		_refresh_systems()
		_fit_map_to_discovered()
		if _enemy_markers_visible:
			_refresh_enemy_markers()
	elif _search_results_panel != null:
		_search_results_panel.visible = false

func _gui_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.button_index == MOUSE_BUTTON_LEFT:
			_drag_mode = DragMode.ORBIT if mouse_event.pressed else DragMode.NONE
		elif mouse_event.button_index == MOUSE_BUTTON_RIGHT:
			_drag_mode = DragMode.PAN if mouse_event.pressed else DragMode.NONE
			if not mouse_event.pressed: _rebuild_planet_markers()
		elif mouse_event.button_index == MOUSE_BUTTON_MIDDLE and mouse_event.pressed:
			_select_course_at(mouse_event.position)
		elif mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom = clampf(_zoom * 1.12, 0.1, 20.0)
			_rebuild_planet_markers()
		elif mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom = clampf(_zoom / 1.12, 0.1, 20.0)
			_rebuild_planet_markers()
		_update_camera()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _drag_mode == DragMode.ORBIT:
			_camera_yaw -= motion.relative.x * 0.005
			_camera_pitch = clampf(_camera_pitch - motion.relative.y * 0.005, deg_to_rad(-78.0), deg_to_rad(78.0))
			_update_camera()
		elif _drag_mode == DragMode.PAN:
			var drag_scale: float = _camera_distance() * 0.002
			_camera_target += (-_camera.global_transform.basis.x * motion.relative.x \
				+ _camera.global_transform.basis.y * motion.relative.y) * drag_scale
			_update_camera()
		get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	if not visible: return
	_sync_viewport_size()
	_update_map_origin()
	_update_camera()
	_update_station_positions()
	_update_planet_positions()
	if _enemy_markers_visible:
		_enemy_refresh_timer += delta
		if _enemy_refresh_timer >= 0.25:
			_enemy_refresh_timer = 0.0
			_refresh_enemy_markers()
	_update_course_marker()
	_update_readout()
	_refresh_timer += delta
	_planet_refresh_timer += delta
	if _refresh_timer >= refresh_interval:
		_refresh_timer = 0.0
		_refresh_systems()
		_rebuild_station_markers()
		_rebuild_nebula_markers()
		_rebuild_height_guides()
	if player != null and absf(player.global_position.y - _last_height_reference) > 100.0:
		_rebuild_height_guides()
	if _planet_refresh_timer >= 0.75:
		_planet_refresh_timer = 0.0
		if player != null and player.global_position.distance_to(_last_planet_cache_position) > 100.0:
			_rebuild_planet_markers()

func _refresh_systems(force: bool = false) -> void:
	var revision: String = GameDatabase.get_system_revision()
	var sector_revision: int = GameDatabase.get_discovered_sector_revision()
	if not force and revision == _systems_revision \
	and sector_revision == _discovered_sector_revision:
		return
	_systems_revision = revision
	_discovered_sector_revision = sector_revision
	_systems_by_id.clear()
	for system_data in GameDatabase.get_all_systems():
		_systems_by_id[system_data["system_id"]] = system_data
	_systems = _systems_by_id.values()
	_sync_discovered_sector_ids()
	_rebuild_system_markers()
	_rebuild_planet_markers()
	_rebuild_station_markers()
	_rebuild_height_guides()
	if visible:
		_fit_map_to_discovered()

func _on_system_updated(system_data: Dictionary) -> void:
	var system_id: String = system_data.get("system_id", "")
	if system_id.is_empty(): return
	_systems_by_id[system_id] = system_data
	_systems = _systems_by_id.values()
	_systems_revision = GameDatabase.get_system_revision()
	_discovered_sector_revision = GameDatabase.get_discovered_sector_revision()
	_sync_discovered_sector_ids()
	_rebuild_system_markers()
	_rebuild_planet_markers()
	_rebuild_height_guides()
	if visible:
		_fit_map_to_discovered()

func _sync_discovered_sector_ids() -> void:
	_discovered_sector_ids = GameDatabase.get_discovered_sector_ids()
	for system_data in _systems:
		var sector_id := str(system_data.get("sector_id", ""))
		if not sector_id.is_empty() and sector_id not in _discovered_sector_ids:
			_discovered_sector_ids.append(sector_id)

func _rebuild_system_markers() -> void:
	_clear_children(_system_root)
	_system_markers.clear()
	var system_sectors: Dictionary = {}
	for system_data in _systems:
		var system_position: Vector3 = system_data["position"]
		system_sectors[str(system_data.get("sector_id", ""))] = true
		var marker := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.75; sphere.height = 1.5
		sphere.radial_segments = 16; sphere.rings = 8
		marker.mesh = sphere
		marker.position = WorldCoordinates.to_local_position(system_position) * MAP_SCALE
		var faction_id := AISystem.get_faction_for_sector(str(system_data.get("sector_id", "")))
		var faction_color := AISystem.get_faction_color(faction_id)
		marker.material_override = _make_emissive_material(faction_color, 1.5)
		marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_system_root.add_child(marker)
		_system_markers.append({"node": marker, "system_data": system_data})
		var label := _make_label(str(system_data.get("name", "")), Color(1.0, 0.86, 0.62), 40, 0.055)
		label.position = Vector3(0.0, 1.8, 0.0)
		marker.add_child(label)
	for sector_id in _discovered_sector_ids:
		if system_sectors.has(sector_id):
			continue
		var coords: Vector3i = SectorUtils.sector_id_to_coords(sector_id)
		var sector_center := Vector3(coords) * SectorUtils.SECTOR_SIZE \
			+ Vector3.ONE * (float(SectorUtils.SECTOR_SIZE) * 0.5)
		var faction_id := AISystem.get_faction_for_sector(sector_id)
		var faction_color := AISystem.get_faction_color(faction_id)
		var marker := MeshInstance3D.new()
		var sector_mesh := BoxMesh.new()
		sector_mesh.size = Vector3.ONE * 10.0
		marker.mesh = sector_mesh
		marker.position = WorldCoordinates.to_local_position(sector_center) * MAP_SCALE
		marker.material_override = _make_emissive_material(faction_color, 1.0)
		marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_system_root.add_child(marker)
		var sector_name := Locale.t("map.sector_marker", {
			"x": coords.x,
			"y": coords.y,
			"z": coords.z,
		})
		_system_markers.append({
			"node": marker,
			"system_data": {
				"name": sector_name,
				"position": sector_center,
				"sector_id": sector_id,
			},
		})
		var label := _make_label(sector_name, faction_color.lightened(0.25), 30, 0.04)
		label.position = Vector3(0.0, 0.8, 0.0)
		marker.add_child(label)

func _rebuild_nebula_markers() -> void:
	_clear_children(_nebula_root)
	if player == null:
		return
	var sector_coords := WorldCoordinates.to_sector_coords(player.global_position)
	var sector_id := SectorUtils.sector_coords_to_id(
		sector_coords.x, sector_coords.y, sector_coords.z)
	for nearby_sector_id in SectorUtils.neighbor_sector_ids(sector_id):
		for nebula in SectorGenerator.get_sector_nebulae(nearby_sector_id):
			var marker := Node3D.new()
			var sphere := SphereMesh.new()
			sphere.radius = 0.5
			sphere.height = 1.0
			sphere.radial_segments = 32
			sphere.rings = 16
			var cloud := MeshInstance3D.new()
			cloud.mesh = sphere
			var color: Color = nebula.get("color", Color(0.55, 0.55, 1.0))
			var cloud_material := StandardMaterial3D.new()
			cloud_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			cloud_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			cloud_material.albedo_color = Color(color.r, color.g, color.b, 0.28)
			cloud.material_override = cloud_material
			cloud.scale = nebula["size"] * MAP_SCALE
			cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			marker.add_child(cloud)
			marker.position = WorldCoordinates.to_local_position(nebula["position"]) * MAP_SCALE
			_nebula_root.add_child(marker)
			var label := _make_label(str(nebula.get("name", "Nebula")), color, 28, 0.045)
			label.position = Vector3(0.0, nebula["size"].y * MAP_SCALE * 0.5 + 0.6, 0.0)
			marker.add_child(label)

func _rebuild_station_markers() -> void:
	_clear_children(_station_root)
	_station_markers.clear()
	var sphere := SphereMesh.new()
	sphere.radius = 0.45; sphere.height = 0.9
	sphere.radial_segments = 12; sphere.rings = 6
	var station_material := _make_emissive_material(Color(0.2, 0.88, 0.88), 1.2)
	for station in get_tree().get_nodes_in_group("stations"):
		if not station is Node3D: continue
		var marker := MeshInstance3D.new()
		marker.mesh = sphere
		marker.material_override = station_material
		marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_station_root.add_child(marker)
		_station_markers.append({"node": marker, "station": station})

func _update_station_positions() -> void:
	for entry in _station_markers:
		var station: Node3D = entry["station"]
		var marker: MeshInstance3D = entry["node"]
		if is_instance_valid(station) and is_instance_valid(marker):
			marker.position = station.global_position * MAP_SCALE

func _refresh_enemy_markers() -> void:
	var active_markers: Dictionary = {}
	for node in get_tree().get_nodes_in_group("npc_ships"):
		if not is_instance_valid(node) or not node is NPCShip:
			continue
		var ship := node as NPCShip
		if AISystem.is_faction_peaceful(ship.faction_id):
			continue
		var ship_id := ship.get_instance_id()
		active_markers[ship_id] = true
		var marker_data: Dictionary = _enemy_markers.get(ship_id, {})
		var marker: MeshInstance3D = marker_data.get("marker", null)
		if not is_instance_valid(marker):
			marker = MeshInstance3D.new()
			var sphere := SphereMesh.new()
			sphere.radius = 12.0
			sphere.height = 24.0
			sphere.radial_segments = 16
			sphere.rings = 8
			marker.mesh = sphere
			marker.material_override = _make_emissive_material(Color(1.0, 0.16, 0.12), 2.0)
			marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_enemy_root.add_child(marker)
			var label := _make_label(Locale.t("map.enemy_marker"), Color(1.0, 0.42, 0.34), 36, 0.055)
			label.position = Vector3(0.0, 18.0, 0.0)
			marker.add_child(label)
		marker.position = WorldCoordinates.to_local_position(ship.global_position) * MAP_SCALE
		marker_data["marker"] = marker
		marker_data["ship"] = ship
		_enemy_markers[ship_id] = marker_data
	for ship_id in _enemy_markers.keys():
		if active_markers.has(ship_id):
			continue
		var marker_data: Dictionary = _enemy_markers[ship_id]
		var marker: MeshInstance3D = marker_data.get("marker", null)
		if is_instance_valid(marker):
			marker.queue_free()
		_enemy_markers.erase(ship_id)
	_enemy_root.visible = _enemy_markers_visible

func _toggle_enemy_markers() -> void:
	_enemy_markers_visible = not _enemy_markers_visible
	if _enemy_markers_visible:
		_refresh_enemy_markers()
	else:
		_enemy_root.visible = false
	_update_enemy_toggle_text()

func _rebuild_planet_markers() -> void:
	_clear_children(_planet_root)
	_planet_markers.clear()
	_planet_root.visible = _zoom > 4.0
	if not _planet_root.visible or player == null: return
	var player_map_position: Vector3 = player.global_position * MAP_SCALE
	var visible_radius: float = _camera_distance() * 2.5
	var sphere := SphereMesh.new()
	sphere.radius = 0.34; sphere.height = 0.68
	sphere.radial_segments = 12; sphere.rings = 6
	var planet_material := _make_emissive_material(Color(0.45, 0.8, 1.0), 1.0)
	for system_data in _systems:
		var system_position: Vector3 = system_data["position"]
		var local_system_position: Vector3 = WorldCoordinates.to_local_position(system_position)
		if (local_system_position * MAP_SCALE - player_map_position).distance_to(_camera_target) > visible_radius:
			continue
		for planet_data in system_data.get("planets", []):
			var marker := MeshInstance3D.new()
			marker.mesh = sphere
			marker.material_override = planet_material
			marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_planet_root.add_child(marker)
			var label := _make_label(str(planet_data.get("name", "")), Color(0.72, 0.88, 1.0), 28, 0.045)
			label.position = Vector3(0.0, 0.8, 0.0)
			marker.add_child(label)
			_planet_markers.append({
				"node": marker,
				"system_position": system_position,
				"planet_data": planet_data,
			})
	_last_planet_cache_position = player.global_position

func _update_planet_positions() -> void:
	for entry in _planet_markers:
		var marker: MeshInstance3D = entry["node"]
		if not is_instance_valid(marker): continue
		var planet_world_position: Vector3 = SectorGenerator.get_planet_position(entry["system_position"], entry["planet_data"])
		marker.position = WorldCoordinates.to_local_position(planet_world_position) * MAP_SCALE

func _select_course_at(screen_position: Vector2) -> void:
	var best_distance := 20.0
	var best_depth := INF
	var best_name := ""
	var best_world_position := Vector3.ZERO
	var candidates: Array[Dictionary] = []

	for entry in _system_markers:
		var data: Dictionary = entry["system_data"]
		candidates.append({
			"marker": entry["node"],
			"name": str(data.get("name", Locale.t("map.unknown_system"))),
			"world_position": data["position"],
		})
	for entry in _planet_markers:
		var planet_data: Dictionary = entry["planet_data"]
		var world_position: Vector3 = SectorGenerator.get_planet_position(
			entry["system_position"], planet_data)
		candidates.append({
			"marker": entry["node"],
			"name": str(planet_data.get("name", Locale.t("map.unknown_planet"))),
			"world_position": world_position,
		})
	for entry in _station_markers:
		var station: Node3D = entry["station"]
		if not is_instance_valid(station):
			continue
		candidates.append({
			"marker": entry["node"],
			"name": _get_station_name(station),
			"world_position": WorldCoordinates.to_world_position(station.global_position),
		})

	for candidate in candidates:
		var marker: Node3D = candidate["marker"]
		if not is_instance_valid(marker) or not marker.is_visible_in_tree() \
		or _camera.is_position_behind(marker.global_position):
			continue
		var marker_screen_position := _camera.unproject_position(marker.global_position)
		var screen_distance := marker_screen_position.distance_to(screen_position)
		if screen_distance > best_distance:
			continue
		var depth := _camera.global_position.distance_to(marker.global_position)
		if screen_distance < best_distance or depth < best_depth:
			best_distance = screen_distance
			best_depth = depth
			best_name = candidate["name"]
			best_world_position = candidate["world_position"]

	if best_name.is_empty():
		return
	_has_course = true
	_course_world_position = best_world_position
	_update_course_marker()
	course_selected.emit(best_name, best_world_position)
	get_viewport().set_input_as_handled()

func _get_station_name(station: Node3D) -> String:
	var part_names := {
		"res://scripts/entities/station_parts/MainStationPart.gd": "part.main_station",
		"res://scripts/entities/station_parts/DurasteelRefinery.gd": "part.refinery",
		"res://scripts/entities/station_parts/FusionCore.gd": "part.fusion_core",
		"res://scripts/entities/station_parts/AntimatterFactoryBig.gd": "part.am_factory_big",
		"res://scripts/entities/station_parts/AntimatterFactorySmall.gd": "part.am_factory_small",
		"res://scripts/entities/station_parts/StorageContainer.gd": "part.storage_container",
		"res://scripts/entities/station_parts/MiningDrill.gd": "part.mining_drill",
	}
	var script: Script = station.get_script()
	var locale_key: String = part_names.get(script.resource_path, "")
	return Locale.t(locale_key) if not locale_key.is_empty() else station.name

func _build_course_marker() -> void:
	_course_root = Node3D.new()
	_course_root.name = "Course"
	_course_root.visible = false
	_map_content.add_child(_course_root)
	_course_marker = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 1.4
	sphere.height = 2.8
	sphere.radial_segments = 20
	sphere.rings = 12
	_course_marker.mesh = sphere
	_course_marker.material_override = _make_emissive_material(Color(0.25, 1.0, 0.95), 3.0)
	_course_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_course_root.add_child(_course_marker)
	var line_mesh := ImmediateMesh.new()
	_course_line = MeshInstance3D.new()
	_course_line.mesh = line_mesh
	_course_line.material_override = _make_unshaded_material(Color(0.25, 1.0, 0.95, 0.8))
	_course_root.add_child(_course_line)

func _update_course_marker() -> void:
	if not _has_course or player == null or _course_root == null:
		return
	_course_root.visible = true
	var target_local := WorldCoordinates.to_local_position(_course_world_position)
	_course_marker.position = target_local * MAP_SCALE
	var mesh := _course_line.mesh as ImmediateMesh
	mesh.clear_surfaces()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	mesh.surface_add_vertex(player.global_position * MAP_SCALE)
	mesh.surface_add_vertex(target_local * MAP_SCALE)
	mesh.surface_end()

func _rebuild_height_guides() -> void:
	if player == null or _height_guides == null: return
	if _systems.is_empty():
		_height_guides.mesh = null
		return
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var reference_y: float = player.global_position.y * MAP_SCALE
	for system_data in _systems:
		var system_map_position: Vector3 = WorldCoordinates.to_local_position(system_data["position"]) * MAP_SCALE
		if absf(system_map_position.y - reference_y) < 0.05: continue
		mesh.surface_add_vertex(Vector3(system_map_position.x, reference_y, system_map_position.z))
		mesh.surface_add_vertex(system_map_position)
	mesh.surface_end()
	_height_guides.mesh = mesh
	_last_height_reference = player.global_position.y

func _build_reference_grid() -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var steps: int = int(GRID_HALF_SIZE / GRID_SPACING)
	for index in range(-steps, steps + 1):
		var offset: float = float(index) * GRID_SPACING
		mesh.surface_add_vertex(Vector3(offset, 0.0, -GRID_HALF_SIZE))
		mesh.surface_add_vertex(Vector3(offset, 0.0, GRID_HALF_SIZE))
		mesh.surface_add_vertex(Vector3(-GRID_HALF_SIZE, 0.0, offset))
		mesh.surface_add_vertex(Vector3(GRID_HALF_SIZE, 0.0, offset))
	mesh.surface_end()
	_reference_grid = MeshInstance3D.new()
	_reference_grid.mesh = mesh
	_reference_grid.material_override = _make_unshaded_material(Color(0.22, 0.36, 0.42, 0.32))
	_map_content.add_child(_reference_grid)
	_height_guides = MeshInstance3D.new()
	_height_guides.name = "SystemHeightGuides"
	_height_guides.material_override = _make_unshaded_material(Color(0.35, 0.72, 0.9, 0.42))
	_map_content.add_child(_height_guides)

func _build_axes() -> void:
	_axis_root = Node3D.new()
	_axis_root.name = "Axes"
	_map_content.add_child(_axis_root)
	_add_axis_line(Vector3.ZERO, Vector3(45.0, 0.0, 0.0), Color(1.0, 0.32, 0.26))
	_add_axis_line(Vector3.ZERO, Vector3(0.0, 45.0, 0.0), Color(0.35, 0.95, 0.58))
	_add_axis_line(Vector3.ZERO, Vector3(0.0, 0.0, 45.0), Color(0.32, 0.68, 1.0))
	for axis in ["X", "Y", "Z"]:
		var label := _make_label(axis, Color(0.88, 0.95, 1.0), 32, 0.07)
		match axis:
			"X": label.position = Vector3(48.0, 0.0, 0.0)
			"Y": label.position = Vector3(0.0, 48.0, 0.0)
			"Z": label.position = Vector3(0.0, 0.0, 48.0)
		_axis_root.add_child(label)

func _add_axis_line(start: Vector3, finish: Vector3, color: Color) -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	mesh.surface_add_vertex(start)
	mesh.surface_add_vertex(finish)
	mesh.surface_end()
	var line := MeshInstance3D.new()
	line.mesh = mesh
	line.material_override = _make_unshaded_material(color)
	_axis_root.add_child(line)

func _build_player_marker() -> void:
	_player_marker = Node3D.new()
	_player_marker.name = "PlayerMarker"
	_map_content.add_child(_player_marker)
	var arrow := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0; cone.bottom_radius = 0.52; cone.height = 1.6
	arrow.mesh = cone
	arrow.rotation_degrees.x = -90.0
	arrow.material_override = _make_emissive_material(Color(0.3, 1.0, 0.55), 1.6)
	arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_player_marker.add_child(arrow)
	var label := _make_label("YOU", Color(0.55, 1.0, 0.72), 34, 0.06)
	label.position = Vector3(0.0, 1.3, 0.0)
	_player_marker.add_child(label)

func _create_hud() -> void:
	var overlay := Control.new()
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.z_index = 1
	add_child(overlay)
	var toolbar := HBoxContainer.new()
	toolbar.anchor_left = 1.0
	toolbar.anchor_right = 1.0
	toolbar.offset_left = -670.0
	toolbar.offset_right = -14.0
	toolbar.offset_top = 14.0
	toolbar.offset_bottom = 54.0
	toolbar.add_theme_constant_override("separation", 8)
	toolbar.mouse_filter = Control.MOUSE_FILTER_PASS
	toolbar.z_index = 2
	overlay.add_child(toolbar)
	_search_line_edit = LineEdit.new()
	_search_line_edit.custom_minimum_size = Vector2(220.0, 40.0)
	_search_line_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_line_edit.text_submitted.connect(func(_text: String) -> void: _search_map_targets())
	toolbar.add_child(_search_line_edit)
	_search_button = Button.new()
	_search_button.custom_minimum_size = Vector2(86.0, 40.0)
	_search_button.pressed.connect(_search_map_targets)
	toolbar.add_child(_search_button)
	_enemy_toggle_button = Button.new()
	_enemy_toggle_button.custom_minimum_size = Vector2(145.0, 40.0)
	_enemy_toggle_button.pressed.connect(_toggle_enemy_markers)
	toolbar.add_child(_enemy_toggle_button)
	_nebula_toggle_button = Button.new()
	_nebula_toggle_button.custom_minimum_size = Vector2(150.0, 40.0)
	_nebula_toggle_button.pressed.connect(_toggle_nebula_markers)
	toolbar.add_child(_nebula_toggle_button)
	_search_results_panel = PanelContainer.new()
	_search_results_panel.anchor_left = 1.0
	_search_results_panel.anchor_right = 1.0
	_search_results_panel.offset_left = -360.0
	_search_results_panel.offset_right = -14.0
	_search_results_panel.offset_top = 62.0
	_search_results_panel.offset_bottom = 342.0
	_search_results_panel.z_index = 3
	_search_results_panel.visible = false
	overlay.add_child(_search_results_panel)
	var search_scroll := ScrollContainer.new()
	search_scroll.custom_minimum_size = Vector2(346.0, 260.0)
	_search_results_panel.add_child(search_scroll)
	_search_results_list = VBoxContainer.new()
	_search_results_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_scroll.add_child(_search_results_list)
	_readout = Label.new()
	_readout.add_theme_color_override("font_color", Color(0.82, 0.91, 0.94))
	_readout.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.9))
	_readout.add_theme_constant_override("shadow_offset_x", 1)
	_readout.add_theme_constant_override("shadow_offset_y", 1)
	_readout.size = Vector2(900.0, 32.0)
	_readout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(_readout)
	_create_faction_legend(overlay)
	_update_nebula_toggle_text()
	_update_enemy_toggle_text()
	_update_enemy_marker_labels()
	_update_search_texts()
	Locale.language_changed.connect(func(_language: String) -> void:
		_update_nebula_toggle_text()
		_update_enemy_toggle_text()
		_update_search_texts()
		_update_faction_legend_text()
	)

func _update_search_texts() -> void:
	if _search_line_edit != null:
		_search_line_edit.placeholder_text = Locale.t("map.search_placeholder")
	if _search_button != null:
		_search_button.text = Locale.t("map.search_button")
	if _search_results_panel != null and _search_results_panel.visible:
		_search_map_targets()

func _search_map_targets() -> void:
	var query := _search_line_edit.text.strip_edges().to_lower()
	if query.is_empty():
		_search_results_panel.visible = false
		return
	var matches: Array[Dictionary] = []
	for system_data in _systems:
		var system_name := str(system_data.get("name", ""))
		if system_name.to_lower().contains(query):
			matches.append({
				"name": system_name,
				"system_name": system_name,
				"kind": "system",
				"position": system_data["position"],
			})
		for planet_data in system_data.get("planets", []):
			var planet_name := str(planet_data.get("name", ""))
			if not planet_name.to_lower().contains(query):
				continue
			matches.append({
				"name": planet_name,
				"system_name": system_name,
				"kind": "planet",
				"position": SectorGenerator.get_planet_position(
					system_data["position"], planet_data
				),
			})
	matches.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_exact := str(a["name"]).to_lower() == query
		var b_exact := str(b["name"]).to_lower() == query
		if a_exact != b_exact:
			return a_exact
		return str(a["name"]).to_lower() < str(b["name"]).to_lower()
	)
	_clear_children(_search_results_list)
	if matches.is_empty():
		var empty_label := Label.new()
		empty_label.text = Locale.t("map.search_no_results")
		_search_results_list.add_child(empty_label)
	else:
		for result in matches:
			var result_button := Button.new()
			var result_key := (
				"map.search_result_planet" if result["kind"] == "planet"
				else "map.search_result_system"
			)
			result_button.text = Locale.t(result_key, {
				"name": result["name"],
				"system": result["system_name"],
			})
			result_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			result_button.pressed.connect(_select_search_result.bind(result))
			_search_results_list.add_child(result_button)
	_search_results_panel.visible = true

func _select_search_result(result: Dictionary) -> void:
	_search_results_panel.visible = false
	var is_planet: bool = result["kind"] == "planet"
	var target_position: Vector3 = result["position"]
	_camera_target = (
		WorldCoordinates.to_local_position(target_position) * MAP_SCALE
		- player.global_position * MAP_SCALE
	)
	_camera_base_distance = DEFAULT_CAMERA_DISTANCE
	_zoom = 8.0 if is_planet else 3.0
	_rebuild_planet_markers()
	_update_camera()

func _update_enemy_toggle_text() -> void:
	if _enemy_toggle_button == null:
		return
	_enemy_toggle_button.text = Locale.t(
		"map.hide_enemies" if _enemy_markers_visible else "map.show_enemies"
	)

func _update_enemy_marker_labels() -> void:
	for marker_data in _enemy_markers.values():
		var marker: MeshInstance3D = marker_data.get("marker", null)
		if not is_instance_valid(marker):
			continue
		for child in marker.get_children():
			if child is Label3D:
				(child as Label3D).text = Locale.t("map.enemy_marker")

func _create_faction_legend(overlay: Control) -> void:
	var panel := PanelContainer.new()
	panel.anchor_left = 1.0
	panel.anchor_top = 1.0
	panel.anchor_right = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -358.0
	panel.offset_top = -126.0
	panel.offset_right = -14.0
	panel.offset_bottom = -14.0
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(panel)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 4)
	panel.add_child(rows)
	var factions := AISystem.get_factions()
	for index in range(factions.size()):
		var faction: Dictionary = factions[index]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		rows.add_child(row)
		var swatch := ColorRect.new()
		swatch.custom_minimum_size = Vector2(12.0, 12.0)
		swatch.color = faction["color"]
		row.add_child(swatch)
		var label := Label.new()
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", Color(0.9, 0.94, 0.96))
		row.add_child(label)
		_faction_legend_labels.append(label)
	_update_faction_legend_text()

func _update_faction_legend_text() -> void:
	var factions := AISystem.get_factions()
	var ranges := ["0-<20", "20-<40", "40-<60", "60+"]
	for index in range(mini(factions.size(), _faction_legend_labels.size())):
		var faction: Dictionary = factions[index]
		_faction_legend_labels[index].text = "%s (%s) %s" % [
			Locale.t(faction["name_key"]),
			ranges[index],
			Locale.t(faction["status_key"]),
		]

func _toggle_nebula_markers() -> void:
	_nebula_markers_visible = not _nebula_markers_visible
	_nebula_root.visible = _nebula_markers_visible
	_update_nebula_toggle_text()

func _update_nebula_toggle_text() -> void:
	if _nebula_toggle_button == null:
		return
	_nebula_toggle_button.text = Locale.t("map.nebula_on" if _nebula_markers_visible else "map.nebula_off")

func _make_label(text: String, color: Color, font_size: int, pixel_size: float) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font_size = font_size
	label.pixel_size = pixel_size
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = color
	label.outline_size = 6
	label.outline_modulate = Color(0.015, 0.025, 0.04, 0.92)
	return label

func _make_emissive_material(color: Color, energy: float) -> StandardMaterial3D:
	var created_material := StandardMaterial3D.new()
	created_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	created_material.albedo_color = color
	created_material.emission_enabled = true
	created_material.emission = color
	created_material.emission_energy_multiplier = energy
	return created_material

func _make_unshaded_material(color: Color) -> StandardMaterial3D:
	var created_material := StandardMaterial3D.new()
	created_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	created_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if color.a < 1.0 else BaseMaterial3D.TRANSPARENCY_DISABLED
	created_material.albedo_color = color
	return created_material

func _clear_children(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()

func _sync_viewport_size() -> void:
	if _subviewport == null: return
	var viewport_size := Vector2i(maxi(1, int(size.x)), maxi(1, int(size.y)))
	if _subviewport.size != viewport_size:
		_subviewport.size = viewport_size

func _update_map_origin() -> void:
	if player == null or _map_content == null: return
	var scaled_position: Vector3 = player.global_position * MAP_SCALE
	if _map_origin_initialized:
		_camera_target -= scaled_position - _last_map_origin
	else:
		_map_origin_initialized = true
	_last_map_origin = scaled_position
	_map_content.position = -scaled_position
	_reference_grid.position = scaled_position
	_axis_root.position = scaled_position
	_player_marker.position = scaled_position
	_player_marker.basis = player.global_transform.basis.orthonormalized()

func _update_camera() -> void:
	if _camera == null: return
	var horizontal: float = cos(_camera_pitch)
	var camera_offset := Vector3(
		sin(_camera_yaw) * horizontal,
		sin(_camera_pitch),
		cos(_camera_yaw) * horizontal
	) * _camera_distance()
	_camera.position = _camera_target + camera_offset
	_camera.look_at(_camera_target, Vector3.UP)

func _camera_distance() -> float:
	return _camera_base_distance / _zoom

func _fit_map_to_discovered() -> void:
	if player == null or _map_content == null:
		return
	var map_origin := player.global_position * MAP_SCALE
	var min_position := Vector3.ZERO
	var max_position := Vector3.ZERO
	var system_sectors: Dictionary = {}
	for system_data in _systems:
		var system_position: Vector3 = (
			WorldCoordinates.to_local_position(system_data["position"]) * MAP_SCALE - map_origin
		)
		min_position = min_position.min(system_position)
		max_position = max_position.max(system_position)
		system_sectors[str(system_data.get("sector_id", ""))] = true
	for sector_id in _discovered_sector_ids:
		if system_sectors.has(sector_id):
			continue
		var coords: Vector3i = SectorUtils.sector_id_to_coords(sector_id)
		var sector_center := Vector3(coords) * SectorUtils.SECTOR_SIZE \
			+ Vector3.ONE * (float(SectorUtils.SECTOR_SIZE) * 0.5)
		var sector_position := (
			WorldCoordinates.to_local_position(sector_center) * MAP_SCALE - map_origin
		)
		min_position = min_position.min(sector_position)
		max_position = max_position.max(sector_position)
	var bounds_center := (min_position + max_position) * 0.5
	var bounds_radius := maxf((max_position - min_position).length() * 0.5, 1.0)
	var half_fov := deg_to_rad(_camera.fov * 0.5)
	_camera_base_distance = maxf(
		DEFAULT_CAMERA_DISTANCE,
		bounds_radius / sin(half_fov) * 1.15
	)
	_camera.far = maxf(100000.0, _camera_base_distance * 2.5)
	_camera_target = bounds_center
	_zoom = 1.0
	_rebuild_planet_markers()
	_update_camera()

func _update_readout() -> void:
	if player == null or _readout == null: return
	_readout.position = Vector2(14.0, size.y - 42.0)
	_readout.text = Locale.t("map.info", {
		"x": "%.0f" % player.global_position.x,
		"y": "%.0f" % player.global_position.y,
		"z": "%.0f" % player.global_position.z,
		"zoom": "%.1f" % _zoom,
		"count": _discovered_sector_ids.size()
	})