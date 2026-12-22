extends SceneTree
const Photo := preload("res://scripts/photo_display.gd")
const Fixture := preload("res://tests/test_photo_preload.gd")
var checks := 0
var failures: Array[String] = []
var folder := ProjectSettings.globalize_path("res://../../build/output/reading-cache/display")

class Host extends Fixture.Host:
	var originals := {}
	var available := true
	var reading_uris: Array[String] = []
	var reading_activations: Array[String] = []
	var memory_policy := {"budget":192*1024*1024,"color":true,"retain":true,"copy_headroom_bytes":64*1024*1024}
	func has_java_method(method: String) -> bool:
		return method in ["reading_render_policy", "preload_reading_photo", "reading_page_cached", "reading_page_window", "activate_reading_photo"] or super.has_java_method(method)
	func reading_render_policy(_double: bool) -> String: return JSON.stringify(memory_policy)
	func activate_reading_photo(id: int, uri: String) -> bool:
		reading_activations.append(uri)
		return activate_photo(id)
	func reading_page_window(_payload: String) -> void: pass
	func reading_page_cached(_uri: String) -> bool: return available
	func preload_reading_photo(uri: String) -> int:
		reading_uris.append(uri)
		return preload_photo(uri)
	func make_file(uri: String) -> Dictionary:
		return super.make_file(str(originals.get(uri, uri)))
	func pdf_close(_session: String) -> void: pass
	func archive_close(_session: String) -> void: pass

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); push_error(message)

func _initialize() -> void: run.call_deferred()

func settle(photo: Node3D, host: Host, target: int = -1) -> void:
	var until := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < until:
		host.complete()
		for id in host.depth_pending.keys(): host.complete_depth(id)
		if target < 0 and not photo.loading: break
		if target >= 0:
			photo.finish_transition(); photo._reveal_seconds = 0; photo._placeholder.visible = false
			photo._pump_prefetch()
			var entry: Dictionary = photo._prefetched.get(target, {})
			if entry.get("stage") == "done" and entry.get("result", {}).has("ready_texture"): break
		await create_timer(.01).timeout
	if target < 0: check(not photo.loading and photo.error.is_empty(), "Foreground completes without error")
	else:
		var entry: Dictionary = photo._prefetched.get(target, {})
		check(entry.get("stage") == "done" and entry.get("result", {}).has("ready_texture"), "Neighbour colour is decoded and uploaded")

