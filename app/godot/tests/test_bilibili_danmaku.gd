extends SceneTree

const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
var failures: Array[String] = []

class Host extends RefCounted:
	var calls: Array = []
	var reply := ""
	func bilibili_danmaku_fetch(cid: String, segment: int) -> int:
		calls.append(["fetch", cid, segment])
		return calls.size()
	func bilibili_danmaku_cancel(id: int) -> void:
		calls.append(["cancel", id])
	func bilibili_danmaku_poll(_id: int) -> String:
		var packet := reply
		reply = ""
		return packet
	func mpv_danmaku_segment(session: int, segment: int) -> String:
		calls.append(["file", session, segment])
		return JSON.stringify({"items": [[362000, "同名弹幕", 0xff0000]] if segment == 2 else []})

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)

func _button(menu: Node3D, target: int) -> Dictionary:
	for button: Dictionary in menu._buttons:
		if int(button.target) == target: return button
	return {}

func _comment(space: Node3D, time: int) -> Dictionary:
	for comment: Dictionary in space._comments:
		if int(comment.time) == time: return comment
	return {}

## The characters of new comments are drawn on a thread first. Then the next frames lay them out.
func _inked(space: Node3D) -> void:
	while space.inking(): OS.delay_msec(1)

func _glyph_count(space: Node3D) -> int:
	var server := TextServerManager.get_primary_interface()
	var rid: RID = space._glyphs(space._font, "一")[0].font_rid
	return server.font_get_glyph_list(rid, Vector2i(space.font_size, 0)).size() + server.font_get_glyph_list(rid, Vector2i(space.font_size, space.outline_size)).size()

## A busy film: forty comments stamped with the same second, and more characters than small pages hold.
func _busy_film(video: Node3D) -> void:
	var danmaku: Node3D = video.danmaku
	var space: Node3D = danmaku._space
	danmaku.close()
	var items := []
	for index in range(1200):
		var text := ""
		for letter in 8: text += char(0x4E00 + (index * 8 + letter) % 1500)
		items.append([(index / 40) * 1000, text, 0xffffff])
	danmaku._use_api({1: items})
	_check(space.inking() and space.active_count() == 0, "The characters are drawn away from the frame")
	_inked(space)
	var server := TextServerManager.get_primary_interface()
	var rid: RID = space._glyphs(space._font, "一")[0].font_rid
	for outline in [0, space.outline_size]:
		var sizes := range(server.font_get_texture_count(rid, Vector2i(space.font_size, outline))).map(func(page):
			return server.font_get_texture_image(rid, Vector2i(space.font_size, outline), page).get_width())
		_check(space.PAGE in sizes and sizes.size() < 12, "One large page takes most characters: %s" % [sizes])
	var glyphs := _glyph_count(space)
	danmaku._clock = 5000.0
	danmaku._restart_feed()
	_check(space.prepare(video, null, true), "The busy film has lanes")
	for frame in 200: danmaku._feed()
	_check(_glyph_count(space) == glyphs, "Comments draw no character in the frame: %d, then %d" % [glyphs, _glyph_count(space)])
	# One more second comes into reach. Its forty comments take several frames.
	var before: int = danmaku._feed_index
	danmaku._clock += 1000.0
	var frames := 0
	var longest := 0
	while danmaku._feed_index < before + 40 and frames < 60:
		var start := Time.get_ticks_usec()
		danmaku._feed()
		longest = maxi(longest, Time.get_ticks_usec() - start)
		frames += 1
	print("Danmaku burst of 40: %d frames, longest %.1f ms" % [frames, longest / 1000.0])
	_check(danmaku._feed_index >= before + 40 and frames < 60, "The burst is through within a second: %d frames" % frames)
	# All comments share a few draws, and the room of those that have gone is used again.
	var letters: Node3D = space._letters
	var sheets: Array = letters._pages.values().reduce(func(all: Array, some: Array) -> Array: return all + some, [])
	var used := func() -> int: return sheets.reduce(func(sum: int, sheet: RefCounted) -> int: return sum + sheet.used - sheet.spare.size(), 0)
	_check(space.active_count() > 60 and letters.get_child_count() == sheets.size() and sheets.size() < 12,
		"%d comments take %d draws" % [space.active_count(), sheets.size()])
	_check(used.call() == space._comments.size() * 8 * 2, "Each character is drawn once with its outline: %d" % used.call())
	for frame in 20: space.advance(danmaku._clock + 60000.0)
	_check(space.active_count() == 0 and used.call() == 0 and letters._free.size() == letters.COMMENTS, "Comments that have gone leave nothing behind: %d, %d" % [space.active_count(), used.call()])
	space.clear()
	_check(space.feed([60000, "一二三", 0xffffff], 60000) and used.call() == 6, "A cleared view starts over: %d" % used.call())
	for frame in 3: space.advance(60000.0)
	_check(letters._image.get_pixel(space._comments[0].id, 0).a > 0.0, "A shown comment has a size in the table")
	# Leaving the film while characters are being drawn neither waits nor draws on.
	danmaku._use_api({1: range(3000).map(func(index): return [index, char(0x3400 + index), 0xffffff])})
	var start := Time.get_ticks_msec()
	danmaku.close()
	_check(Time.get_ticks_msec() - start < 100, "Closing waited %d ms" % (Time.get_ticks_msec() - start))
	_inked(space)

