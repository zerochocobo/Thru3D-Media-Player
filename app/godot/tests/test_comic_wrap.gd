extends SceneTree
## The vertical strip and the wrap-around layout: how pages follow one another, how every kind of input moves them,
## what is remembered, and which pixels the clear layers get. [-- modern] runs with the modern controls.
const Geometry := preload("res://scripts/video_geometry.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
const Arc := preload("res://scripts/comic_arc.gd")
const Pages := preload("res://scripts/comic_pages.gd")
const I18n := preload("res://scripts/i18n.gd")
const STRIP := 5
const RING := 6
const FRAME := 1.0 / 72.0
var checks := 0
var failures: Array[String] = []
var folder := "user://comic-wrap-%d" % Time.get_ticks_usec()
var strips: Array[Dictionary] = []
var sheets: Array[Dictionary] = []
var app: Node3D
var photo: Node3D
var wrap: Node3D

class Harness extends "res://scripts/main.gd":
	var rays := {}
	func _ray(hand: String) -> Variant: return rays.get(hand)
	func _move_pose(hand: String) -> Variant: return Transform3D(Basis.IDENTITY, rays[hand][0]) if rays.has(hand) else null
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true
	func _controller_allowed(_hand: String) -> bool: return true

## Only what the layers need of the plugin.
class Platform extends RefCounted:
	var images := {}
	var destroyed := 0
	func create_layer_image(slot: int, width: int, height: int, _levels: int, _is_static: bool) -> bool: images[slot] = Vector2i(width, height); return true
	func acquire_layer_image(_slot: int) -> int: return 1
	func copy_layer_band(_slot: int, _texture: int, _y: int, _rows: int) -> bool: return true
	func release_layer_image(_slot: int, _mipmaps: bool) -> bool: return true
	func destroy_layer_image(slot: int) -> void: images.erase(slot); destroyed += 1

class Layer extends VideoLayer:
	var shown: Array = []
	func _init(target: Object) -> void: platform = target; generation = 1; _flip = true
	func available() -> bool: return true
	func supports(_shape: int, _rgba: bool = false) -> bool: return true
	func show_overlays(owner: Object, extras: Array) -> bool: _owner = owner; shown = extras; return true
	func hide(_who: Object = null) -> void: shown = []

## A recogniser that finds the bubbles talk() has drawn by their colour, in the pixels it is given.
class Words extends Platform:
	var epoch := 0
	var revision := 0
	var asked := []      # [slot, Vector2i size]
	var waiting := []
	var pages := {}
	var forgotten := []
	var reads := []      # [slot, block]
	var queued := []
	var rows := []       # the translations the voice has been given
	var most := 0        # at once
	var blind := false   # finds nothing, quickly
	func narration_supported() -> bool: return true
	func comic_reader_configure(_voice: String, _language: String) -> bool: return true
	func comic_reader_begin(value: int) -> bool: epoch = value; return true
	func comic_reader_sections(value: int) -> bool: epoch = value; waiting.clear(); pages.clear(); revision += 1; return value > 0
	func comic_reader_forget(value: int, slot: int) -> bool: forgotten.append(slot); pages.erase(slot); return value == epoch
	func comic_reader_clear() -> void: epoch = 0; waiting.clear(); pages.clear()
	func comic_reader_stop() -> void: pass
	func comic_reader_prepare(_epoch: int, _slot: int, _block: int) -> bool: return true
	func comic_reader_queue(_epoch: int, slot: int, block: int) -> bool: queued.append([slot, block]); return true
	func comic_reader_read(_epoch: int, slot: int, block: int, _voice: String, _volume: float) -> bool: reads.append([slot, block]); return true
	func comic_reader_translation_mode(_mode: String, _language: String) -> bool: rows = []; return true
	func comic_reader_translations(value: int, _mode: String, json: String) -> bool: rows = JSON.parse_string(json); return value == epoch
	func comic_reader_page(value: int, slot: int, width: int, height: int, rgb: PackedByteArray) -> bool:
		if value != epoch or pages.has(slot) or slot not in range(32) or width > 1600 or height > 1600 or rgb.size() != width * height * 3: return false
		asked.append([slot, Vector2i(width, height)]); waiting.append([slot, width, height, rgb]); most = maxi(most, waiting.size()); return true
	func comic_reader_status(value: int, known: int) -> String:
		var fresh := []
		if not waiting.is_empty():
			var page: Array = waiting.pop_front(); revision += 1
			pages[page[0]] = {"revision": revision, "page": page[0], "page_size": [page[1], page[2]], "state": "ready", "blocks": [] if blind else _find(page[1], page[2], page[3])}
		for page in pages.values():
			if page.revision > known: fresh.append(page)
		return JSON.stringify({"epoch": epoch, "revision": revision, "state": "ready", "pages": fresh} if value == epoch else {"epoch": epoch})
	func _find(width: int, height: int, rgb: PackedByteArray) -> Array:
		var boxes := {}
		for y in range(0, height, 4):
			for x in range(0, width, 8):
				var i := (y * width + x) * 3
				if rgb[i + 2] < 180 or rgb[i + 1] > 40: continue
				var id := roundi((rgb[i] - 20) / 12.0)
				boxes[id] = boxes[id].expand(Vector2i(x, y)) if boxes.has(id) else Rect2i(x, y, 0, 0)
		var blocks := []
		for id in boxes:
			var box: Rect2i = boxes[id]; var tall := box.size.y + 4
			var rows_ := []; rows_.resize(tall); rows_.fill([box.position.x, box.end.x + 8])
			var bounds := [box.position.x, box.position.y, box.end.x + 8, box.position.y + tall]
			blocks.append({"id": id, "rect": bounds, "hit_rect": bounds, "hit_rows": rows_, "language": "ja", "eligible": true, "verified": true, "geometry_verified": true,
				"text": "%d番" % id + ("" if box.end.x + 8 - box.position.x < tall * 3 else "切")}) # drawn twice as wide as high: flatter is cut
		return blocks

func _initialize() -> void: run.call_deferred()
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func near(a: float, b: float, by: float = 0.01) -> bool: return absf(a - b) <= by

func picture(name: String, size: Vector2i, page: int) -> Dictionary:
	# Every pixel says which row or column of which page it is.
	var bytes := PackedByteArray(); bytes.resize(size.x * size.y * 4)
	var tall := size.y > size.x * 1.6
	for y in size.y:
		for x in size.x:
			var at := y if tall else x
			var i := (y * size.x + x) * 4
			bytes[i] = at & 255; bytes[i + 1] = at >> 8; bytes[i + 2] = page * 20; bytes[i + 3] = 255
	var path := ProjectSettings.globalize_path(folder.path_join(name))
	Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, bytes).save_png(path)
	return {"uri": "file://" + path, "title": name, "kind": "image"}

func frames(count: int = 1, sticks: Variant = null) -> void:
	for index in count:
		if sticks != null: app._wrap_stick_free = true; app._slide_wrap(sticks)
		app._sync_wrap()
		photo._process(FRAME)
		if index % 8 == 0: await process_frame

## Until everything in the window is here.
func loaded(limit := 900) -> void:
	for index in limit:
		await frames()
		OS.delay_msec(1)
		if pages_ready() and not wrap.pages.busy() and wrap._glide.is_empty(): break
	check(pages_ready(), "The pages in the window arrive")
	await frames(3)

