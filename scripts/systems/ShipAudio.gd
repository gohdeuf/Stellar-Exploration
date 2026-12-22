class_name ShipAudio
extends Node

const ENGINE_SOUND_PATH := "res://assets/ship/music/player_engine.ogg"
const TORPEDO_IMPACT_PATH := "res://assets/ship/music/torpedo_impact.ogg"
const PSE_IMPACT_PATH := "res://assets/ship/music/pse_impact.ogg"
const PSE_IMPACT_INTERVAL := 0.35

@export_file("*.ogg", "*.mp3", "*.wav") var engine_sound_path := ENGINE_SOUND_PATH

var _ship: Node3D
var _world_manager: Node
var _engine_player: AudioStreamPlayer
var _torpedo_impact_player: AudioStreamPlayer
var _pse_impact_player: AudioStreamPlayer
var _pse_impact_cooldown := 0.0
var _should_play_engine := false

func _ready() -> void:
	_ship = get_parent() as Node3D
	_engine_player = _create_player("EngineAudio", engine_sound_path)
	_torpedo_impact_player = _create_player("TorpedoImpactAudio", TORPEDO_IMPACT_PATH)
	_pse_impact_player = _create_player("PSEImpactAudio", PSE_IMPACT_PATH)
	_engine_player.finished.connect(_on_engine_finished)

func set_world_manager(world_manager: Node) -> void:
	_world_manager = world_manager

func play_torpedo_impact() -> void:
	_play_impact(_torpedo_impact_player)

func play_pse_impact() -> void:
	if _pse_impact_cooldown > 0.0:
		return
	_pse_impact_cooldown = PSE_IMPACT_INTERVAL
	_play_impact(_pse_impact_player)

func _process(delta: float) -> void:
	_pse_impact_cooldown = maxf(0.0, _pse_impact_cooldown - delta)
	var active_camera := get_viewport().get_camera_3d()
	var should_play := false
	if active_camera != null and _ship != null:
		should_play = _ship.is_ancestor_of(active_camera)
		if not should_play and _world_manager != null and _world_manager.has_method("is_position_in_nebula"):
			should_play = bool(_world_manager.call(
				"is_position_in_nebula", active_camera.global_position))

	_should_play_engine = should_play
	if should_play and not _engine_player.playing:
		_engine_player.play()
	elif not should_play and _engine_player.playing:
		_engine_player.stop()

func _create_player(player_name: String, stream_path: String) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.name = player_name
	add_child(player)
	if stream_path.is_empty():
		return player
	if not ResourceLoader.exists(stream_path):
		push_warning("ShipAudio: Audiodatei fehlt: %s" % stream_path)
		return player
	player.stream = load(stream_path) as AudioStream
	if player.stream == null:
		push_error("ShipAudio: Audiodatei konnte nicht geladen werden: %s" % stream_path)
	return player

func _play_impact(player: AudioStreamPlayer) -> void:
	if player != null and player.stream != null:
		player.play()

func _on_engine_finished() -> void:
	if _should_play_engine:
		_engine_player.play()