func _ring_positions(video: Node3D, state: ConfigFile) -> void:
	var danmaku: Node3D = video.danmaku
	var space: Node3D = danmaku._space
	var legacy := ConfigFile.new()
	legacy.set_value("danmaku", "outside_only", true)
	danmaku.restore(legacy)
	_check(danmaku.ring_position == "both", "Legacy outside-only keeps both bands")
	danmaku.setting("danmaku_outside_only", false, legacy)
	danmaku.restore(legacy)
	_check(danmaku.ring_position == "both" and not danmaku.outside_only, "Rain edits preserve the migrated ring")
	danmaku.restore(state)
	_check(danmaku.ring_position == "around", "Legacy default keeps the side lanes")
	danmaku.setting("danmaku_cover_screen", false, state)
	var pose: Transform3D = video.panel.global_transform
	# Wide, off-centre picture. The middle of the edge reaches higher than either corner.
	var screen: AABB = video.panel.get_aabb()
	video.panel.global_transform = Transform3D(Basis.from_scale(Vector3(10 / screen.size.x, 3 / screen.size.y, 1)), Vector3(0, 0.5, -4))
	var upper := atan2(2.0, 4.0)
	var lower := atan2(-1.0, 4.0)
	for placement in ["both", "above", "below"]:
		danmaku.setting("danmaku_ring_position", placement, state)
		_check(space.active_count() == 0, "Changing side retires all previous labels")
		for frame in 8: danmaku.tick(video, 0.0)
		var lanes := Array(space._lanes)
		var top := lanes.filter(func(angle): return angle > upper + 0.04)
		var bottom := lanes.filter(func(angle): return angle < lower - 0.04)
		_check(top.size() + bottom.size() == lanes.size() and top.is_empty() == (placement == "below")
			and bottom.is_empty() == (placement == "above"), "Only requested bands for %s: %s" % [placement, lanes])
		_check(space._comments.any(func(c): return c.shown), "Paused placement refills from cache: " + placement)
		_check(space._comments.all(func(c):
			return not space._blocked(space.point(c, c.time), space._axis(c, c.time), space._thickness() * c.size)),
			"Comments clear the picture at their timestamp: " + placement)
	var count: int = space.active_count()
	danmaku.setting("danmaku_ring_position", "below", state)
	_check(space.active_count() == count, "Reselecting a side keeps in-flight comments")
	video.panel.global_position = Vector3(0, 0, -0.03)
	danmaku.tick(video, 0.0)
	_check(space._lanes.is_empty() and not space.has_visible_comment(),
		"No opposite-side fallback when the lower edge reaches the floor")
	video.panel.global_transform = pose
	for frame in 8: danmaku.tick(video, 0.0)
	_check(space._lanes[-1] < 0 and space._comments.any(func(c): return c.shown),
		"Moving the screen back recovers lower comments even on pause")
	danmaku.setting("danmaku_cover_screen", true, state)
	danmaku.restore(state)
	danmaku.tick(video, 0.0)
	_check(danmaku.snapshot().ring_position == "below" and space._lanes[-1] > 0, "Allowing cover suspends the saved position")
	danmaku.setting("danmaku_ring_position", "around", state)