func pages_ready() -> bool:
	if wrap.pages.span == 0: return false
	var window: Vector2 = wrap._window()
	for cell in wrap._walk(window.x, window.y):
		if not wrap.pages.ready(photo.queue[cell.at].uri): return false
	return shown("picture").all(func(piece): return piece.get("textured", false))

func shown(kind: String) -> Array:
	var result := []
	for wall in wrap._walls[kind]:
		if not wall.visible: continue
		var arc: Vector2 = wall.material_override.get_shader_parameter("arc")
		result.append({"from": arc.x, "to": arc.y, "textured": kind == "hole" or wall.material_override.get_shader_parameter("shown") == 1.0})
	result.sort_custom(func(a, b): return a.from < b.from)
	return result

func open(entries: Array, layout: int, at: int = 0, rtl := false) -> void:
	idle()
	photo.close_image(); photo.auto_depth = false; photo.spatial_preferred = false
	photo.set_layout_mode(0); photo.magazine.right_to_left = rtl
	photo.open_image(entries[at].uri, entries[at].title, entries)
	var deadline := Time.get_ticks_msec() + 5000
	while photo.snapshot().loading and Time.get_ticks_msec() < deadline: photo._process(FRAME); await create_timer(0.005).timeout
	photo.set_layout_mode(layout)
	await loaded()

func idle() -> void:
	app.rays.clear(); app._grab.clear(); app.interface_move.cancel(); app.photo_hands.cancel()
	app._controller_consumed.clear(); app._inspect_blocked.clear()
	for hand in app.controller_bindings.down: app.controller_bindings.down[hand].clear()
	for menu in [app.photo_menu, app.recent_menu, app.music_menu]: menu.dismiss()
	wrap.stop()

## Degrees from straight ahead, and a share of the window's height up.
func aim(degrees: float, up: float = 0.0, hand: String = "right_hand") -> void:
	var point: Vector3 = Arc.point(wrap._frame(), wrap.view().distance, deg_to_rad(degrees), up * wrap._height())
	var origin: Vector3 = app.xr_camera.global_position + Vector3(0.1, -0.15, -0.05)
	app.rays[hand] = [origin, (point - origin).normalized()]

func place() -> float: # of the book, in window widths; only for books whose pages are all known
	var total := 0.0; var gap: float = wrap._gap()
	for at in wrap._page: total += wrap._extent(at).x + gap
	return total + wrap._part * wrap._extent(wrap._page).x

func strip_checks() -> void:
	await open(strips, STRIP)
	check(photo.gallery.mode == STRIP and not photo.panel.visible, "The strip replaces the single picture")
	check(wrap.pages.span == 320, "A strip as narrow as this one is not enlarged, got %d" % wrap.pages.span)
	var first: Dictionary = wrap._walk(-9, 9)[0]
	var k: float = wrap._k()
	check(first.at == 0 and near(rad_to_deg(first.from / k), -12.0, 0.2), "The book begins a little above the eyes, got %.2f" % rad_to_deg(first.from / k))
	var pieces := shown("picture")
	check(near(rad_to_deg(pieces[0].from), -12.0, 0.2) and near(rad_to_deg(pieces[-1].to), 60.0, 0.05), "It fills the window from there down")
	for index in range(1, pieces.size()): check(near(pieces[index].from, pieces[index - 1].to, 0.0001), "No gap inside or between pictures")
	# The top of the strip is above, its left on the reader's left.
	var frame: Transform3D = wrap._frame()
	var up: Vector3 = Arc.point(frame, 1.5, deg_to_rad(-20), 0) - wrap.anchor.origin
	check(up.y > 0.4 and up.z < -1.0 and near(up.x, 0.0), "Upwards is up, got %s" % up)
	check((Arc.point(frame, 1.5, 0, 0.3) - wrap.anchor.origin).x > 0.25, "The upright side of the cylinder is the reader's right")
	await frames(3, Vector2.ZERO)
	var from := place()
	await frames(144, Vector2(0, -1))
	var moved := rad_to_deg((place() - from) / k)
	check(moved > 25.0 and moved < 36.5, "Two seconds of stick are at most 36 degrees, got %.1f" % moved)
	from = place()
	await frames(72, Vector2(0.9, 0)); await frames(72, Vector2.ZERO)
	check(near(place(), from, 0.12), "Sideways does nothing to a strip")
	from = place(); photo.navigate(1); await frames(40)
	check(near(place() - from, deg_to_rad(90) * k * 0.9, 0.05), "On is one screen less a tenth, got %.3f of %.3f" % [place() - from, deg_to_rad(90) * k])
	photo.navigate(-1); await frames(40)
	check(near(place(), from, 0.01), "And back again")
	photo.select_image(strips.size() - 1); wrap.jump(strips.size() - 1, 1.0); await loaded()
	var last: Dictionary = wrap._walk(-9, 9)[-1]
	check(last.at == strips.size() - 1 and near(rad_to_deg(last.to / k), 12.0, 0.2), "The book ends a little below the eyes, got %.2f" % rad_to_deg(last.to / k))
	check(not wrap.can_step(1) and wrap.can_step(-1), "At its end only the way back is left")
	from = place(); await frames(72, Vector2(0, -1))
	check(near(place(), from, 0.001), "It does not run past its end")
	await frames(20, Vector2(0, 1))
	check(place() < from - 0.02, "The other way moves at once")
	# Long pages are cut into parts; the ones on show meet without a seam and hold the right pixels.
	wrap.jump(1, 0.65); await loaded()
	check(wrap._page == 1 and near(wrap._part, 0.65, 0.0001), "A place inside a page is where it opens")
	var entry: Dictionary = wrap.pages.pages[strips[1].uri]
	for part in entry.parts.values():
		var row: int = part.image.get_height() / 2
		var color: Color = part.image.get_pixel(5, row)
		check(color.r8 + color.g8 * 256 == part.first + row and color.b8 == 20, "Part from %d shows its own rows" % part.from)
	# A changed width keeps the place.
	wrap.set_size(50); await frames(90); await loaded()
	check(wrap._page == 1 and near(wrap._part, 0.65, 0.0001), "Another width keeps the place")
	wrap.restore_defaults(); await loaded()

## Degrees from straight ahead to where a page of the strip begins or ends.
func edge(at: int, name: String) -> float:
	for cell in wrap._walk(-40.0, 40.0):
		if cell.at == at: return rad_to_deg(cell[name] / wrap._k())
	return INF

func step_to(direction: int) -> float:
	photo.navigate(direction); await frames(30); return place()

