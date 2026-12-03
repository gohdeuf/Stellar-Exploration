class_name NPCShip
extends Node3D

const SENSOR_RANGE_DEFAULT := 2000.0
const DECISION_INTERVAL := 0.25
const PSE_RANGE := 250.0
const PSE_DAMAGE_PER_SECOND := 45.0
const PSE_DEUTERIUM_PER_SECOND := 0.5
const TORPEDO_RANGE := 350.0
const TORPEDO_COOLDOWN := 1.5
const CASCADE_DAMAGE := 200.0
const ANTIMATTER_DAMAGE := 800.0
const ANTIMATTER_COST := 50.0
const STARTING_CARGO := {
	"minerals": 100.0,
	"hydrogen": 50.0,
	"deuterium": 100.0,
	"tritium": 0.0,
	"antimatter": 50.0,
	"durasteel": 20.0,
}

@export var faction_id: String = "sol_accord"
@export var ship_id: String = ""
@export var sector_id: String = ""
@export var sensor_range: float = SENSOR_RANGE_DEFAULT
@export_enum("Interceptor", "Raider", "Heavy") var hull_type: int = 0
@export var movement_speed: float = 90.0

var max_health: float = 200.0
var health: float = 200.0
var cargo: Dictionary = {}

var _target: Node3D
var _tactic := "hold"
var _decision_timer := 0.0
var _torpedo_cooldown := 0.0
var _pse_fuel_debt := 0.0
var _pse_beam: MeshInstance3D
var _destroyed := false
var _damage_reaction_timer := 0.0

func _ready() -> void:
	add_to_group("npc_ships")
	hull_type = posmod(hull_type, 3)
	sensor_range = maxf(sensor_range, 0.0)
	max_health = maxf(max_health, 1.0)
	health = clampf(health, 0.0, max_health)
	if ship_id.is_empty():
		ship_id = "npc_%d" % get_instance_id()
	if not GameDatabase.has_freighter_storage(ship_id):
		GameDatabase.set_freighter_storage(ship_id, STARTING_CARGO)
	cargo = GameDatabase.get_freighter_storage(ship_id)
	_build_model()

func _process(delta: float) -> void:
	if _destroyed:
		return
	_torpedo_cooldown = maxf(0.0, _torpedo_cooldown - delta)
	_decision_timer -= delta
	_damage_reaction_timer = maxf(0.0, _damage_reaction_timer - delta)
	var player := get_tree().get_first_node_in_group("player_ship") as Node3D
	if player == null:
		_target = null
		_tactic = "hold"
		_hide_pse_beam()
		return

	var to_target := player.global_position - global_position
	var distance := to_target.length()
	if distance > sensor_range:
		_target = null
		_tactic = "hold"
		_hide_pse_beam()
		return

	_target = player
	_face_target(to_target, delta)
	if _decision_timer <= 0.0:
		_decision_timer = DECISION_INTERVAL
		_tactic = _choose_tactic(player, distance, to_target)

	match _tactic:
		"approach", "reposition":
			_maneuver(to_target, delta)
		"evade":
			_evade(to_target, delta)
		"attack_pse":
			_fire_pse(player, to_target, distance, delta)
		"attack_torpedo":
			_hide_pse_beam()
			_fire_torpedo(player, to_target, distance)
		_:
			_hide_pse_beam()

func _choose_tactic(player: Node3D, distance: float, to_target: Vector3) -> String:
	var hull_status: Dictionary = player.get_hull_status() if player.has_method("get_hull_status") else {}
	var target_max_health := maxf(1.0, float(hull_status.get("max_health", 1.0)))
	var target_hull_ratio := clampf(float(hull_status.get("health", target_max_health)) / target_max_health, 0.0, 1.0)
	var shield: Variant = player.get_meta("shield_system", null)
	var shield_active := shield != null and bool(shield.get("shield_active"))
	var warp_status: Dictionary = player.get_warp_status() if player.has_method("get_warp_status") else {}
	var target_warping := bool(warp_status.get("active", false))
	var alignment := 0.0
	if distance > 0.0:
		alignment = (-global_transform.basis.z).dot(to_target.normalized())
	return AISystem.choose_tactic(
		self, distance, alignment, shield_active, target_hull_ratio, target_warping
	)

