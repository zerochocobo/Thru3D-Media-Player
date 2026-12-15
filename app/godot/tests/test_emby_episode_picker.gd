extends "res://tests/test_media_server_home.gd"
const Picker := preload("res://scripts/media_server_episodes.gd")
const Caps := {"home_layout":"libraries", "artwork":true, "navigation":[]}
var menu := Menu.new()
var platform := Fixture.Platform.new()
var b: RefCounted
var plays := []

static func episode(number: int) -> Dictionary:
	return {"id":"ep%d" % number, "title":"Episode %d" % number, "type":"Episode", "kind":"video", "season_id":"s1", "series_id":"series",
		"episode_number":number, "uri":"medialib://profile/scene/ep%d" % number, "has_cover":false, "duration_ms":2400000,
		"watched":number % 4 == 0, "position_ms":800000 if number % 4 == 1 else 0}

static func batch(page: int, last: int, missing := 0) -> Dictionary:
	var items := []
	for n in range(1 + (page - 1) * 25, mini(page * 25, last) + 1):
		if n != missing: items.append(episode(n))
	return {"page":page, "items":items, "last":last, "count":last - (1 if missing else 0)}

func button(target: int) -> Dictionary:
	for entry in menu._buttons:
		if entry.target == target: return entry
	return {}

func press(target: int) -> void:
	var entry := button(target)
	if entry.is_empty() or not entry.enabled:
		check(false, "Missing enabled target %d" % target)
		return
	var pose: Transform3D = entry.node.global_transform
	var origin := pose.origin + pose.basis.z * 0.3
	menu.update_pointer("right_hand", origin, -pose.basis.z, true)
	check(menu._hover.get("right_hand") == target, "Ray hits %d" % target)
	menu.press_pointer("right_hand", origin, -pose.basis.z, true)
	menu.release_pointer("right_hand", origin, -pose.basis.z, true)

func answer(action: String, payload: Dictionary) -> void:
	var id := request_id(b, action)
	check(id > 0, "Pending " + action)
	if id > 0: platform.answer(id, payload)

func open_detail(number: int, count := -1, provider := "emby") -> void:
	b.cancel(); b.history.clear()
	b.server = {"id":"profile", "name":"Fixture", "provider":provider}
	b.view = "scenes"; b.capabilities = Caps
	b.folder_path = [{"id":"s1", "title":"Season 1", "type":"Season", "child_count":count}]
	b.entries = [episode(number), episode(number + 1)]
	b.total = count; b.loaded_page = 1; b.end_reached = false
	b.choose({"scene":b.entries[0]})
	answer("detail", {"detail":episode(number)})

