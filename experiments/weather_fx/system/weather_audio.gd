class_name WeatherAudio
extends Node3D
## The sound of the weather around the listener.
##
## - Beds of light, steady and heavy rain, soft wind and howling wind blend with the intensity.
## - A few positional emitters sit where rain lands nearby and sound like what it lands on.
##   A physics body says what it is made of with the metadata "weather_surface": "metal", "wood",
##   "leaves", "water" or "stone". Puddles always sound like water.
## - Under a roof the outside grows dull and quiet and the rain drums overhead.
## - Thunder follows a LightningStorm flash after distance / 343 s, from the right direction.
##
## Replace any stream by putting your own file in `overrides`, for example {"rain_heavy": my_recording}.

const SURFACES: PackedStringArray = ["metal", "wood", "leaves", "water", "stone"]
const BUS: StringName = &"WeatherOutside"
const SPEED_OF_SOUND: float = 343.0

@export var output_bus: StringName = &"Master"
@export_range(-40.0, 12.0, 0.5) var volume_db: float = -6.0
@export_range(0, 24) var emitters: int = 9
## What the ground sounds like where no body says otherwise.
@export_enum("metal", "wood", "leaves", "water", "stone") var default_surface: String = "stone"
@export_flags_3d_physics var surface_mask: int = 1
@export var overrides: Dictionary[String, AudioStream] = {}

## 0 in the open, 1 deep inside a closed room.
var enclosure: float = 0.0
var shelter: float = 0.0

var _beds: Dictionary[String, AudioStreamPlayer] = {}
var _streams: Dictionary[String, AudioStream] = {} # kept, or every change would load a file again
var _spots: Array[AudioStreamPlayer3D] = []
var _spot_age: PackedFloat32Array = PackedFloat32Array()
var _spot_surface: PackedStringArray = PackedStringArray()
var _thunder_queue: Array[Dictionary] = []
var _thunder_players: Array[AudioStreamPlayer3D] = []
var _probe: SkyProbe
var _filter: AudioEffectLowPassFilter
var _walls: float = 0.0
var _wall_hits: PackedFloat32Array = PackedFloat32Array()
var _ray: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _storm: LightningStorm


func _ready() -> void:
	_rng.randomize()
	_wall_hits.resize(12)
	_make_bus()
	for id: String in ["rain_light", "rain_steady", "rain_heavy", "wind_soft", "wind_howl", "hail"]:
		_beds[id] = _bed(id, BUS)
	_beds["under_roof"] = _bed("under_roof", output_bus)
	for i: int in emitters:
		var spot := AudioStreamPlayer3D.new()
		spot.bus = BUS
		spot.unit_size = 2.2
		spot.max_distance = 26.0
		spot.volume_db = -80.0
		spot.top_level = true
		add_child(spot)
		_spots.append(spot)
		_spot_age.append(i * 0.45)
		_spot_surface.append("")
	for i: int in 5:
		var player := AudioStreamPlayer3D.new()
		player.bus = BUS
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		player.panning_strength = 0.7
		player.top_level = true
		add_child(player)
		_thunder_players.append(player)


func _exit_tree() -> void:
	var index := AudioServer.get_bus_index(BUS)
	if index > 0:
		AudioServer.remove_bus(index)


func _make_bus() -> void:
	if AudioServer.get_bus_index(BUS) < 0:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, BUS)
	var index := AudioServer.get_bus_index(BUS)
	AudioServer.set_bus_send(index, output_bus)
	_filter = AudioEffectLowPassFilter.new()
	_filter.cutoff_hz = 20000.0
	_filter.resonance = 0.3
	AudioServer.add_bus_effect(index, _filter)
	# A close strike on top of a downpour may touch the ceiling, never go through it.
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = -4.0
	AudioServer.add_bus_effect(index, limiter)


