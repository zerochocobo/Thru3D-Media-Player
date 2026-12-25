extends SceneTree
## Force old callbacks to race replacement and focus changes on the real renderer.
var player := preload("res://pcvr/video.gd").new()
var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples")
var confirmations := 0
var errors := 0

func _initialize() -> void:
	run.call_deferred()

func require(ok: bool, label: String) -> void:
	if not ok:
		errors += 1
		push_error("PCVR_STRESS " + label)

func presented() -> bool:
	var deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline:
		if not player._opening and not player._candidate and not player.bookmark_snapshot().is_empty(): return true
		await process_frame
	return false

func run() -> void:
	root.add_child(player)
	player.audio_muted = true
	player.seek_presented.connect(func(_id, _pts): confirmations += 1)
	var scopes := {}
	for i in 30:
		var name := "synthetic-audio.mp4" if i % 2 == 0 else "pcvr-multi.mkv"
		var path := samples.path_join(name)
		require(player.open_local(path, name), "open")
		require(await presented(), "switch " + str(i))
		require(player.local_uri == path and not scopes.has(player.bookmark_scope()), "scope")
		require(player.media.playback.details.audio_tracks.size() == 1 + i % 2, "track ownership")
		scopes[player.bookmark_scope()] = true
		if i < 20:
			player.suspend_for_xr(true)
			await process_frame
			require(player._desktop_player.paused and player.bookmark_snapshot().is_empty(), "suspended")
			player.suspend_for_xr(false)
			require(not player._desktop_player.paused, "resume")
		if errors: break
	if not errors:
		player.toggle_play()
		for i in 100:
			var position := 200 + (i * 173) % 3100
			require(player.seek_absolute(3400 - position,"exact"), "superseded")
			require(player.seek_absolute(position,"exact"), "request")
			require(await presented(), "seek " + str(i))
			require(absi(player._drawn_pts - position) < 85 and not player.requested_play, "accurate paused seek")
			require(confirmations == i + 1, "one confirmation for latest request")
			if errors: break
	player.close_video()
	player.close_video()
	await process_frame
	await process_frame
	require(player._caption_jobs.is_empty() and not player._desktop_player and not player._opening and not player._candidate, "cleanup")
	player.queue_free()
	await process_frame
	print("PCVR_STRESS switches=", scopes.size(), " confirmed=", confirmations, " errors=", errors)
	quit(1 if errors else 0)