func paged_checks() -> void:
	await open(strips, STRIP)
	check(wrap.view().speed == 1.0 and not wrap.by_page(), "A strip slides at the usual speed until it is told otherwise")
	# The stick's speed.
	var ran := []
	for speed in [0.5, 1.0, 4.0]:
		wrap.set_speed(speed); wrap.jump(1, 0.1); await loaded()
		var from := place(); await frames(72, Vector2(0, -1)); ran.append(rad_to_deg((place() - from) / wrap._k())); await frames(72, Vector2.ZERO)
	check(near(ran[0] * 2.0, ran[1], 0.3) and near(ran[1] * 4.0, ran[2], 0.8) and ran[1] > 12.0 and ran[1] < 18.1, "Half and four times as fast, got %s" % [ran])
	wrap.set_speed(99); check(wrap.view().speed == 4.0, "Four times at most"); wrap.set_speed(NAN); check(wrap.view().speed == 4.0, "and a number")
	wrap.set_speed(1.0)
	# Page by page, all the way down and the same way back.
	wrap.set_paged(true); wrap.jump(0, 0.0); await loaded()
	check(wrap.by_page() and near(edge(0, "from"), -12.0, 0.2) and not wrap.can_step(-1) and wrap.can_step(1), "It begins at the first page's top")
	var stops := [place()]; var tops := [0]; var seen := [[0, edge(0, "from"), edge(0, "to")]]
	while wrap.can_step(1) and stops.size() < 40:
		stops.append(await step_to(1))
		for at in strips.size():
			if near(edge(at, "from"), -12.0, 0.2): tops.append(at)
		await loaded()
	check(tops == [0, 1, 2, 3, 4], "Every page is stopped at with its top in the same place, got %s" % [tops])
	check(stops.size() == 2 + 9 + 1 + 3 + 2, "and long ones are read screen by screen, got %d stops" % stops.size())
	check(range(1, stops.size()).all(func(index): return stops[index] - stops[index - 1] > 0.05 and stops[index] - stops[index - 1] <= wrap._window().y + wrap._lead() + 0.01), "Nothing is passed over: %s" % [stops])
	check(wrap.at_end() and wrap._page == 4 and photo.index == 4, "That is the book's end")
	check(near(edge(4, "to"), 60.0, 0.2) and not photo.navigate(1), "The last one ends at the window's edge, got %.1f" % edge(4, "to"))
	var back := [place()]
	while wrap.can_step(-1) and back.size() < 40: back.append(await step_to(-1)); await loaded()
	back.reverse()
	check(back.size() == stops.size() and range(back.size()).all(func(index): return near(back[index], stops[index], 0.01)), "The same stops on the way back: %s" % [back])
	wrap.jump(4, 0.0); await loaded(); check(not wrap.at_end() and wrap.can_step(1), "The last page's top is not its end")
	# Between two stops: on to the next one, or back to the one before.
	wrap.jump(1, 0.0); await loaded(); var top := place()
	wrap._move(0.4); await frames(2); check(near(await step_to(-1), top), "From the middle back to the top")
	# The stick: one push, one page. Held, one after another with time to see them.
	wrap.jump(2, 0.0); await loaded(); top = place()
	await frames(30, Vector2(0, -1)); check(near(edge(3, "from"), -12.0, 0.2), "A push down is the next page, got %.1f" % edge(3, "from"))
	await frames(10, Vector2.ZERO); await frames(30, Vector2(0, 1)); check(near(place(), top), "A push up the one before")
	await frames(10, Vector2.ZERO); wrap.jump(1, 0.0); await loaded(); top = place()
	await frames(20, Vector2(0.9, 0.1)); check(near(place(), top), "Sideways does nothing")
	await frames(10, Vector2.ZERO)
	var moved := []; var turns := 0
	for index in 150: # a little over two seconds
		var was: bool = wrap._glide.is_empty(); await frames(1, Vector2(0, -1))
		if was and not wrap._glide.is_empty(): turns += 1; moved.append(index)
	check(turns == 3 and moved[1] - moved[0] > 50, "Held for two seconds it moves on three times, got %s" % [moved])
	await frames(40, Vector2.ZERO)
	# A page whose length is not known yet: the place is put right once it is.
	wrap.jump(2, 0.0); await loaded()
	var shape: Vector2 = wrap._shapes[strips[2].uri]
	wrap.pages.clear(); wrap._shapes = {strips[2].uri: shape}; wrap._starts.clear()
	check(not wrap._known(1), "The page before is not known")
	photo.navigate(-1); await frames(30); await loaded(); await frames(4)
	check(wrap._page == 1 and near(edge(1, "to"), 60.0, 0.3), "Back to its last screen all the same, page %d ends at %.1f" % [wrap._page, edge(1, "to")])
	# A last page too short to come up to where pages begin.
	var short: Array[Dictionary] = [strips[0], strips[2], picture("end.png", Vector2i(320, 60), 4)]
	await open(short, STRIP, 1); wrap.jump(1, 0.0); await loaded()
	check(wrap.can_step(1), "There is more below"); await step_to(1)
	check(near(edge(2, "to"), 12.0, 0.3) and not wrap.can_step(1) and not photo.navigate(1), "It stops where the book does, got %.1f" % edge(2, "to"))
	wrap.restore_defaults(); await loaded()
	check(not wrap.by_page() and wrap.view().speed == 1.0, "The usual layout slides at the usual speed")
	await open(sheets, RING, 3); wrap.set_paged(true); wrap.set_speed(3.0)
	check(not wrap.by_page() and not wrap.view().has("speed"), "Nothing of it in the ring")

func ring_checks() -> void:
	for rtl in [false, true]:
		var name := "right to left" if rtl else "left to right"
		await open(sheets, RING, 3, rtl)
		var way := -1 if rtl else 1
		check(wrap._page == 3 and near(wrap._center_of(3), 0.0, 0.002), "%s: the page read is ahead" % name)
		var cells: Array = wrap._walk(wrap._window().x, wrap._window().y)
		var order := cells.map(func(cell): return cell.at)
		var sorted := order.duplicate(); sorted.sort()
		if rtl: sorted.reverse()
		check(order == sorted and order.size() > 2, "%s: pages follow each other, got %s" % [name, order])
		for index in range(1, cells.size()): check(near(cells[index].from - cells[index - 1].to, wrap._gap(), 0.0001), "%s: a narrow gap between pages" % name)
		var wide: Vector2 = wrap._extent(2); var usual: Vector2 = wrap._extent(3)
		check(near(wide.x / usual.x, 2.0, 0.02), "A double page takes its own width")
		photo.navigate(1); await frames(30)
		check(wrap._page == 4 and near(wrap._center_of(4), 0, 0.002), "%s: on is the next page" % name)
		await loaded()
		check(photo.index == 4, "%s: the page slid to is the one read, got %d" % [name, photo.index])
		# The stick: one push, one page; which side is on depends on the book.
		await frames(3, Vector2.ZERO); await frames(4, Vector2(-1.0 if rtl else 1.0, 0)); await frames(30, Vector2.ZERO)
		check(wrap._page == 5, "%s: one push of the stick turns one page, got %d" % [name, wrap._page])
		await frames(3, Vector2.ZERO); await frames(4, Vector2(1.0 if rtl else -1.0, 0)); await frames(30, Vector2.ZERO)
		check(wrap._page == 4, "%s: the other way back" % name)
		await loaded(); await frames(3)
		# Taps: beside where the reader looks turns, the middle opens the controls.
		for hand_input in ["trigger", "pinch"]:
			var from: int = wrap._page
			tap(hand_input, 30.0); await frames(30)
			check(wrap._page == from + way and not app.photo_menu.visible, "%s %s: right of ahead turns, got %d from %d" % [name, hand_input, wrap._page, from])
			tap(hand_input, -30.0); await frames(30)
			check(wrap._page == from and not app.photo_menu.visible, "%s %s: left of ahead turns back" % [name, hand_input])
			tap(hand_input, 2.0)
			check(app.photo_menu.visible and wrap._page == from, "%s %s: ahead opens the controls" % [name, hand_input])
			idle()
	# Head turned: what counts is where the reader looks now.
	await open(sheets, RING, 3)
	var home: Transform3D = app.xr_camera.global_transform
	app.xr_camera.global_transform = Transform3D(Basis(Vector3.UP, -deg_to_rad(60)), home.origin)
	tap("trigger", 62.0); check(app.photo_menu.visible, "The middle goes with the head"); idle()
	var seen: int = wrap._page_at(deg_to_rad(60) * wrap._k()).at
	await loaded(); await frames(100)
	check(photo.index == 3, "A glance does not count as reading, got %d" % photo.index)
	await frames(80)
	check(photo.index == seen and wrap._page == 3, "Two seconds do, and nothing slides: %d, expected %d" % [photo.index, seen])
	app.xr_camera.global_transform = home
	# First and last page can both be brought ahead, and nothing beyond them.
	await open(sheets, RING, 0)
	check(near(wrap._center_of(0), 0, 0.002) and wrap._walk(wrap._window().x, 0)[0].at == 0, "The first page is ahead, the rest is left empty")
	await frames(3, Vector2.ZERO); await frames(60, Vector2(-1, 0)); await frames(30, Vector2.ZERO)
	check(wrap._page == 0 and near(wrap._center_of(0), 0, 0.01), "Nothing before the first page")
	# Fit width: ordinary pages alike, double pages twice as wide.
	wrap.set_fit("width"); await loaded()
	check(near(wrap._extent(3).x, 0.7, 0.005) and near(wrap._extent(2).x, 1.4, 0.005), "Fit width gives cells of one and two")
	wrap.restore_defaults()

