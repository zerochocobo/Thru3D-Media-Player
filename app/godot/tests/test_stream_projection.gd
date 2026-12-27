extends SceneTree
const StreamProjection := preload("res://scripts/stream_projection.gd")
class Platform extends RefCounted:
	var payload := '{"version":1,"geometry":1,"kind":"mesh","stereo_mode":2,"meshes":[]}'
	func web_video_projection(_uri: String) -> String:
		return payload
func _initialize() -> void:
	const Naming := preload("res://scripts/media_naming.gd")
	const LastMode := preload("res://scripts/video_mode_default.gd")
	for name in ["movie_2D_EAC.mp4", "video.eac.webm", "EAC-3d.mkv", "movie_3D_EAC.webm", "movie_EAC_TB.mp4"]:
		var mode := Naming.from_metadata(name, {})
		assert(mode.geometry == 3 and mode.youtube_eac and mode.stereo == ("3d" in name.to_lower() or "TB" in name), name)
		assert(not Naming.from_metadata(name, {}, false).has("youtube_eac"))
		assert(not Naming.from_metadata(name, {"web_handoff": true}).has("youtube_eac"))
	for name in ["youtube.mp4", "beach.mp4", "movie_360.mp4", "EAC.insv", "YouTube_VR180.webm"]:
		assert(not Naming.from_metadata(name, {}).has("youtube_eac"), name)
	var last := LastMode.clean({"geometry": 3, "layout": 1, "fisheye_fov": 180, "youtube_eac": true})
	assert(LastMode.naming(last).youtube_eac)
	last.geometry = 0
	assert(not LastMode.clean(last).has("youtube_eac"))
	var square := StreamProjection.youtube_eac(Vector2i(4096, 2048), true, false)
	var packed: PackedVector2Array = square.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
	var side := StreamProjection.EAC_STEPS + 1
	var front := side * side + (side + 1) * (StreamProjection.EAC_STEPS >> 1)
	assert(packed[front].distance_to(Vector2(0.25, 0.5)) < 0.0001, "Square SBS eyes retain YouTube rotation")
	var platform := Platform.new()
	var data := StreamProjection.read(platform,"https://www.youtube.com/watch?v=9r6NI9m_IxM")
	if data.is_empty():
		push_error("Native JSON integer metadata rejected by Godot numeric conversion")
		quit(1); return
	assert(StreamProjection.stereo(data))
	for file in ["youtube-vr180-avc.mp4", "youtube-vr180-av1.mp4", "youtube-vr180-vp9.webm", "youtube-eac-vp9.webm", "youtube-360-tb.mp4"]:
		platform.payload = FileAccess.get_file_as_string("res://../../android/player-plugin/build/test-projection/"+file+".json")
		data = StreamProjection.read(platform,"fixture")
		assert(not data.is_empty(),file)
		var mesh := StreamProjection.mesh(data)
		assert((mesh == null) == file.contains("360-tb"),file)
	platform.payload = '{"version":2,"geometry":1}'
	assert(StreamProjection.read(platform,"fixture").is_empty())
	platform.payload = '{"version":1,"geometry":99}'
	assert(StreamProjection.read(platform,"fixture").is_empty())
	print("Native projection JSON bridge passed")
	quit(0)