func _run() -> void:
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu.chosen.connect(func(uri, _title): plays.append(uri))
	menu.section = Menu.Section.MEDIA_SERVER
	b = menu.server_browser
	open_detail(1, 50)
	check(b.pending.is_empty() and button(Picker.CELL).is_empty(), "50 episodes retain original detail without network probe")
	open_detail(7)
	answer("episode_group", {})
	check(not b.busy and menu.status.is_empty() and button(Picker.CELL).is_empty(), "Unknown short season hides picker")
	open_detail(37, 1000, "jellyfin")
	check(b.pending.is_empty() and button(Picker.CELL).is_empty(), "Jellyfin unchanged")
	open_detail(37, 100)
	check(not b.busy and b.pending[request_id(b,"episode_group")].page == 2, "Initial request is optional and centred on episode 37")
	answer("episode_group", {"episode_group":batch(2,100)})
	check(button(Picker.CELL + 11).base_color == menu.SELECTED and button(Picker.PAGE).is_empty(), "100 episodes use four groups without jump tools")
	check(button(Picker.RANGE + 3).node.get_child(0).text == "76–100", "Last group is labelled by real numbers")
	press(Picker.RANGE + 3)
	answer("episode_group", {"episode_group":batch(4,100,83)})
	check(not button(Picker.CELL + 7).enabled and button(Picker.CELL + 8).node.get_child(0).text == "84", "Missing episode leaves a gap")
	press(Picker.CELL + 8)
	check(b.pending[request_id(b,"detail")].scene_id == "ep84" and b.detail.id == "ep37", "Old detail stays until new item loads")
	answer("detail", {"state":"error","error":"Server unavailable"})
	check(b.detail.id == "ep37" and not b.busy, "Switch failure keeps previous episode")
	press(Picker.CELL + 8)
	answer("detail", {"detail":episode(84).merged({"season_id":"other"}, true)})
	check(b.detail.id == "ep37" and not b.busy, "Different season cannot replace existing detail")
	press(Picker.CELL + 8)
	answer("detail", {"detail":episode(84)})
	check(b.detail.id == "ep84" and b.history.size() == 1 and plays.is_empty() and b.pending.is_empty(), "In-place switch reuses group and never starts playback")
	check(menu.video_queue().any(func(item): return item.uri.ends_with("/ep84")), "New selection appears in queue")
	check(not b.gallery.playback_node().has("episode_group"), "Neighbouring episode info stays out of playback metadata")
	b.action(Browser.ACTION + 56)
	b.back()
	check(b.detail.id == "ep84" and b.episodes.group.page == 4 and not button(Picker.CELL + 8).is_empty(), "Group restored from synopsis")
	b.back()
	check(b.view == "scenes" and b.entries.size() == 2 and b.entries[0].id == "ep37" and b.total == 100, "Back restores the original ordered list and pagination")
	open_detail(37, 1000)
	answer("episode_group", {"episode_group":batch(2,1000)})
	press(Picker.NEXT)
	check(b.pending[request_id(b,"episode_group")].page == 5, "Skip to next block of four")
	answer("episode_group", {"episode_group":batch(5,1000)})
	press(Picker.PREV)
	answer("episode_group", {"episode_group":batch(4,1000)})
	press(Picker.PAGE)
	press(Picker.DIGIT + 4); press(Picker.DIGIT + 1)
	check(not button(Picker.ACCEPT).enabled, "Page 41 rejected")
	press(Picker.ERASE); press(Picker.DIGIT)
	press(Picker.ACCEPT)
	check(b.pending[request_id(b,"episode_group")].page == 40, "Direct page request without earlier pages")
	answer("episode_group", {"episode_group":batch(40,1000)})
	check(button(Picker.CELL + 24).node.get_child(0).text == "1000" and b.detail.id == "ep37", "Page jump leaves current episode unchanged")
	press(Picker.JUMP)
	press(Picker.DIGIT + 9); press(Picker.CLEAR)
	for n in [8,3,7]: press(Picker.DIGIT + n)
	press(Picker.ACCEPT)
	check(b.pending[request_id(b,"episode_group")].page == 34, "Jump 837 fetches group 34")
	answer("episode_group", {"episode_group":batch(34,1000)})
	check(b.pending[request_id(b,"detail")].scene_id == "ep837", "Jump uses actual id from server")
	answer("detail", {"detail":episode(837)})
	check(b.detail.id == "ep837" and plays.is_empty(), "Episode jump updates only the detail")
	press(Picker.PAGE); b.back()
	check(b.view == "detail" and b.episodes.mode == 0, "Back closes keypad first")
	press(Picker.NEXT)
	var stale := request_id(b, "episode_group")
	b.back()
	platform.answer(stale, {"episode_group":batch(37,1000)})
	check(stale in platform.cancelled and b.view == "scenes" and not b.episodes.loading, "Back discards a late page")
	open_detail(37, 100)
	answer("episode_group", {"episode_group":batch(2,100)})
	press(Picker.CELL + 12)
	answer("detail", {"detail":episode(38)})
	check(b.entries.size() == 2 and b.entries[0].id == "ep37" and b.entries[1].id == "ep38", "Existing playback order is retained for known episodes")
	press(Picker.RANGE)
	answer("episode_group", {"state":"error", "error":"Server unavailable"})
	check(not b.episodes.loading and b.episodes.group.page == 2 and button(Picker.CELL).enabled, "Failed group leaves original group interactive")
	open_detail(51, 51)
	answer("episode_group", {"episode_group":batch(3,51)})
	check(not button(Picker.CELL).is_empty() and button(Picker.CELL + 1).is_empty() and button(Picker.RANGE + 3).is_empty(), "First grouped season ends in a one-episode range")
	open_detail(1, 51)
	answer("episode_group", {"state":"error", "error":"Server unavailable"})
	check(menu.status.is_empty() and button(Picker.CELL).is_empty() and b.detail.id == "ep1", "Optional failure never blocks the detail")
	open_detail(37, 1000)
	answer("episode_group", {"episode_group":batch(2,1000)})
	press(Picker.JUMP)
	for n in [8,3,7]: press(Picker.DIGIT + n)
	press(Picker.ACCEPT)
	answer("episode_group", {"episode_group":batch(34,1000)})
	answer("detail", {"detail":episode(837)})
	press(Browser.ACTION + 30)
	check(plays == ["medialib://profile/scene/ep837"] and b.selection.start_ms == 800000, "Play resumes exactly the requested episode")
	b.cancel(); menu.free(); platform.free()
	for failure in failures: push_error(failure)
	print("Emby episode picker checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