func tap(input: String, degrees: float) -> void:
	aim(degrees)
	if input == "trigger":
		app._on_controller_button("trigger_click", "right_hand"); app._on_controller_release("trigger_click", "right_hand"); return
	hold_hand(true); hold_hand(false)

func hold_hand(down: bool, hand: String = "right_hand", at := Vector3(0.1, 1.3, -0.4)) -> void:
	app._dispatch_hand_input({hand: {"source": "hand", "pressed": down, "down": down, "released": not down, "tracked": true, "position": at}})

func drag_checks() -> void:
	for layout in [STRIP, RING]:
		await open(strips if layout == STRIP else sheets, layout, 1 if layout == STRIP else 3)
		if layout == STRIP: wrap.jump(1, 0.5); await loaded()
		var name := "strip" if layout == STRIP else "ring"
		var k: float = wrap._k()
		for input in ["trigger", "pinch"]:
			var from := place()
			aim(10);
			if input == "trigger": app._on_controller_button("trigger_click", "right_hand")
			else: hold_hand(true)
			for step in 20: aim(10.0 - step); await frames()
			check(near(rad_to_deg((place() - from) / k), 19.0, 1.2), "%s %s: the page stays under the hand, got %.2f" % [name, input, rad_to_deg((place() - from) / k)])
			for step in 10: await frames()
			if input == "trigger": app._on_controller_release("trigger_click", "right_hand")
			else: hold_hand(false)
			from = place(); await frames(60)
			check(near(place(), from, 0.03) and not app.photo_menu.visible, "%s %s: held still and let go it stays, moved %.3f" % [name, input, place() - from])
			aim(-9); app._on_controller_button("trigger_click", "right_hand")
			for step in 20: aim(-9.0 + step); await frames()
			app._on_controller_release("trigger_click", "right_hand")
			from = place(); await frames(90)
			var ran := rad_to_deg(absf(place() - from) / k)
			check(ran > 0.5 and ran < 8.0, "%s: thrown, it runs on for a little only, got %.1f" % [name, ran])
		# The grip turns the window, not the pages in it.
		var at: float = place(); var zero: float = wrap.zero
		aim(0); app.controller_bindings.down.right_hand["grip_click"] = true
		check(app._begin_interface_move("right_hand", "grip_click") == "handled.comic_turn", "%s: the grip takes hold of the window" % name)
		for step in 10: aim(step); await frames()
		check(near(rad_to_deg(wrap.zero - zero), 9.0, 0.6) and near(place(), at, 0.0001), "%s: it follows the hand, got %.2f" % [name, rad_to_deg(wrap.zero - zero)])
		app.controller_bindings.down.right_hand.clear(); await frames(2)
		check(wrap.capture.is_empty(), "%s: until the grip is let go" % name)
		wrap.recenter()
		check(near(wrap.zero, 0.0, 0.001), "Recentring brings it ahead again")
		# The mouse wheel goes the way of the book.
		at = place(); wrap.wheel(1.0); await frames(40)
		check(place() > at, "%s: the wheel moves on" % name)
	# Two hands: larger, not slid.
	await open(sheets, RING, 3)
	var size: float = wrap.view().size
	aim(5); aim(-5, 0.0, "left_hand")
	var hands := func(span: float, pressed: bool, down: bool) -> Dictionary:
		var result := {}
		for hand in ["left_hand", "right_hand"]:
			result[hand] = {"source": "hand", "pressed": pressed, "down": down, "released": not down, "tracked": true, "position": Vector3(span * (0.5 if hand == "right_hand" else -0.5), 1.3, -0.4)}
		return result
	app._dispatch_hand_input(hands.call(0.2, true, true)); app._dispatch_hand_input(hands.call(0.26, false, true))
	check(near(wrap.view().size, size * 1.3, 0.1) and wrap.capture.is_empty(), "Two pinching hands change the size, got %.1f" % wrap.view().size)
	app._dispatch_hand_input(hands.call(0.26, false, false)); wrap.restore_defaults(); idle()

func button(target: int) -> Dictionary:
	for item in app.photo_menu._buttons:
		if item.target == target: return item
	return {}