func _face_target(to_target: Vector3, delta: float) -> void:
	if to_target.length_squared() <= 0.001:
		return
	var desired := Basis.looking_at(to_target.normalized(), Vector3.UP)
	global_basis = global_basis.slerp(desired, clampf(delta * 2.5, 0.0, 1.0))

func _maneuver(to_target: Vector3, delta: float) -> void:
	if to_target.length_squared() <= 0.001:
		return
	var direction := to_target.normalized()
	var distance := to_target.length()
	var movement := Vector3.ZERO
	if distance > 200.0:
		movement = direction
	elif distance < 120.0:
		movement = -direction
	else:
		var side := -1.0 if hull_type % 2 == 0 else 1.0
		movement = global_basis.x * side
	if movement.length_squared() > 0.0:
		global_position += movement.normalized() * movement_speed * delta

func _evade(to_target: Vector3, delta: float) -> void:
	if to_target.length_squared() <= 0.001:
		return
	var direction := -to_target.normalized()
	global_position += direction * movement_speed * 1.25 * delta

func _fire_pse(player: Node3D, to_target: Vector3, distance: float, delta: float) -> void:
	if distance > PSE_RANGE or (-global_transform.basis.z).dot(to_target.normalized()) < 0.94:
		_hide_pse_beam()
		return
	_pse_fuel_debt += PSE_DEUTERIUM_PER_SECOND * delta
	if float(cargo.get("deuterium", 0.0)) < _pse_fuel_debt:
		_pse_fuel_debt = 0.0
		_hide_pse_beam()
		_fire_torpedo(player, to_target, distance)
		return
	var fuel_to_spend := int(_pse_fuel_debt)
	if fuel_to_spend > 0:
		if not _spend_cargo("deuterium", fuel_to_spend):
			_pse_fuel_debt = 0.0
			_hide_pse_beam()
			_fire_torpedo(player, to_target, distance)
			return
		_pse_fuel_debt -= float(fuel_to_spend)

	_show_pse_beam(player.global_position, distance)
	var raw_damage := PSE_DAMAGE_PER_SECOND * delta
	var shield: Variant = player.get_meta("shield_system", null)
	if shield != null:
		raw_damage = shield.absorb_pse(raw_damage, delta)
	if player.has_method("take_damage"):
		player.take_damage(raw_damage)

func _fire_torpedo(player: Node3D, to_target: Vector3, distance: float) -> void:
	if _torpedo_cooldown > 0.0 or distance > TORPEDO_RANGE:
		return
	if to_target.length_squared() <= 0.001 or (-global_transform.basis.z).dot(to_target.normalized()) < 0.94:
		return
	var parent := get_parent()
	if parent == null:
		return

	var damage := CASCADE_DAMAGE
	if float(cargo.get("antimatter", 0.0)) >= ANTIMATTER_COST and _spend_cargo("antimatter", ANTIMATTER_COST):
		damage = ANTIMATTER_DAMAGE
	var torpedo := Torpedo.new()
	torpedo.damage = damage
	torpedo.speed = WeaponSystem.TORPEDO_SPEED
	torpedo.owner_ship = self
	torpedo.target_group = &"player_ship"
	parent.add_child(torpedo)
	torpedo.global_transform = global_transform
	torpedo.global_position = global_position - global_transform.basis.z * 8.0
	_torpedo_cooldown = TORPEDO_COOLDOWN

func _spend_cargo(resource: String, amount: float) -> bool:
	var available := float(cargo.get(resource, 0.0))
	if amount <= 0.0 or available < amount:
		return false
	cargo[resource] = available - amount
	GameDatabase.set_freighter_storage(ship_id, cargo)
	return true

