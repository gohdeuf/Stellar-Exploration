extends Node

const MUSIC_DIRECTORY := "res://assets/music/background"
const BEGINNING_TRACK_PATH := MUSIC_DIRECTORY + "/Beginning.ogg"
const PLAY_INTERVAL := 600.0
const FADE_IN_DURATION := 3.0
const SUPPORTED_EXTENSIONS := ["ogg", "mp3", "wav"]

var _player: AudioStreamPlayer
var _timer: Timer
var _music_paths: Array[String] = []
var _last_path := ""

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

	_player = AudioStreamPlayer.new()
	add_child(_player)
	_player.finished.connect(_on_track_finished)

	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = PLAY_INTERVAL
	add_child(_timer)
	_timer.timeout.connect(_play_random_track)

	_load_music_paths()
	if not _music_paths.is_empty():
		_play_random_track()
	else:
		push_warning("BackgroundMusic: Keine Musikdateien in %s gefunden." % MUSIC_DIRECTORY)

func _load_music_paths() -> void:
	_music_paths.clear()
	var directory := DirAccess.open(MUSIC_DIRECTORY)
	if directory == null:
		push_error("BackgroundMusic: Musikordner kann nicht geöffnet werden: %s" % MUSIC_DIRECTORY)
		return

	for file_name in directory.get_files():
		var extension := file_name.get_extension().to_lower()
		if SUPPORTED_EXTENSIONS.has(extension):
			_music_paths.append("%s/%s" % [MUSIC_DIRECTORY, file_name])
	_music_paths.sort()

func _play_random_track() -> void:
	_load_music_paths()
	if _music_paths.is_empty():
		push_warning("BackgroundMusic: Keine Musikdateien in %s gefunden." % MUSIC_DIRECTORY)
		return

	var candidates := _music_paths.filter(func(path: String) -> bool: return path != _last_path)
	var track_path: String = candidates.pick_random() if not candidates.is_empty() else _music_paths.pick_random()
	_play_track(track_path)

func play_beginning_track() -> void:
	_play_track(BEGINNING_TRACK_PATH)

func _play_track(track_path: String) -> void:
	var track := load(track_path) as AudioStream
	if track == null:
		push_error("BackgroundMusic: Audiodatei konnte nicht geladen werden: %s" % track_path)
		return

	_timer.stop()
	_player.stop()
	_last_path = track_path
	_player.stream = track
	_player.volume_db = -40.0
	_player.play()
	create_tween().tween_property(_player, "volume_db", 0.0, FADE_IN_DURATION)

func _on_track_finished() -> void:
	_timer.start()
