extends "res://scripts/dual_subtitles.gd"
## The PC decoder already supplies all embedded text cues with presentation times.
## Reuse the player's two-track choices, text styling and independent delays.
func supported() -> bool:
	return video._has_desktop_video()

func reset() -> void:
	# No Android subtitle session to unbind on Windows.
	bound_session = -1
	super.reset()

func set_enabled(value: bool) -> bool:
	if value:
		if not available(): return false
		enabled = true
		editing_secondary = true
	else:
		if enabled or video._track_restore.has(CHANNEL): video._remember_track(CHANNEL,0)
		reset()
		video._caption_epoch += 1
		video.subtitle_file_loading = ""
		video._poll_subtitles()
	video.changed.emit()
	return true

func select(id: int, remember: bool = true) -> bool:
	if id < 0 or not enabled or (id>0 and (not available() or id==primary_id())): return false
	if id>0:
		var list: Array = video._captions.tracks
		var index := list.find_custom(func(row): return row.id==id)
		if index<0 or not State.text_codec(str(list[index].get("codec",""))): return false
		if list[index].has("path") and not video._captions.loaded(id):
			return video.select_subtitle_uri(list[index].path,false,true)
	video._caption_epoch += 1
	video.subtitle_file_loading = ""
	state.select(id)
	state.set_delay(0.0)
	state.text = ""
	if remember: video._remember_track(CHANNEL,id)
	video._poll_subtitles()
	video.changed.emit()
	return true

func set_delay(seconds: float) -> bool:
	if not enabled or state.requested_track<=0 or not is_finite(seconds): return false
	state.set_delay(Timing.delay(seconds))
	video._poll_subtitles()
	video.changed.emit()
	return true

func render_at(ms: int, embedded: Array) -> void:
	if enabled:
		state.text = video._captions.text_at(state.requested_track,ms-roundi(state.requested_delay*1000.0),embedded)
