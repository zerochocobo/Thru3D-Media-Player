extends SceneTree
## "Set as preview picture": the user's own picture stands before every automatic one, and only the file's
## settings, the file itself or the user take it away.
## godot --headless --xr-mode off --path app/godot --script res://tests/test_chosen_preview.gd
const Cache := preload("res://scripts/thumbnail_cache.gd")
const Chosen := preload("res://scripts/chosen_preview.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Fixtures := preload("res://tests/test_layer_thumbnail.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const LOCAL := "file:///storage/emulated/0/Movies/a.mp4"
const SHARE := "smb://nas/Movies/b.mkv"
var failures := 0
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error(message)

func _initialize() -> void: _run.call_deferred()

func plain(color: Color) -> Image:
	var image := Image.create_empty(320, 180, false, Image.FORMAT_RGB8)
	image.fill(color)
	return image

## What a card shows, read from the disk again.
func shown(uri: String) -> String:
	Cache._textures.clear()
	var until := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < until:
		var texture := Cache.texture(uri)
		if texture: return named(texture)
		if not Cache.has(uri): return "none"
		Cache.poll()
		await process_frame
	return "late"

func named(texture: Texture2D) -> String:
	if not texture: return "none"
	var pixel := texture.get_image().get_pixel(160, 90)
	return "red" if pixel.r > 0.6 and pixel.g < 0.3 else "green" if pixel.g > 0.6 and pixel.r < 0.3 else "blue" if pixel.b > 0.6 and pixel.r < 0.3 else "grey"

func _run() -> void:
	if not OS.get_user_data_dir().contains("thumbnail-tests"):
		push_error("Use isolated thumbnail-tests user data"); quit(1); return
	Privacy.configure(Privacy.ALL); Privacy.configure_file_settings(Privacy.ALL)
	Cache.clear(); Chosen.clear(false)
	await storage()
	await library()
	await film()
	Cache.clear(); Chosen.clear(false); Cache.finish()
	print("Chosen preview: %d checks, %d failures" % [checks, failures])
	quit(int(failures > 0))

func storage() -> void:
	for uri in [LOCAL, SHARE]:
		Cache.store(uri, plain(Color.RED), uri == SHARE)
		check(await shown(uri) == "red", "The automatic picture")
		check(Cache.choose(uri, plain(Color.GREEN)) and await shown(uri) == "green", "The user's picture stands before it")
		Cache.store(uri, plain(Color.BLUE))
		check(await shown(uri) == "green" and Cache.has_played_picture(uri) and not Cache.outdated(uri), "Nothing automatic takes its place, and none is asked for")
	# A start of the app finds them again.
	Chosen.reset_for_test()
	check(Chosen.has(LOCAL) and Chosen.has(SHARE) and await shown(SHARE) == "green", "They are found again after a start")
	# The cache may go, by hand or for want of room.
	Cache.clear()
	check(await shown(LOCAL) == "green" and await shown(SHARE) == "green", "Clearing the picture cache leaves them")
	Cache.store(LOCAL, plain(Color.RED))
	Cache.prune(0, 0)
	check(not FileAccess.file_exists(Cache.path_for(LOCAL)) and await shown(LOCAL) == "green", "and so does running out of room")
	# History kept for nothing: automatic pictures are not read from the disk, these belong to the file's settings.
	Privacy.configure(Privacy.NONE)
	check(await shown(SHARE) == "green", "The choice about history does not touch them")
	Privacy.configure(Privacy.ALL)
	# Another name, another place.
	var moved := "smb://nas/Movies/renamed.mkv"
	Cache.relocate(SHARE, moved)
	check(not Chosen.has(SHARE) and await shown(moved) == "green", "A renamed film keeps its picture")
	Cache.relocate(moved, SHARE)
	# Back to the automatic one.
	Cache.store(LOCAL, plain(Color.RED))
	var before := Cache.revision
	check(Cache.unchoose(LOCAL) and Cache.revision > before and await shown(LOCAL) == "red", "Taking it back shows the automatic picture at once")
	check(Cache.unchoose(LOCAL) and Cache.has_played_picture(LOCAL), "A second time changes nothing")
	# One that cannot be read gives way.
	Cache.choose(LOCAL, plain(Color.GREEN))
	FileAccess.open(Chosen.path_of(LOCAL.sha1_text()), FileAccess.WRITE).store_string("broken")
	check(await shown(LOCAL) == "red" and not Chosen.has(LOCAL), "A broken file gives way to the automatic picture")
	# The file's settings.
	Cache.choose(LOCAL, plain(Color.GREEN))
	check(Cache.clear_chosen(true) and Chosen.has(LOCAL) and not Chosen.has(SHARE), "Clearing network file settings takes only those of the network")
	check(Cache.clear_chosen(false) and not Chosen.has(LOCAL) and await shown(LOCAL) == "red", "Clearing file settings takes them all")
	Privacy.configure_file_settings(Privacy.LOCAL)
	check(Chosen.allowed(LOCAL) and not Chosen.allowed(SHARE) and not Cache.choose(SHARE, plain(Color.GREEN)), "Nothing is written where file settings are not kept")
	Privacy.configure_file_settings(Privacy.ALL)
	# A deleted file.
	Cache.choose(LOCAL, plain(Color.GREEN))
	Cache.forget(LOCAL)
	check(not Chosen.has(LOCAL) and not Cache.has(LOCAL), "A deleted film takes its picture with it")

## The list shows it even where a cover beside the film or a server's stands first.
func library() -> void:
	for modern in [false, true]:
		var menu: Node3D = preload("res://scripts/modern_ui/library.gd").new()
		root.add_child(menu)
		menu.set_process(false)
		menu.ui_prefs.layout = "modern" if modern else "classic"
		check(menu.ui_prefs.modern() == modern, "The look asked for")
		var cover := "http://nas/cover.jpg"
		Cache.store(cover, plain(Color.BLUE))
		var row := {"kind": "video", "title": "b.mkv", "uri": SHARE, "cover": cover, "thumb_scope": "", "thumb_item": {}}
		await shown(cover); Cache.texture(cover)
		check(named(menu._picture(row)) == "blue", "The cover first")
		Cache.choose(SHARE, plain(Color.GREEN))
		await shown(SHARE)
		check(named(menu._picture(row)) == "green", "then the user's own")
		Cache.unchoose(SHARE)
		await shown(cover)
		check(named(menu._picture(row)) == "blue", "and the cover again")
		menu.free()

func film() -> void:
	var bridge := Fixtures.BridgeProbe.new()
	bridge.pending = 0
	var helper := Fixtures.new()
	var video: Video = Video.new()
	video.platform = bridge
	root.add_child(video)
	video.set_process(false)
	video.material = ShaderMaterial.new()
	video._binding = Fixtures.BindingProbe.new()
	var pair := {"session_id": 3, "slot_token": 9, "color_target": "layer", "pts_us": 12000000, "source_epoch": 1, "width": 7680, "height": 3840, "stereo_sbs": true}
	video._binding.bind(video.material, pair)
	video.media.begin(3)
	video.media.last_pair = pair
	video.video_layer_shown = true
	video.geometry = 1
	video.local_uri = SHARE
	var told := []
	video.thumbnail_ready.connect(func(uri): told.append(uri))
	for state in ["playing", "paused"]:
		video.media.state = state
		check(video.preview_ready() and video.preview_needs().is_empty(), "A film on show can give its picture, " + state)
		bridge.requests.clear(); told.clear()
		check(await video.choose_preview() == "Preview picture set" and Chosen.has(SHARE) and told == [SHARE], "It becomes the preview, " + state)
		# The left eye's middle, as the picture that playing leaves.
		check(bridge.requests.size() == 1 and helper.near(bridge.requests[0].crop, [0.125, 0.359375, 0.25, 0.28125]), "The middle of the left eye: " + str(bridge.requests.map(func(r): return r.crop)))
		check(not video._layer_thumbnail_busy and video.preview_ready(), "and the next one may follow")
	# Playing on leaves it alone.
	Cache.store(SHARE, plain(Color.RED))
	check(Chosen.has(SHARE) and await shown(SHARE) == "grey", "Playing on does not replace it")
	check(video.restore_preview() == "Automatic preview restored" and not Chosen.has(SHARE) and await shown(SHARE) == "red" and video._thumb_after_ms < 0, "The automatic one comes back")
	Cache.forget(SHARE); Cache.choose(SHARE, plain(Color.GREEN))
	video.restore_preview()
	check(video._thumb_after_ms == 0, "Without one the film gets one from what plays")
	# A frame that cannot be had says so; a film closed meanwhile says nothing.
	bridge.outcome = "failed"
	check(await video.choose_preview() == "Could not set the preview picture" and not Chosen.has(SHARE), "A failure is told")
	bridge.outcome = "ready"; bridge.pending = 3
	var asked := [null]
	var ask := func(): asked[0] = await video.choose_preview()
	ask.call()
	video.local_uri = LOCAL
	for frame in 8: await process_frame
	check(asked[0] == "" and not Chosen.has(SHARE) and not Chosen.has(LOCAL), "No film gets another's picture")
	# Why not.
	video.local_uri = "medialib://server/item/1"
	check(video.preview_needs() == "This video's poster comes from its server", "A server's film says why")
	video.local_uri = SHARE
	Privacy.configure_file_settings(Privacy.NONE)
	check(video.preview_needs() == "Per-file settings are turned off", "So does a film whose settings are not kept")
	Privacy.configure_file_settings(Privacy.ALL)
	video.cast_token = 4
	check(video.preview_needs() == "Unavailable for this video", "and one that is cast here")
	video.cast_token = 0
	video.media.last_pair = {}
	check(not video.preview_ready(), "Nothing on show, nothing to take")
	helper.free(); video.free()
