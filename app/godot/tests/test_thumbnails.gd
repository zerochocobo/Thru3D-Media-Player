extends SceneTree
## Library pictures. Needs a renderer (run without --headless):
## godot --xr-mode off --rendering-driver opengl3 --path app/godot --script res://tests/test_thumbnails.gd

const Thumbnails := preload("res://scripts/thumbnail_cache.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Recent := preload("res://scripts/recent_files.gd")

var checks := 0
var failures: Array[String] = []

class PhotoCacheHost extends RefCounted:
	var files := 3
	var bytes := 12582912
	var clears := 0
	var poster_clears := 0
	var poster_bytes := 4096
	func photo_cache_usage() -> String:
		return JSON.stringify({"files": files, "bytes": bytes})
	func clear_photo_cache() -> bool:
		clears += 1
		files = 0; bytes = 0
		return true
	func media_server_cache_usage() -> String:
		return JSON.stringify({"files": int(poster_bytes > 0), "bytes": poster_bytes})
	func clear_media_server_cache() -> bool:
		poster_clears += 1
		poster_bytes = 0
		return true

func check(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures.append(message)
		push_error(message)

## The cache size is scanned off the main thread; the row shows it once the scan lands.
func _cache_scanned(menu: Node) -> void:
	for frame in 300:
		if menu._cache_task < 0 and menu._cache_usage is Vector2i: return
		await process_frame

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	Thumbnails.clear()
	# Crop: a 16:9 piece of one eye.
	var flat := Thumbnails.crop_for(0, Vector2(1920, 1080))
	check(flat.is_equal_approx(Vector4(0, 0, 1, 1)), "Flat 16:9 eye is used whole: %s" % flat)
	var vr180 := Thumbnails.crop_for(1, Vector2(4096, 4096))
	check(is_equal_approx(vr180.z, 0.5) and is_equal_approx(vr180.w, 0.28125) and is_equal_approx(vr180.x, 0.25), "VR180 uses the centre of the eye: %s" % vr180)
	var tall := Thumbnails.crop_for(0, Vector2(1080, 1920))
	check(is_equal_approx(tall.z, 1.0) and tall.w < 1.0 and is_equal_approx(tall.y, (1.0 - tall.w) * 0.5), "A portrait eye gives its middle band: %s" % tall)

	# Capture renders the left eye of a side-by-side frame, top row on top.
	var frame := Image.create(640, 180, false, Image.FORMAT_RGBA8)
	frame.fill_rect(Rect2i(0, 0, 320, 90), Color(0, 1, 0))
	frame.fill_rect(Rect2i(0, 90, 320, 90), Color(1, 0, 0))
	frame.fill_rect(Rect2i(320, 0, 320, 180), Color(0, 0, 1))
	var source := ImageTexture.create_from_image(frame)
	var holder := Node.new()
	root.add_child(holder)
	var shot: Image = await Thumbnails.capture(holder, source.get_rid(), false, true, Vector4(0, 0, 1, 1))
	check(shot != null and shot.get_size() == Thumbnails.SIZE, "Capture has the picture size")
	if shot:
		var top := shot.get_pixel(160, 30)
		var bottom := shot.get_pixel(160, 150)
		check(top.g > 0.8 and top.r < 0.2 and top.b < 0.2, "Top of the left eye on top: %s" % top)
		check(bottom.r > 0.8 and bottom.g < 0.2 and bottom.b < 0.2, "Bottom of the left eye below: %s" % bottom)
		check(Thumbnails.store("file:///v.mp4", shot), "Stored")
	check(Thumbnails.has("file:///v.mp4") and Thumbnails.texture("file:///v.mp4") != null, "Stored picture loads")
	check(Thumbnails.usage().x == 1 and Thumbnails.usage().y > 0, "Usage counts the file")
	var wide := Image.create(800, 200, false, Image.FORMAT_RGB8)
	check(Thumbnails.fit(wide).get_size() == Thumbnails.SIZE, "Covers of any shape fill the tile")
	# Cropped by default: every picture fills the tile from its centre, an upright one too.
	var landscape := Image.create(400, 300, false, Image.FORMAT_RGB8)
	landscape.fill(Color(0, 0, 1)); landscape.fill_rect(Rect2i(0, 0, 400, 30), Color(1, 0, 0))
	var cropped := Thumbnails.fit(landscape)
	check(cropped.get_pixel(160, 2).b > 0.8 and cropped.get_pixel(2, 90).b > 0.8, "A landscape picture still fills the tile by its centre")
	var upright := Image.create(300, 600, false, Image.FORMAT_RGB8)
	upright.fill(Color(0, 1, 0)); upright.fill_rect(Rect2i(0, 0, 300, 60), Color(1, 0, 0)); upright.fill_rect(Rect2i(0, 540, 300, 60), Color(0, 0, 1))
	check(not Thumbnails.whole, "Previews are cropped unless the setting says otherwise")
	var middle := Thumbnails.fit(upright)
	check(middle.get_pixel(160, 4).g > 0.8 and middle.get_pixel(160, 175).g > 0.8 and middle.get_pixel(4, 90).g > 0.8, "An upright cover is cropped to its middle by default")
	# A panorama is cropped like the rest: no margin above or below.
	var panorama := Image.create(800, 400, false, Image.FORMAT_RGB8)
	panorama.fill(Color(0, 1, 0)); panorama.fill_rect(Rect2i(0, 0, 40, 400), Color(1, 0, 0)); panorama.fill_rect(Rect2i(760, 0, 40, 400), Color(0, 0, 1))
	var filled := Thumbnails.fit(panorama)
	check(filled.get_pixel(160, 2).g > 0.8 and filled.get_pixel(160, 177).g > 0.8 and filled.get_pixel(3, 90).g > 0.8, "A 2:1 panorama fills the tile without margins")
	# Whole pictures (the setting): nothing is cropped.
	Thumbnails.whole = true
	check(not Thumbnails.shown_whole(Vector2i(1920, 1080)) and Thumbnails.shown_whole(Vector2i(8192, 4096)), "The tile's own shape is never framed")
	var ends := Thumbnails.fit(panorama)
	check(ends.get_pixel(4, 90).r > 0.8 and ends.get_pixel(315, 90).b > 0.8, "A whole panorama shows both its ends")
	var above := ends.get_pixel(160, 3)
	check(above.g > 0.15 and above.g < 0.7 and ends.get_pixel(160, 12).g > 0.8, "Its margin above is 10 of 180 pixels of darkened picture: %s" % above)
	var whole := Thumbnails.fit(upright)
	check(whole.get_size() == Thumbnails.SIZE, "An upright cover keeps the tile size")
	check(whole.get_pixel(160, 4).r > 0.8 and whole.get_pixel(160, 175).b > 0.8 and whole.get_pixel(160, 90).g > 0.8, "An upright cover shows its top, middle and bottom")
	check(whole.get_pixel(120, 90).g > 0.8 and whole.get_pixel(199, 90).g > 0.8, "It is as wide as its shape allows (90 of 320 pixels)")
	var side := whole.get_pixel(40, 90)
	check(side.g > 0.15 and side.g < 0.7 and side.r < 0.3 and side.b < 0.3, "Its sides are a darkened copy of the picture, not bars: %s" % side)
	var square := Image.create(500, 500, false, Image.FORMAT_RGB8)
	square.fill(Color(0, 1, 0)); square.fill_rect(Rect2i(0, 0, 500, 50), Color(1, 0, 0))
	check(Thumbnails.fit(square).get_pixel(160, 4).r > 0.8, "A square cover is shown whole too")
	check(Thumbnails.fit(landscape).get_pixel(160, 2).r > 0.8 and Thumbnails.fit(landscape).get_pixel(4, 90).b < 0.7, "A 4:3 picture keeps its top and gets side margins")
	Thumbnails.whole = false

	# Library tiles use the picture; DLNA covers only come from the server's URL.
	var menu := Menu.new()
	root.add_child(menu)
	menu.toggle()
	check(menu._picture({"uri": "file:///v.mp4", "icon": "video"}) != null, "Played video tile shows its frame")
	check(menu._picture({"uri": "smb://nas/new.mp4", "icon": "video"}) == null and menu._covers.is_empty(),
		"Unplayed SMB video: no picture and nothing fetched")
	menu._picture({"uri": "http://127.0.0.1:9/v.mp4", "cover": "http://127.0.0.1:9/cover.jpg", "icon": "video"})
	check(menu._covers.has("http://127.0.0.1:9/cover.jpg"), "DLNA cover is fetched from the server's URL")
	menu._cancel_covers()

	# Settings > general > clear cache: the first press arms, the second clears.
	menu.section = Menu.Section.SETTINGS
	menu.tab = menu.GENERAL_TAB
	menu.refresh()
	check(str(menu.rows[menu.rows.find_custom(func(r): return r.has("storage_cache"))].detail) == "", "Switching to General does not wait for the disk scan")
	await _cache_scanned(menu)
	menu._choose(menu.rows[menu.rows.find_custom(func(r): return r.has("storage_cache"))])
	var index := menu.rows.find_custom(func(r): return r.get("clear_cache") == "thumbnails")
	check(index >= 0 and str(menu.rows[index].detail) != "", "Clear cache row shows the size")
	menu._choose(menu.rows[index])
	check(Thumbnails.has("file:///v.mp4") and menu._confirm == "clear_cache/thumbnails", "First press only arms")
	menu._choose(menu.rows[menu.rows.find_custom(func(r): return r.has("clear_cache"))])
	await _cache_scanned(menu)
	check(not Thumbnails.has("file:///v.mp4") and Thumbnails.usage().x == 0, "Second press clears the cache")
	var photo_host := PhotoCacheHost.new()
	menu.platform = photo_host
	menu._cache_usage = null
	menu.refresh()
	await _cache_scanned(menu)
	var all_row: Dictionary = menu.rows[menu.rows.find_custom(func(r): return r.get("clear_cache") == "all")]
	check(menu._cache_result.photos == Vector2i(3, 12582912) and menu._cache_result.posters == Vector2i(1, 4096),
		"Photo and poster caches are each counted without thumbnails")
	var poster_row: Dictionary = menu.rows[menu.rows.find_custom(func(r): return r.get("clear_cache") == "posters")]
	menu._choose(poster_row)
	menu._choose(poster_row)
	await _cache_scanned(menu)
	check(photo_host.poster_clears == 1 and photo_host.clears == 0 and menu._cache_usage == Vector2i(3, 12582912),
		"Clearing posters leaves the photo cache")
	menu._choose(all_row)
	check(photo_host.clears == 0, "First press does not delete photo files")
	menu._choose(all_row)
	await _cache_scanned(menu)
	check(photo_host.clears == 1 and menu._cache_usage == Vector2i.ZERO, "Confirmed clear reaches Android and refreshes the remaining size")
	menu.platform = null

	# Every stable playback source can keep its displayed frame; ephemeral proxies cannot.
	check(Video._thumbnail_source("smb://nas/a.mp4") and Video._thumbnail_source("content://media/1")
		and Video._thumbnail_source("http://192.168.31.185/a.mp4") and Video._thumbnail_source("https://nas/a.mp4")
		and Video._thumbnail_source("cloud://account/a.mp4") and Video._thumbnail_source("medialib://server/scene/1"),
		"Played local, SMB, DLNA, cloud and media-server videos get a frame")
	check(not Video._thumbnail_source("http://127.0.0.1:8765/proxy") and not Video._thumbnail_source("ftp://nas/a.mp4"),
		"Ephemeral proxy and unsupported sources are not persisted")
	var recent := Recent.new("user://thumbnail_recent_test")
	recent.clear_all(); recent.save()
	var uri := "http://192.168.31.185/movie.mp4"
	var cover := "http://192.168.31.185/cover.jpg"
	recent.opened(uri, "DLNA movie", false)
	check(recent.set_cover(uri, cover) and recent.save(), "DLNA cover is saved with the recent entry")
	recent.opened(uri, "DLNA movie reopened", false); recent.save()
	var reloaded := Recent.new("user://thumbnail_recent_test")
	reloaded.load_saved()
	check(reloaded.lookup(uri).get("cover") == cover, "Reopening and reloading history preserve the server cover URL")
	check(not reloaded.set_cover(uri, "file:///private/image.jpg") and not reloaded.set_cover(uri, "javascript:test"),
		"Recent covers accept only HTTP images")
	menu.catalog = reloaded; menu.section = Menu.Section.RECENT; menu.refresh()
	check(menu.rows.size() == 1 and menu.rows[0].get("cover") == cover, "Recent tiles retain DLNA cover metadata")
	Thumbnails.store(uri, frame)
	check(menu._picture(menu.rows[0]) != null, "Unavailable DLNA cover falls back to the played frame immediately")
	menu.refresh()
	var recent_tile: Dictionary = menu._buttons.filter(func(b): return b.target == menu.ROW_BASE)[0]
	var recent_area: MeshInstance3D = recent_tile.node.get_child(1)
	check(recent_area.material_override.get_shader_parameter("picture") == Thumbnails.texture(uri), "Actual recent card binds the screenshot when its DLNA cover is absent")
	menu._cancel_covers()
	Thumbnails.store(cover, wide)
	var server_picture := menu._picture(menu.rows[0])
	check(server_picture == Thumbnails.texture(cover), "Available server cover takes priority over a played frame")
	menu.set_scene_overlay(true)
	recent_tile.artwork = {"surface": recent_area}
	menu._update_thumbnail_buttons()
	check(recent_area.material_override.get_shader_parameter("picture") == Thumbnails.texture(uri),
		"A bound animated card keeps ownership of its fitted frame")
	recent_tile.erase("artwork")
	menu._update_thumbnail_buttons()
	menu.set_scene_overlay(false)
	check(recent_area.material_override.shader == Menu.THUMBNAIL and recent_area.material_override.get_shader_parameter("picture") == server_picture,
		"A cover loaded over the cinema survives returning to the ordinary menu")
	menu._set_thumbnail(recent_area, null)
	check(not recent_area.material_override.get_shader_parameter("has_picture") and not recent_area.get_meta("menu_capture_detail"),
		"A cleared card shows its themed placeholder")
	menu._update_thumbnail_buttons()
	check(recent_area.material_override.get_shader_parameter("has_picture") and recent_area.get_meta("menu_capture_detail"),
		"Restoring the picture also restores its capture detail")
	check(menu.video_queue()[0].metadata.cover == cover, "Previous/next playback queue keeps cover metadata")
	menu._cancel_covers(); reloaded.clear_all(); reloaded.save()
	var protected_uris: Array = []
	for i in 255: protected_uris.append("file:///protected/%d" % i)
	protected_uris.append(uri)
	Thumbnails.protect_keys(protected_uris)
	check(Thumbnails._protected.size() == 256 and Thumbnails.MAX_BYTES == 1024 * 1024 * 1024,
		"All 256 recent slots are protected within a 1 GiB disk budget")
	for cache_index in 4: Thumbnails.store("http://nas/cache-test/%d" % cache_index, frame)
	Thumbnails.prune(2)
	check(Thumbnails.usage().x == 2 and Thumbnails.has(uri), "Bounded cache pruning preserves the current recent screenshot")
	Thumbnails.protect_keys([])
	Thumbnails.prune(256, 1)
	check(Thumbnails.usage().x == 0, "Byte limit also evicts generated thumbnails")

	Thumbnails.clear()
	print("thumbnail checks=%d failures=%d" % [checks, failures.size()])
	Thumbnails.finish()
	quit(1 if failures.size() > 0 else 0)
