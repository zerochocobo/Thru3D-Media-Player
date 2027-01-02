extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Cache := preload("res://scripts/thumbnail_cache.gd")
const Budget := preload("res://scripts/background_resource_budget.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Main := preload("res://scripts/main.gd")
const Photo := preload("res://scripts/photo_display.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const FOLDER := "/storage/emulated/0/Library"
var failures := 0
var _better := 0

class TestBudget extends Budget:
	func tick(_owner: Node, _delta: float, _enabled: bool) -> void: pass
	func can_start(_bytes: int, _addition: int = 0) -> bool: return true
	func can_continue(_bytes: int, _addition: int = 0) -> bool: return true

class Fixture extends RefCounted:
	var calls: Array[Dictionary] = []
	var cancelled := 0
	var result := {"state": "queued"}
	## Answers for single jobs; the rest get [member result].
	var results := {}
	var payload := PackedByteArray()
	var slots := 1
	var active := {}
	func local_thumbnail_request(raw: String) -> int:
		if active.size() >= slots: return -1
		calls.append(JSON.parse_string(raw))
		result = {"state": "queued"}
		active[calls.size()] = true
		return calls.size()
	func local_thumbnail_state(id: int) -> String: return JSON.stringify(results.get(id, result))
	func local_thumbnail_take(id: int) -> PackedByteArray:
		active.erase(id)
		return payload
	func local_thumbnail_cancel(_id: int) -> void: cancelled += 1

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if ok: return
	failures += 1
	push_error(message)

func _due(work: RefCounted) -> void:
	for job in work._jobs: job.poll_at = 0

## Lets the pictures already in the cache finish loading, then runs a few frames.
func _frames(work: RefCounted, count := 5) -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while Cache.reading() and Time.get_ticks_msec() < deadline:
		Cache.poll()
		await process_frame
	for frame in count: work.tick(0.016)

## Past the pause after a server's failure, a cloud drive's spacing and a platform's refusal.
func _rested(work: RefCounted) -> void:
	for pace in work._pace_by_endpoint.values(): pace.next = 0
	work._cloud_last_start -= 2000
	work._host_full_at = -10000

func _run() -> void:
	if not OS.get_user_data_dir().contains("thumbnail-tests"):
		push_error("Use isolated thumbnail-tests user data")
		quit(1)
		return
	Cache.clear()
	var menu := Menu.new()
	root.add_child(menu)
	menu.set_process(false)
	menu.platform = Fixture.new()
	var fixture: Fixture = menu.platform
	menu.section = Menu.Section.LOCAL
	menu.view_mode = "grid"
	menu._local_volumes = [{"id": "/storage/emulated/0", "title": "Internal"}]
	menu._local_stack = [{"id": FOLDER, "title": "Library"}]
	menu.show()
	var preload_work = menu.thumbnail_prefetch
	preload_work.budget = TestBudget.new()
	preload_work.configure(true, 300)
	_check(preload_work.limit == preload_work.UNLIMITED, "The largest count there used to be asks for everything")
	_check(preload_work.normalized_limit(0) == 0 and preload_work.normalized_limit(15) == 20 and preload_work.normalized_limit(100) == 100,
		"A smaller chosen count is kept")
	for i in 10000:
		var path := FOLDER + "/%d.jpg" % i
		menu.rows.append({"kind": "image", "title": path.get_file(), "uri": "file://" + path, "size": 10, "modified": 1,
			"thumb_item": {"identity": path, "uri": "file://" + path, "version": "v1", "quality": 20}})
	menu._stick_ms = -1000
	preload_work.tick(0.016)
	_check(fixture.calls.is_empty(), "The first view waits before issuing source work")
	preload_work._view_at -= 1000
	preload_work.tick(0.016)
	_check(fixture.calls.size() == 1 and preload_work.used == 1 and preload_work._visible_choices().size() < 20,
		"A 10,000-entry view admits one worker and only inspects visible cards")
	preload_work.tick(0.016)
	_check(not menu._thumbnail_reading, "An accepted but queued job does not display a reading icon")
	fixture.result = {"state": "reading"}
	_due(preload_work)
	preload_work.tick(0.016)
	_check(not menu._thumbnail_reading, "Short reads do not display a reading icon")
	preload_work._jobs[0].reading_at -= 301
	_due(preload_work)
	preload_work.tick(0.016)
	_check(menu._thumbnail_reading, "A running job for the current viewport displays the delayed icon")
	for i in 100:
		menu.scroll = 4.0 + i
		preload_work.tick(0.016)
	_check(fixture.cancelled == 0 and fixture.calls.size() == 1 and not menu._thumbnail_reading,
		"Turning pages hides the icon and lets the picture on its way arrive")
	fixture.result = {"state": "missing"}
	_due(preload_work)
	preload_work._view_at -= 1000
	preload_work.tick(0.016)
	_rested(preload_work)
	preload_work.tick(0.016)
	_check(fixture.calls.size() == 2 and preload_work.used == 2, "After exit the next visible job starts without refreshing the quota")
	var jpeg := Image.create_empty(320, 180, false, Image.FORMAT_RGB8)
	jpeg.fill(Color.BLUE)
	var target := str(fixture.calls.back().uri)
	fixture.result = {"state": "ready", "uri": target, "size": 10, "modified": 1}
	fixture.payload = Cache.encode(jpeg)
	_due(preload_work)
	preload_work.tick(0.016)
	for frame in 100:
		if Cache.has(target): break
		await process_frame
		preload_work.tick(0.016)
	_check(Cache.has(target) and not Cache.has_played_picture(target), "Available bytes enter the speculative partition")
	Cache.store(target, jpeg)
	_check(Cache.has_played_picture(target), "Actual media can replace the speculative image")
	preload_work.configure(false, 100)
	var started := fixture.calls.size()
	preload_work.tick(0.016)
	_check(fixture.calls.size() == started and not menu._thumbnail_reading, "Switch off stops active reads and leaves cached pictures")
	preload_work.configure(true, 100)
	preload_work.tick(0.016)
	_check(preload_work.used >= 2, "Re-enabling does not reset the visit")

	# Thumbnail child work shares the same allowance, and the reservation is passed to the worker.
	if not preload_work._jobs.is_empty():
		fixture.result = {"state": "cancelled"}
		_due(preload_work)
		preload_work.tick(0.016)
	menu.scroll = 0.0
	var child := FOLDER + "/Child + #"
	menu.rows.assign([{"title": "Child", "folder_thumb_scope": child, "modified": 100, "kind": "folder"}])
	preload_work.used = 98
	preload_work.tick(0.016)
	preload_work._view_at -= 1200
	_due(preload_work)
	preload_work.tick(0.016)
	_check(int(fixture.calls.back().sample_limit) == 1, "Only one child entry can be sampled with two units left")
	var folder_request := str(fixture.calls.back().uri)
	_check(folder_request.ends_with("/Child%20%2B%20%23"), "Reserved filename characters are encoded in the folder request")
	fixture.result = {"state": "ready", "uri": folder_request + "/folder.jpg", "sampled": 1, "size": 10, "modified": 1}
	_due(preload_work)
	preload_work.tick(0.016)
	_check(preload_work.used == 100, "Folder candidates and inspected child entries share the same allowance")
	for frame in 100:
		if not Cache.References.cover(child).is_empty(): break
		await process_frame
		preload_work.tick(0.016)
	_check(not Cache.References.cover(child).is_empty(), "The sampled child image becomes the immediate folder's cover")
	menu.view_mode = "list"
	started = fixture.calls.size()
	preload_work.tick(0.016)
	_check(fixture.calls.size() == started, "Changing from grid to list does not reset the directory allowance")

	Privacy.configure(Privacy.NONE)
	var private_folder := FOLDER + "/Private"
	var private_path := private_folder + "/private.jpg"
	var private_uri := "file://" + private_path
	menu.view_mode = "grid"
	menu._local_stack[0].id = private_folder
	menu.rows.assign([{"kind": "image", "title": "private.jpg", "uri": private_uri,
		"thumb_item": {"identity": private_path, "uri": private_uri, "version": "v1", "quality": 20}}])
	preload_work.tick(0.016)
	for frame in 100:
		Cache.poll()
		if not Cache.reading(): break
		await process_frame
	preload_work._view_at -= 1000
	preload_work.tick(0.016)
	fixture.result = {"state": "ready", "uri": private_uri}
	_due(preload_work)
	preload_work.tick(0.016)
	for frame in 100:
		if Cache.has(private_uri): break
		await process_frame
		preload_work.tick(0.016)
	_check(Cache.texture(private_uri) != null and not FileAccess.file_exists(Cache.path_for(private_uri)),
		"Opt-out prefetch uploads from memory without creating a cache file")
	Privacy.configure(Privacy.ALL)
	var sidecars := preload_work.smb_sidecars([
		{"kind": "image", "title": "Movie-poster.JPG", "uri": "smb://nas/share/Movie-poster.JPG", "size": 500},
		{"kind": "image", "title": "Other.jpg", "uri": "smb://nas/share/Other.jpg", "size": 500}])
	_check(preload_work.smb_sidecar(sidecars, "movie.mkv").get("size") == 500, "SMB sees a same-name poster for an MKV")
	_check(preload_work.smb_sidecar(sidecars, "missing.mkv").is_empty(), "Unrelated photos are not used as a video's poster")
	menu.section = Menu.Section.SMB
	menu.view_mode = "list"
	menu._smb_server = "nas"
	menu._smb_path = "share"
	var remote := "smb://nas/share/movie.mkv"
	menu.rows.assign([{"kind": "video", "title": "movie.mkv", "uri": remote, "size": 2000000,
		"thumb_item": {"identity": "movie.mkv", "uri": remote, "version": "remote", "quality": 10}}])
	preload_work.configure(false, 20, true, false)
	preload_work.tick(0.016)
	preload_work._view_at -= 1000
	started = fixture.calls.size()
	preload_work.tick(0.016)
	_check(fixture.calls.size() == started + 1 and fixture.calls.back().get("uri") == remote,
		"SMB can preview a visible list video when internal storage and DLNA are disabled")
	preload_work.configure(false, 20, false, true)
	fixture.result = {"state": "cancelled"}
	_due(preload_work)
	preload_work.tick(0.016)
	_check(fixture.calls.size() == started + 1, "Turning off SMB does not start another SMB job")
	menu.section = Menu.Section.DLNA
	menu._dlna_server = "server"
	remote = "dlna://server/movie"
	menu.rows.assign([{"kind": "video", "title": "movie.mkv", "uri": remote, "cover": "http://server/cover.jpg",
		"thumbnail_resource": "http://server/movie.mkv",
		"thumb_item": {"identity": "movie", "uri": remote, "version": "remote", "quality": 10}}])
	_rested(preload_work)
	preload_work.tick(0.016)
	preload_work._view_at -= 1000
	preload_work.tick(0.016)
	_check(fixture.calls.size() == started + 1, "A DLNA XML cover prevents remote video probing")
	menu.rows[0].erase("cover")
	preload_work.tick(0.016)
	preload_work._view_at -= 1000
	preload_work.tick(0.016)
	_check(fixture.calls.size() == started + 2 and fixture.calls.back().get("resource") == "http://server/movie.mkv",
		"An enabled DLNA folder can pass the listed resource for a missing video preview")
	fixture.result = {"state": "missing", "diagnostic": {"stage": "video_decode", "reason": "no_frame",
		"codec": "h264", "container": "mpegts", "media_bytes": 131072, "worker_ms": 80,
		"uri": "http://private.example/movies/example.mkv?token=secret"}}
	_due(preload_work)
	preload_work.tick(0.016)
	var diagnostic: Dictionary = preload_work.diagnostics_snapshot()
	var last: Dictionary = diagnostic.recent.back()
	_check(last.get("source") == "dlna" and last.get("reason") == "no_frame" and last.get("media_bytes") == 131072,
		"Export includes the source, reason and read size of the failed preview")
	_check(not JSON.stringify(diagnostic).contains("private.example") and not JSON.stringify(diagnostic).contains(remote),
		"Export omits native URI fields and media identities")
	var remote_folder := "dlna://server/child%2Fid"
	menu.rows.assign([{"title": "Remote child", "folder_thumb_scope": remote_folder, "child_count": 40}])
	_rested(preload_work)
	preload_work.tick(0.016)
	preload_work._view_at -= 1200
	preload_work.tick(0.016)
	_check(fixture.calls.size() == started + 3 and int(fixture.calls.back().get("sample_limit")) == 8,
		"A DLNA folder without XML art may browse one bounded page of immediate children")
	fixture.result = {"state": "ready", "uri": "dlna://server/thumb", "sampled": 1,
		"entry": {"kind": "video", "id": "thumb", "title": "Folder preview.mkv", "size": 300000}}
	_due(preload_work)
	preload_work.tick(0.016)
	for frame in 100:
		if not Cache.References.cover(remote_folder).is_empty(): break
		await process_frame
		preload_work.tick(0.016)
	_check(Cache.References.cover(remote_folder).get("picture") == "dlna://server/thumb".sha1_text(),
		"The extracted frame becomes the DLNA folder's cover")
	for i in 30:
		preload_work.record_declared_cover("folder", "http_error", 404, 0, Time.get_ticks_msec())
	_check(preload_work.diagnostics_snapshot().recent.size() == 24, "Diagnostics retain a bounded number of outcomes")
	Privacy.configure(Privacy.NONE)
	_check(preload_work.diagnostics_snapshot().is_empty(), "Private history suppresses the entire preview report")
	Privacy.configure(Privacy.ALL)
	preload_work.clear_diagnostics()
	_check(preload_work.diagnostics_snapshot().recent.is_empty(), "Clearing history drops thumbnail diagnostics")
	await _check_manual_refresh(menu, fixture)
	_check_recovery_and_backoff(menu, fixture)
	await _check_dlna_fallback(menu, fixture)
	_check_settings_rows(menu)
	_check_preview_admission()
	menu.free()
	await _check_cloud_cover()
	for modern in [false, true]: await _check_small_cloud_pictures(modern)
	await _check_whole_folder()
	for modern in [false, true]: await _check_better_frames(modern)
	_check(_better == 2, "Both looks were gone through to the end")
	await _check_network_pace()
	await _check_declared_covers()
	await _check_silent_covers()
	Cache.clear()
	Cache.finish()
	print("Local thumbnail prefetch: %d failures" % failures)
	quit(int(failures > 0))

func _check_cloud_cover() -> void:
	var menu := Menu.new()
	root.add_child(menu)
	menu.set_process(false)
	var fixture := Fixture.new()
	menu.platform = fixture
	menu.section = Menu.Section.CLOUD
	menu._cloud_stack = [{"id": "/drive", "title": "Drive", "provider": "webdav"},
		{"id": "/drive/album", "title": "Album", "cloud_id": "folder-id"}]
	menu._cloud_location = menu._cloud_path()
	menu._stick_ms = -1000
	menu.show()
	var location := menu._artwork_location()
	var scope := menu._artwork_scope()
	var work = menu.thumbnail_prefetch
	work.budget = TestBudget.new()
	var entries := []
	for name in ["holiday.jpg", "discover.jpg", "cover-2.jpg", "Film_CoVer.jpg", "Film-cover.jpeg", "poster.webp", "COVER.PNG", "Folder.JPG"]:
		entries.append({"id": "/drive/album/" + name, "cloud_id": "id-" + name, "title": name, "kind": "image",
			"size": 12, "modified": 11, "uri": "cloud://drive/album/" + name})
	_check(work.Artwork.cloud_candidate(location, entries.slice(0, 3)).is_empty(), "Unrelated names never trigger a cloud read")
	_check(work.Artwork.cloud_candidate(location, entries.slice(0, 5)).name == "Film_CoVer.jpg", "Separated cover suffixes are candidates")
	entries.back().size = 4194305
	_check(work.Artwork.cloud_candidate(location, entries).name == "COVER.PNG", "Ignore oversized covers and prefer exact cover over poster and suffixes")
	entries.back().size = 12
	menu._cloud_entries = entries
	menu.directory_artwork.accept(location, {"freshness": "fresh", "complete": false, "entries": entries})
	while menu.directory_artwork.busy():
		Cache.poll()
		menu.directory_artwork.tick(scope)
		await process_frame
	menu.rows.clear() # A movie-only filter may hide the image.
	menu._cloud_busy = true
	work.tick(0.016)
	_check(fixture.calls.is_empty(), "No cover read while a directory is loading")
	menu._cloud_busy = false
	work.tick(0.016)
	work._view_at -= 1200
	work.tick(0.016)
	var chosen: Dictionary = entries.back()
	_check(fixture.calls.size() == 1 and fixture.calls[0].uri == chosen.uri and fixture.calls[0].cloud_id == chosen.cloud_id,
		"Only the current page's top cover is requested, even with pictures hidden")
	var jpeg := Image.create_empty(320, 180, false, Image.FORMAT_RGB8)
	jpeg.fill(Color.GREEN)
	fixture.result = {"state": "ready", "uri": chosen.uri, "size": 12, "modified": 11}
	fixture.payload = Cache.encode(jpeg)
	_due(work)
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		Cache.poll()
		work.tick(0.016)
		if work._jobs.is_empty() and not Cache.reading(): break
		await process_frame
	_check(Cache.has(chosen.uri) and not Cache.has_played_picture(chosen.uri) and Cache.References.cover(scope).get("picture") == chosen.uri.sha1_text(),
		"A flat preview supplies the folder without a played photo: %s" % str(work.diagnostics_snapshot()))
	_rested(work)
	work._view_at -= 2000
	work.tick(0.016)
	_check(fixture.calls.size() == 1, "Other cover candidates are not fetched")
	menu._cloud_stack.resize(1)
	var row := menu._entry_row({"id": "/drive/album", "cloud_id": "folder-id", "container": true, "title": "Album"})
	_check(row.folder_thumb_scope == scope, "The parent folder key matches the cached cover")
	var other := {"id": "/drive/cover.png", "uri": "cloud://drive/cover.png", "title": "cover.png",
		"kind": "image", "size": 12, "modified": 11, "cloud_id": "other"}
	menu._cloud_location = menu._cloud_path()
	menu._cloud_entries = [other]
	menu.directory_artwork.accept(menu._artwork_location(), {"freshness": "cached", "entries": [other]})
	work.tick(0.016)
	work._view_at -= 1200
	work.tick(0.016)
	_check(fixture.calls.size() == 2, "A different cloud directory may start its own cover")
	menu._cloud_busy = true
	work.tick(0.016)
	fixture.result = {"state": "ready", "uri": other.uri, "size": 12, "modified": 11}
	_due(work)
	work.tick(0.016)
	_check(fixture.cancelled == 1 and not Cache.has(other.uri) and work._jobs.is_empty(),
		"Navigation cancels the cloud read and discards even a late successful result")
	menu.free()

## The small pictures a cloud drive has of its own films: only marked rows, the page in view and the next one.
func _check_small_cloud_pictures(modern: bool) -> void:
	var menu: Menu = preload("res://scripts/modern_ui/library.gd").new()
	root.add_child(menu)
	menu.ui_prefs.layout = "modern" if modern else "classic"
	_check(menu.ui_prefs.modern() == modern, "The look asked for")
	var base := "/quark/Films" + ("Modern" if modern else "")
	menu.set_process(false)
	var fixture := Fixture.new()
	menu.platform = fixture
	menu.section = Menu.Section.CLOUD
	menu.view_mode = "grid"
	menu._cloud_stack = [{"id": "/quark", "title": "Quark", "provider": "quark_open"}, {"id": base, "title": "Films", "cloud_id": base}]
	menu._cloud_location = menu._cloud_path()
	menu._stick_ms = -1000
	menu.show()
	var work = menu.thumbnail_prefetch
	work.budget = TestBudget.new()
	var page: int = menu._lines() * menu._cols()
	var entries := []
	for i in page * 3:
		entries.append({"id": "%s/%d.mp4" % [base, i], "cloud_id": "id-%d" % i, "title": "%d.mp4" % i, "kind": "video", "size": 12, "modified": 11, "uri": "cloud:/%s/%d.mp4" % [base, i]})
		if i != 1: entries.back().thumb = true
	entries[2].merge({"title": "2.jpg", "kind": "image", "uri": "cloud:/%s/2.jpg" % base}, true)
	var list := func() -> void:
		menu._cloud_entries = entries.duplicate(true)
		menu.directory_artwork.accept(menu._artwork_location(), {"freshness": "fresh", "complete": false, "entries": menu._cloud_entries})
		while menu.directory_artwork.busy(): menu.directory_artwork.tick(menu._artwork_scope())
		menu.rows.assign(menu._cloud_entries.map(func(entry): return menu._entry_row(entry)))
	while not Cache.ready() or not Cache.References.ready():
		Cache.poll()
		await process_frame
	list.call()
	var played := Image.create_empty(320, 180, false, Image.FORMAT_RGB8)
	played.fill(Color.BLUE)
	_check(Cache.store(entries[3].uri, played), "A played film has its own picture")
	menu.directory_artwork.remember(menu._artwork_scope(), menu.rows[3].thumb_item)
	fixture.payload = Cache.encode(played)
	var settle := func() -> void:
		work.tick(0.016)
		work._view_at -= 1200
		work._cloud_small_last -= 1000
	var answer := func(state: String) -> void:
		for id in fixture.active:
			var call: Dictionary = fixture.calls[id - 1]
			fixture.results[id] = {"state": state, "uri": call.uri, "size": 12, "modified": 11}
		_due(work)
	settle.call()
	await _frames(work, 4)
	_check(fixture.calls.size() == 1 and fixture.calls[0].uri == entries[0].uri and fixture.calls[0].thumb == true
		and fixture.calls[0].cloud_id == "id-0" and int(fixture.calls[0].modified) == 11, "The first marked film is asked for by its ID, one at a time")
	_check(not JSON.stringify(fixture.calls[0]).contains("http"), "No address passes through the list")

	# Opening the next page stops it; afterwards it is asked for again.
	menu._cloud_busy = true
	work.tick(0.016)
	_check(fixture.cancelled == 1, "Listing goes first")
	answer.call("cancelled")
	work.tick(0.016)
	menu._cloud_busy = false
	settle.call()
	await _frames(work, 3)
	_check(fixture.calls.size() == 2 and fixture.calls[1].uri == entries[0].uri, "A picture that gave way is asked for again")
	answer.call("busy")
	work.tick(0.016)
	_check(work._jobs.is_empty() and not work._backoff_by_scope.has(work._visit), "Giving way is no failure")
	settle.call()
	await _frames(work, 3)
	_check(fixture.calls.size() == 2, "A drive at work is left alone for a moment")
	_rested(work)
	settle.call()
	await _frames(work, 3)
	_check(fixture.calls.size() == 3 and fixture.calls[2].uri == entries[0].uri, "and asked again after it")

	var deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline and not (work._jobs.is_empty() and work._ahead_done.size() > 0):
		answer.call("ready")
		work._cloud_small_last -= 1000
		Cache.poll()
		work.tick(0.016)
		_check(work._jobs.size() <= 1, "One picture at a time")
		await process_frame
	var read: Array = fixture.calls.slice(2).map(func(call): return str(call.uri))
	_check(read.size() == page * 2 - 2 and not read.has(entries[1].uri) and not read.has(entries[3].uri),
		"Two pages, without the unmarked and the played film: %d of %d" % [read.size(), page * 2])
	_check(range(page - 2).all(func(n): return entries.slice(0, page).any(func(entry): return entry.uri == read[n])), "The page in view comes first")
	_check(read.all(func(uri): return Cache.has(uri) and not Cache.has_played_picture(uri)) and Cache.has_played_picture(entries[3].uri), "They never pass for a played picture")
	_check(entries.slice(0, page).all(func(entry): return entry == entries[1] or menu.directory_artwork.allowed_picture(menu._artwork_scope(), menu._entry_row(entry).thumb_item)), "and are shown in their rows")

	# The drive signs every address anew with each listing. The pictures stay.
	list.call()
	settle.call()
	await _frames(work, 6)
	_check(fixture.calls.size() == read.size() + 2, "Another listing reads nothing again")

	# A pace of their own: neither counts against the other.
	menu.scroll = float(menu._lines() * 2)
	var endpoint: String = work._endpoint()
	var now := Time.get_ticks_msec()
	_check(work._cloud_starts.is_empty(), "Small pictures are not counted as covers")
	work._cloud_small_starts[endpoint] = range(work.CLOUD_SMALL_PER_MINUTE).map(func(_n): return now)
	_check(work._cloud_wait(true, endpoint, now + 5000) == "network_limit" and work._cloud_wait(false, endpoint, now + 5000).is_empty(), "A full minute holds back only its own kind")
	settle.call()
	await _frames(work, 4)
	_check(work._jobs.is_empty(), "Sixty a minute")
	work._cloud_small_starts.clear()

	# Refused three times in a row, the drive is left alone for minutes.
	var before := fixture.calls.size()
	for n in 3:
		_rested(work)
		settle.call()
		await _frames(work, 3)
		answer.call("temporary")
		work.tick(0.016)
	_rested(work)
	settle.call()
	await _frames(work, 4)
	_check(fixture.calls.size() == before + 3 and work._jobs.is_empty(), "Three refusals end this visit: %d" % (fixture.calls.size() - before))
	work._backoff_by_scope.clear()
	_rested(work)

	menu.scroll = float(menu._lines() * 2)
	settle.call()
	await _frames(work, 4)
	_check(work._jobs.size() == 1, "Afterwards it goes on")
	work._jobs[0].started -= 4000
	_due(work)
	work.tick(0.016)
	_check(not work._jobs[0].cancelled, "A first connection may take seconds")
	work.configure(true, 0, true, true, true, false)
	_check(work._jobs[0].cancelled, "The switch stops what is under way")
	answer.call("cancelled")
	settle.call()
	await _frames(work, 4)
	_check(work._jobs.is_empty(), "and nothing starts while it is off")
	work.configure(true, 0)

	# Behind an open film the small pictures go on and the folder's cover, a whole file, waits.
	entries.clear()
	entries.append({"id": base + "/cover.jpg", "cloud_id": "cover-id", "title": "cover.jpg", "kind": "image", "size": 12, "modified": 11, "uri": "cloud:/%s/cover.jpg" % base})
	menu.scroll = 0.0
	list.call()
	work.covers_may_run = func() -> bool: return false
	_check(work._visible_choices().is_empty(), "The cover waits for the film")
	work.covers_may_run = func() -> bool: return true
	_check(work._visible_choices().size() == 1 and not work._visible_choices()[0].has("thumb"), "and is read as before without one")
	menu.free()

func _folder_menu(fixture: Fixture, folder: String, count: int, section: int, script: GDScript = Menu) -> Menu:
	var menu: Menu = script.new()
	root.add_child(menu)
	menu.set_process(false)
	menu.platform = fixture
	menu.section = section
	menu.view_mode = "grid"
	menu._local_volumes = [{"id": "/storage/emulated/0", "title": "Internal"}]
	menu._local_stack = [{"id": folder, "title": "Folder"}]
	menu._smb_server = "pace-fixture"
	menu._smb_path = "share/" + folder.get_file()
	menu._stick_ms = -1000
	menu.show()
	for i in count:
		var uri := ("file://%s/%d.jpg" if section == Menu.Section.LOCAL else "smb://pace-fixture/share%s/%d.mkv") % [folder, i]
		menu.rows.append({"kind": "image" if section == Menu.Section.LOCAL else "video", "title": uri.get_file(), "uri": uri,
			"size": 2000000, "modified": 1, "thumb_item": {"identity": uri, "uri": uri, "version": "v1", "quality": 20}})
	menu.thumbnail_prefetch.budget = TestBudget.new()
	return menu

## Pictures taken at a film's very opening are taken again once; the card then learns what the film is.
func _check_better_frames(modern: bool) -> void:
	var fixture := Fixture.new()
	var fresh := Image.create_empty(320, 180, false, Image.FORMAT_RGB8)
	fresh.fill(Color.GREEN)
	fixture.payload = Cache.encode(fresh)
	var menu := _folder_menu(fixture, FOLDER + "/Better%d" % int(modern), 6, Menu.Section.SMB, preload("res://scripts/modern_ui/library.gd"))
	menu.ui_prefs.layout = "modern" if modern else "classic"
	_check(menu.ui_prefs.modern() == modern, "The look asked for")
	var work = menu.thumbnail_prefetch
	var black := Image.create_empty(320, 180, false, Image.FORMAT_RGB8)
	var films: Array = menu.rows.map(func(row): return str(row.uri))
	# 0, 4: an old opening frame. 1: left by playing. 2: beside a picture of its own. 3, 5: nothing yet.
	for n in [0, 1, 2, 4]: Cache.store(films[n], black, n != 1)
	for n in [0, 1, 2, 4]: Cache._records[Cache.path_for(films[n]).get_file()].erase("take")
	menu.rows[2].thumbnail_sidecar = {"uri": films[2].get_basename() + ".jpg", "size": 5}
	_check(range(6).filter(func(n): return Cache.outdated(films[n])) == [0, 2, 4], "Only prefetched pictures from before count as old")
	menu._tile(Menu.ROW_BASE, menu.rows[0], Vector2.ZERO)
	var card: Dictionary = menu._buttons.back()
	_check(card.thumbnail_badge[0].text == "1.9 MB", "Before the film is known the card has its size: " + card.thumbnail_badge[0].text)
	var width: float = card.thumbnail_badge[1].mesh.size.x
	await _frames(work)
	work._view_at -= 1000
	var read: Array[String] = []
	for turn in 400:
		work.tick(0.016)
		_rested(work)
		for job in work._jobs:
			if job.writer >= 0 or read.has(job.item.uri): continue
			read.append(job.item.uri)
			# The fifth film gives nothing better.
			fixture.results[job.id] = {"state": "missing", "reason": "no_frame"} if job.item.uri == films[4] else {"state": "ready",
				"uri": job.item.uri, "size": 2000000, "facts": {"kind": "video", "width": 7680, "height": 3840, "fps": 60.0}}
		_due(work)
		Cache.poll()
		await process_frame
		if read.size() == 4 and work._jobs.is_empty(): break
	_check(read == [films[3], films[5], films[0], films[4]], "Films without a picture come first, then the old ones: " + str(read.map(func(uri): return uri.get_file())))
	_check(films.all(func(uri): return Cache.has(uri)) and Cache.has_played_picture(films[1]), "Every film has a picture, the played one its own")
	_check(not Cache.outdated(films[0]) and not Cache.outdated(films[4]) and Cache.outdated(films[2]), "Each is taken again only once")
	_check(Image.load_from_file(Cache.path_for(films[0])).get_pixel(160, 90).g > 0.5 and Image.load_from_file(Cache.path_for(films[4])).get_pixel(160, 90).g < 0.1,
		"The better one replaces the old one, and the old one stays where there is none")
	menu._update_thumbnail_buttons(films[0].sha1_text())
	_check(card.thumbnail_badge[0].text == "8K · 1.9 MB" and card.thumbnail_badge[1].mesh.size.x > width, "The card on show says 8K: " + card.thumbnail_badge[0].text)
	var left: float = card.thumbnail_badge[1].position.x - card.thumbnail_badge[1].mesh.size.x * 0.5
	menu._buttons.clear()
	menu._tile(Menu.ROW_BASE, menu.rows[0], Vector2.ZERO)
	var again: Array = menu._buttons.back().thumbnail_badge
	_check(again[0].text == card.thumbnail_badge[0].text and is_equal_approx(again[1].position.x - again[1].mesh.size.x * 0.5, left), "just as a card drawn anew")
	# The number survives the index on disk.
	Cache._flush_index()
	Cache._read_index()
	_check(int(Cache._index_result[Cache.path_for(films[0]).get_file()].get("take", 0)) == Cache.TAKE
		and not Cache._index_result[Cache.path_for(films[2]).get_file()].has("take"), "The index keeps which rule a picture came from")
	Cache._index_result.clear()
	menu.free()
	_better += 1

## Every picture of the folder, a few at a time, the page in view before the next one.
func _check_whole_folder() -> void:
	var fixture := Fixture.new()
	fixture.slots = 3
	var jpeg := Image.create_empty(320, 180, false, Image.FORMAT_RGB8)
	jpeg.fill(Color.RED)
	fixture.payload = Cache.encode(jpeg)
	var menu := _folder_menu(fixture, FOLDER + "/Whole", 100, Menu.Section.LOCAL)
	var work = menu.thumbnail_prefetch
	_check(work.limit == work.UNLIMITED, "A folder has no cap unless the user chose one")
	var page: int = menu._lines() * menu._cols()
	work.tick(0.016)
	work._view_at -= 1200
	await _frames(work, 5)
	_check(fixture.calls.size() == 3 and work._jobs.size() == 3, "Three local pictures are read at a time")
	_check(fixture.calls[0].names.size() == page, "One request names the whole page for the system's index")
	var peak := 0
	var turned := false
	var deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline:
		for id in fixture.active:
			fixture.results[id] = {"state": "ready", "uri": fixture.calls[id - 1].uri, "size": 2000000, "modified": 1}
		_due(work)
		Cache.poll()
		work.tick(0.016)
		peak = maxi(peak, work._jobs.size())
		if not turned and fixture.calls.size() > page:
			turned = true
			var first := {}
			for i in page: first[menu.rows[i].uri] = true
			_check(range(page).all(func(i): return first.has(fixture.calls[i].uri)), "The page in view comes first")
			_check(work._jobs.any(func(job): return job.ahead), "Then the next page, before anyone turns to it")
		if fixture.calls.size() == page * 2 and work._jobs.is_empty(): break
		await process_frame
	_check(peak == 3 and fixture.calls.size() == page * 2, "Two pages were read, three at a time: %d" % fixture.calls.size())
	await _frames(work, 10)
	_check(fixture.calls.size() == page * 2, "Reading stops one page ahead")
	_check(range(page * 2).all(func(i): return Cache.has(menu.rows[i].uri)), "Both pages are in the cache")

	# Turning the page while its pictures are on their way.
	menu.scroll = float(menu._lines())
	work.tick(0.016)
	work._view_at -= 1200
	await _frames(work, 5)
	_check(work._jobs.size() == 3 and work._jobs.all(func(job): return job.ahead) and not menu._thumbnail_reading,
		"The page read ahead needs nothing, the third one starts")
	var under_way: Array = work._jobs.map(func(job): return str(job.item.uri))
	menu._set_scroll(float(menu._lines() * 2))
	menu._stick_ms = Time.get_ticks_msec()
	work.tick(0.016)
	menu._stick_ms = -1000
	work.tick(0.016)
	_check(fixture.cancelled == 0 and work._jobs.size() == 3, "Turning pages cancels nothing")
	for id in fixture.active:
		fixture.results[id] = {"state": "ready", "uri": fixture.calls[id - 1].uri, "size": 2000000, "modified": 1}
	deadline = Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline and not under_way.all(func(uri): return Cache.has(uri)):
		_due(work)
		Cache.poll()
		work.tick(0.016)
		await process_frame
	_check(under_way.all(func(uri): return Cache.has(uri)), "Those pictures are kept")

	# Reading costs the headset its frames: nothing is stopped, but one reader goes on, with rests.
	work._view_at -= 1200
	await _frames(work, 5)
	var running: int = work._jobs.size()
	work.budget.reason = "frame_budget"
	await _frames(work, 5)
	_check(running == 3 and fixture.cancelled == 0 and work._jobs.size() == 3, "Slower frames stop no reader")
	for job in work._jobs: job.started -= 400
	for id in fixture.active: fixture.results[id] = {"state": "missing"}
	_due(work)
	work.tick(0.016)
	var pace: Dictionary = work._pace(work._endpoint(), "local")
	_check(work._jobs.is_empty() and int(pace.next) - Time.get_ticks_msec() in range(300, 1500), "The reader rests as long as it worked")
	_rested(work)
	await _frames(work, 5)
	_check(work._jobs.size() == 1, "One reader goes on while the frames are short")
	work.budget.reason = "ready"
	for n in work.QUICK_RUN:
		for id in fixture.active: fixture.results[id] = {"state": "missing"}
		_due(work)
		work.tick(0.016)
	await _frames(work, 5)
	_check(work._jobs.size() == 2, "A quick run brings the second reader back")

	# A platform with one reader (the PC) refuses the second without costing the first anything.
	work.cancel()
	for id in fixture.active: fixture.results[id] = {"state": "cancelled"}
	_due(work)
	work.tick(0.016)
	fixture.slots = 1
	work._pace_by_endpoint.clear()
	await _frames(work, 5)
	_check(work._jobs.size() == 1 and work.free_lanes() == 0 and not work._backoff_by_scope.get(work._visit, {}).has("worker_until"),
		"A refused second reader is not a busy platform")
	work.configure(true, 10)
	_check(work._jobs.all(func(job): return job.cancelled) and work._room() <= 0, "A count the user chooses still ends the folder")
	menu.free()

func _check_network_pace() -> void:
	var fixture := Fixture.new()
	fixture.slots = 3
	var menu := _folder_menu(fixture, "/Pace", 60, Menu.Section.SMB)
	var work = menu.thumbnail_prefetch
	work.tick(0.016)
	work._view_at -= 1200
	await _frames(work, 5)
	_check(work._jobs.size() == 2, "Two pictures are read from a server at a time, without a pause between them")
	var answer := func(state: String, age := 0) -> void:
		for job in work._jobs: job.started -= age
		for id in fixture.active: fixture.results[id] = {"state": state}
		_due(work)
		work.tick(0.016)
	for n in 10:
		answer.call("missing")
		await _frames(work, 3)
	_check(fixture.calls.size() == 22 and work._jobs.size() == 2, "Neither twenty per folder nor eight per minute: %d" % fixture.calls.size())
	# On to pages nobody has read yet.
	menu.scroll = float(menu._lines() * 2)
	work.tick(0.016)
	work._view_at -= 1200
	await _frames(work, 3)
	answer.call("missing", 2000)
	await _frames(work, 3)
	_check(work._jobs.size() == 1, "A slow server is asked for one picture at a time")
	for n in work.QUICK_RUN: answer.call("missing")
	await _frames(work, 3)
	_check(work._jobs.size() == 2, "and for two again once it is quick")
	var before := fixture.calls.size()
	answer.call("temporary")
	await _frames(work, 3)
	_check(fixture.calls.size() == before and work._jobs.is_empty() and int(work._backoff_by_scope[work._visit].failures) == 1,
		"A failure pauses the server and two together count once")
	_rested(work)
	await _frames(work, 3)
	_check(work._jobs.size() == 1, "It goes on with one")
	menu.free()

## The covers a DLNA server declares: the whole page and the next one, not four per folder.
func _check_declared_covers() -> void:
	var server := TCPServer.new()
	if server.listen(0, "127.0.0.1") != OK:
		_check(false, "Bind the loopback cover fixture")
		return
	var fixture := Fixture.new()
	var menu := _folder_menu(fixture, "/Covers", 0, Menu.Section.DLNA)
	menu._dlna_server = "cover-fixture"
	var base := "http://127.0.0.1:%d/%d-" % [server.get_local_port(), Time.get_ticks_usec()]
	for i in 60: menu._dlna_entries.append({"kind": "video", "title": "%02d.mkv" % i, "id": str(i), "uri": base + "%02d.mkv" % i, "cover": base + "%02d.png" % i})
	menu.refresh()
	var page: int = menu._lines() * menu._cols()
	var image := Image.create_empty(32, 18, false, Image.FORMAT_RGB8)
	image.fill(Color.YELLOW)
	var png := image.save_png_to_buffer()
	var response := ("HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % png.size()).to_utf8_buffer()
	response.append_array(png)
	var peers := {}
	var peak := 0
	var began := Time.get_ticks_msec()
	while Time.get_ticks_msec() - began < 20000:
		while server.is_connection_available(): peers[server.take_connection()] = ""
		for peer: StreamPeerTCP in peers.keys():
			peer.poll()
			peers[peer] += peer.get_utf8_string(peer.get_available_bytes())
			if not str(peers[peer]).contains("\r\n\r\n"): continue
			peer.put_data(response)
			peer.disconnect_from_host()
			peers.erase(peer)
		Cache.poll()
		menu.thumbnail_prefetch.tick(0.016)
		menu._folder_covers.tick()
		peak = maxi(peak, menu._folder_covers._active.size())
		if menu._folder_covers.requests == page * 2 and menu._folder_covers._active.is_empty(): break
		await process_frame
	for frame in 5: menu._folder_covers.tick()
	print("Declared covers: %d in %d ms" % [menu._folder_covers.requests, Time.get_ticks_msec() - began])
	_check(peak == 2 and menu._folder_covers.requests == page * 2, "Two at a time, this page and the next: %d" % menu._folder_covers.requests)
	_check(range(page).all(func(i): return menu._picture(menu.rows[i], false) != null or Cache.has(menu.rows[i].cover)), "The page in view is complete")
	_check(fixture.calls.is_empty(), "Nothing is decoded where the server has a cover")
	server.stop()
	menu.free()

## Leaving the list never waits for a server that took the request and has not answered.
func _check_silent_covers() -> void:
	var silent := preload("res://tests/test_danmaku_api.gd").Silent.new()
	silent.start(18967, 1500)
	var menu := _folder_menu(Fixture.new(), "/Silent", 0, Menu.Section.DLNA)
	menu._dlna_server = "silent-fixture"
	var base := "http://127.0.0.1:18967/%d-" % Time.get_ticks_usec()
	for i in 4: menu._dlna_entries.append({"kind": "video", "title": "%d.mkv" % i, "id": str(i), "uri": base + "%d.mkv" % i, "cover": base + "%d.png" % i})
	menu.refresh()
	var until := Time.get_ticks_msec() + 1200
	while silent.asked == 0 and Time.get_ticks_msec() < until:
		Cache.poll()
		menu.thumbnail_prefetch.tick(0.016)
		menu._folder_covers.tick()
		await process_frame
	_check(silent.asked > 0 and not menu._folder_covers._active.is_empty(), "The silent server was asked for a cover")
	menu.hide()
	var start := Time.get_ticks_msec()
	menu._folder_covers.tick()
	_check(Time.get_ticks_msec() - start < 200 and menu._folder_covers._active.is_empty(),
		"Leaving the list waited %d ms for a silent server" % (Time.get_ticks_msec() - start))
	silent.thread.wait_to_finish()
	menu.free()

func _check_manual_refresh(menu: Menu, fixture: Fixture) -> void:
	var work = menu.thumbnail_prefetch
	menu.section = Menu.Section.LOCAL
	menu.scroll = 0
	menu.media_filter = 0
	menu._stick_ms = -1000
	var folder := FOLDER + "/Refresh"
	var entry := {"id": folder + "/clip.mkv", "title": "clip.mkv", "kind": "video",
		"uri": "file://" + folder + "/clip.mkv", "size": 12345, "modified": 11}
	menu._local_stack = [{"id": folder, "title": "Refresh"}]
	var listing := JSON.stringify({"state": "ready", "freshness": "fresh", "path": folder, "entries": [entry], "complete": true})
	menu._pending[900] = "local"
	menu._on_media_list(900, listing)
	work.configure(true, 20)
	for frame in 100:
		Cache.poll()
		menu.directory_artwork.tick(folder)
		if not Cache.reading() and not menu.directory_artwork.busy(): break
		await process_frame
	work.tick(0.016)
	work._view_at -= 1000
	var before := fixture.calls.size()
	work.tick(0.016)
	_check(fixture.calls.size() == before + 1, "An ordinary directory visit tries a visible MKV: %s" % str(work.diagnostics_snapshot().status))
	fixture.result = {"state": "missing"}
	_due(work)
	work.tick(0.016)
	for id in [901, 902]:
		menu._manual_refresh_scope = folder
		menu._manual_refresh_id = id
		menu._pending[id] = "local"
		menu._on_media_list(id, listing)
		for frame in 100:
			if not menu.directory_artwork.busy(): break
			menu.directory_artwork.tick(folder)
			await process_frame
		work.tick(0.016)
		work._view_at -= 1000
		work.tick(0.016)
		_check(fixture.calls.size() == before + 2 and work.used == 2,
			"Refresh %d must retain the existing counter and retry only once. Started %d, used %d, status %s" %
			[id, fixture.calls.size() - before, work.used, str(work.diagnostics_snapshot().status)])
		fixture.result = {"state": "missing"}
		_due(work)
		work.tick(0.016)

func _check_recovery_and_backoff(menu: Menu, fixture: Fixture) -> void:
	var work = menu.thumbnail_prefetch
	menu.section = Menu.Section.SMB
	menu._smb_server = "recovery-fixture"
	menu._smb_path = "share/a"
	var scope := menu._artwork_scope()
	var remote := "smb://recovery-fixture/share/a/movie.mkv"
	menu.rows.assign([{"kind": "video", "title": "movie.mkv", "uri": remote,
		"thumb_item": {"identity": "movie", "uri": remote, "version": "a"}}])
	_rested(work)
	work.tick(0.016)
	work._view_at -= 1000
	var before := fixture.calls.size()
	work.tick(0.016)
	work.budget.reason = "frame_budget"
	_due(work)
	work.tick(0.016)
	_check(work.used == 1 and work._jobs.size() == 1 and not work._jobs[0].cancelled, "Slower frames let the read under way finish")
	fixture.result = {"state": "cancelled"}
	_due(work)
	work.tick(0.016)
	work.budget.reason = "ready"
	_rested(work)
	work.tick(0.016)
	_check(fixture.calls.size() == before + 1, "A cancelled read is not repeated on this visit")
	var failed = work.Job.new()
	failed.source = "smb"
	failed.endpoint = work._endpoint()
	for i in 3:
		work._serial += 1
		failed.serial = work._serial
		work._temporary(failed)
	var blocked_until := int(work._backoff_by_scope[scope].until)
	menu._smb_path = "share/b"
	work.tick(0.016)
	_rested(work)
	work._view_at -= 1000
	work.tick(0.016)
	_check(fixture.calls.size() == before + 2, "Temporary backoff does not spread to another SMB directory")
	fixture.result = {"state": "temporary"}
	_due(work)
	work.tick(0.016)
	menu._smb_path = "share/a"
	work.tick(0.016)
	work._view_at -= 1000
	_rested(work)
	work.tick(0.016)
	_check(fixture.calls.size() == before + 2 and work._backoff_by_scope[scope].until == blocked_until,
		"The returning directory retains its own backoff")
	work.refreshed(scope)
	_rested(work)
	work.tick(0.016)
	_check(fixture.calls.size() == before + 3 and work._backoff_by_scope[scope].probe_used,
		"A manual refresh can start one charged read during backoff")
	fixture.result = {"state": "temporary"}
	_due(work)
	work.tick(0.016)
	work.refreshed(scope)
	_rested(work)
	work.tick(0.016)
	_check(fixture.calls.size() == before + 3, "Repeated refresh cannot keep probing an unavailable directory")

func _check_dlna_fallback(menu: Menu, fixture: Fixture) -> void:
	var server := TCPServer.new()
	if server.listen(0, "127.0.0.1") != OK:
		_check(false, "Bind the loopback fallback fixture")
		return
	var work = menu.thumbnail_prefetch
	menu.section = Menu.Section.DLNA
	menu._dlna_server = "fallback-fixture"
	menu._dlna_stack.clear()
	var base := "http://127.0.0.1:%d" % server.get_local_port()
	for kind in ["video", "image", "folder"]:
		var declared := base + "/bad-" + str(kind)
		var original := base + ("/original.jpg" if kind == "image" else "/original.mkv")
		var entry := {"kind": kind, "title": "Sample", "id": kind, "uri": original}
		if kind == "folder": entry.container = true
		entry["thumbnail_uri" if kind == "image" else "cover"] = declared
		menu._dlna_entries = [entry]
		menu.refresh()
		var row := menu._entry_row(entry)
		_check(menu._folder_covers.awaiting_cover(row), "A declared DLNA cover takes priority before its first result")
		var response := "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
		if kind == "image": response = "HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\nbad!"
		var peer: StreamPeerTCP
		var incoming := ""
		var served := 0
		for frame in 300:
			if not peer and server.is_connection_available(): peer = server.take_connection()
			if peer:
				peer.poll()
				incoming += peer.get_utf8_string(peer.get_available_bytes())
				if incoming.contains("\r\n\r\n"):
					peer.put_data(response.to_utf8_buffer())
					peer.disconnect_from_host()
					peer = null
					served += 1
			menu._folder_covers.tick()
			menu._folder_covers._eligible_at = 0
			if not menu._folder_covers.awaiting_cover(row): break
			await process_frame
		_check(served == 1 and not menu._folder_covers.awaiting_cover(row), "A failed XML cover opens the same fallback path as a missing one")
		_rested(work)
		work.tick(0.016)
		work._view_at -= 1200
		var before := fixture.calls.size()
		work.tick(0.016)
		var request: Dictionary = fixture.calls.back()
		_check(fixture.calls.size() == before + 1 and request.kind == kind and (int(request.sample_limit) > 0 if kind == "folder" else request.resource == original),
			"DLNA %s uses the original resource or bounded child sampling after XML fails" % kind)
		fixture.result = {"state": "missing"}
		_due(work)
		work.tick(0.016)
	server.stop()

func _check_settings_rows(menu: Menu) -> void:
	menu.open_settings_page("previews")
	var rows := menu._thumbnail_prefetch_rows()
	var protection: Dictionary = rows.filter(func(row): return row.get("key") == "library_thumbnail_frame_protection").front()
	_check(protection.value == true and not str(protection.info).is_empty(), "Preview frame protection defaults on and has a tooltip")
	menu.thumbnail_prefetch.configure(true, 20, true, true, false)
	_check(not menu.thumbnail_prefetch.budget.protect_preview_frames, "Preview configuration can disable the frame gate")
	menu.section = Menu.Section.SETTINGS
	menu.close_settings_page()
	menu.tab = Menu.DISPLAY_TAB
	menu.refresh()
	var shown: Array = menu.rows.slice(0, Menu.VISIBLE_ROWS).map(func(row): return row.get("key", ""))
	_check(UiTheme.KEY in shown and "watch_color" in shown, "Display color and watch palettes are immediately visible")

func _cadence(budget: Budget, parts: Array, nominal: float, seconds: float) -> void:
	var n := 0
	while seconds > 0.0:
		var frame := nominal * float(parts[n % parts.size()])
		budget.observe(0.0, 0.0, frame, nominal, frame / 1000.0)
		seconds -= frame / 1000.0
		n += 1

func _check_preview_admission() -> void:
	# Every headset is compared with itself: full rate, half rate, uneven, and five frames a second.
	var budget: Budget
	for target_hz in [72.0, 90.0]:
		var nominal := 1000.0 / float(target_hz)
		for idle in [[1.0], [2.0], [1.0, 1.0, 2.0, 3.0], [15.0]]:
			budget = Budget.new()
			budget.frame_cadence_only = true
			budget.policy = {"spare_bytes": 128 * Budget.MIB, "work": true}
			var name := "%s at %d Hz" % [idle, target_hz]
			_check(not budget.can_start(64 * Budget.MIB), "Previews wait for the first measurement, " + name)
			budget.observe(0.0, 0.0, 120.0, nominal, 0.12)
			_cadence(budget, idle, nominal, 1.2)
			_check(budget.can_start(64 * Budget.MIB), "Its usual frames admit previews, " + name)
			_check(budget.reason == ("frame_budget" if idle == [15.0] else "ready"), "Only a crawl starts out careful, " + name)
			if idle == [15.0]: continue
			budget.preview_job_active = true
			_cadence(budget, idle, nominal, 3.0)
			_check(budget.reason == "ready", "Reads that cost nothing go on at full pace, " + name)
			budget.observe(0.0, 0.0, 150.0, nominal, 0.15)
			_cadence(budget, idle, nominal, 0.5)
			_check(budget.reason == "ready", "A single long frame changes nothing, " + name)
			var worse: Array = idle.map(func(part): return part + 1.0)
			_cadence(budget, worse, nominal, 4.0)
			_check(budget.reason == "frame_budget" and budget.can_start(64 * Budget.MIB), "Frames lost to the reads slow them down without stopping them, " + name)
			budget.stop()
			budget.policy = {"spare_bytes": 128 * Budget.MIB, "work": true}
			_cadence(budget, worse, nominal, 4.0)
			_check(budget.reason == "frame_budget", "Scrolling meanwhile does not make the slower frames the usual ones, " + name)
			budget.preview_job_active = false
			_cadence(budget, idle, nominal, 1.0)
			_check(budget.reason == "ready", "They recover once the reads rest, " + name)
			_cadence(budget, worse, nominal, 6.0)
			_check(budget.reason == "ready", "A heavier scene without any reads is the new usual, " + name)
	budget.protect_preview_frames = false
	budget.observe(0.0, 0.0, 100.0, 14.0, 0.1)
	_check(budget.can_start(64 * Budget.MIB) and not budget.can_start(256 * Budget.MIB), "Turning off the frame gate retains the memory gate")
	budget.policy.work = false
	budget.observe(0.0, 0.0, 100.0, 14.0, 0.1)
	_check(not budget.can_start(64 * Budget.MIB), "Turning off the frame gate retains the native resource gate")
	var player := Main.new()
	player.display.preview = true
	player.photo = Photo.new()
	player.video = Video.new()
	player.photo_active = true
	_check(player._library_preview_can_run(), "The photo tab with no open photo leaves previews eligible")
	player.photo.loading = true
	_check(not player._library_preview_can_run(), "Loading a photo takes priority over previews")
	player.photo.loading = false
	player.photo_active = false
	player.video.local_uri = "file:///fixture.mp4"
	player.video.media.state = "playing"
	_check(not player._library_preview_can_run(), "Playing video takes priority over previews")
	player.video.requested_play = false
	player.video.media.state = "paused"
	_check(player._library_preview_can_run(), "A paused and settled video leaves previews eligible")
	player.recent_menu = Menu.new()
	player.recent_menu.section = Menu.Section.CLOUD
	_check(player._library_preview_can_run() and player._has_open_media(), "Behind a paused film a cloud drive's small pictures go on; covers_may_run holds the covers back")
	player.video.requested_play = true
	_check(not player._library_preview_can_run(), "and stop when it plays")
	player.recent_menu.free()
	# This fixture never enters the tree, so the photo viewer did not adopt its model.
	player.photo.portrait_model.free()
	player.photo.free()
	player.video.free()
	player.free()