func _stream(id: String, looped: bool) -> AudioStream:
	if overrides.has(id):
		return overrides[id]
	if _streams.has(id):
		return _streams[id]
	var stream := load((get_script() as Script).resource_path.get_base_dir().path_join("audio/%s.ogg" % id)) as AudioStreamOggVorbis
	if stream != null:
		stream.loop = looped
	_streams[id] = stream
	return stream


func _bed(id: String, bus: StringName) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.stream = _stream(id, true)
	player.bus = bus
	player.volume_db = -80.0
	add_child(player)
	return player


func _process(delta: float) -> void:
	var fx := WeatherFX.find(get_tree())
	var camera := get_viewport().get_camera_3d()
	if fx == null or camera == null:
		return
	var ear := camera.global_position
	_probe = fx.probe
	shelter = fx.shelter
	_feel_walls(ear)
	var follow := 1.0 - exp(-delta * 3.5)
	enclosure = lerpf(enclosure, shelter * lerpf(0.3, 1.0, _walls), follow)

	var rain := fx.rain_rate
	var air := fx.local_wind.length()
	_fade("rain_light", sqrt(clampf(rain * 5.0, 0.0, 1.0)) * (1.0 - 0.75 * smoothstep(0.3, 0.7, rain)), delta)
	_fade("rain_steady", sqrt(smoothstep(0.12, 0.6, rain)) * (1.0 - 0.45 * smoothstep(0.65, 1.0, rain)), delta)
	_fade("rain_heavy", sqrt(smoothstep(0.5, 1.0, rain)), delta)
	_fade("hail", sqrt(fx.hail_rate) * (1.0 - 0.5 * enclosure), delta)
	_fade("wind_soft", smoothstep(0.5, 9.0, air) * 0.9, delta)
	_fade("wind_howl", smoothstep(7.0, 18.0, air), delta)
	_fade("under_roof", sqrt(clampf(rain + fx.hail_rate, 0.0, 1.0)) * smoothstep(0.35, 0.95, shelter) * db_to_linear(volume_db + 3.0), delta)

	_filter.cutoff_hz = 20000.0 * pow(0.035, enclosure)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(BUS), volume_db - 9.0 * enclosure)
	_place_spots(delta, ear, rain)
	_follow_storm(delta, ear)


func _fade(id: String, target: float, delta: float) -> void:
	var player := _beds[id]
	var now := db_to_linear(player.volume_db)
	now = move_toward(now, clampf(target, 0.0, 1.0), delta * 1.2)
	player.volume_db = linear_to_db(maxf(now, 0.0001))
	if now > 0.001 and not player.playing:
		player.play(_rng.randf() * player.stream.get_length())
	elif now <= 0.001 and player.playing:
		player.stop()


## One ray a frame, round the compass: are there walls?
func _feel_walls(ear: Vector3) -> void:
	_ray = (_ray + 1) % _wall_hits.size()
	var angle := TAU * _ray / _wall_hits.size()
	var query := PhysicsRayQueryParameters3D.create(ear, ear + Vector3(cos(angle), 0.0, sin(angle)) * 14.0, surface_mask)
	_wall_hits[_ray] = 0.0 if get_world_3d().direct_space_state.intersect_ray(query).is_empty() else 1.0
	var sum := 0.0
	for hit: float in _wall_hits:
		sum += hit
	_walls = sum / _wall_hits.size()


func _place_spots(delta: float, ear: Vector3, rain: float) -> void:
	for i: int in _spots.size():
		_spot_age[i] += delta
		var spot := _spots[i]
		var life := 4.5
		var here := rain > 0.03 and _probe.has_data()
		if _spot_age[i] > life or (_spot_surface[i].is_empty() and here):
			_spot_age[i] = fposmod(_spot_age[i], life)
			if here:
				_move_spot(i, ear)
			else:
				_spot_surface[i] = ""
				spot.stop()
		if not _spot_surface[i].is_empty():
			var swell := sin(PI * clampf(_spot_age[i] / life, 0.0, 1.0))
			spot.volume_db = linear_to_db(maxf(swell * sqrt(clampf(rain * 1.4, 0.0, 1.0)), 0.0001)) + 2.0