func make_photo(double: bool, scheme: String) -> Array:
	var photo := Photo.new(); photo.history_enabled = false
	photo.mode_memory = preload("res://scripts/file_mode_memory.gd").new(folder.path_join("modes"))
	root.add_child(photo)
	photo.magazine.cache_directory = folder.path_join("spreads")
	var host := Host.new(); host.folder = folder; host.use_stereo = true
	host.ready = photo._on_ready; host.depth = photo._on_depth; host.preload_depth = photo._on_prefetch_depth
	photo.platform = host; photo.archive_mode = scheme != "file"
	photo.gallery.mode = photo.Gallery.Layout.MAGAZINE if double else photo.Gallery.Layout.SINGLE
	for i in 8:
		var source := folder.path_join("original-%d.png" % i)
		var image := Image.create(80 + i * 2, 120, false, Image.FORMAT_RGB8)
		image.fill(Color.RED if i % 2 == 0 else Color.BLUE); image.save_png(source)
		var uri := "%s://book/%d" % [scheme, i] if scheme != "file" else "file://" + source
		host.originals[uri] = "file://" + source
		photo.queue.append({"uri":uri,"title":"Page %d" % i})
	return [photo, host]

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	await stereo_spread_checks()
	for double in [false, true]:
		for scheme in ["comic", "pdfpage", "file"]:
			if not double and scheme == "file": continue # Existing ordinary single-photo suite covers it.
			var pair := make_photo(double, scheme)
			var photo: Node3D = pair[0]; var host: Host = pair[1]
			host.available = false
			photo.auto_depth = true
			photo._select(0); await settle(photo, host)
			var next := 2 if double else 1
			photo.finish_transition(); photo._reveal_seconds = 0
			photo._pump_prefetch()
			if scheme != "file": check(host.preloads == 0, "Render prefetch waits for original file cache")
			host.available = true
			await settle(photo, host, next)
			var entry: Dictionary = photo._prefetched[next]
			var texture: Texture2D = entry.result.ready_texture
			check(not entry.has("depth_data") and host.background_depth.is_empty(), "Neighbour prepares no depth or stereo")
			var opens := host.opens; var depth_calls := host.depth_calls
			check(host.reading_uris.size() == (3 if double else 1), "Spread prepares two original pages and one joined source")
			if double: check(host.reading_uris.back().ends_with(".t3di"), "Spread prefetch hands the joined rows over raw, as the foreground does")
			photo._select(next, 1)
			check(not photo.loading and photo.index == next, "Ready neighbour displays synchronously at selection")
			check(not photo.depth_enabled and photo._stereo_texture == null and photo._texture == texture, "Cached colour is adopted while current-page 3D starts")
			check(host.opens == opens and host.depth_calls == depth_calls + 1, "Cache hit reuses the source and starts exactly one current-page conversion")
			check(host.reading_activations.back() == str(photo.queue[next].uri), "Promotion advances the original-file selection as well as the native source")
			check(photo.placeholder_visible() and photo.snapshot().loading and photo._reveal_seconds == 0 \
				and photo.material.get_shader_parameter("presentation_opacity") == 0.0, "Cached 3D spread stays under flowing glass until its final renderer is ready")
			if double:
				check(photo._size == Vector2(170,120), "Prepared spread contains both full-resolution pages")
				var pixels: Image = photo._texture.get_image()
				check(pixels.get_pixel(10,60).r > .8 and pixels.get_pixel(150,60).b > .8, "Spread shows the correct left and right pages")
			await settle(photo, host, next * 2)
			check(photo._prefetched.has(0), "Previous page/spread remains within the window")
			photo._select(next * 2, 1)
			check(not photo._prefetched.has(0) and photo._recent_files.is_empty(), "Outside spread is released without a hidden recent-file cache")
			# Turning back reuses colour; regenerated 3D remains covered as on a forward turn.
			opens = host.opens; depth_calls = host.depth_calls
			photo._select(next, -1)
			check(not photo.loading and not photo.depth_enabled and host.opens == opens and host.depth_calls == depth_calls + 1, "Reverse turn reuses colour and recomputes only its current-page 3D")
			check(photo._prefetched.values().all(func(value): return not value.has("depth_data") and not value.get("result", {}).has("depth_data")), "Previous page retains no 3D resources")
			photo._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
			check(photo._prefetched.is_empty(), "Backgrounding releases neighbouring render resources")
			photo._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
			photo.close_image(); photo.free()
			check(host.held.is_empty(), "Closing releases all native page/spread sources")
	# Cancellation while only the first half of a spread is ready cannot promote half a page.
	var pair := make_photo(true, "pdfpage")
	var photo: Node3D = pair[0]; var host: Host = pair[1]
	photo._select(0); await settle(photo, host)
	photo.finish_transition(); photo._reveal_seconds = 0; photo._pump_prefetch()
	check(photo._prefetched.has(2) and not photo.reading_render.complete(photo._prefetched[2]), "Incomplete spread is marked non-promotable")
	photo._select(6, 1); await settle(photo, host)
	host.complete(); await process_frame
	check(photo.index == 6 and not photo._prefetched.has(2), "Late cancelled preload cannot replace a distant selection")
	photo.close_image(); photo.free()
	# Refuse a huge second original before composition or speculative depth conversion.
	pair = make_photo(true, "comic"); photo = pair[0]; host = pair[1]
	host.available = false; photo.auto_depth = true
	var huge := Image.create(8192,8,false,Image.FORMAT_RGB8); huge.fill(Color.WHITE)
	var huge_path := folder.path_join("huge-page.png"); huge.save_png(huge_path); huge = null
	host.originals["comic://book/3"] = "file://" + huge_path
	photo._select(0); await settle(photo, host)
	var before_depth := host.depth_calls
	host.available = true; photo.finish_transition(); photo._reveal_seconds = 0
	var reject_until := Time.get_ticks_msec() + 5000
	while not photo._prefetch_failed.has(2) and Time.get_ticks_msec() < reject_until:
		host.complete(); photo._pump_prefetch(); await create_timer(.01).timeout
	check(photo._prefetch_failed.has(2) and not photo._prefetched.has(2), "8K second page discards the partial spread")
	check(host.depth_calls == before_depth and host.held.size() == 1, "Rejected spread neither runs 3D nor leaks either source")
	photo.close_image(); photo.free()
	# Late neighbour results never read potentially huge stereo files or change selection.
	pair = make_photo(false, "pdfpage"); photo = pair[0]; host = pair[1]
	photo.auto_depth = true; photo._select(0); await settle(photo, host)
	await settle(photo, host, 1)
	var entry: Dictionary = photo._prefetched[1]
	var id := int(entry.id)
	var calls := host.depth_calls
	photo._on_prefetch_depth(id, JSON.stringify({"state":"ready","stereo_path":"missing-8192.rgba"}))
	check(photo._depth_queue.is_empty() and not entry.has("depth_data") and host.depth_calls == calls, "Legacy neighbour 3D result is ignored before file loading")
	photo._select(1,1)
	check(not photo.loading and not photo.depth_enabled and photo._stereo_texture == null, "3D-enabled cache hit first displays ordinary colour")
	await settle(photo,host)
	var until := Time.get_ticks_msec()+5000
	while not photo.depth_enabled and Time.get_ticks_msec()<until: await create_timer(.01).timeout
	check(photo.depth_enabled and photo._stereo_texture != null, "Only the selected page receives generated 3D")
	check(not host.depth_paths.has(int(photo._prefetched[0].id)), "Leaving a converted page discards its native generated files")
	photo.close_image(); photo.free()
	# Admission and eviction have different watermarks: using reserved working memory
	# must not evict an already prepared page or cancel a running conversion.
	pair = make_photo(true, "pdfpage"); photo = pair[0]; host = pair[1]
	host.memory_policy = {"budget":96*1024*1024,"color":true,"retain":true,"copy_headroom_bytes":64*1024*1024}
	photo.auto_depth = true
	photo._select(0); await settle(photo, host)
	await settle(photo, host, 2)
	check(photo.reading_render.budget_bytes() == 96*1024*1024, "Low-memory double-page policy reaches the display cache")
	var low_calls := host.depth_calls
	photo._pump_prefetch()
	check(host.depth_calls == low_calls and not photo._prefetched[2].has("depth_data"), "Memory admission prepares colour without background 3D")
	var current_texture: Texture2D = photo._texture
	var cached_texture: Texture2D = photo._prefetched[2].result.ready_texture
	host.memory_policy.color = false; photo.reading_render.policy_poll_at = 0
	photo.reading_render.refresh_policy()
	check(photo._prefetched[2].result.ready_texture == cached_texture, "Admission watermark preserves an already allocated neighbour")
	host.memory_policy.retain = false; host.memory_policy.budget = 0; photo.reading_render.policy_poll_at = 0
	photo.reading_render.refresh_policy()
	check(photo._prefetched.is_empty() and photo._texture == current_texture and photo.depth_enabled, "Pressure watermark releases neighbours while preserving current 3D")
	host.memory_policy.color = true; host.memory_policy.retain = true; host.memory_policy.budget = 96*1024*1024
	photo.reading_render.policy_poll_at = 0; photo.reading_render.refresh_policy(); photo._pump_prefetch()
	check(photo._prefetched.is_empty() and photo.reading_render.resume_at > Time.get_ticks_msec(), "Pressure recovery waits before restarting speculative work")
	photo.reading_render.resume_at = 0
	await settle(photo, host, 2)
	photo._select(2, 1)
	check(not photo.loading and not photo.depth_enabled, "Recovered low-memory cache promotes colour without a 3D cache")
	photo.finish_transition(); photo._reveal_seconds = 0
	await settle(photo, host, 4)
	# A finished neighbour 3D pair (here 128 MiB) lives under the separate depth resident limit.
	var depth_map := Image.create(4096, 4096, false, Image.FORMAT_RGBA8); var depth_pair := Image.create(4096, 4096, false, Image.FORMAT_RGBA8)
	photo._prefetched[4]["depth_data"] = {"image":depth_map, "stereo_image":depth_pair}
	photo.reading_render.trim()
	check(photo._prefetched.has(4) and photo._prefetched[4].has("depth_data") and not photo._prefetch_failed.has(4),
		"The colour reading budget never evicts a neighbour for its prepared 3D pair")
	photo.close_image(); photo.free()
	await copy_headroom_checks()
	await spread_reuse_checks()
	await mixed_page_checks()
	print("Reading render cache: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func spread_reuse_checks() -> void:
	var pair := make_photo(true, "pdfpage")
	var photo: Node3D = pair[0]; var host: Host = pair[1]
	photo.auto_depth = false; photo.magazine.right_to_left = true
	photo._select(0); await settle(photo,host)
	await settle(photo,host,2)
	var split: Array = photo._display_result.comic_rects
	# A layer can retain the full picture even if it exceeds the decoded-image budget.
	photo._full_image = photo._display_result.image
	photo._display_result = {}
	photo.navigate(1); await settle(photo,host)
	var opens := host.opens
	for i in 4:
		var to := 0 if i % 2 == 0 else 2
		check(photo._prefetched.has(to), "Previous registered spread retained")
		if not photo._prefetched.has(to): break
		# Also exercise file-only hits after the colour budget was exhausted.
		if i > 0: photo._prefetched[to].erase("result")
		photo.navigate(-1 if to == 0 else 1); await settle(photo,host)
		check(photo.index == to and photo._size == Vector2(162 if to == 0 else 170,120), "A round trip never appends a duplicate page")
		check(photo._display_result.get("magazine",false) and photo._display_result.comic_rects.size()==2, "Reused spread keeps progress and OCR layout")
		if i > 0: check(not photo._display_result.has("thumbnail"), "A restored spread is not used as the first page thumbnail")
		if to == 0: check(photo._display_result.comic_rects == split and photo.queue[0].photo_info.width == 80,"Preserve exact RTL seam and original page metadata")
		check(host.opens == opens, "Returning to a registered spread never fetches or registers another page")
	photo.close_image(); photo.free()
	check(host.held.is_empty(), "Reused layouts do not hold native sources")

func mixed_page_checks() -> void:
	for prefetch in [false,true]:
		var pair := make_photo(true, "pdfpage" if prefetch else "comic")
		var photo: Node3D = pair[0]; var host: Host = pair[1]
		photo.auto_depth = false; host.available = prefetch
		photo.magazine.right_to_left = prefetch
		for at in [3,4]:
			var scan := Image.create(160,120,false,Image.FORMAT_RGB8)
			scan.fill(Color.GREEN)
			scan.save_png(folder.path_join("original-%d.png" % at))
		photo._select(0); await settle(photo,host)
		for step in [[2,1,84],[3,1,160],[4,1,160],[5,2,182],[7,1,94],[5,2,182],[4,1,160],[3,1,160],[2,1,84],[0,2,162]]:
			if prefetch and step[0] > photo.index: await settle(photo,host,int(step[0]))
			photo.navigate(1 if step[0] > photo.index else -1); await settle(photo,host)
			check(photo.index == step[0] and photo.snapshot().magazine_pages == step[1] and photo._size.x == step[2],
				"Portrait, wide scans and following pairs stay reversible at %d, prefetch=%s" % [step[0],prefetch])
		photo._select(4); await settle(photo,host)
		photo.magazine.toggle_single(); await settle(photo,host)
		check(photo._size.x == 250 and photo.magazine.count(4)==2, "Manual pairing can override a wide scan")
		photo.magazine.toggle_single(); await settle(photo,host)
		check(photo._size.x == 160 and photo.magazine.count(4)==1, "Wide page can be shown alone again")
		photo.close_image(); photo.free()
		check(host.held.is_empty(), "Wide-page turns release all native sources")
	# When resuming in the middle, either of the two unseen preceding pages may be wide.
	for wide in [2,3]:
		var pair := make_photo(true, "pdfpage")
		var photo: Node3D = pair[0]; var host: Host = pair[1]
		host.available = false; photo.auto_depth = false
		Image.create(160,120,false,Image.FORMAT_RGB8).save_png(folder.path_join("original-%d.png" % wide))
		photo._select(4); await settle(photo,host)
		photo.navigate(-1); await settle(photo,host)
		check(photo.index == 3 and photo.snapshot().magazine_pages == 1,"Reverse discovery shows the nearer page without repeating the current one")
		photo.navigate(-1); await settle(photo,host)
		check(photo.index == (2 if wide == 2 else 1),"Reverse discovery never skips the other source")
		photo.close_image(); photo.free()
	# Returning from single-page mode starts a fresh pairing at the selected page.
	var resumed := make_photo(true, "comic")
	var reader: Node3D = resumed[0]; var source: Host = resumed[1]
	source.available = false; reader.auto_depth = false
	reader._select(3); await settle(reader,source)
	reader.set_layout_mode(reader.Gallery.Layout.SINGLE); await settle(reader,source)
	reader.navigate(-1); await settle(reader,source)
	reader.set_layout_mode(reader.Gallery.Layout.MAGAZINE); await settle(reader,source)
	check(reader.index == 2 and reader.snapshot().magazine_pages == 2 and reader._size.x == 170, "Old starts do not split a new pairing after changing layout")
	reader.close_image(); reader.free()

func stereo_spread_checks() -> void:
	var pair := make_photo(false, "comic")
	var photo: Node3D = pair[0]; var host: Host = pair[1]
	# Each eye is a portrait. The packed image alone looks like a wide scan.
	for i in 5:
		var width := 80 if i % 2 == 0 else 100
		var page := Image.create(width * 2, 120, false, Image.FORMAT_RGB8)
		page.fill(Color.RED if i % 2 == 0 else Color.BLUE)
		page.fill_rect(Rect2i(width, 0, width, 120), Color.GREEN if i % 2 == 0 else Color.YELLOW)
		page.save_png(folder.path_join("original-%d.png" % i))
	photo.queue.resize(5)
	photo._select(0); await settle(photo, host)
	photo.set_stereo_layout(1); photo.toggle_eye_order()
	photo.auto_depth = true
	photo.set_layout_mode(Photo.Gallery.Layout.MAGAZINE); await settle(photo, host)
	check(photo.stereo_sbs and photo.swap_eyes and not photo.top_bottom, "Entering Magazine preserves manual SBS and eye order")
	check_sbs(photo, false)
	if not photo.stereo_sbs or photo._size.x != 360:
		photo.close_image(); photo.free(); return
	await settle(photo, host, 2)
	var opens := host.opens
	photo.navigate(1); await settle(photo, host)
	check(photo.index == 2 and host.opens == opens and photo.swap_eyes, "Prefetched SBS spread promotes without reopening either page")
	check_sbs(photo, false)
	photo.navigate(1); await settle(photo, host)
	check(photo.index == 4 and photo.snapshot().magazine_pages == 1 and photo.stereo_sbs and photo._size.x == 160, "Odd final page keeps both eyes")
	photo.navigate(-1); await settle(photo, host)
	photo.magazine.right_to_left = true; photo.magazine.reload(); await settle(photo, host)
	check_sbs(photo, true)
	check(host.depth_calls == 0 and not photo.depth_requested, "Already stereo pages skip automatic depth")
	photo.set_stereo_layout(0); await settle(photo, host)
	check(not photo.stereo_sbs and photo.magazine.count(2) == 1, "Mono rechecks wide scans")
	photo.set_stereo_layout(1); await settle(photo, host)
	check_sbs(photo, true)
	photo.close_image(); photo.free()
	check(host.held.is_empty(), "Closing releases all stereo spreads")

func check_sbs(photo: Node3D, rtl: bool) -> void:
	check(photo._size == Vector2(360,120) and photo.snapshot().magazine_pages == 2, "Two SBS portraits form one spread")
	if photo._size.x != 360: return
	var image: Image = photo._texture.get_image()
	check(image.get_pixel(10,60) == (Color.BLUE if rtl else Color.RED) and image.get_pixel(170,60) == (Color.RED if rtl else Color.BLUE)
		and image.get_pixel(190,60) == (Color.YELLOW if rtl else Color.GREEN) and image.get_pixel(350,60) == (Color.GREEN if rtl else Color.YELLOW),
		"Each eye sees both pages in reading order, RTL=%s" % rtl)
	check(photo.material.get_shader_parameter("stereo_sbs") and is_equal_approx(photo._flat.size.x / photo._flat.size.y, 1.5),
		"Flat surface uses the two-page aspect of one eye")

func copy_headroom_checks() -> void:
	var pair := make_photo(true, "pdfpage")
	var photo: Node3D = pair[0]; var host: Host = pair[1]
	host.available = false; photo.auto_depth = true
	photo._select(0); await settle(photo, host)
	photo.set_process(false); photo.finish_transition(); photo._reveal_seconds = 0
	var current: Texture2D = photo._texture
	var first := Image.create(64,96,false,Image.FORMAT_RGBA8); first.generate_mipmaps()
	var entry := {"id":777,"stage":"second","decoded":false,
		"info":{"path":folder.path_join("original-3.png"),"width":86,"height":120},
		"first":{"image":first,"info":{"width":64,"height":96}}}
	photo._prefetched[2] = entry
	var copy_bytes: int = photo.reading_render.memory(entry.first, {})
	host.memory_policy.copy_headroom_bytes = copy_bytes - 1
	photo.reading_render.policy_poll_at = 0; photo._pump_prefetch()
	check(photo._prefetch_decode.is_empty(), "The private first-page copy needs headroom beyond the decoder's work reserve")
	check(photo._prefetched.has(2) and not photo._prefetch_failed.has(2) and photo._texture == current,
		"Copy pressure defers speculation without discarding the retained first page or current display")
	photo._prefetch_decode = {}; host.memory_policy.erase("copy_headroom_bytes")
	photo.reading_render.policy_poll_at = 0; photo._pump_prefetch()
	check(photo._prefetch_decode.is_empty(), "Unknown Android copy headroom cannot start a spread")
	host.memory_policy.copy_headroom_bytes = copy_bytes
	photo.reading_render.policy_poll_at = 0; photo._pump_prefetch()
	check(not photo._prefetch_decode.is_empty(), "Recovered copy headroom resumes the same partial spread")
	host.memory_policy.copy_headroom_bytes = copy_bytes - 1
	photo.reading_render.policy_poll_at = 0; photo.reading_render.refresh_policy(); photo._process(.01)
	check(photo._thread == null and not photo._prefetch_decode.is_empty(),
		"A queued spread rechecks copy headroom before starting its worker")
	check(photo._texture == current and photo.depth_enabled, "Waiting for copy headroom preserves the current 3D photo")
	photo._prefetch_decode = {}; host.memory_policy.color = false; host.memory_policy.copy_headroom_bytes = 0
	photo.reading_render.policy_poll_at = 0; photo.reading_render.refresh_policy()
	photo.set_process(true); photo._select(2,1); await settle(photo,host)
	check(photo.index == 2 and photo.depth_enabled and photo.error.is_empty(),
		"Foreground 3D opens normally while speculative copy admission is closed")
	photo.close_image(); photo.free()