## With a ray and the trigger, as anyone would.
func push(target: int) -> void:
	var menu: Node3D = app.photo_menu
	var item := button(target)
	check(not item.is_empty() and item.enabled, "Button %d is there" % target)
	if item.is_empty(): return
	var at: Vector2 = item.rect.get_center()
	var from: Vector3 = menu.global_transform * Vector3(at.x, at.y, 0.5)
	menu.update_pointer("right_hand", from, -menu.global_basis.z, true)
	menu.press_pointer("right_hand", from, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", from, -menu.global_basis.z, true)
	await frames(2)

func adjust_page() -> void:
	const Menu := preload("res://scripts/photo_menu.gd")
	if not app.photo_menu.visible: app._show_player_menu()
	await frames(2)
	if app.photo_menu._adjustment != "comic_wrap": await push(Menu.PHOTO_ADJUST)

func menu_checks() -> void:
	const Menu := preload("res://scripts/photo_menu.gd")
	var menu: Node3D = app.photo_menu
	photo.open_image(sheets[3].uri, sheets[3].title, sheets); photo.set_layout_mode(0)
	for index in 200:
		photo._process(FRAME); await create_timer(0.005).timeout
		if not photo.snapshot().loading and photo.panel.visible: break
	app._show_player_menu(); await frames(2)
	await push(Menu.PHOTO_LAYOUT)
	var seen := []
	for item in menu._buttons:
		if item.target >= Menu.PHOTO_LAYOUT_BASE and item.target < Menu.PHOTO_LAYOUT_BASE + 5 or item.target in [Menu.PHOTO_WRAP_LAYOUT + 5, Menu.PHOTO_WRAP_LAYOUT + 6]: seen.append(item)
	check(seen.size() == 7, "Seven layouts to choose from, got %d" % seen.size())
	for one in seen:
		for other in seen: check(is_same(one, other) or not one.rect.intersects(other.rect), "No two of them overlap")
	await push(Menu.PHOTO_WRAP_LAYOUT + 6)
	check(photo.gallery.mode == RING and wrap._page == 3 and wrap.strip() == false, "The ring opens at the page that was on show")
	await loaded(); await frames(2)
	var own: Vector2 = wrap.pages.pages[str(sheets[3].uri)].source
	check(menu._state.source_size == "%d × %d" % [own.x, own.y] and own.x > 0, "The bar says how large the page is, got %s of %s" % [menu._state.source_size, own])
	check(menu._layout_open and not button(Menu.PHOTO_WRAP_PRESET + 3).is_empty() and not button(Menu.PHOTO_MAGAZINE_ORDER + 1).is_empty(), "and offers its span and the way the book runs")
	await push(Menu.PHOTO_WRAP_PRESET + 2)
	check(near(wrap.span(), 270.0) and button(Menu.PHOTO_WRAP_PRESET + 2).base_color == menu.SELECTED, "A span at one touch, got %.1f" % wrap.span())
	await push(Menu.PHOTO_MAGAZINE_ORDER + 1)
	check(photo.magazine.right_to_left and photo.gallery.mode == RING and wrap._page == 3 and wrap._direction() == -1.0, "Right to left, the same page ahead")
	menu.refresh(); await frames(2)
	for target in [Menu.PHOTO_INSPECT, Menu.PHOTO_AUTOPLAY, Menu.PHOTO_DEPTH, Menu.PHOTO_PORTRAIT, Menu.MODE]:
		var item := button(target)
		if item.is_empty(): continue
		check(not item.enabled and item.get("hover_disabled", false) and menu._tips.get(target, "") == I18n.t(Menu.NOT_IN_WRAP), "Button %d rests and says why" % target)
	check(button(Menu.PHOTO_ADJUST).enabled, "The window can be adjusted")
	await adjust_page()
	check(menu._adjustment == "comic_wrap" and wrap.adjusting, "Its page opens and the edges with it")
	for row in [["wrap_after", 60.0, "to", 60.0], ["wrap_before", 80.0, "from", -80.0], ["wrap_size", 40.0, "size", 40.0], ["wrap_distance", 2.0, "distance", 2.0], ["wrap_gap", 0.03, "gap", 0.03]]:
		menu.adjustment_requested.emit(row[0], row[1]); menu.adjustment_committed.emit(); await frames(2)
		check(near(wrap.view()[row[2]], row[3], 0.011), "%s: %s, got %s" % [row[0], row[1], wrap.view()[row[2]]])
	check(menu._adjust_rows.size() == 6 and menu._adjust_rows.values().all(func(item): return item.button.enabled), "Six sliders to move")
	for item in menu._buttons:
		if item.target > 0: check(menu.panel_bounds().grow(0.002).encloses(item.rect), "Button %d is on the panel" % item.target)
	await push(Menu.PHOTO_WRAP_WIDTH); check(wrap.view().fit == "width", "Equally wide")
	await push(Menu.PHOTO_WRAP_DEFAULTS); check(near(wrap.span(), 180.0) and wrap.view().fit == "height", "Back to the usual window, got %.1f" % wrap.span())
	wrap.set_edge("to", 120); await push(Menu.PHOTO_WRAP_CANCEL)
	check(menu.visible and menu._adjustment.is_empty() and not wrap.adjusting and near(wrap.span(), 270.0), "Cancel: as it was when the page opened, got %.1f" % wrap.span())
	await adjust_page(); wrap.set_edge("to", 100); await push(Menu.PHOTO_WRAP_DONE)
	check(not wrap.adjusting and near(wrap.view().to, 100.0) and menu._adjustment.is_empty(), "Done keeps it")
	await push(Menu.PHOTO_LAYOUT); await push(Menu.PHOTO_WRAP_LAYOUT + 5)
	check(photo.gallery.mode == STRIP and wrap._page == 3 and button(Menu.PHOTO_MAGAZINE_ORDER).is_empty(), "From the ring to the strip, at the same page")
	check(button(Menu.PHOTO_WRAP_SCROLL).base_color == menu.SELECTED, "It slides")
	await push(Menu.PHOTO_WRAP_PAGED)
	check(wrap.by_page() and menu._layout_open and button(Menu.PHOTO_WRAP_PAGED).base_color == menu.SELECTED, "Page by page at one touch")
	await adjust_page()
	check(menu._adjust_rows.size() == 5, "Page by page there is no speed to set")
	await push(Menu.PHOTO_WRAP_SCROLL)
	check(not wrap.by_page() and menu._adjustment == "comic_wrap" and menu._adjust_rows.size() == 6, "Sliding has a speed")
	check(menu._adjust_rows.values().all(func(item): return item.key != "wrap_gap"), "The strip has no gap to set")
	menu.adjustment_requested.emit("wrap_speed", 2.0); menu.adjustment_committed.emit(); await frames(2)
	check(wrap.view().speed == 2.0 and menu._adjust_rows.values().any(func(item): return item.key == "wrap_speed" and item.label.text == "2.0×"), "Twice as fast")
	for item in menu._buttons:
		if item.target > 0: check(menu.panel_bounds().grow(0.002).encloses(item.rect), "Button %d is on the strip's panel" % item.target)
	await push(Menu.PHOTO_WRAP_CANCEL); check(wrap.view().speed == 1.0, "Cancel: the speed from before")
	menu.dismiss(); photo.magazine.right_to_left = false; wrap.restore_defaults(); photo.close_image()

func window_checks() -> void:
	await open(sheets, RING, 3)
	await adjust_page()
	wrap.set_edge("to", 400); check(near(wrap.span(), 350.0) and near(wrap.view().from, -90.0), "350 degrees at most, the other edge stays")
	wrap.set_edge("to", -89); check(near(wrap.span(), 30.0) and near(wrap.view().from, -90.0), "30 at least")
	await push(preload("res://scripts/photo_menu.gd").PHOTO_WRAP_CANCEL)
	check(near(wrap.view().from, -90) and near(wrap.view().to, 90), "Cancel puts it back")
	for preset in [90, 270, 350]:
		wrap.set_preset(preset); await loaded()
		var most := 0.0
		for piece in shown("picture"): most = maxf(most, maxf(absf(piece.from), absf(piece.to)))
		check(near(wrap.span(), preset) and rad_to_deg(most) <= preset * 0.5 + 0.01, "Preset %d: nothing in the gap" % preset)
	wrap.restore_defaults()
	# Dragging an edge with the panel open.
	await adjust_page()
	check(wrap.adjusting and wrap._handles.has("to") and wrap._handles.to.visible, "Adjusting shows the edges")
	aim(90); app._on_pointer_button("trigger_click", "right_hand")
	check(wrap.capture.get("kind", "") == "to", "An edge can be taken with the panel open, got %s" % wrap.capture)
	for step in 21: aim(90.0 + step); await frames()
	app._on_pointer_release("trigger_click", "right_hand")
	check(near(wrap.view().to, 110.0, 1.5) and near(wrap.view().from, -90.0, 0.01) and app.photo_menu.visible, "It follows the hand and the panel stays, got %.1f" % wrap.view().to)
	aim(20); app._on_pointer_button("trigger_click", "right_hand"); app._on_pointer_release("trigger_click", "right_hand")
	check(app.photo_menu.visible and wrap._page == 3, "While adjusting the pages neither turn nor slide")
	app.photo_menu.dismiss(); await frames(2)
	check(not wrap.adjusting and not wrap._handles.to.visible, "Closing the panel ends it")
	wrap.restore_defaults()
	await open(strips, STRIP, 0)
	wrap.set_preset(180); await loaded()
	check(near(wrap.span(), 180) and not wrap.handle_places().has("turn"), "Half a circle has no room to tilt")
	wrap.set_turn(40); check(near(wrap.zero, 0.0, 0.001), "Nor does it reach behind")
	wrap.set_preset(60); wrap.set_turn(80)
	check(rad_to_deg(wrap.zero) + wrap.view().to <= 90.01, "The lower edge stops straight down")
	wrap.restore_defaults()
	# The panels in front of the pages, everything else instead of them.
	app._show_player_menu(); await frames(2)
	var bounds: Rect2 = app.photo_menu.panel_bounds()
	for corner in 4:
		var at: Vector2 = bounds.position + bounds.size * Vector2(corner & 1, corner >> 1)
		check((app.photo_menu.global_transform * Vector3(at.x, at.y, 0)).distance_to(wrap.anchor.origin) < 1.5, "The picture bar is inside the strip")
	check(not wrap.covered and not shown("picture").is_empty(), "and the strip stays in view")
	app.photo_menu.dismiss(); app._show_recent_menu(); await frames(2)
	check(wrap.covered and shown("picture").is_empty(), "The library does not meet the strip")
	app.recent_menu.dismiss(); await frames(2)
	check(not wrap.covered and not shown("picture").is_empty(), "which is back afterwards")

func memory_checks() -> void:
	await open(strips, STRIP, 1)
	wrap.set_size(40); wrap.set_edge("to", 75)
	var settings := ConfigFile.new(); photo.save_layout_settings(settings)
	check(settings.get_value("photo_screen", "layout", 0) not in [STRIP, RING], "The strip does not become how every folder opens")
	var other: Node3D = load("res://scripts/comic_wrap.gd").new(); other.restore_settings(settings)
	check(near(other.views[STRIP].size, 40) and near(other.views[STRIP].to, 75) and near(other.views[RING].size, 47), "Each layout keeps its own window")
	settings.set_value("photo_screen", "wrap_strip", {"from": 40.0, "to": 900.0, "size": INF, "distance": "x"}); other.restore_settings(settings)
	check(near(other.views[STRIP].from, -30) and near(other.views[STRIP].to, 60) and near(other.views[STRIP].size, 32), "Nonsense in the file gives the usual window")
	check(other.views[STRIP].speed == 1.0 and other.views[STRIP].paged == false, "A file from before has the usual speed and slides")
	wrap.set_speed(2.5); wrap.set_paged(true); photo.save_layout_settings(settings); other.restore_settings(settings)
	check(near(other.views[STRIP].speed, 2.5) and other.views[STRIP].paged == true, "The speed and page by page are kept")
	settings.set_value("photo_screen", "wrap_strip", {"speed": "fast", "paged": 1}); other.restore_settings(settings)
	check(other.views[STRIP].speed == 1.0 and other.views[STRIP].paged == false, "but not nonsense")
	other.free(); wrap.restore_defaults()
	var at: int = wrap._page
	photo.set_layout_mode(0)
	for index in 200:
		photo._process(FRAME); await create_timer(0.005).timeout
		if not photo.snapshot().loading: break
	photo.finish_transition()
	check(photo.gallery.mode == 0 and photo.index == at and photo.panel.visible and not wrap.active() and shown("picture").is_empty(), "Back to one picture: the same one")
	photo.set_layout_mode(4)
	for index in 100: photo._process(FRAME); await create_timer(0.003).timeout
	photo.set_layout_mode(RING); await loaded()
	check(wrap._page == photo.magazine.first(at) if photo.magazine.has_method("first") else wrap.active(), "From facing pages to the ring")
	photo.close_image()
	check(not wrap.active() and photo.gallery.mode not in [STRIP, RING] and wrap.pages.pages.is_empty(), "Closing lets go of everything")

func layer_checks() -> void:
	var platform := Platform.new(); var layer := Layer.new(platform)
	await open(strips, STRIP, 0)
	var before := [photo.video_layer, photo.platform, photo.layer_enabled]
	photo.video_layer = layer; photo.platform = platform; photo.layer_enabled = true
	for layout in [STRIP, RING]:
		if layout == RING:
			wrap.end(); check(platform.images.is_empty(), "Leaving the strip frees its images, %d left" % platform.images.size())
			photo.video_layer = before[0]; photo.platform = before[1]
			await open(sheets, RING, 2)
			photo.video_layer = layer; photo.platform = platform; photo.layer_enabled = true
		var seen := {}
		for index in 600:
			await frames(); OS.delay_msec(1)
			for tile in wrap._tiles:
				if wrap._tiles[tile].get("image") is Image and not seen.has(tile): seen[tile] = [wrap._tiles[tile].image, wrap._starts.duplicate()]
			if wrap.on_layer and shown("picture").is_empty(): break
		check(wrap.on_layer and photo.layer_shown and shown("picture").is_empty() and not shown("hole").is_empty(), "%d: the layers take the whole window" % layout)
		var wrong := 0; var looked := 0
		for tile in seen:
			var image: Image = seen[tile][0]; var starts: Dictionary = seen[tile][1]
			for at in range(100, Arc.TILE, 211):
				var content: int = tile * Arc.STEP - Arc.MARGIN + at
				for page in starts:
					var length: int = wrap._length(page)
					if content < starts[page] or content >= starts[page] + length: continue
					var color: Color = image.get_pixel(at, image.get_height() / 2)
					looked += 1
					var source: float = (content - starts[page] + 0.5) * wrap._shape(page).y / length if layout == STRIP else (content - starts[page] + 0.5) * wrap._shape(page).x / length
					if color.b8 / 20 != page or absf(color.r8 + color.g8 * 256 - source) > 1.6: wrong += 1
		check(wrong == 0 and looked > 10, "%d: every pixel of the tiles is where it is looked for: %d of %d wrong" % [layout, wrong, looked])
		check(layer.shown.size() >= 1 and layer.shown.size() <= 6, "%d: on at most six layers" % layout)
		check(platform.images.size() <= 6, "%d: and no more images than that" % layout)
		await frames(60, Vector2(1, -1))
		check(wrap.on_layer, "%d: sliding stays on them" % layout)
	wrap.end()
	photo.video_layer = before[0]; photo.platform = before[1]; photo.layer_enabled = before[2]
	photo.close_image()
	check(platform.images.is_empty(), "Leaving frees the images, %d left" % platform.images.size())

## A page with bubbles: [[number, Rect2i], ...]
func talk(name: String, size: Vector2i, bubbles: Array) -> Dictionary:
	var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8); image.fill(Color8(140, 140, 140))
	for one in bubbles: image.fill_rect(one[1], Color8(20 + one[0] * 12, 0, 220))
	var path := ProjectSettings.globalize_path(folder.path_join(name)); image.save_png(path)
	return {"uri": "file://" + path, "title": name, "kind": "image"}