func _move_spot(i: int, ear: Vector3) -> void:
	# The nearest of a few random places, so that close surfaces are heard most.
	var best := Vector3.INF
	var puddle := 0.0
	for attempt: int in 3:
		var angle := _rng.randf() * TAU
		var reach := _rng.randf_range(1.2, 9.5)
		var x := int((ear.x + cos(angle) * reach - _probe.corner.x) / SkyProbe.CELL)
		var z := int((ear.z + sin(angle) * reach - _probe.corner.y) / SkyProbe.CELL)
		if x < 0 or z < 0 or x >= SkyProbe.SIDE or z >= SkyProbe.SIDE:
			continue
		var place := _probe.position_of(x, z)
		if place.y > -9000.0 and (best == Vector3.INF or place.distance_to(ear) < best.distance_to(ear)):
			best = place
			puddle = _probe.puddle_of(x, z)
	if best == Vector3.INF:
		return
	var kind := "water" if puddle > 0.35 else surface_at(best)
	var spot := _spots[i]
	spot.global_position = best
	if kind != _spot_surface[i] or not spot.playing:
		_spot_surface[i] = kind
		spot.stream = _stream("on_" + kind, true)
		spot.play(_rng.randf() * spot.stream.get_length())
	spot.pitch_scale = _rng.randf_range(0.9, 1.1)


## The surfaces that can be heard now, one for each emitter in use.
func surfaces_heard() -> PackedStringArray:
	var heard := PackedStringArray()
	for kind: String in _spot_surface:
		if not kind.is_empty():
			heard.append(kind)
	return heard


## What rain hits at a place, from the metadata of the physics body there.
func surface_at(place: Vector3) -> String:
	var query := PhysicsRayQueryParameters3D.create(place + Vector3.UP * 0.6, place + Vector3.DOWN * 0.8, surface_mask)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var body: Node = hit["collider"]
		var kind := str(body.get_meta(&"weather_surface", ""))
		if kind in SURFACES:
			return kind
	return default_surface


func _follow_storm(delta: float, ear: Vector3) -> void:
	if _storm == null or not is_instance_valid(_storm):
		_storm = get_tree().get_first_node_in_group(LightningStorm.GROUP) as LightningStorm
		if _storm != null and not _storm.struck.is_connected(_on_struck):
			_storm.struck.connect(_on_struck)
	for i: int in range(_thunder_queue.size() - 1, -1, -1):
		_thunder_queue[i]["due"] -= delta
		if _thunder_queue[i]["due"] <= 0.0:
			_play_thunder(_thunder_queue[i], ear)
			_thunder_queue.remove_at(i)


func _on_struck(place: Vector3, distance: float, _strength: float, reached_ground: bool) -> void:
	if _thunder_queue.size() < 12:
		_thunder_queue.append({"due": distance / SPEED_OF_SOUND, "place": place, "distance": distance, "ground": reached_ground})


func _play_thunder(event: Dictionary, ear: Vector3) -> void:
	var distance: float = event["distance"]
	var kind := "far"
	if event["ground"] and distance < 520.0:
		kind = "near"
	elif distance < 2600.0:
		kind = "mid"
	var player := _thunder_players[0]
	for candidate: AudioStreamPlayer3D in _thunder_players:
		if not candidate.playing:
			player = candidate
			break
		if candidate.get_playback_position() > player.get_playback_position():
			player = candidate
	player.stream = _stream("thunder_%s_%d" % [kind, _rng.randi_range(0, 2)], false)
	var place: Vector3 = event["place"]
	player.global_position = ear + ear.direction_to(place) * 20.0
	player.volume_db = clampf(2.0 - 20.0 * log(maxf(distance, 150.0) / 150.0) / log(10.0) * 0.55, -22.0, 2.0) - (0.0 if event["ground"] else 3.0)
	player.pitch_scale = _rng.randf_range(0.92, 1.06)
	player.play()
