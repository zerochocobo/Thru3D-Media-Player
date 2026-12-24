extends RefCounted
## A page may state the sphere its film was made for, eyes included. The title and the shape only guess.
const StreamProjection := preload("res://scripts/stream_projection.gd")

## Called for each newly opened film, after its name and shape were read.
static func take(video: Node) -> void:
	var told := StreamProjection.read(video.sources,video.local_uri) if is_instance_valid(video.sources) else {}
	video._stream_projection = told
	video._stream_mesh = StreamProjection.mesh(told)
	if told.is_empty(): return
	# A stream-authored projection outranks a pending picture check.
	video._layout_match = null
	video._match_excluded = true
	var mode := int(told.get("stereo_mode",0))
	video.geometry = int(told.geometry)
	video.stereo_sbs = StreamProjection.stereo(told)
	video.top_bottom = mode==1
	video.swap_eyes = mode==4
	video.stereo_half = false
