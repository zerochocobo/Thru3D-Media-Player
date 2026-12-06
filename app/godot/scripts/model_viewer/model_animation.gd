extends RefCounted
## One imported GLB and its current pose. All transport times are in seconds.
const DEFAULT_SPEED := 1.0
const SPEED_RANGE := Vector3(0.2, 4.0, 0.1)
var player: AnimationPlayer
var clip: StringName
var random := false
var _shapes: Dictionary = {}
var _skeletons: Array[Node] = []
var _seeking := false
var _resume_after_seek := false

func bind(model: Node3D, preview_first_frame: bool = true) -> void:
	if is_instance_valid(player):
		player.animation_finished.disconnect(_finished)
		player.pause()
	player = null
	clip = &""
	random = false
	_shapes.clear()
	_skeletons.clear()
	_seeking = false
	_resume_after_seek = false
	if not model: return
	var players := model.find_children("*", "AnimationPlayer", true, false)
	if players.is_empty(): return
	player = players[0]
	player.speed_scale = DEFAULT_SPEED
	for name in player.get_animation_list():
		# Both playback modes use the clip boundary, even for files cached with authored loops.
		var animation := player.get_animation(name)
		if animation.loop_mode != Animation.LOOP_NONE: animation.loop_mode = Animation.LOOP_NONE
	player.animation_finished.connect(_finished)
	_skeletons = model.find_children("*", "Skeleton3D", true, false)
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.get_blend_shape_count() == 0: continue
		var values := PackedFloat32Array()
		for index in mesh.get_blend_shape_count():
			values.append(mesh.get_blend_shape_value(index))
		_shapes[mesh] = values
	clip = player.get_animation_list()[0]
	if preview_first_frame: reset()

func select(name: StringName) -> void:
	if not player or not player.has_animation(name): return
	if clip == name and not random: return
	random = false
	_select(name)

func select_random() -> void:
	if not player or random: return
	random = true
	_select(_next_clip())

func _select(name: StringName) -> void:
	stop()
	clip = name
	reset()

func stop() -> void:
	if not player: return
	_seeking = false
	_resume_after_seek = false
	player.stop()
	# Two clips can animate different bones or shapes. Start from the asset's pose every time.
	for skeleton in _skeletons:
		skeleton.reset_bone_poses()
	for mesh in _shapes:
		for index in _shapes[mesh].size():
			mesh.set_blend_shape_value(index, _shapes[mesh][index])

func _next_clip() -> StringName:
	var clips := player.get_animation_list()
	if clips.size() < 2: return clip
	var current := clips.find(clip)
	var next := randi_range(0, clips.size() - 2)
	return StringName(clips[next + int(next >= current)])

func _finished(name: StringName) -> void:
	if name == clip and not _seeking: _repeat()

func _repeat() -> void:
	if random: _select(_next_clip())
	player.play(clip, 0.0)
	player.seek(0.0, true, true)

func reset() -> void:
	if not player: return
	_seeking = false
	_resume_after_seek = false
	player.play(clip, 0.0)
	player.seek(0.0, true, true)
	player.pause()

func toggle() -> void:
	set_playing(not playing())

func set_playing(on: bool) -> void:
	if not player or _seeking or player.is_playing() == on: return
	if not on: player.pause()
	elif is_equal_approx(position(), duration()): _repeat()
	else: player.play(clip, 0.0)

func set_speed(factor: float) -> void:
	if player and is_finite(factor): player.speed_scale = clampf(factor, SPEED_RANGE.x, SPEED_RANGE.y)

func seek(seconds: float, finished: bool) -> void:
	if not player or not is_finite(seconds): return
	if not _seeking:
		_resume_after_seek = player.is_playing()
		_seeking = true
		player.pause()
	player.seek(clampf(seconds, 0.0, duration()), true, true)
	if finished:
		var resume := _resume_after_seek
		_seeking = false
		_resume_after_seek = false
		if resume: set_playing(true)

func position() -> float:
	return player.current_animation_position if player else 0.0

func duration() -> float:
	return player.get_animation(clip).length if player else 0.0

func playing() -> bool:
	return player != null and (player.is_playing() or _resume_after_seek)

func snapshot() -> Dictionary:
	if not player: return {}
	return {"clips": player.get_animation_list(), "clip": clip, "random": random, "position": position(),
		"duration": duration(), "playing": playing(), "speed": player.speed_scale}