func _run() -> void:
	var video := Video.new()
	root.add_child(video)
	video.set_process(false)
	var camera := Camera3D.new()
	root.add_child(camera)
	video.view_camera = camera
	video.panel.global_position = Vector3(0, 0, -4)
	video.panel.show()
	video.media.begin(10)
	video.media.state = "playing"
	video.media.frame_counter = 1
	video.control.observe(10000, 780000)
	var host := Host.new()
	var state := ConfigFile.new()
	var danmaku := video.danmaku
	danmaku.restore(state)
	danmaku.open(host, "32020171134")
	danmaku.tick(video, 0.1)
	_check(host.calls.is_empty() and danmaku.cover_screen, "Default off and allowed to cover the picture")
	danmaku.setting("danmaku_enabled", true, state)
	danmaku.tick(video, 0.1)
	_check(host.calls == [["fetch", "32020171134", 1]], "First segment uses the captured CID")
	var items := [[10500, "测试弹幕", 0xff2040]]
	for index in range(120):
		items.append([10600 + index * 80, "第%d条弹幕" % index, 0xffffff])
	host.reply = JSON.stringify({"items": items})
	video.control.observe(10120, 780000)
	var space: Node3D = danmaku._space
	danmaku.tick(video, 0.0)
	_inked(space)
	for frame in range(8): danmaku.tick(video, 0.0)
	var red: Dictionary = _comment(space, 10500)
	_check(not red.is_empty(), "A comment is laid out before its timestamp")
	if not red.is_empty():
		var front: Vector3 = space.point(red, 10500)
		_check(absf(front.x) < 0.01 and front.z < -2.5, "Ring crosses the picture direction at the comment time")
		_check(space.point(red, 500).z > 2.5 and space.point(red, 20500).z > 2.5, "Ring enters and leaves behind the viewer")
		_check(space.point(red, 9000).x > 0.4 and space.point(red, 12000).x < -0.4, "Ring moves right to left through the front")
		var tint: Color = red.color
		_check(tint.r8 == 255 and tint.g8 == 32 and tint.b8 == 64, "Ring uses original source RGB")
		_check(space.font_size * space._pixel > 0.1, "Text is large enough to read at ring distance")
		_check("page : source_color, filter_linear," in space.Letters.SHADER and space.font_size in space.FONT_SIZES, "Text is drawn from its full raster")
	# Confirmed positions arrive four times a second. Motion must stay continuous.
	var steps: Array[float] = []
	var shown: int = space.active_count()
	var lowest: int = shown
	for frame in range(216):
		if frame % 18 == 17: video.control.observe(10120 + (frame + 1) * 1000 / 72, 780000)
		var before: float = danmaku._clock
		danmaku.tick(video, 1.0 / 72.0)
		steps.append(danmaku._clock - before)
		lowest = mini(lowest, space.active_count())
	_check(steps.all(func(step: float) -> bool: return step > 1000.0 / 72.0 * 0.75 and step < 1000.0 / 72.0 * 1.25),
		"Clock advances smoothly between sparse position reports: %s" % str(steps.slice(0, 24)))
	_check(lowest >= shown, "Sparse position reports never clear the comments")
	_check(space.active_count() > 30, "Medium density keeps far more than a dozen comments: %d" % space.active_count())
	var visible := 0
	for comment: Dictionary in space._comments: visible += int(comment.shown)
	_check(visible > 0, "Comments in front of the viewer are visible")
	var depths: Array = space._comments.map(func(comment: Dictionary) -> float: return comment.depth)
	_check(depths.max() - depths.min() > 1.2, "Ring comments spread over distinct distances: %s" % str(depths.slice(0, 8)))
	var elevations: Array = space._comments.map(func(comment: Dictionary) -> float: return space._lanes[comment.lane])
	var above: int = elevations.filter(func(angle: float) -> bool: return angle > 0.0).size()
	_check(elevations.min() < -0.5 and elevations.max() > 0.5 and above > elevations.size() / 4 and above < elevations.size() * 3 / 4,
		"Ring comments spread evenly above and below eye level: %s" % str(elevations.slice(0, 12)))
	_check(absf(space._lanes[0] + space._lanes[-1]) < 0.01 and space._lanes[-1] > 0.6 and space._lanes[-1] < PI / 4,
		"Ring lanes span about 45 degrees either way: %s" % str(space._lanes))
	# A scene or seat change moves the viewer far away. The comments come along at once.
	camera.global_position = Vector3(20, 0, 3)
	video.panel.global_position = Vector3(20, 0, -1)
	danmaku.tick(video, 1.0 / 72.0)
	var near: Array = space._comments.filter(func(comment: Dictionary) -> bool:
		var offset: Vector3 = space.point(comment, danmaku._clock) - camera.global_position
		return Vector2(offset.x, offset.z).length() < 5.2)
	_check(space.active_count() > 30 and near.size() == space.active_count(), "Comments follow a scene change: %d of %d" % [near.size(), space.active_count()])
	# Walking eases the anchor after the viewer instead of jumping.
	camera.global_position = Vector3(20.6, 0, 3)
	danmaku.tick(video, 1.0 / 72.0)
	var eased: float = space._origin.x
	for frame in range(144): danmaku.tick(video, 1.0 / 72.0)
	_check(eased > 20.0 and eased < 20.1 and absf(space._origin.x - 20.6) < 0.03,
		"A short walk eases the anchor: %.3f then %.3f" % [eased, space._origin.x])
	camera.global_position = Vector3.ZERO
	video.panel.global_position = Vector3(0, 0, -4)
	video.control.observe(int(danmaku._clock), 780000)
	danmaku.tick(video, 1.0 / 72.0)
	danmaku.setting("danmaku_transparency", 40, state)
	_check(space._letters._pages.values().all(func(sheets: Array) -> bool: return sheets.all(func(sheet: RefCounted) -> bool: return is_equal_approx(sheet.material.get_shader_parameter("alpha"), 0.6))),
		"Transparency fades text and outline of shown comments")
	danmaku.setting("danmaku_transparency", 0, state)
	var media_clock: float = danmaku._clock
	video.requested_play = false
	danmaku.tick(video, 0.3)
	_check(is_equal_approx(media_clock, danmaku._clock), "Pause freezes motion")
	_ring_positions(video, state)
	for frame in 8: danmaku.tick(video, 0.0)
	video.requested_play = true
	var started := Time.get_ticks_usec()
	for frame in range(100): space.advance(danmaku._clock + frame * 14.0)
	print("Danmaku advance with %d comments: %.1f us/frame" % [space.active_count(), (Time.get_ticks_usec() - started) / 100.0])

	danmaku.setting("danmaku_mode", 1, state)
	_check(space.active_count() == 0, "Changing mode lays the comments out again")
	for frame in range(8): danmaku.tick(video, 0.0)
	var drop: Dictionary = {} if space._comments.is_empty() else space._comments[0]
	_check(not drop.is_empty() and "\n" in drop.text, "Rain stacks characters vertically")
	if not drop.is_empty():
		var middle: Vector3 = space.point(drop, drop.time)
		var later: Vector3 = space.point(drop, drop.time + 2000)
		_check(absf(middle.y) < 0.01 and later.y < middle.y and is_equal_approx(middle.x, later.x), "Rain crosses eye level at the comment time")
		_check(drop.end - drop.start > 11000, "Rain stays on view for longer than eleven seconds")
	var columns := {}
	for comment: Dictionary in space._comments: columns[comment.lane] = snappedf(comment.depth, 0.1)
	_check(columns.size() > 4 and columns.values().max() - columns.values().min() > 1.5,
		"Rain columns fall at layered distances: %s" % str(columns))
	var azimuths: Array = space._comments.map(func(comment: Dictionary) -> float: return space._lanes[comment.lane])
	_check(azimuths.min() < -0.6 and azimuths.max() > 0.6 and space._lanes[-1] < PI / 3,
		"Rain falls across about 120 degrees, not only in the middle: %s" % str(azimuths.slice(0, 12)))
	var burst := []
	for index in range(80): burst.append([40000 + index * 12, "密集%d" % index, 0xffffff])
	var counts: Array[int] = []
	for level in [0, 2]:
		danmaku.setting("danmaku_density", level, state)
		space.prepare(video, null, true)
		space.clear()
		for item in burst: space.feed(item, 40000)
		counts.append(space.active_count())
	_check(counts[1] > counts[0] * 2, "High density holds more of a burst than low: %s" % str(counts))
	danmaku.setting("danmaku_density", 1, state)
	danmaku.setting("danmaku_mode", 0, state)

	video.control.observe(345000, 780000)
	danmaku.tick(video, 0.1)
	_check(host.calls.back() == ["fetch", "32020171134", 2], "Long playback prefetches only the next segment")
	video.control.seek_absolute(735000)
	danmaku.tick(video, 0.1)
	_check(host.calls.back() == ["fetch", "32020171134", 3] and space.active_count() == 0, "Seek clears text and prioritizes the destination")
	_check(host.calls[-2][0] == "cancel", "A seek outside the prefetch window cancels the unused request")
	danmaku.open(host, "241222583")
	_check(host.calls.back()[0] == "cancel", "Changing CID cancels the old segment")
	_check(space.active_count() == 0 and danmaku._segments.is_empty(), "Changing CID clears old comments")

	_check(space.prepare(video, null, false), "Screen guard available")
	var middle_lane := 0
	for lane in range(space._lanes.size()):
		if absf(space._lanes[lane]) < absf(space._lanes[middle_lane]): middle_lane = lane
	var crossing := {"time": 10000, "lane": middle_lane, "half": 0.4, "depth": 3.4, "size": 1.0}
	_check(space._blocked(space.point(crossing, 10000), space._axis(crossing, 10000), space._thickness()),
		"With covering off, text passing the picture is hidden there")
	_check(not space._blocked(space.point(crossing, 15000), space._axis(crossing, 15000), space._thickness()),
		"The same lane shows the text again beside the picture")
	_check(space._blocked(Vector3(0, 0, -3.4), Vector3.ZERO, 0.05), "Both-eye screen guard protects the picture center")
	_check(not space._blocked(Vector3(0, 0, 3.4), Vector3.ZERO, 0.05), "Back of the ring remains available")
	_check(space.prepare(video, null, true) and not space._blocked(Vector3(0, 0, -3.4), Vector3.ZERO, 0.05), "Cover setting permits text over the picture")
	for rain in [0, 1]:
		space.configure(rain, 1, "both")
		_check(space.prepare(video, null, false), "Outside-only layout available")
		var picture: Vector2 = space._picture_range(video.panel.global_transform, video.panel.get_aabb())
		var inside: Array = Array(space._lanes).filter(func(angle: float) -> bool: return angle > picture.x - 0.04 and angle < picture.y + 0.04)
		_check(inside.is_empty() and space._lanes.size() > 4 and picture.y - picture.x > 0.2,
			"Outside-only lanes (mode %d) skip the picture %s: %s" % [rain, str(picture), str(space._lanes)])
		_check(space.prepare(video, null, true) and Array(space._lanes).any(func(angle: float) -> bool: return absf(angle) < 0.1),
			"Allowing cover brings the picture lanes back (mode %d)" % rain)
	space.configure(1, 1)
	_check(space.prepare(video, null, true) and space.feed([10000, "黑色弹幕", 0], 10200), "Rain can show black comments")
	if space.active_count() > 0:
		_check(space._comments[0].color == Color.BLACK and space._comments[0].edge == Color.WHITE, "Black fill is preserved with a legible contrasting outline")
	video.geometry = Geometry.Geometry.EQUIRECT_360
	_check(not space.prepare(video, null, false), "360 video protects all directions with cover disabled")

	video.geometry = Geometry.Geometry.FLAT
	var menu := Menu.new()
	root.add_child(menu)
	var ui := {"has_video": true, "danmaku": danmaku.snapshot()}
	menu.state_provider = func(): return ui
	menu.refresh()
	for capture in [false, true]:
		for disc in [false, true]:
			ui.capture = {"available": capture}
			ui.disc_menu_available = disc
			menu.refresh()
			var picture_pos: Vector2 = _button(menu, Menu.PICTURE_OPEN).rect.get_center()
			var danmaku_pos: Vector2 = _button(menu, Menu.DANMAKU_OPEN).rect.get_center()
			_check(danmaku_pos.is_equal_approx(picture_pos + Vector2(0.14, 0)),
				"Danmaku follows picture control with capture=%s, disc=%s" % [capture, disc])
	var icon := _button(menu, Menu.DANMAKU_OPEN)
	_check(icon.node.get_child(0).text == "弹" and icon.base_color == menu.ACCENT, "Enabled button renders the 弹 glyph and active color")
	menu.setting_requested.connect(func(key: String, value: Variant):
		danmaku.setting(key, value, state)
		ui.danmaku = danmaku.snapshot())
	menu._activate(Menu.DANMAKU_OPEN)
	menu._activate(Menu.DANMAKU_MODE + 1)
	menu._activate(Menu.DANMAKU_DENSITY + 2)
	_check(_button(menu, Menu.DANMAKU_OUTSIDE).is_empty(), "Outside-only stays hidden while covering is allowed")
	menu._activate(Menu.DANMAKU_COVER)
	_check(danmaku.mode == 1 and danmaku.density == 2 and not danmaku.cover_screen, "Popup controls update mode, density and cover")
	_check(not _button(menu, Menu.DANMAKU_OUTSIDE).is_empty() and not danmaku.outside_only, "Outside-only appears, off, once covering is off")
	menu._activate(Menu.DANMAKU_OUTSIDE)
	_check(danmaku.outside_only and danmaku._space._placement == "both" and menu._danmaku_open, "Outside-only toggles and the popup stays open")
	_check(menu._adjust_rows.has(Menu.DANMAKU_TRANSPARENCY), "Popup has a transparency slider")
	menu.show()
	menu.adjustment_requested.connect(func(key: String, value: Variant):
		danmaku.setting(key, value, state)
		ui.danmaku_transparency = danmaku.transparency)
	menu._adjust_target = Menu.DANMAKU_TRANSPARENCY
	var row: Dictionary = menu._adjust_rows[Menu.DANMAKU_TRANSPARENCY]
	menu._set_adjustment_at(row.left + row.width)
	_check(is_equal_approx(danmaku.transparency, 90.0) and menu._adjust_rows[Menu.DANMAKU_TRANSPARENCY].label.text == "90%", "Slider end sets 90%% transparency: %s" % menu._adjust_rows[Menu.DANMAKU_TRANSPARENCY].label.text)
	menu._activate(Menu.SLIDER_RESET_BASE + Menu.DANMAKU_TRANSPARENCY)
	_check(is_equal_approx(danmaku.transparency, 0.0) and menu._danmaku_open, "Slider reset makes comments opaque and keeps the popup")
	menu._activate(Menu.DANMAKU_TOGGLE)
	_check(not danmaku.enabled and _button(menu, Menu.DANMAKU_OPEN).base_color != menu.ACCENT, "Toolbar marks the disabled setting")
	ui.danmaku = {"available": false}
	menu.refresh()
	_check(_button(menu, Menu.DANMAKU_OPEN).is_empty() and not menu._danmaku_open, "Sources without danmaku hide the button")
	danmaku.close()
	host.calls.clear()
	video.platform = host
	video.control = Video.PlaybackControl.new()
	video.control.observe(361000, 780000)
	video._on_state(9, '{"state":"playing","sidecar_danmaku":true}')
	video._on_state(10, '{"state":"playing"}')
	_check(not danmaku.snapshot().available, "An old file cannot enable the button for the current video")
	video._on_state(10, '{"state":"playing","sidecar_danmaku":true}')
	ui.danmaku = danmaku.snapshot()
	menu.refresh()
	danmaku.tick(video, 0.0)
	_check(not _button(menu, Menu.DANMAKU_OPEN).is_empty() and not danmaku.enabled and host.calls.is_empty(),
		"A recognized XML shows the button even when disabled and does not force danmaku on")
	menu._activate(Menu.DANMAKU_OPEN)
	menu._activate(Menu.DANMAKU_TOGGLE)
	danmaku.tick(video, 0.0)
	_inked(space)
	danmaku.tick(video, 0.0)
	_check(host.calls == [["file", 10, 1], ["file", 10, 2]] and not _comment(space, 362000).is_empty(),
		"Starting just after an empty segment uses local comments without a CID")
	video._on_state(10, '{"state":"playing","sidecar_danmaku":true}')
	danmaku.tick(video, 0.0)
	_check(host.calls.size() == 2 and space.active_count() == 1, "Repeated status leaves the current comments intact")
	danmaku.setting("danmaku_mode", 0, state)
	danmaku.setting("danmaku_ring_position", "above", state)
	for frame in 3: danmaku.tick(video, 0.0)
	_check(host.calls.size() == 2 and space.active_count() == 1 and space._lanes[0] > 0, "Local XML reuses the cache for single-sided display")
	video.control.observe(740000, 780000)
	danmaku.tick(video, 0.0)
	_check(host.calls.back() == ["file", 10, 3] and space.active_count() == 0 and danmaku.snapshot().available,
		"Seeking to a gap clears the previous comments but keeps the control")
	danmaku.close()
	_check(not danmaku.snapshot().available and danmaku._segments.is_empty(), "Closing removes file availability and packets")
	danmaku.eligible = true
	danmaku.api.begin({"name": "Test.S01E02.mp4"}, "smb://test/2")
	menu.danmaku_panel.player = danmaku
	ui.danmaku = danmaku.snapshot()
	menu.refresh()
	var panel := menu.danmaku_panel
	if not menu._danmaku_open: menu._activate(Menu.DANMAKU_OPEN)
	_check(not _button(menu, panel.ENTRY).is_empty(), "API entry without a local file")
	menu._reset_navigation()
	danmaku.close()
	danmaku.api.address = ""
	danmaku.api.automatic = false
	danmaku.enabled = true
	video.media.state = "playing"
	video.media.frame_counter = 1
	video._waiting_first = false
	for scheme in ["file","smb","dlna","cloud","medialib"]:
		video.local_uri = scheme + "://test/Show.S01E03.mkv"
		video.display_name = "Show.S01E03.mkv"
		danmaku.open_api(video)
		_check(danmaku.eligible and danmaku.api.film.names == ["Show"] and danmaku.api.film.episode == 3, "API identity " + scheme)
		danmaku.tick(video, 0.0)
		_check(not danmaku.api.attempted, "No automatic request by default")
		danmaku.api.automatic = true
		danmaku.tick(video, 0.5)
		_check(not danmaku.api.attempted, "A comment file beside the film gets a moment to be found " + scheme)
		danmaku.tick(video, 2.0)
		_check(danmaku.api.attempted, "Playback triggers match " + scheme)
		danmaku.api.automatic = false
		danmaku.close()
	danmaku.open_api(video)
	danmaku.open_sidecar(host)
	danmaku.api.automatic = true
	danmaku.tick(video, 0.0)
	_check(danmaku.api._http == null and danmaku.api.status == "", "XML precedes automatic match")
	_check(danmaku.snapshot().local, "The panel names the file")
	danmaku.api._candidate = {"id": 12, "show": "Show", "name": "Show", "from": "", "year": 0, "episode": 3, "title": ""}
	danmaku.api._accept("manual", {"parts":{1:[],2:[[362000,"API",255]]}, "seconds":0})
	danmaku.tick(video, 0.0)
	_check(danmaku._segments.get(2, []) == [[362000,"API",255]], "Selected API replaces the local timeline")
	_busy_film(video)
	danmaku.close()
	video.platform = null
	video.free()
	menu.free()
	camera.free()
	for failure in failures: push_error(failure)
	print("Bilibili danmaku: %d failures" % failures.size())
	quit(0 if failures.is_empty() else 1)