func heard(done: Callable, limit := 6000, sticks: Variant = null) -> bool:
	var deadline := Time.get_ticks_msec() + limit
	while Time.get_ticks_msec() < deadline:
		await frames(1, sticks); await process_frame
		photo.comic.tick([app.rays.get("right_hand"), app.rays.get("left_hand")], true, "Xiaoyu", 1.0, true)
		if done.call(): return true
		OS.delay_msec(4)
	return false

func number(one: Dictionary) -> int: return str(one.block.text).to_int()

## Degrees and height of a bubble on show, as aim() takes them.
func aim_at(id: int) -> void:
	for cell in wrap._walk(wrap._window().x, wrap._window().y):
		for one in photo.comic.sections.live:
			if one.at != cell.at or number(one) != id: continue
			var on: Vector2 = one.balloon.get_center(); var size: float = cell.to - cell.from
			aim(rad_to_deg((cell.from + size * (on.y if wrap.strip() else on.x)) / wrap._k()), on.x - 0.5 if wrap.strip() else (0.5 - on.y) * cell.tall)
			return
	check(false, "Bubble %d is there to be pointed at" % id)

## Every text on show has its patch, exactly over its bubble.
func patches() -> int:
	var notes: RefCounted = photo.comic.sections.notes; var right := 0
	for one in photo.comic.sections.live:
		if not notes._meshes.has(one.at) or not notes._drawn.has(one.key): continue
		var points: PackedVector3Array = notes._meshes[one.at].node.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var corners := [one.rect.position, one.rect.end].filter(func(corner): return Array(points).any(func(point): return Vector2(point.x, point.y).distance_to(corner) < 0.0001))
		if corners.size() == 2: right += 1
	return right

