extends SceneTree
## "Web and video display" (layer_route.gd): Compatible takes pages, sign-in pages and films off the
## compositor's layers at once, for a headset that shows them black (VBMYDGBM, 6MUAQACJ), and Standard
## brings them back. Also the exported log's look at the picture those layers were given.
const Route := preload("res://scripts/layer_route.gd")
const Page := preload("res://scripts/web_browser_page.gd")
const Layer := preload("res://scripts/web_browser_layer.gd")
const Look := preload("res://scripts/layer_picture_look.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const Menu := preload("res://scripts/player_menu.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	func close_mpv_video(_id: int) -> void: pass
	func enhance_frame_texture() -> bool: return true
	func set_layer_picture_quality() -> void: pass

class Headset extends RefCounted:
	var space_pro := true
	func is_space_pro() -> bool: return space_pro

class Layers extends "res://scripts/video_layer.gd":
	func update_session() -> void: pass
	func supports(_geometry: int, _curved: bool) -> bool: return true
	func capacity() -> int: return 6

class Film extends "res://scripts/mpv_video_display.gd":
	var opens: Array = []
	func open_local(uri: String, _title: String, start_ms: int = 0, _restore_mode: bool = true,
			_alpha: bool = false, _basename: String = "", _metadata: Dictionary = {}) -> bool:
		opens.append({"uri": uri, "position": start_ms, "layer": _layer_wanted() and not _eye_buffer_only})
		_layer_session = opens[-1].layer
		_eye_buffer_only = false
		media.begin(media.session_id + 1)
		return true

class Trail extends RefCounted:
	var lines: Array[String] = []
	func crash_trail(stage: String, detail: String) -> void: lines.append(stage + " " + detail)

class Source extends RefCounted:
	var answer := "ready"
	var level := 0
	var asked := 0
	var cancelled := 0
	func ask() -> int:
		if answer == "refused": return 0
		asked += 1
		return asked
	func state(_request: int) -> String: return answer
	func take(_request: int) -> PackedByteArray:
		var pixels := PackedByteArray(); pixels.resize(Look.SIZE * Look.SIZE * 4); pixels.fill(level)
		return pixels
	func cancel(_request: int) -> void: cancelled += 1

func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok: failures.append(text)

func _initialize() -> void: _run.call_deferred()

func _settle(film: Film) -> void:
	film.media.frame_counter = 1
	film._waiting_first = false
	film._update_layer()

func _run() -> void:
	var trail := Trail.new()
	Log.trail_sink = trail
	_choice()
	_films(trail)
	_looks(trail)
	Log.trail_sink = null
	print("Layer route: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	quit(1 if failures.size() else 0)

func _choice() -> void:
	var settings := ConfigFile.new()
	var headset := Headset.new()
	check(Route.load_choice(settings, headset) == Route.LAYERS, "Nobody is moved off the layers without asking")
	for junk in ["1", null, 7, [], true]:
		settings.set_value("video", Route.KEY, junk)
		check(Route.load_choice(settings, headset) == Route.LAYERS, "A damaged setting is the standard way: %s" % str(junk))
	settings.set_value("video", Route.KEY, 1)
	check(Route.load_choice(settings, headset) == Route.EYE_BUFFER, "The choice is kept")
	headset.space_pro = false
	check(not Route.offered(headset) and Route.load_choice(settings, headset) == Route.LAYERS, "Saved on another headset before, it counts for nothing")
	check(not Route.offered(RefCounted.new()) and Route.load_choice(settings, null) == Route.LAYERS, "nor where the headset is not known")
	check(int(settings.get_value("video", Route.KEY)) == 1, "What was saved is left alone")
	check(not Page.needed(), "Pages use a layer where there is one")
	Route.apply(Route.EYE_BUFFER)
	check(Page.needed(), "Compatible keeps pages off the Surface layers")
	check(not preload("res://scripts/web_browser_layer.gd").new().create(1, Vector2i(64, 64)), "and no layer is made for one")
	# A page and the sign-in page keep a layer of their own, with the menus' kind of swapchain.
	for window in [1, 2, 3, 4, 5]: check(Layer.copy_wanted(window, true, false, false), "Page %d is copied to an ordinary layer" % window)
	for window in [0, 6, 7, 8, 9]: check(not Layer.copy_wanted(window, true, false, false), "A mirror or the PC desktop is not: %d" % window)
	check(not Layer.copy_wanted(1, false, false, false), "Standard copies nothing")
	check(not Layer.copy_wanted(1, true, true, false) and not Layer.copy_wanted(1, true, false, true), "Refused, or without layers at all: the eye buffers")
	check(not Layer.copies(1) and Page.needed(5) and Page.needed(8), "Without a running session nothing is promised")
	var made := Layer.new()
	check(made.stale(), "A page on its Surface layer is made again when Compatible is chosen")
	made.copied = true
	check(not made.stale(), "and a copied one stays")
	Route.apply(Route.LAYERS)
	check(made.stale() and not Page.needed(), "Standard gives them their layer back")
	check(not Page.on_screen(Time.get_ticks_msec()), "No page is drawn in the eye buffers")
	Page._shown_ms = Time.get_ticks_msec()
	check(Page.on_screen(Page._shown_ms + 400) and not Page.on_screen(Page._shown_ms + 600), "One that is keeps their resolution up, until it is gone")
	Page._shown_ms = -Page.SHOWN_FOR_MS

func _films(trail: Trail) -> void:
	var layers := Layers.new(null)
	check(not layers.offered() and not layers.available(), "No layers before the session is bound")
	layers.bound = true; layers._flip = true
	var film := Film.new()
	root.add_child(film); film.set_process(false)
	film.platform = Host.new(); film.video_layer = layers
	film.local_uri = "file:///black.mp4"; film.display_name = "black"
	film.geometry = 0
	film.media.begin(1)
	film._layer_session = true; film._layer_generation = layers.generation
	_settle(film)
	check(film.opens.is_empty(), "A film on the layer stays there")
	film.media.last_pair = {"pts_us": 42500000}
	film.set_layer_route(Route.EYE_BUFFER)
	check(layers.offered() and not layers.available(), "The runtime still has the layers, nothing uses them")
	check(trail.lines.has("layer.route eye_buffer"), "The log names the choice")
	_settle(film)
	check(film.opens.size() == 1 and not film.opens[0].layer and film.opens[0].position == 42500, "The film goes on in the eye buffers where it was")
	for frame in 5: _settle(film)
	check(film.opens.size() == 1, "and is left there")
	check(film.layer_block_reason() == "setting", "The log says the setting keeps it there")
	film.picture_quality = true
	check(film.picture_quality_supported(), "Picture quality is drawn in the eye buffers instead")
	check(film.picture_interpolation_blocker() == "compatible" and film.picture_anime4k_blocker() == "compatible", "What needs the layer says why it is off")
	check(Menu.PICTURE_INTERPOLATION_BLOCKERS.has("compatible") and Menu.PICTURE_ANIME4K_BLOCKERS.has("compatible"), "and the menu has words for it")
	film.picture_quality = false
	film.media.last_pair = {"pts_us": 50000000}
	film.set_layer_route(Route.LAYERS)
	_settle(film)
	check(film.opens.size() == 2 and film.opens[1].layer and film.opens[1].position == 50000, "Standard takes it back to the layer")

	# Opened while Compatible was on: it has never been on the layer.
	film.set_layer_route(Route.EYE_BUFFER)
	film.opens.clear(); film._layer_session = false; film._layer_return_uri = ""
	film.media.begin(film.media.session_id + 1)
	_settle(film)
	check(film.opens.is_empty(), "A film opened in the eye buffers needs no second opening")
	film.set_layer_route(Route.LAYERS)
	_settle(film)
	check(film.opens.size() == 1 and film.opens[0].layer, "It moves to the layer when Standard is chosen")
	# Software decoding cannot use the decoder's surface whatever the choice.
	film._layer_session = false; film._layer_blocked_uri = film.local_uri; film._layer_return_uri = ""
	film.set_layer_route(Route.EYE_BUFFER); film.set_layer_route(Route.LAYERS)
	check(film._layer_return_uri.is_empty(), "A film that cannot use the layer is not sent to it")
	film.queue_free()

func _run_look(look: Look, source: Source, from: int, to: int, key: Variant = 1, shown := true) -> void:
	for now in range(from, to, 100): look.tick(now, key, shown, source)

func _looks(trail: Trail) -> void:
	var source := Source.new()
	var look := Look.new("page")
	trail.lines.clear()
	_run_look(look, source, 0, 2900)
	check(source.asked == 0, "The first seconds are left alone")
	_run_look(look, source, 2900, 14000)
	check(source.asked == 1 and trail.lines == ["layer.picture page at=3s ready mean=0 max=0 black"], "A black picture is written down: %s" % str(trail.lines))
	source.level = 180
	_run_look(look, source, 14000, 90000)
	check(source.asked == 2 and trail.lines.size() == 2 and trail.lines[1].ends_with("mean=180 max=180 picture"), "Looked at again, a picture ends it: %s" % str(trail.lines))
	_run_look(look, source, 90000, 94000, 2)
	check(source.asked == 3, "Another page starts over")
	# Only time on show counts, and a sleep is not that.
	trail.lines.clear()
	look = Look.new("film"); source = Source.new()
	_run_look(look, source, 0, 60000, 1, false)
	look.tick(60000, 1, true, source); look.tick(600000, 1, true, source)
	check(source.asked == 0, "Hidden and sleeping time is not time on show")
	# No answer, a refused copy, and a Surface that goes away meanwhile.
	source.answer = "pending"
	_run_look(look, source, 600100, 606000)
	check(trail.lines.size() == 1 and trail.lines[0].ends_with("timeout") and source.cancelled == 1, "A copy that never comes is given up")
	source.answer = "failed:pixel_copy_3"
	_run_look(look, source, 606000, 620000)
	check(trail.lines.size() == 2 and trail.lines[1].ends_with("failed:pixel_copy_3"), "The system's refusal is kept: %s" % str(trail.lines))
	look = Look.new("film"); source = Source.new(); source.answer = "pending"
	_run_look(look, source, 0, 3200)
	look.tick(3300, 2, true, source)
	check(source.cancelled == 1, "A new film gives up the look at the last one")
	look = Look.new("film"); source = Source.new(); source.answer = "refused"
	_run_look(look, source, 0, 100000)
	check(trail.lines.filter(func(line: String) -> bool: return line.ends_with("not_asked")).size() == Look.AT_MS.size(), "Never more looks than planned")
	var pixels := PackedByteArray([10, 20, 30, 255, 0, 0, 0, 255])
	check(Look.brightness(pixels) == Vector2i(10, 30), "Alpha is not light")
