extends "res://tests/test_media_server_home.gd"
## Emby home with many complete rows. Keep hit targets, history and image identity
## independent from the number of cards the viewport currently needs.
const Log := preload("res://scripts/diagnostic_log.gd")
const CAPS := {"home_layout":"libraries", "artwork":true, "navigation":[], "home_latest":true}
const ACCOUNT := {"id":"profile", "name":"Private NAS", "provider":"emby", "capabilities":CAPS}
class CountMenu extends "res://scripts/library_menu.gd":
	var draws := 0
	func _draw() -> void:
		draws += 1
		super()

var menu := CountMenu.new()
var platform := Fixture.Platform.new()
var b: RefCounted
var home: RefCounted

func _open(account: Dictionary = ACCOUNT) -> void:
	b.load_servers()
	platform.answer(request_id(b, "servers"), {"servers":[account]})
	var before := menu.draws
	menu._choose(menu.rows[0])
	check(b.busy and request_id(b, "home") > 0, "Icon requests a home for " + account.provider)
	if account.provider == "emby":
		check(menu.draws == before + 1, "One loading layout per Emby icon click")

func _wait_for_jobs() -> void:
	for frame in 120:
		if b._home_parsing.is_empty() and b._decoding.is_empty(): return
		await process_frame
	check(false, "Background tasks completed")