const TALL := [1400, 5200, 900, 3000]
# 2 lies half on one picture and half on the next, 3 on a cut, 4 whole in two sections.
var drawn := [[[1, Rect2i(100, 200, 300, 150)], [2, Rect2i(300, 1300, 400, 100)]],
		[[2, Rect2i(300, 0, 400, 100)], [3, Rect2i(200, 1270, 320, 160)], [4, Rect2i(400, 2000, 360, 180)], [5, Rect2i(80, 3900, 400, 200)]], [[6, Rect2i(300, 400, 240, 120)]], [[7, Rect2i(300, 1500, 240, 120)]]]
var own_platform: Object

func settled() -> bool:
	var sections: RefCounted = photo.comic.sections
	return sections != null and sections._begun and not sections._more and sections._waiting.is_empty() and sections._thread == null and not wrap.pages.pages.is_empty()

func there_at(page: int, part: float) -> void:
	wrap.jump(page, part)
	if photo.comic.sections: photo.comic.sections._more = true; photo.comic.sections._look_at = 0
	await heard(settled)

func listen(book: Array, layout: int, at := 0, rtl := false) -> Words:
	await open(book, layout, at, rtl)
	own_platform = photo.platform
	var platform := Words.new(); photo.platform = platform
	photo.comic.translation._next_at = 1 << 50 # nothing leaves this computer
	return platform

func deaf() -> void:
	photo.comic.end_batch(); photo.comic.translation._next_at = 0
	photo.platform = own_platform; photo.close_image()

func strip_book() -> Array[Dictionary]:
	var book: Array[Dictionary] = []
	for index in TALL.size(): book.append(talk("t%d.png" % index, Vector2i(800, TALL[index]), drawn[index]))
	return book

func words_checks() -> void:
	var comic: RefCounted = photo.comic; var tall := TALL
	var platform := await listen(strip_book(), STRIP, 1)
	check(comic.available(), "A strip can be read out")
	comic.epoch = 0 # as with the first picture since the start
	comic.set_enabled(true); check(comic.enabled, "Reading aloud goes on")
	wrap.jump(1, 0.0)
	check(await heard(settled), "The strip's sections are read, state %s" % comic.state)
	var sections: RefCounted = comic.sections
	check(platform.most == 1, "One after another, %d at once" % platform.most)
	check(platform.asked.all(func(one): return one[1].x <= 1600 and one[1].y <= 1600 and one[1].x >= 700), "Each as large as it may be: %s" % [platform.asked])
	for place_ in [0.3, 0.55, 0.8]: await there_at(1, place_)
	var seen := {}
	for one in sections.live: seen[number(one)] = seen.get(number(one), 0) + 1
	check(seen.get(1, 0) == 1 and seen.get(2, 0) == 1 and seen.get(3, 0) == 1 and seen.get(4, 0) == 1 and seen.get(5, 0) == 1, "Every bubble once: %s" % seen)
	check(sections.live.all(func(one): return not "切" in one.block.text), "and whole: %s" % [sections.live.map(func(one): return one.block.text)])
	var starts := [0, 1400, 6600, 7500]
	for one in sections.live:
		var id := number(one); var want := Rect2i()
		for page in drawn.size():
			for bubble in drawn[page]:
				var there := Rect2i(bubble[1].position + Vector2i(0, starts[page]), bubble[1].size)
				if bubble[0] == id: want = there if not want.has_area() else want.merge(there)
		var got := Rect2(one.rect.position.x * 800, starts[one.at] + one.rect.position.y * tall[one.at], one.rect.size.x * 800, one.rect.size.y * tall[one.at])
		check(got.position.distance_to(want.position) < 12 and got.end.distance_to(want.end) < 12, "Bubble %d lies at %s, got %s" % [id, want, got])
	# Rest first, then the dwell. Sliding under a resting hand reads nothing.
	await there_at(1, 0.42); await heard(func(): return wrap.resting())
	platform.reads.clear(); aim_at(4)
	var slid := Time.get_ticks_msec()
	await heard(func(): return Time.get_ticks_msec() - slid > 900, 2000, Vector2(0, -0.35))
	check(platform.reads.is_empty() and not wrap.resting(), "Nothing is read while the strip slides")
	await heard(func(): return wrap.resting(), 3000, Vector2.ZERO); aim_at(4)
	var rested := Time.get_ticks_msec()
	check(await heard(func(): return not platform.reads.is_empty(), 2500), "At rest the bubble pointed at is read")
	check(Time.get_ticks_msec() - rested >= 590, "after the whole of the dwell, got %d ms" % (Time.get_ticks_msec() - rested))
	check(sections.notes._frame.visible and sections.notes._frame_key == "%d:%d" % platform.reads[0], "It is framed")
	await heard(func(): return false, 900)
	check(platform.reads.size() == 1, "and once only")
	# A nudge with the ray still on it: it is not begun again.
	wrap._slide_by(0.02); await heard(func(): return wrap.resting(), 2000); aim_at(4); await heard(func(): return false, 900)
	check(platform.reads.size() == 1, "A nudge does not read it again, %d" % platform.reads.size())
	check(not platform.queued.is_empty(), "Bubbles near the eyes are prepared")
	app.rays.clear(); deaf()

