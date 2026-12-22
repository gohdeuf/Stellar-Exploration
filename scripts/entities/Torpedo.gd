class_name Torpedo
extends Node3D

var damage: float = 200.0
var speed: float  = 350.0
var lifetime: float = 6.0
var owner_ship: Node3D
var target_group: StringName
var _age: float = 0.0
var _direction: Vector3 = Vector3.ZERO

func _ready() -> void:
	_build_visual()

func _build_visual() -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.3; cm.bottom_radius = 0.3; cm.height = 2.0
	mi.mesh = cm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.5, 0.1)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.4, 0.0)
	mat.emission_energy_multiplier = 4.0
	mi.material_override = mat
	mi.rotation_degrees.x = 90.0
	add_child(mi)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.5, 0.1)
	light.omni_range = 25.0; light.light_energy = 2.0
	add_child(light)

func _process(delta: float) -> void:
	_age += delta
	if _age >= lifetime:
		queue_free(); return
	if _direction == Vector3.ZERO:
		_direction = -global_transform.basis.z
	global_position += _direction * speed * delta

	var groups: Array[StringName] = []
	if target_group.is_empty():
		groups.append(&"player_ship")
		groups.append(&"npc_ships")
	else:
		groups.append(target_group)
	for group_name in groups:
		for target in get_tree().get_nodes_in_group(group_name):
			if not is_instance_valid(target) or target == owner_ship:
				continue
			if global_position.distance_to(target.global_position) >= 6.0:
				continue
			if target.is_in_group("player_ship"):
				var shield: ShieldSystem = target.get_meta("shield_system", null)
				if shield != null and shield.intercept_torpedo():
					_explode()
					return
				if target.has_method("play_torpedo_impact"):
					target.call("play_torpedo_impact")
			if target.has_method("take_damage"):
				target.take_damage(damage)
			_explode()
			return

func _explode() -> void:
	if get_parent() == null: queue_free(); return
	var light := OmniLight3D.new()
	get_parent().add_child(light)
	light.global_position = global_position
	light.light_color = Color(1.0, 0.5, 0.1)
	light.omni_range = 80.0; light.light_energy = 8.0
	var tween := get_tree().create_tween()
	tween.tween_property(light, "light_energy", 0.0, 0.8)
	tween.tween_callback(light.queue_free)
	queue_free()