func _run() -> void:
	Log.path = "user://tests/emby-home-%d.jsonl" % Time.get_ticks_usec()
	Log.rotated_path = Log.path + ".1"
	root.add_child(menu)
	menu.attach_platform(platform)
	menu.toggle()
	menu.section = Menu.Section.MEDIA_SERVER
	b = menu.server_browser
	home = b.gallery.home_page
	await _large_home()
	await _preload()
	await _fallback()
	await _banner_fallback()
	await _account_switch()
	b.cancel()
	check(b._waiting.is_empty() and b._home_preloads.is_empty(), "Cancellation releases picture callbacks and preloads")
	menu.free()
	platform.free()
	for failure in failures: push_error(failure)
	print("Emby viewport checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _large_home() -> void:
	_open()
	var libraries := []
	var latest := []
	var history := []
	for k in 12:
		var lib := {"id":"lib%d" % k, "title":"Private Library %d" % k, "has_cover":false}
		libraries.append(lib)
		var videos := []
		for i in 16:
			var video := item("secret-%d-%d" % [k,i], true)
			video.description = "A synopsis. ".repeat(32)
			videos.append(video)
		latest.append({"library":lib, "items":videos})
	for i in 16: history.append(item("recent-%d" % i, true))
	platform.answer(request_id(b, "home"), {"capabilities":CAPS,"libraries":libraries,"recent_opened":history})
	var last := request_id(b, "home_latest")
	platform.answer(last, {"latest":latest})
	check(b._home_parsing.has(last) and not b.busy and home.libraries().size() == 12, "Libraries usable while large latest payload parses")
	await _wait_for_jobs()
	var column: Node = home.column
	var draws := menu.draws
	check(home.latest().size() == 12 and home.slides().size() == 8, "Keep full rows and banner data")
	check(home.strips["latest:0"].cards.size() == 8 and home.strips["latest:1"].cards.is_empty(), "Only the adjacent latest row is built")
	var ahead: Array = b._home_preloads.values().map(func(req): return req.scene_id)
	check("secret-0-13" in ahead and "secret-0-14" not in ahead and "recent-7" in ahead, "One extra page for each live strip")
	check("secret-1-0" in ahead and "secret-1-6" in ahead and "secret-1-7" not in ahead and "secret-2-0" not in ahead, "Preload the next row only")
	check(b._home_preloads.keys().all(func(key): return not b._waiting.has(key)), "No callbacks for speculative images")
	check(b._cover_queue.size() < 24 and b.pending.size() <= Browser.COVER_REQUESTS, "Bounded cover queue")
	var requests: Array = b.pending.keys()
	for id in requests: platform.answer(id, {"state":"error","error":"Cover unavailable"})
	check(menu.draws == draws and home.column == column and b._home_stats.cover_failures == 4, "Four failures cause no redraw")
	var all_stops: Array = home._stops()
	for stop in all_stops + [0.0, home.max_scroll(), 0.0, home.max_scroll()]:
		home.scroll_to(stop)
		home.settle()
		var count := 0
		var targets := {}
		var intact := true
		for name in home.strips:
			var row: Dictionary = home.strips[name]
			count += row.cards.size()
			if row.section.node.visible:
				var shown: Array = row.cards.filter(func(slot): return slot.node.is_visible_in_tree())
				intact = intact and shown.size() == row.visible
			for slot in row.cards:
				var target: int = row.base + slot.index
				intact = intact and menu._tips.get(target) == row.items[slot.index].title and not targets.has(target)
				targets[target] = true
		check(intact and count <= 40, "Complete, bounded rows at stop %.3f" % stop)
		check(menu._buttons.all(func(button): return is_instance_valid(button.node)) and b._waiting.size() <= 42, "No stale targets or unbounded waits")
		for waits in b._waiting.values():
			if not waits.all(func(wait): return is_instance_valid(wait.picture)):
				check(false, "Freed cards no longer subscribe to pictures")
	var tail := Home.LATEST + 1100
	home.glide("latest:11", 9)
	home.tick(0.001)
	check(b._home_preloads.values().any(func(req): return req.scene_id == "secret-11-15"), "A distant glide warms its destination before it arrives")
	home.settle()
	check(not b._home_preloads.values().any(func(req): return req.scene_id.begins_with("secret-0-")), "Old preloads discarded after scrolling")
	home.glide("latest:11", 8)
	home.settle()
	check(b._home_preloads.values().any(func(req): return req.scene_id == "secret-11-1"), "Reverse horizontal glide preloads towards earlier posters")
	home.glide("latest:11", 9)
	home.settle()
	var visible := visible_targets(menu, tail, tail + 100)
	check(visible.size() == 7 and visible.has(tail + 15) and not visible.has(tail), "Last seven films keep their original targets")
	var card: Dictionary = menu._buttons.filter(func(btn): return btn.target == tail + 15).front()
	var pose: Transform3D = card.node.global_transform
	var origin := pose.origin + pose.basis.z * 0.3
	menu.update_pointer("right_hand", origin, -pose.basis.z, true)
	check(menu._hover.get("right_hand") == tail + 15, "Ray hits the final card after diagonal jumps")
	check(menu.draws == draws and home.column == column, "Scrolling does not redraw the page")
	b._home_finish_at = 0
	b.poll()
	var records := FileAccess.get_file_as_string(Log.path)
	check(records.contains("media_server_home") and records.contains("longest_frame_ms") and records.contains("home_latest_apply_ms") and records.contains("home_wait_ms"), "Stage and frame diagnostics")
	check(not records.contains("Private") and not records.contains("secret-") and not records.contains("profile") and not records.contains("medialib://"), "No media metadata logged")
	menu.press_pointer("right_hand", origin, -pose.basis.z, true)
	menu.release_pointer("right_hand", origin, -pose.basis.z, true)
	var detail := request_id(b, "detail")
	check(detail > 0 and platform.requests[detail].scene_id == "secret-11-15", "Last card opens the correct film")
	b.back()
	check(home.scroll_target == home.max_scroll() and visible_targets(menu, tail, tail + 100).has(tail + 15), "Back restores both axes")
	home.scroll_to(all_stops[-2])
	home.settle()
	for k in 12:
		if not home.strips["latest:%d" % k].cards.is_empty():
			var previous := "secret-%d-0" % (k - 1)
			check(b._home_preloads.values().any(func(req): return req.scene_id == previous), "Scrolling up warms the unbuilt row above")
			break

func _preload() -> void:
	_open()
	var libs := []
	for i in 14: libs.append(item("warm%d" % i, false))
	platform.answer(request_id(b, "home"), {"capabilities":CAPS.merged({"home_latest":false}, true), "libraries":libs})
	var strip: Dictionary = home.strips.libraries
	var draws := menu.draws
	var path := ProjectSettings.globalize_path("res://branding/thru3d-icon.png")
	var key: String = b._request_image_key(b._image_request(libs[9]))
	check(strip.cards.size() == 6 and b._home_preloads.size() == 4 and b._home_preloads.has(key), "Five visible libraries plus one neighbour, four more images planned")
	var order := []
	for i in 6:
		var id := request_id(b, "cover")
		if id < 0: break
		order.append(b.pending[id].scene_id)
		platform.answer(id, {"path":path})
	check(order.size() == 6 and order.all(func(id): return id in ["warm0","warm1","warm2","warm3","warm4","warm5"]), "Card requests precede all speculative downloads")
	var peak := 0
	for frame in 120:
		peak = maxi(peak, b.pending.size())
		for id in b.pending.keys():
			if b.pending[id].action != "cover": continue
			match b.pending[id].scene_id:
				"warm6": platform.answer(id, {"state":"error","error":"Cover pending"})
				"warm7": platform.answer(id, {"state":"error","error":"Cover unavailable"})
				_: platform.answer(id, {"path":path})
		await process_frame
		if b._home_preloads.is_empty() and b.pending.is_empty() and b._decoding.is_empty(): break
	check(peak > 0 and peak <= Browser.HOME_PRELOAD_LIMIT, "Speculation leaves capacity for visible images")
	check(b._home_preloads.is_empty() and b.pending.is_empty() and b._cover_retry.is_empty(), "No hot retry loop on an offscreen miss")
	check(b.textures.has(key) and strip.cards.size() == 6 and menu.draws == draws and b._waiting.is_empty(), "Warm the next page without drawing it")
	strip.options.caption = func(_item, index): return "Title %d" % index
	home.glide("libraries", 5)
	home.settle()
	var requested: Array = b.pending.values().map(func(req): return req.scene_id)
	check("warm6" in requested and "warm7" in requested, "Offscreen failures do not suppress visible requests")
	check(strip.cards.any(func(slot): return slot.index == 9 and slot.button.has("hover_picture")) and not b.pending.values().any(func(req): return req.get("scene_id") == "warm9"), "A newly built card displays the preloaded texture immediately")
	check(menu._tips.get(Gallery.LIBRARY + 9) == "Title 9", "Lazy cards honour row options")
	b.choose({"library":libs[0]})
	check(b.view == "scenes" and b.textures.has(key) and b._home_preloads.is_empty(), "Library navigation keeps warm textures and drops home preloads")
	b.back()
	check(b.view == "home" and b.textures.has(key), "Returning from a library can reuse warm artwork")
	var stale := "missing-file"
	b.covers[stale] = path
	b._waiting[stale] = [{"picture":menu}]
	b._decode(stale)
	b.covers.erase(stale)
	await _wait_for_jobs()
	check(not b._waiting.has(stale), "A file removed during decoding leaves no stale callback")

func _fallback() -> void:
	_open()
	var film := item("same", true)
	var response := {"capabilities":CAPS,"libraries":[],"recent_opened":[film]}
	platform.answer(request_id(b, "home"), response.duplicate(true))
	var first := request_id(b, "cover")
	check(first > 0 and b.pending[first].image_type == "Backdrop", "Wide card prefers the backdrop")
	var column: Node = home.column
	platform.answer(first, {"state":"error","error":"Cover unavailable"})
	var fallback := request_id(b, "cover")
	check(fallback > 0 and b.pending[fallback].image_type == "Primary" and home.column == column, "A missing backdrop tries a poster in place")
	var key: String = b._request_image_key(b.pending[fallback])
	platform.answer(fallback, {"path":ProjectSettings.globalize_path("res://branding/thru3d-icon.png")})
	await _wait_for_jobs()
	check(home.column == column and home.strips.recent.cards[0].button.has("hover_picture"), "Poster reaches the existing hover target")
	var held: Texture2D = b.textures[key]
	film.image_variants.erase("Backdrop")
	_open()
	platform.answer(request_id(b, "home"), response.duplicate(true))
	check(request_id(b, "cover") == -1 and b.textures[key] == held and home.strips.recent.cards[0].button.has("hover_picture"), "Warm visit reuses the same texture immediately")
	film.image_variants.Primary.image_tag = "revision2"
	_open()
	platform.answer(request_id(b, "home"), response.duplicate(true))
	check(request_id(b, "cover") > 0 and not home.strips.recent.cards[0].button.has("hover_picture"), "A new image tag never shows the stale texture")
	film.image_variants.Primary.image_tag = "p"
	_open(ACCOUNT.merged({"id":"second"},true))
	film.uri = "medialib://second/scene/same"
	platform.answer(request_id(b, "home"), response.duplicate(true))
	check(request_id(b, "cover") > 0 and not home.strips.recent.cards[0].button.has("hover_picture"), "The other account cannot reuse this picture")
	b.clear_poster_memory()
	check(b.textures.is_empty() and b.covers.is_empty(), "Manual cache clearing remains effective")

func _banner_fallback() -> void:
	_open()
	platform.answer(request_id(b, "home"), {"capabilities":CAPS,"libraries":[]})
	var film := item("hero", true)
	platform.answer(request_id(b, "home_latest"), {"latest":[{"library":{"id":"lib","title":"Library"},"items":[film]}]})
	var column: Node = home.column
	var backdrop := request_id(b, "cover")
	check(b.pending[backdrop].image_type == "Backdrop", "Banner requests the backdrop first")
	platform.answer(backdrop, {"state":"error","error":"Cover unavailable"})
	var poster := request_id(b, "cover")
	check(b.pending[poster].image_type == "Primary" and b.pending.size() == 1, "Banner and poster share a single fallback request")
	platform.answer(poster, {"path":ProjectSettings.globalize_path("res://branding/thru3d-icon.png")})
	await _wait_for_jobs()
	check(home.column == column and home.hero.picture.has_meta("cover_uv") and home.strips["latest:0"].cards[0].button.has("hover_picture"), "Banner and poster both fill without redraw")

func _account_switch() -> void:
	_open()
	var original := request_id(b, "home")
	var large := {"capabilities":CAPS,"libraries":[{"id":"old","title":"Old"}],"padding":"x".repeat(70000)}
	platform.answer(original, large)
	check(b._home_parsing.has(original) and b.busy, "First response is also parsed on a worker")
	_open(ACCOUNT.merged({"id":"second"}, true))
	platform.answer(request_id(b, "home"), {"capabilities":CAPS,"libraries":[{"id":"new","title":"New","has_cover":false}]})
	platform.answer(request_id(b, "home_latest"), {"latest":[]})
	await _wait_for_jobs()
	check(b.server.id == "second" and home.libraries().size() == 1 and home.libraries()[0].id == "new" and not b.busy, "Old worker result cannot replace the new server")
	_open(ACCOUNT.merged({"provider":"jellyfin"}, true))
	platform.answer(request_id(b, "home"), {"capabilities":CAPS,"libraries":[]})
	var films := []
	for i in 16: films.append(item("movie%d" % i,true))
	platform.answer(request_id(b,"home_latest"), {"latest":[{"library":{"id":"lib","title":"Library"},"items":films}]})
	check(home.strips["latest:0"].cards.size() == 16 and b._home_stats.is_empty() and b._home_preloads.is_empty(), "Other providers keep their original home layout path")