## Translations: a patch over every bubble, that moves without being made again.
func patch_checks() -> void:
	var comic: RefCounted = photo.comic; var translation: RefCounted = comic.translation
	var platform := await listen(strip_book(), STRIP, 1)
	comic.set_enabled(true); await there_at(1, 0.42)
	var sections: RefCounted = comic.sections
	translation.target = "en"; translation.source = "auto"; translation.enabled = true; comic.refresh_mode()
	await heard(func(): return not translation.entries.is_empty(), 2000)
	for entry in translation.entries: translation.cache[entry.key] = {"text": "Line number %s, over the sea" % entry.text}
	translation._overlay_dirty = true
	var notes: RefCounted = sections.notes
	check(await heard(func(): return patches() == sections.live.size() and sections.live.size() > 2, 3000), "A patch over each of %d bubbles, %d are right" % [sections.live.size(), patches()])
	await heard(func(): return not platform.rows.is_empty(), 1000)
	check(platform.rows.size() == sections.live.size(), "The voice has the same words: %d" % platform.rows.size())
	var node: MeshInstance3D = notes._meshes[1].node; var mesh := node.mesh; var there: Vector2 = node.material_override.get_shader_parameter("page")
	await frames(20, Vector2(0, -0.5))
	check(node.mesh == mesh and there != node.material_override.get_shader_parameter("page"), "Sliding only moves them")
	var skirt: MeshInstance3D = notes._meshes[1].skirt
	check(not skirt.visible, "Without the sharp layer nothing lies under them")
	wrap.on_layer = true; notes.draw(wrap._walk(wrap._window().x, wrap._window().y), wrap._window())
	check(skirt.visible and skirt.material_override.render_priority == -127 and skirt.mesh.get_aabb().encloses(mesh.get_aabb()), "With it, a rim the edges are mixed with")
	wrap.on_layer = false
	var drawn_at: int = notes._drawn_at; var word: Dictionary = translation.entries[0]
	translation.cache[word.key] = {"text": "Another word"}; translation._overlay_dirty = true
	await frames(30, Vector2(0, -0.5)); check(notes._drawn_at == drawn_at, "New words wait while the pages slide")
	check(await heard(func(): return notes._drawn_at != drawn_at, 3000), "and are drawn at rest")
	drawn_at = notes._drawn_at; translation._overlay_dirty = true
	await heard(func(): return false, 400); check(notes._drawn_at == drawn_at, "The same words are not drawn again")
	check(node.material_override.get_shader_parameter("window") == wrap._window(), "They end where the pages do")
	var cell: Dictionary = wrap._walk(-0.01, 0.01).filter(func(one): return one.at == 1)[0]
	check(node.visible and node.material_override.get_shader_parameter("page") == Vector2(cell.from, cell.to), "and lie on their page")
	wrap.over_scene = true; wrap.tick(FRAME)
	check(node.material_override.render_priority == -12 and wrap._walls.picture.filter(func(wall): return wall.visible).all(func(wall): return wall.material_override.render_priority == -13), "In a scene they come between the pages and their depth")
	wrap.over_scene = false; wrap.tick(FRAME)
	wrap.covered = true; app.photo_menu.dismiss(); wrap.tick(FRAME); check(not node.visible, "Gone with the pages behind a large menu"); wrap.covered = false
	# Without the voice, pointing shows what was there.
	await heard(func(): return wrap.resting(), 2000, Vector2.ZERO)
	comic.set_enabled(false); check(comic.active(), "Translating goes on by itself")
	await there_at(1, 0.4); await heard(func(): return wrap.resting(), 2000); aim_at(4); platform.reads.clear()
	await heard(func(): return not notes.hovered.is_empty(), 2000); wrap.tick(FRAME)
	check(notes.hovered.size() == 1 and patches() == sections.live.size() - 1, "The bubble pointed at shows its original")
	await heard(func(): return false, 800); check(platform.reads.is_empty(), "and is not read")
	app.rays.clear(); await heard(func(): return notes.hovered.is_empty(), 1000); wrap.tick(FRAME)
	check(patches() == sections.live.size(), "It comes back after that")
	photo.platform = own_platform; translation.enabled = false; comic.refresh_mode()
	check(notes._meshes.is_empty() and sections.known.is_empty(), "Off: all of it goes")
	deaf()

## The ring reads its own pages, nothing of it stays in another layout, and a long book lets go of what is far away.
func voices_checks() -> void:
	var comic: RefCounted = photo.comic; var translation: RefCounted = comic.translation
	var sheets_: Array[Dictionary] = []
	for index in 5: sheets_.append(talk("r%d.png" % index, Vector2i(760, 1080), [[index + 1, Rect2i(60 + index * 60, 100 + index * 90, 240, 120)]]))
	var platform := await listen(sheets_, RING, 2, true)
	comic.set_enabled(true); await heard(settled)
	var sections: RefCounted = comic.sections; var notes: RefCounted = sections.notes
	check(sections.live.size() >= 4 and sections.live.all(func(one): return number(one) == one.at + 1), "A ring's pages, each its own bubble: %s" % [sections.live.map(func(one): return [one.at, number(one)])])
	check(platform.asked.size() == sections.known.size(), "one section each")
	for id in [3, 4, 2]:
		platform.reads.clear(); aim_at(id)
		await heard(func(): return not platform.reads.is_empty(), 2500)
		check(platform.reads.size() == 1 and platform.reads[0][1] == id, "Pointing reads bubble %d of a ring from right to left, got %s" % [id, platform.reads])
	app.rays.clear()
	var last: RefCounted = translation.overlay
	photo.platform = own_platform; photo.set_layout_mode(0); comic.tick([], true, "Xiaoyu", 1.0, true)
	check(last == sections.notes and translation.overlay == comic._flat_overlay and sections.known.is_empty() and notes.viewport == null, "The single picture reads in its own way again")
	deaf()
	var long: Array[Dictionary] = []
	for index in 3: long.append(talk("l%d.png" % index, Vector2i(300, 9000), []))
	platform = await listen(long, STRIP)
	platform.blind = true; comic.set_enabled(true)
	for page in 3:
		for part in [0.0, 0.2, 0.4, 0.6, 0.8]:
			if platform.forgotten.size() > 3: break
			wrap.jump(page, part)
			await heard(func(): sections._look_at = 0; comic.poll_at = 0; return false, 150)
			await heard(func(): sections._look_at = 0; comic.poll_at = 0; return settled())
	check(sections.known.size() <= 32 and (platform.asked.size() <= 32 or platform.forgotten.size() > 0), "At most 32 sections, %d of %d kept, %d let go" % [sections.known.size(), platform.asked.size(), platform.forgotten.size()])
	deaf()

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	for index in 5: strips.append(picture("s%d.png" % index, Vector2i(320, [900, 5200, 700, 1500, 900][index]), index))
	for index in 9: sheets.append(picture("p%d.png" % index, Vector2i(800 if index == 2 else 400, 600), index))
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "wireframe")
	config.set_value("ui", "layout", "modern" if OS.get_cmdline_user_args().has("modern") else "classic")
	app = Harness.new()
	app.settings_path = folder.path_join("settings.cfg")
	check(config.save(app.settings_path) == OK, "Isolate the scene")
	root.add_child(app)
	photo = app.photo; wrap = photo.wrap
	app.set_process(false); photo.set_process(false); photo.gallery.set_process(false); photo.history_enabled = false
	app.display.preview = false; app.photo_active = true; app.player_menu = app.photo_menu; app._background_app_paused = false
	app.photo_magazine_controls.set_process(false)
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, Vector3(0.2, 1.5, 0.3))
	var parts := {"strip": strip_checks, "paged": paged_checks, "ring": ring_checks, "drag": drag_checks, "window": window_checks, "menu": menu_checks, "memory": memory_checks, "layer": layer_checks, "words": words_checks, "patch": patch_checks, "voices": voices_checks}
	var chosen := Array(OS.get_cmdline_user_args())
	for name in parts:
		if chosen.any(func(part): return parts.has(part)) and name not in chosen: continue
		var before := failures.size()
		await parts[name].call()
		print("  %s: %d new failures" % [name, failures.size() - before])
	app.queue_free(); await process_frame
	for failure in failures: printerr("FAIL ", failure)
	print("Comic strip and wrap-around: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