func _show_pse_beam(target_position: Vector3, distance: float) -> void:
	if _pse_beam == null:
		_pse_beam = MeshInstance3D.new()
		var beam_mesh := CylinderMesh.new()
		beam_mesh.top_radius = 0.12
		beam_mesh.bottom_radius = 0.12
		beam_mesh.height = 1.0
		_pse_beam.mesh = beam_mesh
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color(1.0, 0.25, 0.08)
		material.emission_enabled = true
		material.emission = Color(1.0, 0.12, 0.03)
		material.emission_energy_multiplier = 3.0
		_pse_beam.material_override = material
		add_child(_pse_beam)

	var direction := (target_position - global_position).normalized()
	var beam_basis := Basis.looking_at(direction, Vector3.UP).rotated(Vector3.RIGHT, PI / 2.0)
	_pse_beam.global_transform = Transform3D(beam_basis, (global_position + target_position) * 0.5)
	_pse_beam.scale = Vector3.ONE * 1.0
	_pse_beam.scale.y = distance

func _hide_pse_beam() -> void:
	if _pse_beam != null and is_instance_valid(_pse_beam):
		_pse_beam.queue_free()
	_pse_beam = null

func take_damage(amount: float) -> void:
	if _destroyed or amount <= 0.0:
		return
	_damage_reaction_timer = 3.0
	health = maxf(0.0, health - amount)
	if health <= 0.0:
		_on_destroyed()

func get_tactical_priorities() -> Dictionary:
	return AISystem.get_tactical_priorities(self)

func is_under_attack() -> bool:
	return _damage_reaction_timer > 0.0

func save_state() -> void:
	if sector_id.is_empty() or _destroyed:
		return
	var world_position := WorldCoordinates.to_world_position(global_position)
	GameDatabase.save_npc_ship_state(sector_id, {
		"ship_id": ship_id,
		"npc_role": "faction_ship",
		"faction_id": faction_id,
		"sensor_range": sensor_range,
		"hull_type": hull_type,
		"health": health,
		"max_health": max_health,
		"pos_x": world_position.x,
		"pos_y": world_position.y,
		"pos_z": world_position.z,
	})

func _build_model() -> void:
	var hull: Mesh
	var hull_color := AISystem.get_faction_color(faction_id)
	match hull_type:
		0:
			var interceptor := PrismMesh.new()
			interceptor.size = Vector3(4.0, 2.0, 8.0)
			hull = interceptor
		1:
			var raider := BoxMesh.new()
			raider.size = Vector3(4.5, 2.4, 6.0)
			hull = raider
		_:
			var heavy := CylinderMesh.new()
			heavy.top_radius = 2.1
			heavy.bottom_radius = 2.1
			heavy.height = 7.0
			hull = heavy
	var body := _add_mesh(hull, hull_color)
	if hull_type == 2:
		body.rotation_degrees.x = 90.0
	else:
		_add_box_piece(Vector3(1.2, 0.7, 3.5), Vector3(-3.0, 0.0, 0.6), hull_color.darkened(0.25))
		_add_box_piece(Vector3(1.2, 0.7, 3.5), Vector3(3.0, 0.0, 0.6), hull_color.darkened(0.25))
	_add_box_piece(Vector3(0.6, 0.6, 1.2), Vector3(0.0, 0.0, -3.7), Color(1.0, 0.32, 0.08), true)

func _add_box_piece(size: Vector3, piece_position: Vector3, color: Color, emissive: bool = false) -> void:
	var box := BoxMesh.new()
	box.size = size
	var piece := _add_mesh(box, color, emissive)
	piece.position = piece_position

func _add_mesh(mesh: Mesh, color: Color, emissive: bool = false) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = 0.45
	material.roughness = 0.35
	if emissive:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = 2.5
	instance.material_override = material
	add_child(instance)
	return instance

func _on_destroyed() -> void:
	_destroyed = true
	GameDatabase.mark_npc_ship_destroyed(sector_id, ship_id)
	_hide_pse_beam()
	var parent := get_parent()
	if parent == null:
		queue_free()
		return
	var light := OmniLight3D.new()
	parent.add_child(light)
	light.global_position = global_position
	light.light_color = Color(1.0, 0.3, 0.1)
	light.omni_range = 60.0
	light.light_energy = 8.0
	var tween := get_tree().create_tween()
	tween.tween_property(light, "light_energy", 0.0, 1.0)
	tween.tween_callback(light.queue_free)
	queue_free()
