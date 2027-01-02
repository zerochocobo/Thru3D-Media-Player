extends "res://scripts/player_menu.gd"
## Photo controls share the existing ray-menu surface, glyphs and projection picker, with no
## video timeline. Background audio belongs to the application, independent of the image queue.
const PHOTO_COMIC := 986060

func _supports_native_passthrough() -> bool:
	return false

func _reuse_mode_title() -> String: return Photo.LastMode.TITLE
func _reuse_mode_hint() -> String: return Photo.LastMode.HINT

const PHOTO_COMIC_VOICE := 986061
const PHOTO_COMIC_PREVIEW := 986062
const PHOTO_COMIC_MANAGE := 986064
const PHOTO_TRANSLATION := 986065
const PHOTO_TRANSLATION_RETRY := 986066
const ComicSettings := preload("res://scripts/comic_reading_settings.gd")
const PHOTO_PREVIOUS := 400
const PHOTO_AUTOPLAY := 438
signal online_image_requested(item: Dictionary, spherical: bool)
const PHOTO_ONLINE := 985002
const PHOTO_SAVE := 985003
const OnlinePanorama := preload("res://scripts/online_panorama_panel.gd")
var online := OnlinePanorama.new(self)

func _process(delta: float) -> void:
	super._process(delta)
	online.tick(delta)

func _draw() -> void:
	if _confirm_detail and not _same_splat_photo(_state): _confirm_detail = false
	if _adjustment == "bar_transparency": super._draw(); return
	if online.opened:
		_clear_layout(); online.draw(); _finish_surface_layout(); return
	super._draw()

## Photos have no subtitle panel; its per-draw "no video" reset would close this panel's own dropdowns.
func _set_subtitle_detail(group: String) -> void:
	if group.is_empty() and _subtitle_detail.is_empty(): return
	super._set_subtitle_detail(group)

func dismiss() -> void:
	_confirm_detail = false
	online.hide()
	super.dismiss()

func _exit_tree() -> void:
	online.shutdown()

func has_pointer_capture() -> bool:
	return not online.hand.is_empty() or super.has_pointer_capture()

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if online.press(hand,origin,direction,tracked): return true
	return super.press_pointer(hand,origin,direction,tracked)

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	super.update_pointer(hand,origin,direction,tracked)
	online.move(hand,origin,direction,tracked)

func release_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if online.release(hand,origin,direction,tracked): return
	super.release_pointer(hand,origin,direction,tracked)

func cancel_pointer(hand: String) -> void:
	if online.hand==hand: online.cancel()
	super.cancel_pointer(hand)

func _supports_half_layouts() -> bool:
	return false

const PHOTO_NEXT := 401
const PHOTO_ANIMATION := 433
const PHOTO_CACHE_ONE := 435
const PHOTO_CACHE_TWO := 436
const PHOTO_GROUND_VERTICAL_ON := 437
const PHOTO_GROUND_VERTICAL_OFF := 439
const PHOTO_ROTATION_RESET := 986079
const PHOTO_TAP_TURNS := 986082
const PHOTO_DEPTH_MODE_BASE := 442 # + index in DEPTH_MODES
const DEPTH_MODES := [
	["progressive", "Fast, then fine", "Shows 3D right away, then switches to finer depth after a moment. The image shifts slightly when it switches."],
	["quality", "Best quality", "Finest depth and edges. Each new image takes longer."],
	["fast", "Fastest", "3D almost instantly. Edges are softer."],
	["smart", "Smart", "Uses fine depth by default. Switches to fast 3D while browsing quickly and refines the image when you stop."],
]
const PHOTO_FILL_BASE := 446 # + index in FILL_MODES
const PHOTO_STEADY_ON := 466
const PHOTO_STEADY_OFF := 467
const FILL_MODES := [
	["fill", "Layered fill", "Fills the background behind moving edges"],
	["stretch", "Stretch edges", "Stretches edges, like spatial photos"],
]
const PHOTO_INSPECT := 402
const PHOTO_RESET := 403
const PHOTO_MINUS := 404
const PHOTO_PLUS := 405
const PHOTO_GALLERY := 406
const PHOTO_DEPTH := 407
const PHOTO_STRENGTH := 408
const PHOTO_CURVE := 409
const PHOTO_PAGE_BACK := 410
const PHOTO_PAGE_NEXT := 411
const PHOTO_BACKGROUND := 412
const PHOTO_ADJUST := 413
const PHOTO_ADJUST_BACK := 414
const PHOTO_LAYOUT := 415
const PHOTO_RETURN := 416
const PHOTO_SHUFFLE := 417
const PHOTO_PORTRAIT := 418
const PHOTO_SPLAT := 986099
const PHOTO_SPLAT_DETAIL := 986100
const PHOTO_SPLAT_CONFIRM := 986101
const PHOTO_SPLAT_CANCEL := 986102
var _confirm_detail := false
var _confirm_photo := []
const PHOTO_SPATIAL := 419
const PHOTO_AUDIO := 430
const PHOTO_STATIC := 432
const PHOTO_LAYOUT_BASE := 470
const PHOTO_MAGAZINE_ORDER := 986050
const PHOTO_COLOR := 986070
const PHOTO_GRADE_PRESET := 986071
const PHOTO_GRADE_PAGE := 986075
const PHOTO_GRADE_RESET := 986078
const PHOTO_GRADE_REUSE := 986081
const LAYOUT_ROWS := [[0, 4, 5, 6], [1, 2, 3]] # what reads one after another, then what shows many at once
const LAYOUT_ICONS := ["image", "photo_sides", "photo_wall", "memory", "magazine", "comic_strip", "comic_ring"]
# Vertical strip and wrap-around (comic_wrap.gd)
const PHOTO_WRAP_LAYOUT := 986110 # plus the layout, 5 or 6
const PHOTO_WRAP_ADJUST := 986120
const PHOTO_WRAP_PRESET := 986121 # four of them
const PHOTO_WRAP_RECENTER := 986125
const PHOTO_WRAP_DEFAULTS := 986126
const PHOTO_WRAP_CANCEL := 986127
const PHOTO_WRAP_DONE := 986128
const PHOTO_WRAP_HEIGHT := 986129
const PHOTO_WRAP_WIDTH := 986130
const PHOTO_WRAP_SCROLL := 986131
const PHOTO_WRAP_PAGED := 986132
const STRIP_MOVES := [[PHOTO_WRAP_SCROLL, "Continuous", "The stick scrolls without stopping"], [PHOTO_WRAP_PAGED, "Page by page", "The stick moves on by one page, a long one screen by screen"]]
const NOT_IN_WRAP := "Not available in this layout. Switch to Single image or Magazine / Comics."
var _wrap_open := false
const PHOTO_WALL_ROWS := 490
var _layout_open := false
var _wall_rows_open := false
var _magazine_order_open := false
const Photo := preload("res://scripts/photo_display.gd")
const PHOTO_THUMB := 420
var queue_provider: Callable
var _gallery_open := false
var _gallery_start := 0

func _depth_maximum() -> float:
	return DepthStrength.PHOTO_MAX

func _depth_boost_available() -> bool:
	return false

func _depth_default() -> float:
	return DepthStrength.PHOTO_DEFAULT

func _depth_span() -> Vector2:
	return DEPTH_SPAN if _state.get("portrait_requested",false) else DEPTH_SPAN-Vector2(.03,.03)

func _depth_icon_target() -> int:
	return PHOTO_DEPTH

func _spatial_mode() -> bool:
	return bool(_state.get("spatial_preferred",false)) and not _state.get("portrait_requested",false) and not _state.get("depth_panorama",false)

func _depth_tip() -> String:
	if _panorama_missing(_state) and int(_state.panorama_model.size) > 0: return I18n.t("First use requires a %s MB download") % _state.panorama_model.size
	return I18n.t("Spatial stereo" if _spatial_mode() else "Static 3D") if _state.get("native_stereo",false) else super._depth_tip()

func _depth_caption() -> String:
	if _state.get("native_stereo",false): return _depth_tip()
	if _spatial_mode() and _state.get("depth_requested",false): return I18n.t("Spatial view")
	return super._depth_caption()

func _set_depth_at(y: float) -> void:
	if _spatial_mode() or _state.get("native_stereo",false): return
	var span:=_depth_span()
	var fraction:=clampf((y-span.x)/(span.y-span.x),0,1)
	var strength:=DepthStrength.from_fraction(fraction,_depth_maximum())
	var level:=roundi(strength*100)
	if level==_depth_sent: return
	_depth_sent=level; depth_strength_requested.emit(strength); refresh_values()

func _press_quick_icon(hand: String, target: int) -> bool:
	if target==PHOTO_DEPTH and _state.get("native_stereo",false):
		# This entry selects native viewing modes; double-click never converts or disables the pair.
		_icon_tap.clear(); return false
	return super._press_quick_icon(hand,target)

func _photo_mode_option(target: int, title: String, at: Vector2, selected: bool) -> void:
	_button(target,title,at,Vector2(.29,.065))
	var button: Dictionary=_buttons.back()
	button.base_color=SELECTED if selected else TILE
	button["photo_mode_selected"]=selected
	var caption: Label3D=button.node.get_child(0)
	caption.horizontal_alignment=HORIZONTAL_ALIGNMENT_LEFT; caption.position.x=-.127
	var ring:=_quad(Vector2(.030,.030),Vector3(.105,0,.004),ACCENT if selected else MUTED,13)
	ring.material_override.set_shader_parameter("corner_radius",.015); button.node.add_child(ring)
	var inside:=_quad(Vector2(.022,.022),Vector3(0,0,.002),button.base_color,14)
	inside.material_override.set_shader_parameter("corner_radius",.011); ring.add_child(inside)
	if selected:
		var dot:=_quad(Vector2(.012,.012),Vector3(0,0,.002),ACCENT,15)
		dot.material_override.set_shader_parameter("corner_radius",.006); inside.add_child(dot)

func _photo_modes_at(alone: bool) -> Vector2:
	return Vector2(DEPTH_X, .18 if alone else _depth_span().y+.21)

func _draw_photo_modes(alone: bool) -> void:
	var centre:=_photo_modes_at(alone)
	var panel:=_quad(Vector2(.32,.21),Vector3(centre.x,centre.y,.001),Color(PANEL,1),10)
	if cards.on(): panel.material_override.set_shader_parameter("corner_radius",.045)
	add_child(panel); _decorations.append(panel); _block_rays(panel,panel.mesh.size)
	_photo_mode_option(PHOTO_SPATIAL,I18n.t("Spatial stereo"),centre+Vector2(0,.045),_spatial_mode())
	_photo_mode_option(PHOTO_STATIC,I18n.t("Static 3D"),centre-Vector2(0,.045),not _spatial_mode())

func _draw_depth() -> void:
	var native: bool=_state.get("native_stereo",false)
	if not native and (_state.get("portrait_requested",false) or _state.get("depth_panorama",false)): super._draw_depth(); return
	if not native and not _spatial_mode():
		super._draw_depth()
		var before:=get_children()
		_draw_photo_modes(false)
		_raise_quick_popup(before)
		return
	# Native stereo always keeps its captured depth; spatial relief also has no adjustable rail.
	var before:=get_children()
	_draw_photo_modes(true)
	_raise_quick_popup(before)

func _reset_navigation() -> void:
	super._reset_navigation()
	_confirm_detail = false
	_gallery_open = false
	_layout_open = false
	_wall_rows_open = false
	_magazine_order_open = false
	_wrap_open = false

func navigate_back() -> bool:
	if _confirm_detail:
		_confirm_detail = false
		refresh()
		return true
	if online.back(): return true
	if has_pointer_capture() or not choices.opened.is_empty(): return super.navigate_back()
	if _wrap_open: _wrap_open = false
	elif _magazine_order_open: _magazine_order_open = false
	elif _wall_rows_open: _wall_rows_open = false
	elif _layout_open: _layout_open = false
	elif _gallery_open: _gallery_open = false
	else: return super.navigate_back()
	refresh()
	return true

func refresh_values() -> void:
	if _adjustment == "bar_transparency": super.refresh_values(); return
	if not visible: return
	_refresh_ms = Time.get_ticks_msec() + VALUES_REFRESH_MS
	if online.opened: return
	composition_values_changed.emit()
	var latest: Dictionary = state_provider.call() if state_provider.is_valid() else {}
	latest["bar_transparency"] = bar_transparency
	if section == 1 and choices.capture.get("item", {}).get("key", "") == "autoplay_interval":
		_state = latest; return
	if _adjustment in ["comic_voice", "comic_translation"] and has_pointer_capture():
		_state = latest
		if is_instance_valid(_status): _status.text = _fitted_photo_status()
		return
	if _adjustment == "comic_voice" and _comic_preview_busy(latest) != _comic_preview_drawn_busy:
		_state = latest; _draw(); return
	if _adjustment == "photo_curve":
		_state = latest
		if not _state.get("has_image", false) or int(_state.get("geometry", 0)) != 0 or _state.get("portrait_requested", false):
			_finish_adjustment(); _adjustment = ""; _draw()
		else:
			_refresh_adjustments(); _update_highlights()
		return
	if _adjustment == "color_grade":
		var image_changed: bool = latest.get("source_uri", "") != _state.get("source_uri", "") or latest.get("has_image", false) != _state.get("has_image", false)
		_state = latest
		if image_changed:
			_finish_adjustment(); _draw()
		else:
			_refresh_adjustments(); _update_highlights()
		return
	if _adjustment == "comic_wrap":
		var choices_changed: bool = _wrap_shape(latest) != _wrap_shape(_state)
		_state = latest
		if not _wrapping(): _finish_adjustment(); _adjustment = ""; _draw()
		elif choices_changed and not has_pointer_capture(): _draw()
		else: _refresh_adjustments(); _update_highlights()
		return
	if _adjustment == "photo_view":
		var layout_changed: bool = latest.get("can_mirror", false) != _state.get("can_mirror", false) or latest.get("geometry", 0) != _state.get("geometry", 0) or latest.get("has_image", false) != _state.get("has_image", false) or latest.get("layout", 0) != _state.get("layout", 0) or (int(latest.get("gallery_focus", -1)) < 0) != (int(_state.get("gallery_focus", -1)) < 0) \
			or latest.get("native_stereo", false) != _state.get("native_stereo", false) or latest.get("loading", false) != _state.get("loading", false) \
			or latest.get("spatial_metadata", {}) != _state.get("spatial_metadata", {})
		_state = latest
		if layout_changed:
			_finish_adjustment()
			_draw()
		else:
			_refresh_adjustments()
			_update_highlights()
		return
	if latest != _state:
		var cutout_changed: bool = latest.get("splat_available", false) and latest.get("portrait_enabled", false) != _state.get("portrait_enabled", false)
		var old_layout := _state.duplicate()
		var new_layout := latest.duplicate()
		for layout in [old_layout,new_layout]:
			var detail: Dictionary = layout.get("splat_model", {}).duplicate()
			detail.erase("percent")
			layout["splat_model"] = detail
			detail = layout.get("panorama_model", {}).duplicate()
			detail.erase("percent")
			layout["panorama_model"] = detail
			layout["wrap"] = _wrap_shape(layout) # not the place, which moves all the time
		# The music clock is not drawn here. Its regular updates must not rebuild
		# photo buttons and clear the ray hover, pointer dot and tooltip.
		for key in ["translation_state", "translation_count", "translation_total", "translation_provider", "comic_state", "comic_voiceless", "comic_speech", "comic_ready_audio", "comic_readable", "comic_candidates", "depth_strength", "depth_position", "depth_requested", "depth_enabled", "depth_error", "stereo_strategy", "stereo_ready", "render_strength", "portrait_enabled", "portrait_warmup", "loading_caption", "audio_storage", "audio_position", "audio_duration", "screen_rotation"]:
			old_layout.erase(key); new_layout.erase(key)
		_state = latest
		if cutout_changed or old_layout != new_layout:
			_draw()
		else:
			_refresh_depth()
			_refresh_depth_position()
			_tips[PHOTO_DEPTH] = _depth_tip()
			if is_instance_valid(_status): _status.text = _fitted_photo_status()
			for button in _buttons:
				if button.target == PHOTO_STRENGTH:
					button.node.get_child(0).text = _depth_caption()
				elif button.target == PHOTO_ROTATION_RESET:
					_refresh_photo_rotation(button)
			_update_highlights()

func _can_depth() -> bool:
	return _state.get("has_image", false) and not _state.get("loading", false) and (int(_state.get("geometry", 0)) == 0 or _state.get("depth_panorama", false)) \
		and (_state.get("native_stereo",false) or (not _state.get("stereo", false) and _state.get("depth_available", false)))

func _bar_has_return() -> bool:
	return _state.get("portrait_requested", false) or int(_state.get("gallery_focus", -1)) >= 0

func _bar_has_group() -> bool:
	var layout := int(_state.get("layout", 0))
	return layout in [2,3] and not _bar_has_return() and not _depth_open

func _bar_action_x(target: int) -> float:
	var online_x := 0.42 + (0.14 if _bar_has_group() else 0.0)
	return {PHOTO_AUDIO:-0.56 if _bar_has_return() else -0.42,PHOTO_LAYOUT:-0.28,PHOTO_RETURN:-0.42,
		107:-0.14,100:0.0,108:0.14,FAVORITE:0.28,PHOTO_SHUFFLE:0.42,
		PHOTO_ONLINE:online_x,PHOTO_SAVE:online_x + (0.14 if OnlinePanorama.AVAILABLE else 0.0)}.get(target,0.0)

func _splat_photo(state: Dictionary) -> Array:
	return [state.get("source_uri", ""), state.get("index", -1), state.get("portrait_enabled", false)]

## A panorama's 3D model is still to be fetched: its question and progress stand where the portrait model's do.
func _panorama_missing(state: Dictionary) -> bool:
	return state.get("depth_panorama", false) and state.get("panorama_model", {}).get("state", "ready") != "ready"

func _panorama_loading() -> bool: return _panorama_missing(_state) and _state.panorama_model.state == "loading"

func _same_splat_photo(state: Dictionary) -> bool:
	if _panorama_missing(state): return not _panorama_loading() and _confirm_photo == _splat_photo(state)
	return state.get("splat_available", false) and not state.get("splat_requested", false) \
		and _confirm_photo == _splat_photo(state) and state.get("splat_model", {}).get("state", "ready") != "ready"

func _draw_splat_controls() -> void:
	var active: bool = _state.get("splat_requested", false)
	_status = _label(_fitted_photo_status(), Vector3(-.16, -.075, .004), 15)
	_status.modulate = UiTheme.color("text") if _confirm_detail or active else MUTED
	if not active and not _state.get("splat_available", false) and not _confirm_detail and not _panorama_loading(): return
	var detail: Dictionary = _state.get("splat_model", {})
	var cutout: bool = _state.get("portrait_enabled", false)
	var left := Vector2(.20, -.075)
	var right := Vector2(.30, -.075)
	if _confirm_detail:
		_round(PHOTO_SPLAT_CONFIRM, "check", left, .065, true, true, I18n.t("Download & convert"))
		_round(PHOTO_SPLAT_CANCEL, "close", right, .065, true, false, I18n.t("Cancel"))
		return
	if _panorama_loading():
		_round(PHOTO_SPLAT_CANCEL, "close", left, .065, true, true, I18n.t("Cancel download"))
		return
	if active:
		var downloading: bool = detail.get("state") == "loading"
		_round(PHOTO_SPLAT_CANCEL, "close", left if detail.get("detail", false) else right, .065,
			true, true, I18n.t("Cancel download" if downloading else "Cancel conversion"))
		return
	var person_tip := I18n.t("Create a 3D portrait without the background" if cutout else "Create a 3D portrait with more depth and keep the background")
	if not detail.is_empty():
		var needs_download: bool = detail.state != "ready"
		if needs_download: person_tip += "\n" + I18n.t("First use requires a %s MB download") % detail.size
		_round(PHOTO_SPLAT_DETAIL, "download" if needs_download else "quality", left, .065, true, false, person_tip)
		if cutout: return
	# Hosts without the optional inference method can still use the existing matte.
	_round(PHOTO_SPLAT, "cube", right, .065, true, false,
		person_tip if cutout else I18n.t("Turn the whole photo into a 3D model without a download"))

func _draw_layout_choice(layout: int, text: String, enabled: bool) -> void:
	_round(PHOTO_LAYOUT, LAYOUT_ICONS[layout], Vector2(_bar_action_x(PHOTO_LAYOUT), 0.215), 0.08, enabled, false, I18n.t("Photo layout"))
	var caption := _label(text, Vector3(_bar_action_x(PHOTO_LAYOUT), 0.15, 0.004), 12)
	caption.modulate = MUTED

## The button on one side of the counter brings the page on that side, as the picture itself does.
func _turn_button(side: int, swapping: bool) -> void:
	var next: bool = (side > 0) != bool(_state.get("turns_left", false))
	_glyph(PHOTO_NEXT if next else PHOTO_PREVIOUS, "next" if side > 0 else "previous", Vector2(0.14 * side, 0.025), 0.085,
		_state.get("can_next" if next else "can_previous", false) and not swapping, I18n.t("Next image" if next else "Previous image"))

func _draw_bar() -> void:
	if _state.get("archive_mode", false): _gallery_open = false
	_set_backdrop(Vector2(1.16, 0.27), Vector2.ZERO)
	_style_control_bar()
	_backdrop.material_override.set_shader_parameter("corner_radius", 0.05)
	_title = _label(_fit_title(str(_state.get("title", "")), "", 0.9, 15), Vector3(0, 0.1, 0.004), 15)
	_back_filename(_title, 0.9)
	_title.modulate = MUTED
	var has: bool = _state.get("has_image", false) or _state.get("gallery_overview", false)
	var portrait: bool = _state.get("portrait_requested",false)
	var swapping: bool = _state.get("gallery_swapping", false)
	if not _state.get("archive_mode", false): _glyph(PHOTO_GALLERY, "images", Vector2(-0.535, 0.025), 0.075, _state.get("count", 0) > 0, I18n.t("Images"))
	_glyph(PHOTO_INSPECT, "zoom", Vector2(-0.43, 0.025), 0.075, has and not portrait, _inspect_tip())
	_glyph(PHOTO_ADJUST, "adjust", Vector2(-0.325, 0.025), 0.075, has, I18n.t("Adjust image"))
	var autoplay: bool = _state.get("autoplay_enabled", false)
	_glyph(PHOTO_AUTOPLAY, "photo_autoplay", Vector2(-0.225, 0.025), 0.075,
		autoplay or (int(_state.get("count", 0)) > 1 and not _state.get("gallery_overview", false) and (has or _state.get("loading", false))),
		I18n.t("Stop image autoplay" if autoplay else "Start image autoplay"))
	_turn_button(-1, swapping)
	var start := maxi(0, int(_state.get("index", -1)) + 1)
	var pages := int(_state.get("magazine_pages", 1))
	var counter := "%d–%d / %d" % [start, start + pages - 1, int(_state.get("count", 0))] if pages > 1 and start > 0 else "%d / %d" % [start, int(_state.get("count", 0))]
	if _state.get("animated", false):
		var play: bool = _state.get("animation_paused",false) or _state.get("animation_ended",false) or _state.get("animation_failed",false)
		_glyph(PHOTO_ANIMATION, "play" if play else "pause", Vector2(0,0.025),0.075,has and not swapping,I18n.t("Play" if play else "Pause"))
		_label(counter, Vector3(0,-0.028,0.004),13)
	else: _label(counter, Vector3(0, 0.025, 0.004), 16 if pages > 1 else 18)
	_turn_button(1, swapping)
	_sample_control(PHOTO_PORTRAIT, "alpha", Vector2(0.23, 0.025), 0.075, portrait or _state.get("portrait_available",false),
		I18n.t("Exit portrait" if portrait else "Portrait passthrough"), I18n.t("Portrait passthrough"))
	_matte_busy = _busy_ring(_buttons.back().node, 0.075)
	# A whole-sphere panorama in 360 projection converts too (photo_display.panorama_depth).
	if int(_state.get("geometry", 0)) == 0 or _state.get("depth_panorama", false):
		_sample_control(PHOTO_DEPTH, "depth", Vector2(DEPTH_X, 0.025), 0.075, _can_depth(), _depth_tip(), I18n.t("2D to 3D"))
		_depth_busy = _busy_ring(_buttons.back().node, 0.075)
	_glyph(MODE, "view_mode", Vector2(0.41, 0.025), 0.075, has and not portrait, I18n.t("Image mode"))
	_glyph(11, "settings", Vector2(0.5, 0.025), 0.075, has, I18n.t("Settings"))
	_draw_splat_controls()
	_round(PHOTO_TRANSLATION, "translate", Vector2(0.4, -0.075), 0.065, has and _state.get("comic_supported", false), _state.get("translation_enabled", false), I18n.t("Comic translation"))
	_round(PHOTO_COMIC_VOICE, "comic_voice", Vector2(0.5, -0.075), 0.065, has and _state.get("comic_supported", false), _state.get("comic_enabled", false), I18n.t("Comic reading"))
	var has_selection: bool = has or _state.get("loading", false) or int(_state.get("count", 0)) > 0 or not str(_state.get("error", "")).is_empty()
	var review := bool(_state.get("camera_review",false))
	_round(107, "close", Vector2(_bar_action_x(107), 0.215), 0.08, has_selection, false, I18n.t("Back to camera" if review else "Close image"))
	_round(100, "folder", Vector2(_bar_action_x(100), 0.215), 0.08, true, false, I18n.t("Recent shots" if review else "Library"))
	_round(108, "recenter", Vector2(_bar_action_x(108), 0.215), 0.08, true, false, I18n.t("Recenter"))
	if OnlinePanorama.AVAILABLE:
		_round(PHOTO_ONLINE, "globe", Vector2(_bar_action_x(PHOTO_ONLINE), 0.215), 0.08, true, online.opened, I18n.t("Online panoramas"))
	if _state.get("can_save_pictures",false):
		var saving: String=_state.get("pictures_save",{}).get("state","")
		_round(PHOTO_SAVE,"check" if saving=="saved" else "download",Vector2(_bar_action_x(PHOTO_SAVE),0.215),0.08,saving not in ["saving","saved"],saving=="saved",I18n.t("Saved to Pictures" if saving=="saved" else "Save to Pictures"))
	_draw_favorite(Vector2(_bar_action_x(FAVORITE), 0.215))
	if not music_quick: music_quick = preload("res://scripts/music_quick_controls.gd").new(self, func(): action_requested.emit("music_toggle"))
	_draw_photo_music()
	var layout := clampi(int(_state.get("layout", 0)), 0, 6)
	var layout_caption := I18n.t("Portrait passthrough" if portrait else Photo.Gallery.NAMES[layout])
	if layout == 2 and not portrait: layout_caption += " · " + I18n.t(["1 row", "2 rows", "3 rows"][clampi(int(_state.get("wall_rows", 1)), 1, 3) - 1])
	if layout in [4, 6]: layout_caption += " · " + I18n.t("Right to left" if _state.get("magazine_rtl", false) else "Left to right")
	_draw_layout_choice(layout, layout_caption, has_selection and not portrait)
	if layout in [2,3] and not portrait and not _depth_open and int(_state.get("gallery_focus", -1)) < 0:
		_round(PHOTO_SHUFFLE, "photo_batch" if layout == 2 else "dice", Vector2(_bar_action_x(PHOTO_SHUFFLE), 0.215), 0.08, has and not swapping, false, I18n.t("Next group" if layout == 2 else "Shuffle memories"))
	if portrait or int(_state.get("gallery_focus", -1)) >= 0:
		_round(PHOTO_RETURN, "up", Vector2(_bar_action_x(PHOTO_RETURN), 0.215), 0.08, true, false, I18n.t("Back"))
	if _wrapping():
		for button in _buttons:
			if button.target in [PHOTO_INSPECT, PHOTO_AUTOPLAY, PHOTO_PORTRAIT, PHOTO_DEPTH, MODE, PHOTO_SPLAT, PHOTO_SPLAT_DETAIL]:
				_set_button_enabled(button, false)
				_photo_reason(button, NOT_IN_WRAP)
			elif button.target == PHOTO_ADJUST: _tips[PHOTO_ADJUST] = I18n.t("Adjust layout")
	_expand_bar_action_hits()
	_place_device_status(Vector2(0, -0.175))
	_draw_photo_options()

func _draw_photo_music() -> void:
	music_quick.draw(PHOTO_AUDIO, Vector2(_bar_action_x(PHOTO_AUDIO), 0.215), _state)

func _draw_photo_options() -> void:
	if _layout_open:
		_draw_layouts()
	elif _mode_open and _state.get("layout", 0) == Photo.Gallery.Layout.MAGAZINE:
		_draw_magazine_modes()
	elif _mode_open:
		_draw_modes()
		if int(_state.get("geometry",0))==0 and not _state.get("native_stereo",false) and (_state.get("depth_requested",false) \
			or _state.get("spatial_available",false) or _state.get("spatial_requested",false)):
			var spatial_panel:=_quad(Vector2(1.06,0.105),Vector3(0,0.705,0.001),Color(PANEL,0.94),10)
			_pointer_panels.append(spatial_panel); add_child(spatial_panel); _decorations.append(spatial_panel)
			_button(PHOTO_SPATIAL,I18n.t("Spatial view"),Vector2(0,0.705),Vector2(0.35,0.065),_state.get("spatial_available",false) or _state.get("spatial_requested",false))
			if _spatial_mode(): _buttons.back().base_color=SELECTED
		for button in _buttons:
			if button.target == MODE_STEREO + 3: button.enabled = bool(button.enabled) and _state.get("depth_available", false)
	elif _gallery_open:
		_draw_gallery()
	elif _depth_open:
		_draw_depth()

# The page format is local to this book. Omit projection and global photo locks.
func _draw_magazine_modes() -> void:
	_lit_modes.clear()
	var ready := not bool(_state.get("loading", false))
	var stereo := bool(_state.get("stereo", false))
	var tb := stereo and bool(_state.get("top_bottom", false))
	var mono := not stereo and not bool(_state.get("depth_requested", false))
	_mode_tile(MODE_STEREO, "2D", "screen", Vector2(-0.3, 0.46), mono, ready and not mono)
	_mode_tile(MODE_STEREO + 1, I18n.t("3D SBS"), "stereo", Vector2(-0.1, 0.46), stereo and not tb, ready and (not stereo or tb))
	_mode_tile(MODE_STEREO + 4, I18n.t("3D TB"), "stacked", Vector2(0.1, 0.46), tb, ready and not tb)
	_mode_tile(MODE_STEREO + 2, _caption("eyes"), "eyes", Vector2(0.3, 0.46), false, ready and stereo)

func _draw_layouts() -> void:
	if _magazine_order_open:
		for direction in 2:
			_button(PHOTO_MAGAZINE_ORDER + direction, I18n.t("Left to right" if direction == 0 else "Right to left"), Vector2((direction - 0.5) * 0.29, 0.46), Vector2(0.275, 0.13), true, "magazine")
			if bool(direction) == bool(_state.get("magazine_rtl", false)):
				_buttons.back().base_color = SELECTED
				_icon("check", Vector3(0.105, 0.040, 0.006), 0.028, ACCENT, _buttons.back().node)
		return
	if _wall_rows_open:
		for rows in range(1, 4):
			_button(PHOTO_WALL_ROWS + rows, I18n.t(["1 row", "2 rows", "3 rows"][rows - 1]), Vector2(-0.29 + (rows - 1) * 0.29, 0.46), Vector2(0.275, 0.13), true, "photo_wall")
			if rows == int(_state.get("wall_rows", 1)):
				_buttons.back().base_color = SELECTED
				_icon("check", Vector3(0.105, 0.040, 0.006), 0.028, ACCENT, _buttons.back().node)
		return
	if _wrap_open and _wrapping():
		_draw_wrap_choices(); return
	var rows: Array = [LAYOUT_ROWS[0]] if _state.get("archive_mode", false) else LAYOUT_ROWS
	for line in rows.size():
		var order: Array = rows[line]
		for slot in order.size():
			var i: int = order[slot]
			_button(PHOTO_LAYOUT_BASE + i if i < 5 else PHOTO_WRAP_LAYOUT + i, I18n.t(Photo.Gallery.NAMES[i]),
				Vector2((slot - (order.size() - 1) * 0.5) * 0.29, 0.46 + line * 0.145), Vector2(0.275, 0.13), true, LAYOUT_ICONS[i])
			if i == int(_state.get("layout", 0)): _check_choice()

func _check_choice(at := Vector2(0.105, 0.040)) -> void:
	_buttons.back().base_color = SELECTED
	_icon("check", Vector3(at.x, at.y, 0.006), 0.028, ACCENT, _buttons.back().node)

func _wrapping() -> bool: return not str(_state.get("wrap", {}).get("kind", "")).is_empty()

## What a redraw depends on.
static func _wrap_shape(state: Dictionary) -> Array:
	var wrap: Dictionary = state.get("wrap", {})
	return [wrap.get("kind", ""), roundi(float(wrap.get("span", 0))), wrap.get("fit", ""), wrap.get("long", false), wrap.get("paged", false)]

func _wrap_presets() -> Array: return Photo.Wrap.PRESETS[int(_state.get("layout", 5))]
func _at_preset(degrees: float) -> bool: return absf(float(_state.wrap.get("span", 0)) - degrees) < 0.5

## How much of the circle, which way the book runs, and the panel with the rest.
func _draw_wrap_choices() -> void:
	var ring: bool = _state.wrap.kind == "ring"
	var presets := _wrap_presets()
	for index in presets.size():
		_button(PHOTO_WRAP_PRESET + index, "%d°" % presets[index], Vector2(-0.4375 + index * 0.185, 0.46), Vector2(0.17, 0.13))
		if _at_preset(presets[index]): _buttons.back().base_color = SELECTED
	_button(PHOTO_WRAP_ADJUST, I18n.t("Adjust layout"), Vector2(0.3875, 0.46), Vector2(0.275, 0.13), true, "adjust")
	if not ring:
		for index in 2:
			_button(STRIP_MOVES[index][0], I18n.t(STRIP_MOVES[index][1]), Vector2((index - 0.5) * 0.29, 0.605), Vector2(0.275, 0.13), true, ["comic_strip", "magazine"][index])
			_tips[STRIP_MOVES[index][0]] = I18n.t(STRIP_MOVES[index][2])
			if bool(index) == bool(_state.wrap.get("paged", false)): _check_choice()
		return
	for direction in 2:
		_button(PHOTO_MAGAZINE_ORDER + direction, I18n.t("Left to right" if direction == 0 else "Right to left"), Vector2((direction - 0.5) * 0.29, 0.605), Vector2(0.275, 0.13), true, "magazine")
		if bool(direction) == bool(_state.get("magazine_rtl", false)): _check_choice()
	if _state.wrap.get("long", false):
		_button(PHOTO_WRAP_LAYOUT + 5, I18n.t("Long pictures read better as a vertical strip"), Vector2(0, 0.735), Vector2(1.05, 0.10), true, "comic_strip")

## The window of the strip or the ring. Its edges, corners and dot can be dragged as well while this is open.
func _draw_wrap_page() -> void:
	const HEIGHT := 0.63
	const FOOT := 0.066
	var ring: bool = _state.wrap.kind == "ring"
	_photo_page("", HEIGHT)
	var head := PHOTO_PAGE_TOP - 0.055
	cards.header(I18n.t("Adjust layout"), head, CLOSE, PHOTO_ADJUST_BACK)
	var hint := _label(I18n.t("You can also drag the edges, the corners and the dot"), Vector3(cards.right - 0.09, head, 0.004), 14)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT; hint.modulate = MUTED
	_fit_label(hint, 0.50)
	var presets := []
	for index in _wrap_presets().size():
		var name := "%d°" % _wrap_presets()[index]
		presets.append([PHOTO_WRAP_PRESET + index, name, name, _at_preset(_wrap_presets()[index])])
	var rows := []
	if ring:
		rows = [[func(y: float) -> void: _photo_choices("Coverage", presets, 0.33, y), 2],
			[func(y: float) -> void: _photo_choices("Fit", [[PHOTO_WRAP_HEIGHT, "Height", "Pages are equally high", _state.wrap.fit == "height"],
				[PHOTO_WRAP_WIDTH, "Width", "Pages are equally wide", _state.wrap.fit == "width"]], 0.27, y), 2]]
	else:
		var moves := STRIP_MOVES.map(func(one: Array) -> Array: return one + [(one[0] == PHOTO_WRAP_PAGED) == bool(_state.wrap.get("paged", false))])
		rows = [[func(y: float) -> void: _photo_choices("Coverage", presets, 0.33, y), 2],
			[func(y: float) -> void: _photo_choices("Movement", moves, 0.33, y), 2]]
	var sizes: Vector2 = Photo.Wrap.SIZES[int(_state.layout)]; var far: Vector2 = Photo.Wrap.DISTANCES[int(_state.layout)]
	var most := 350.0 if ring else 90.0
	var sliders := [["wrap_before", "Left edge" if ring else "Upper edge", Vector3(5, most, 1)], ["wrap_after", "Right edge" if ring else "Lower edge", Vector3(5, most, 1)],
		["wrap_turn", "Rotation" if ring else "Tilt", Vector3(-180, 180, 1) if ring else Vector3(-60, 60, 1)],
		["wrap_size", "Page size" if ring else "Strip width", Vector3(sizes.x, sizes.y, 1)], ["wrap_distance", "Distance", Vector3(far.x, far.y, 0.1)]]
	if ring: sliders.append(["wrap_gap", "Page gap", Vector3(Photo.Wrap.GAPS.x, Photo.Wrap.GAPS.y, 0.002)])
	elif not _state.wrap.get("paged", false): sliders.append(["wrap_speed", "Stick scroll speed", Vector3(Photo.Wrap.SPEEDS.x, Photo.Wrap.SPEEDS.y, 0.1)])
	for index in sliders.size():
		var slider: Array = sliders[index]
		rows.append([func(y: float) -> void: _adjustment_row(450 + index, slider[0], slider[1], slider[2], y), 1])
	var top := PHOTO_PAGE_TOP - 0.11; var bottom := PHOTO_PAGE_TOP - HEIGHT + 0.022
	cards.pitch = cards.fit_pitch(rows, top - bottom - FOOT - cards.GAP, PHOTO_PAGE_ROW)
	cards.flow(rows, top - cards.pitch * 0.5)
	cards.close()
	var foot := [[PHOTO_WRAP_RECENTER, "Recenter"], [PHOTO_WRAP_DEFAULTS, "Restore default layout"], [PHOTO_WRAP_CANCEL, "Cancel"], [PHOTO_WRAP_DONE, "Done"]]
	var width: float = (cards.right - cards.left + 0.012) / foot.size()
	for index in foot.size():
		_button(foot[index][0], I18n.t(foot[index][1]), Vector2(cards.left + (index + 0.5) * width - 0.006, bottom + FOOT * 0.5), Vector2(width - 0.012, FOOT - 0.006))
		_buttons.back().base_color = SELECTED if foot[index][0] == PHOTO_WRAP_DONE else cards.fill()
	_refresh_adjustments()

func _open_wrap_page() -> void:
	_layout_open = false; _wrap_open = false; _mode_open = false; _gallery_open = false; _close_depth_slider()
	_adjustment = "comic_wrap"
	action_requested.emit("comic_wrap_start"); refresh()

func _activate_slider_reset_in_wrap(target: int) -> bool: return _adjustment == "comic_wrap" and _activate_slider_reset(target)

## True when the target was one of the page's own.
func _activate_wrap(target: int) -> bool:
	if target >= PHOTO_WRAP_PRESET and target < PHOTO_WRAP_PRESET + 4:
		action_requested.emit("comic_wrap_preset_%d" % _wrap_presets()[target - PHOTO_WRAP_PRESET]); refresh(); return true
	if target == PHOTO_WRAP_ADJUST or (target == PHOTO_ADJUST and _wrapping()): _open_wrap_page(); return true
	if target in [PHOTO_WRAP_LAYOUT + 5, PHOTO_WRAP_LAYOUT + 6]:
		# The layout is there at once; what opens only adjusts it.
		var layout := target - PHOTO_WRAP_LAYOUT
		_magazine_order_open = false; _wall_rows_open = false
		if int(_state.get("layout", 0)) != layout: action_requested.emit("photo_layout_%d" % layout)
		_wrap_open = true; refresh(); return true
	if target in [PHOTO_WRAP_SCROLL, PHOTO_WRAP_PAGED]:
		action_requested.emit("comic_wrap_scroll" if target == PHOTO_WRAP_SCROLL else "comic_wrap_paged"); refresh(); return true
	if _adjustment != "comic_wrap": return false
	_finish_adjustment()
	match target:
		CLOSE: dismiss()
		PHOTO_ADJUST_BACK, PHOTO_WRAP_DONE: _adjustment = ""; action_requested.emit("comic_wrap_done")
		PHOTO_WRAP_CANCEL: _adjustment = ""; action_requested.emit("comic_wrap_cancel")
		PHOTO_WRAP_RECENTER: action_requested.emit("comic_wrap_recenter")
		PHOTO_WRAP_DEFAULTS: action_requested.emit("comic_wrap_defaults")
		PHOTO_WRAP_HEIGHT: action_requested.emit("comic_wrap_height")
		PHOTO_WRAP_WIDTH: action_requested.emit("comic_wrap_width")
	refresh()
	return true

## Photo controls keep their full panels in place of the bar.
func _settings_popup() -> bool:
	if _adjustment == "bar_transparency": return true
	return false

func _slider_geometry() -> Dictionary: return cards.slider(0.40)

func _adjustment_row(target: int, key: String, title: String, span: Vector3, y: float, geometry: Dictionary = {}) -> void:
	super._adjustment_row(target, key, title, span, y, geometry)
	# The shared video row defaults to has_video; photo sliders use their own content.
	_adjust_rows[target].button.enabled = int(_state.get("count", 0)) > 0 if key.begins_with("gallery_") or key.begins_with("wrap_") else _state.get("has_image", false)
	if key == "edge_feather_strength" and int(_state.get("layout", 0)) == Photo.Gallery.Layout.WALL and int(_state.get("gallery_focus", -1)) < 0:
		_adjust_rows[target].button.enabled = int(_state.get("count", 0)) > 0

func _adjustment_default(key: String) -> Variant:
	if _adjustment == "comic_wrap":
		var usual: Dictionary = Photo.Wrap.DEFAULTS[int(_state.get("layout", 5))]
		return {"wrap_before": -usual.from, "wrap_after": usual.to, "wrap_turn": 0.0, "wrap_size": usual.size, "wrap_distance": usual.distance, "wrap_gap": usual.gap, "wrap_speed": 1.0}.get(key)
	if _adjustment != "photo_view": return super._adjustment_default(key)
	if key == "gallery_distance": return Photo.Gallery.DEFAULT_DISTANCES[clampi(int(_state.get("layout", 0)), 0, 6)]
	return {"screen_distance": Photo.DEFAULT_DISTANCE, "screen_scale": 1.0,
		"gallery_scale": 1.0, "inspect_magnification": Photo.DEFAULT_MAGNIFICATION, "edge_feather_strength": Photo.DEFAULT_EDGE_FEATHER}.get(key)

## Settings panels in place of the bar: the same frame, head and rows as the player's.
func _photo_page(title: String, height: float, back: int = PHOTO_ADJUST_BACK) -> float:
	height = maxf(height, PHOTO_SETTINGS_HEIGHT) # one frame for the tabs and the pages behind them
	_set_backdrop(Vector2(POPUP_WIDTH, height), Vector2(0, PHOTO_PAGE_TOP - height / 2))
	_round_backdrop()
	cards.open(-0.51, 0.51, PHOTO_PAGE_ROW)
	if not title.is_empty(): cards.header(I18n.t(title), PHOTO_PAGE_TOP - 0.055, CLOSE, back)
	return PHOTO_PAGE_TOP - 0.11 - PHOTO_PAGE_ROW * 0.5

func _round_backdrop() -> void:
	if _modern_finish(): _backdrop.material_override.set_shader_parameter("corner_radius", 0.045)

func _draw_photo_view_page() -> void:
	var overview := int(_state.get("layout", 0)) in [2, 3] and int(_state.get("gallery_focus", -1)) < 0
	var wall := int(_state.get("layout", 0)) == Photo.Gallery.Layout.WALL
	var spatial: bool = not overview and _state.get("has_image", false) and not _state.get("loading", false) and _state.get("native_stereo", false) and _state.get("spatial_metadata", {}).has("horizontal_fov_degrees")
	var feather := wall if overview else int(_state.get("layout", 0)) != Photo.Gallery.Layout.MAGAZINE
	var mirror: bool = not overview and _state.get("can_mirror", false)
	var push: bool = not overview and int(_state.get("geometry", 0)) == 0
	var count := 2 + int(not overview) + int(push) + int(feather) + int(spatial) + int(mirror)
	var y := _photo_page(Photo.Gallery.NAMES[int(_state.layout)] if overview else "Adjust image", 0.11 + count * PHOTO_PAGE_ROW + 0.03)
	if overview:
		_adjustment_row(450, "gallery_scale", "Image size", Vector3(Photo.Gallery.SCALE_LIMITS.x, Photo.Gallery.SCALE_LIMITS.y, 0.05), y)
		_adjustment_row(451, "gallery_distance", "Distance", Vector3(Photo.Gallery.DISTANCE_LIMITS.x, Photo.Gallery.DISTANCE_LIMITS.y, 0.1), y - PHOTO_PAGE_ROW)
	else:
		_adjustment_row(450, "screen_distance", "Distance", Vector3(Photo.PHOTO_DISTANCE_LIMITS.x, Photo.PHOTO_DISTANCE_LIMITS.y, 0.1), y)
		if push:
			y -= PHOTO_PAGE_ROW
			_draw_screen_push(y)
		_adjustment_row(451, "screen_scale", "Image size", Vector3(Photo.PHOTO_SCALE_LIMITS.x, float(_state.get("screen_scale_limit", Photo.PHOTO_SCALE_LIMITS.y)), 0.05), y - PHOTO_PAGE_ROW)
	y -= 2 * PHOTO_PAGE_ROW
	if not overview:
		_adjustment_row(452, "inspect_magnification", "Magnification", Vector3(Photo.INSPECT_LIMITS.x, Photo.INSPECT_LIMITS.y, 0.1), y)
		y -= PHOTO_PAGE_ROW
	if feather:
		_adjustment_row(453, "edge_feather_strength", "Edge feather", Vector3(Photo.EDGE_FEATHER_LIMITS.x, Photo.EDGE_FEATHER_LIMITS.y, 0.05), y)
		y -= PHOTO_PAGE_ROW
	if spatial:
		cards.link(SPATIAL_FOV, I18n.t("Match spatial photo capture FOV"), y, "", "", bool(_state.get("spatial_fov_available", false)))
		y -= PHOTO_PAGE_ROW
	if not overview: _gate_photo_rows()
	if mirror: _draw_mirror(y)
	cards.close()
	_refresh_adjustments()

## The sliders wait for a picture, and the flat ones for a flat picture.
func _gate_photo_rows() -> void:
	for target in _adjust_rows:
		var enabled: bool = _state.get("has_image", false) and (target != 452 or not _state.get("portrait_requested",false)) and (target == 452 or int(_state.get("geometry", 0)) == 0)
		for button in _buttons:
			if button.target == target: button.enabled = enabled
		var row: Dictionary = _adjust_rows[target]
		row.label.modulate = UiTheme.color("label") if enabled else MUTED
		row.fill.material_override.set_shader_parameter("surface_color", ACCENT if enabled else MUTED)
		row.knob.material_override.set_shader_parameter("surface_color", UiTheme.color("knob") if enabled else MUTED)

## The video's colour values for the image on show; their three groups are the tabs beside the title.
func _draw_color_page() -> void:
	const HEIGHT := 0.63
	const FOOT := 0.060
	var keys: Array = Grade.PAGES[_grade_page]
	var enabled: bool = _grade_target_ready()
	_photo_page("", HEIGHT)
	var head := PHOTO_PAGE_TOP - 0.055
	cards.header(I18n.t("Color & brightness"), head, CLOSE, PHOTO_ADJUST_BACK)
	_glyph(GRADE_PAGE_RESET, "reset", Vector2(cards.right - 0.108, head), 0.054, _grade_page_needs_reset(), I18n.t("Reset page"))
	_tab_strip(GRADE_PAGES.map(func(title: String) -> Array: return [PHOTO_GRADE_PAGE + GRADE_PAGES.find(title), title, GRADE_PAGES[_grade_page] == title, true]), -0.17, cards.right - 0.145, head)
	var y := PHOTO_PAGE_TOP - 0.11
	for i in Grade.PRESETS.size():
		_button(PHOTO_GRADE_PRESET + i, I18n.t(Grade.PRESETS[i]), Vector2(-0.378 + i * 0.252, y - 0.024), Vector2(0.24, 0.048), enabled)
		_preset_buttons[Grade.PRESETS[i]] = _buttons.back()
	cards.segments(Grade.PRESETS.size(), 1.012, 0.0)
	y -= 0.062
	var rows := keys.map(func(key: String) -> Array: return [func(at: float) -> void: _adjustment_row(450 + keys.find(key), key, Grade.NAMES[key], Grade.limits(key), at), 1])
	var bottom := PHOTO_PAGE_TOP - HEIGHT + 0.022
	cards.pitch = cards.fit_pitch(rows, y - bottom - FOOT - cards.GAP, PHOTO_PAGE_ROW)
	cards.flow(rows, y - cards.pitch * 0.5)
	cards.close()
	cards.pitch = FOOT
	cards.flow([[func(at: float) -> void: cards.link(PHOTO_GRADE_RESET, I18n.t("Reset custom"), at, "", "reset", enabled), 2],
		[func(at: float) -> void: cards.toggle(PHOTO_GRADE_REUSE, PHOTO_GRADE_REUSE, I18n.t("Reuse last picture settings"), bool(_state.get("reuse_last_grade", false)), at), 2]], bottom + FOOT * 0.5)
	cards.close()
	_refresh_adjustments()

func _draw_adjustments() -> void:
	match _adjustment:
		"photo_curve":
			_draw_curve_slider(_photo_page("Screen curve", 0.11 + PHOTO_PAGE_ROW + 0.03))
			cards.close()
			_refresh_adjustments()
		"photo_view": _draw_photo_view_page()
		"comic_wrap": _draw_wrap_page()
		"color_grade": _draw_color_page()
		"comic_translation": _draw_translation_settings()
		"comic_voice": _draw_comic_settings()
		_: super._draw_adjustments()

func _grade_target_ready() -> bool:
	return _state.get("has_image", false)

func _activate_color_grade(target: int) -> void:
	_finish_adjustment()
	if target == CLOSE: dismiss(); return
	if target == PHOTO_ADJUST_BACK: _adjustment = ""
	elif target >= PHOTO_GRADE_PAGE and target < PHOTO_GRADE_PAGE + 3: _grade_page = target - PHOTO_GRADE_PAGE
	elif target == PHOTO_GRADE_REUSE:
		adjustment_requested.emit("reuse_last_grade", not _state.get("reuse_last_grade", false)); adjustment_committed.emit()
	elif not _grade_target_ready(): return
	elif target >= PHOTO_GRADE_PRESET and target < PHOTO_GRADE_PRESET + Grade.PRESETS.size():
		adjustment_requested.emit("grade_preset", Grade.PRESETS[target - PHOTO_GRADE_PRESET]); adjustment_committed.emit()
	elif target == PHOTO_GRADE_RESET:
		adjustment_requested.emit("grade_reset", true); adjustment_committed.emit()
	elif target == GRADE_PAGE_RESET and _grade_page_needs_reset():
		adjustment_requested.emit("grade_reset_page", _grade_page); adjustment_committed.emit()
	refresh()

func _refresh_adjustments() -> void:
	if _adjustment in ["comic_voice", "comic_translation"]: return
	if _adjustment not in ["photo_view", "comic_wrap"]:
		super._refresh_adjustments()
		return
	_refresh_spatial_fov()
	_refresh_mirror()
	for button in _buttons: _mark_screen_push(button)
	for row in _adjust_rows.values():
		var fallback: float = _adjustment_default(row.key)
		var wrap: String = row.key.trim_prefix("wrap_") if row.key.begins_with("wrap_") else ""
		var value := float(_state.get(row.key, fallback) if wrap.is_empty() else _state.get("wrap", {}).get(wrap, fallback))
		row["value"] = value
		var fraction := clampf((value - row.span.x) / (row.span.y - row.span.x), 0.0, 1.0)
		if row.key in ["screen_distance", "screen_scale"]: fraction = ScreenPresets.slider_fraction(value, row.span)
		row.label.text = "%.1f m" % value if row.key in ["screen_distance", "gallery_distance"] else ("%d%%" % roundi(value * 100) if row.key in ["screen_scale", "gallery_scale", "edge_feather_strength"] else "%.1f×" % value)
		if not wrap.is_empty(): row.label.text = "%.1f m" % value if wrap == "distance" else "%.1f%%" % (value * 100) if wrap == "gap" else "%.1f×" % value if wrap == "speed" else "%d°" % roundi(value)
		row.fill.visible = fraction > 0
		row.fill.mesh.size.x = maxf(0.001, fraction * float(row.width))
		row.fill.position.x = float(row.left) + fraction * float(row.width) * 0.5
		row.fill.material_override.set_shader_parameter("surface_size", row.fill.mesh.size)
		row.knob.position.x = float(row.left) + fraction * float(row.width)
	_refresh_slider_resets()

func _photo_background_button(y: float) -> void:
	var applied: bool = _state.get("photo_background_applied", false)
	var busy: bool = _state.get("photo_background_saving", false)
	var locked: bool = _state.get("scene_locked", false)
	var valid: bool = _state.get("can_background", false)
	cards.link(PHOTO_BACKGROUND, I18n.t("Background set" if applied else "Saving…" if busy else "Set as background"), y, "", "check" if applied else "image", valid and not applied and not busy and not locked)
	_buttons.back()["hover_disabled"] = true
	if locked: _tips[PHOTO_BACKGROUND] = I18n.t("Scene locked while in a room")
	elif not valid: _tips[PHOTO_BACKGROUND] = I18n.t(str(_state.get("background_issue", preload("res://scripts/panorama_background_rules.gd").OPEN)))
	else: _tips[PHOTO_BACKGROUND] = I18n.t("Use current panorama")

func _info_page() -> Dictionary:
	return MediaInfoPage.image_page(_state.get("info_source", {}) if _state.get("info_source", {}) is Dictionary else {})

## Images' settings by group, then the picture's info: tabs of one panel, close at their end.
func _draw_photo_tabs() -> void:
	var tabs := PHOTO_GROUPS.map(func(group: Array) -> Array: return [group[0], group[1], section == 1 and group[0] == _expanded_photo_group, true])
	_tab_strip(tabs + [[12, "Info", section == 2, true]], -0.51, 0.425, PHOTO_PAGE_TOP - 0.055)
	_glyph(10, "close", Vector2(0.47, PHOTO_PAGE_TOP - 0.055), 0.055, true, I18n.t("Close"))

## The picture's info page (media_info_page.gd), under the same header as the settings.
func _draw_photo_info() -> void:
	_settings_drawn = _settings_key()
	const WIDTH := POPUP_WIDTH
	const TOP := PHOTO_PAGE_TOP
	var page := _info_page()
	var height := maxf(PHOTO_SETTINGS_HEIGHT, 0.225 + MediaInfoPage.body_height(page) + 0.035)
	_set_backdrop(Vector2(WIDTH, height), Vector2(0, TOP - height / 2))
	_round_backdrop()
	_draw_photo_tabs()
	var left := -WIDTH / 2 + 0.035
	var name := _label(_fit_title(str(page.get("title", "")), "", WIDTH - 0.08, 20), Vector3(left, 0.125, 0.004), 20)
	name.font = ui_bold_font(); name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var place := _label(_fit_title(str(page.get("place", "")), "", WIDTH - 0.08, 15), Vector3(left, 0.087, 0.004), 15)
	place.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; place.modulate = MUTED
	MediaInfoPage.draw(self, page, left, 0.05, WIDTH - 0.07)
	_place_device_status(Vector2(0, TOP - height - 0.035))

const PHOTO_PICTURE_GROUP := 986090
const PHOTO_STEREO_GROUP := 986091
const PHOTO_BROWSE_GROUP := 986092
const PHOTO_READING_GROUP := 986094
const PHOTO_GROUPS := [[PHOTO_PICTURE_GROUP, "Picture"], [PHOTO_STEREO_GROUP, "Stereo effects"], [PHOTO_BROWSE_GROUP, "Photo browsing"], [PHOTO_READING_GROUP, "Comic reading"]]
const PHOTO_PAGE_ROW := 0.078
const PHOTO_PAGE_TOP := 0.275
const PHOTO_SETTINGS_HEIGHT := 0.56
var _expanded_photo_group := PHOTO_PICTURE_GROUP

## The settings panels of both layouts are drawn as the same rows.
func _card_pages() -> bool:
	return section != 0 or _adjustment in ["photo_view", "photo_curve", "color_grade", "comic_voice", "comic_translation", "comic_wrap"]

func _draw_panel() -> void:
	if section == 2:
		_draw_photo_info()
		return
	var rows := []
	match _expanded_photo_group:
		PHOTO_STEREO_GROUP: rows = _photo_depth_rows()
		PHOTO_BROWSE_GROUP: rows = _photo_browsing_rows()
		PHOTO_READING_GROUP:
			var supported: bool = _state.get("comic_supported", false)
			rows = [[func(y: float) -> void: _photo_reason(cards.toggle(PHOTO_COMIC, PHOTO_COMIC, I18n.t("Read aloud"), bool(_state.get("comic_enabled", false)), y, supported), "Comic reading unavailable"), 1],
				[func(y: float) -> void: _photo_reason(cards.link(PHOTO_COMIC_VOICE, I18n.t("Voice"), y, "", "next", supported), "Comic reading unavailable"), 1]]
		_: rows = _photo_picture_rows()
	_draw_photo_tabs()
	var first := _photo_page("", PHOTO_SETTINGS_HEIGHT) + PHOTO_PAGE_ROW * 0.5
	var bottom := PHOTO_PAGE_TOP - PHOTO_SETTINGS_HEIGHT
	cards.pitch = cards.fit_pitch(rows, first - bottom - 0.045, PHOTO_PAGE_ROW) # every row above the status line
	cards.flow(rows, first - cards.pitch * 0.5)
	cards.close()
	_status = _label(_photo_status(), Vector3(0, bottom + 0.027, 0.004), 15)
	_status.modulate = MUTED
	choices.bounds = Vector2(bottom + 0.01, PHOTO_PAGE_TOP - 0.01)
	choices.finish()

## A row that cannot be used says why.
func _photo_reason(row: Dictionary, reason: String) -> void:
	if row.enabled: return
	row["hover_disabled"] = true
	_tips[row.target] = I18n.t(NOT_IN_WRAP if _wrapping() and row.target not in [PHOTO_COMIC, PHOTO_COMIC_VOICE] else reason)

func _photo_picture_rows() -> Array:
	var flat: bool = int(_state.get("geometry", 0)) == 0 and not _state.get("portrait_requested", false)
	var rows := [[func(y: float) -> void: _photo_reason(cards.link(PHOTO_CURVE, I18n.t("Screen curve"), y, _curve_caption(float(_state.get("screen_curve", 0))), "next", flat), "Flat images only"), 2],
		[func(y: float) -> void:
			cards.link(PHOTO_COLOR, I18n.t("Color & brightness"), y, I18n.t(str(_state.get("color_grade", {}).get("preset", "Original"))), "next", _state.get("has_image", false))
			_tips[PHOTO_COLOR] = I18n.t("Saved for this image only"), 2],
		[func(y: float) -> void: _photo_switch("Upright photo", PHOTO_GROUND_VERTICAL_ON, PHOTO_GROUND_VERTICAL_OFF, bool(_state.get("ground_vertical", false)), y,
			"The photo stays upright like a picture on a wall when you move it up or down.", "The photo tilts to face you when you move it up or down."), 1]]
	if flat and _state.get("has_image", false) and not _state.get("gallery_overview", false) and int(_state.get("layout", 0)) != Photo.Gallery.Layout.MAGAZINE:
		rows.append([_draw_grip_rotation, 1])
		rows.append([func(y: float) -> void:
			cards.link(PHOTO_ROTATION_RESET, I18n.t("Straighten"), y, " ", "reset")
			_buttons.back()["angle_label"] = _buttons.back().value_label
			_refresh_photo_rotation(_buttons.back()), 2])
		rows.append([_photo_background_button, 2])
	else: rows.append([_photo_background_button, 1])
	rows.append([func(y: float) -> void: cards.setting(I18n.t("Keep background during passthrough"), _setting_choices("alpha_keep_background"), y), 1])
	return rows

func _photo_switch(title: String, on_target: int, off_target: int, value: bool, y: float, on_tip: String, off_tip: String) -> void:
	var row: Dictionary = cards.toggle(on_target, off_target, I18n.t(title), value, y)
	_tips[row.target] = I18n.t(on_tip) if on_tip == off_tip else I18n.t("On") + " · " + I18n.t(on_tip) + "\n" + I18n.t("Off") + " · " + I18n.t(off_tip)

## Choices side by side at the end of a row, each [target, name, hint, current].
func _photo_choices(title: String, options: Array, width: float, y: float) -> void:
	cards.plate(y)
	cards.title(I18n.t(title), y, cards.right - cards.left - cards.PAD * 2.0 - width - 0.02)
	var end: float = cards.right - cards.PAD
	for index in options.size():
		var option: Array = options[index]
		_button(option[0], I18n.t(option[1]), Vector2(end - width + (index + 0.5) * width / options.size(), y), Vector2(width / options.size() - 0.012, minf(0.075, cards.pitch)))
		_fit_caption(_buttons.back(), TEXT_BODY)
		if option[3]: _buttons.back().base_color = SELECTED
		_tips[option[0]] = I18n.t(option[2])
	cards.segments(options.size(), width, end - width * 0.5)

func _refresh_photo_rotation(reset: Dictionary) -> void:
	var angle := wrapf(float(_state.get("screen_rotation", 0.0)), -180.0, 180.0)
	reset.angle_label.text = _rotation_caption(angle)
	_set_button_enabled(reset, not is_zero_approx(angle))

func _photo_depth_rows() -> Array:
	var rows := [[func(y: float) -> void: cards.link(PHOTO_STRENGTH, I18n.t("3D depth"), y, _depth_caption(), "next", _can_depth()), 1]]
	if _state.get("has_image", false) and int(_state.get("geometry", 0)) == 0 and not _state.get("native_stereo", false) and not _state.get("portrait_requested", false) and not _state.get("stereo", false):
		rows.append([func(y: float) -> void: cards.setting(I18n.t(DepthPosition.TITLE), DepthPosition.row(_state.get(DepthPosition.KEY, 0)), y), 1])
	if _state.get("depth_mode_choice", true):
		# Keep the existing action IDs. Smart occupies the first position on Space Pro.
		var order := [3, 0, 1, 2] if _state.get("smart_depth_choice", false) else [0, 1, 2]
		var modes := order.map(func(index: int) -> Array: return [PHOTO_DEPTH_MODE_BASE + index, DEPTH_MODES[index][1], DEPTH_MODES[index][2], str(_state.get("depth_mode", "progressive")) == DEPTH_MODES[index][0]])
		rows.append([func(y: float) -> void: _photo_choices("3D conversion", modes, 0.66, y), 1])
	var fills := range(FILL_MODES.size()).map(func(index: int) -> Array: return [PHOTO_FILL_BASE + index, FILL_MODES[index][1], FILL_MODES[index][2], str(_state.get("fill_mode", "fill")) == FILL_MODES[index][0]])
	rows.append([func(y: float) -> void: _photo_choices("2D to 3D effect", fills, 0.50, y), 1])
	rows.append([func(y: float) -> void: cards.setting(I18n.t(DepthEyes.TITLE), DepthEyes.choice(), y), 1])
	if str(_state.get("fill_mode", "fill")) == "stretch":
		rows.append([func(y: float) -> void: _photo_switch(DepthEdgeSteady.TITLE, PHOTO_STEADY_ON, PHOTO_STEADY_OFF, bool(_state.get("edge_steady", DepthEdgeSteady.DEFAULT)), y, DepthEdgeSteady.HINT, DepthEdgeSteady.HINT), 1])
	return rows

func _photo_browsing_rows() -> Array:
	var labels := {"cut": "Cut", "fade": "Crossfade", "wipe": "Soft wipe", "depth": "Depth dissolve", "slide": "Slide"}
	var effects: Array = []
	for effect in Photo.autoplay_effects():
		effects.append({"value":effect, "label":labels[effect]})
		if effect == "depth": effects.back().hint = "Near areas appear first; images without 3D depth crossfade"
	var transition := {"key":"autoplay_effect", "value":_state.get("autoplay_effect", "slide"), "dropdown":true,
		"hint":"Used for manual switching and autoplay", "choices":effects}
	var interval := {"key":"autoplay_interval", "value":_state.get("autoplay_interval", 5.0), "slider":true,
		"span":Vector3(3,30,1), "unit":"s", "decimals":0, "reset_value":5.0}
	var caches := [1, 2].map(func(count: int) -> Array: return [PHOTO_CACHE_ONE if count == 1 else PHOTO_CACHE_TWO, "1 each" if count == 1 else "2 each",
		"Upper limit per side. Actual 3D and portrait caching adapts to memory and rendering headroom.", int(_state.get("cache_each", 1)) == count])
	return [[func(y: float) -> void: cards.setting(I18n.t("Image transition"), transition, y), 1],
		[func(y: float) -> void: cards.setting(I18n.t("Autoplay interval"), interval, y), 1],
		[func(y: float) -> void: _photo_switch("Tap photo sides to switch", PHOTO_TAP_TURNS, PHOTO_TAP_TURNS, bool(_state.get("tap_turns", false)), y,
			"Tap the left or right side of a photo to switch, or the middle to show the controls. Comics and PDF pages always work this way.",
			"A tap on a photo shows the controls. Comics and PDF pages still turn when you tap their sides."), 1],
		[func(y: float) -> void: _photo_choices("Adjacent cache", caches, 0.34, y), 1]]

func _draw_gallery() -> void:
	var entries: Array = queue_provider.call() if queue_provider.is_valid() else []
	_gallery_start = clampi(_gallery_start, 0, maxi(0, entries.size() - 5))
	var background := _quad(Vector2(1.16, 0.23), Vector3(0, 0.465, 0.001), PANEL, 10)
	_pointer_panels.append(background)
	add_child(background); _decorations.append(background)
	_round(PHOTO_PAGE_BACK, "previous", Vector2(-0.64, 0.465), 0.075, _gallery_start > 0, false, I18n.t("Previous"))
	_round(PHOTO_PAGE_NEXT, "next", Vector2(0.64, 0.465), 0.075, _gallery_start + 5 < entries.size(), false, I18n.t("Next"))
	for i in mini(5, entries.size() - _gallery_start):
		var entry: Dictionary = entries[_gallery_start + i]
		var x := -0.44 + i * 0.22
		_button(PHOTO_THUMB + i, "", Vector2(x, 0.465), Vector2(0.2, 0.2), true, "image")
		var button: Dictionary = _buttons.back()
		if _gallery_start + i == int(_state.get("index", -1)): button.base_color = SELECTED
		_tips[PHOTO_THUMB + i] = str(entry.get("title", ""))
		var texture := preload("res://scripts/thumbnail_cache.gd").texture(str(entry.uri))
		if texture:
			var image := MeshInstance3D.new()
			var quad := QuadMesh.new(); quad.size = Vector2(0.18, 0.10125)
			image.mesh = quad
			var mat := _material(Color.WHITE, 14)
			mat.albedo_texture = texture
			image.material_override = mat; image.position.z = 0.005
			button.node.add_child(image)
		var title := str(entry.get("title",""))
		var suffix := ""
		if _state.get("camera_review",false):
			suffix = " · "+title.get_extension().to_upper()
			title = title.trim_prefix("Thru3D-").get_basename()
		var caption := _label(_fit_title(title, suffix, 0.18, 12), Vector3(0,-0.077,0.008),12,button.node)
		caption.modulate = MUTED

func stick_scroll(amount: float, delta: float) -> void:
	if online.opened:
		online.scroll(amount,delta); return
	if has_expanded_library():
		if not _controls_pointer_capture(): expanded_library.stick_scroll(amount, delta)
		return
	if choices.stick_scroll(amount, delta): return
	if not _gallery_open or absf(amount) < 0.7: return
	if Time.get_ticks_msec() < _scroll_after: return
	_scroll_after = Time.get_ticks_msec() + 200
	_gallery_start += -1 if amount > 0 else 1
	_draw()

var _scroll_after := 0
var _comic_preview_drawn_busy := false

func _comic_preview_busy(value: Dictionary) -> bool:
	return value.get("comic_speech", "idle") in ["preparing", "speaking"]

## Page foot of the modern comic pages: a line under the card, starting where its titles do.
func _comic_foot(text: String, y: float) -> Label3D:
	var label := _label(text, Vector3(cards.left + cards.PAD, y, 0.004), TEXT_AUX)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.modulate = MUTED
	return label

func _draw_comic_settings() -> void:
	_comic_preview_drawn_busy = _comic_preview_busy(_state)
	var busy := _comic_preview_drawn_busy
	var custom: bool = _state.get("comic_voice_kind", "preset") == "custom"
	var preview_available: bool = _state.get("comic_supported", false) and (not custom or not str(_state.get("comic_custom_voice", "")).is_empty())
	var settings := ComicSettings.rows(_state)
	var has_voice_row: bool = settings.any(func(row): return row.field.key in ["comic_voice", "comic_custom_voice"])
	var rows := []
	var needed := ComicSettings.Narration.Models.missing(_state, [ComicSettings.Narration.Models.READING])
	for row: Dictionary in settings:
		if row.field.key == "comic_enabled": row.field["switch"] = true
		if row.field.key != "comic_enabled" and not needed.is_empty(): continue # Nothing to set before the voice is here.
		if row.field.key == "comic_language" and _state.get("translation_enabled", false):
			# Reads the translation, so the language is chosen there.
			rows.append([func(y: float) -> void:
				cards.plate(y); cards.title(I18n.t("Translate to"), y)
				var target := _label({"zh-Hans": "简体中文", "zh-Hant": "繁體中文", "ja": "日本語", "en": "English"}.get(_state.get("translation_target", "zh-Hans"), ""), Vector3(cards.right - cards.PAD, y, 0.004), TEXT_BODY)
				target.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT; target.modulate = MUTED, 1])
		else: rows.append([func(y: float) -> void: cards.setting(I18n.t(row.title), row.field, y), 1])
		if custom and (row.field.key == "comic_custom_voice" or (not has_voice_row and row.field.key == "comic_voice_kind")):
			rows.append([func(y: float) -> void: cards.link(PHOTO_COMIC_MANAGE, I18n.t("My cloned voices"), y), 1])
	if not needed.is_empty():
		rows.append([func(y: float) -> void: DownloadCard.draw(self, Rect2(cards.left, y - cards.pitch * 0.5 - 0.05, cards.right - cards.left, 0.1), needed[0], ComicSettings.Narration.Models.KEY), 1])
		rows.append([func(_y: float) -> void: pass, 1])
	else: rows.append([func(y: float) -> void:
		var status := _photo_status()
		_status = cards.link(PHOTO_COMIC_PREVIEW, I18n.t("Stop preview" if busy else "Preview voice"), y, status if not status.is_empty() else " ", "stop" if busy else "play", busy or preview_available).get("value_label")
		_tips[PHOTO_COMIC_PREVIEW] = I18n.t("Stop preview" if busy else "Preview voice"), 1])
	_draw_comic_rows("Comic reading", rows, 0.03)

## A comic page of [rows], kept to one height; [foot] is what stays free beneath them.
func _draw_comic_rows(title: String, rows: Array, foot: float) -> void:
	const HEIGHT := 0.63
	var pitch: float = cards.fit_pitch(rows, HEIGHT - 0.11 - foot, PHOTO_PAGE_ROW)
	var height := 0.11 + rows.size() * pitch + foot
	_photo_page(title, height)
	# PlayerMenu already began this choice scope. Beginning a second scope here
	# resets the just-opened dropdown on every redraw (including pointer release).
	choices.bounds = Vector2(PHOTO_PAGE_TOP - height + 0.015, PHOTO_PAGE_TOP - 0.01)
	cards.pitch = pitch
	cards.flow(rows, PHOTO_PAGE_TOP - 0.11 - pitch * 0.5)
	cards.close()
	choices.finish()

func _draw_translation_settings() -> void:
	var source_languages := [{"value": "zh-Hans", "label": "简体中文"}, {"value": "zh-Hant", "label": "繁體中文"},
		{"value": "ja", "label": "日本語"}, {"value": "en", "label": "English"}]
	var languages := preload("res://scripts/comic_translation_protocol.gd").target_choices()
	var sources := [{"value": "auto", "label": "From OCR"}] + source_languages
	var rows := [
		{"title": "Online translation", "field": {"key": "translation_enabled", "switch": true, "value": _state.get("translation_enabled", false), "choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}]}},
		{"title": "Translate to", "field": {"key": "translation_target", "value": _state.get("translation_target", "zh-Hans"), "choices": languages}},
		{"title": "Source language", "field": {"key": "translation_source", "value": _state.get("translation_source", "auto"), "choices": sources}},
		{"title": "Text size", "field": {"key": "translation_size", "value": _state.get("translation_size", 1.0), "choices": [{"value": 0.85, "label": "Small"}, {"value": 1.0, "label": "Standard"}, {"value": 1.2, "label": "Large"}]}},
		{"title": "Translation style", "field": {"key": "translation_appearance", "value": _state.get("translation_appearance", "light"), "dropdown":true, "choices":[{"value":"light","label":"Black on white"},{"value":"dark","label":"White on black"}]}}]
	var lines := rows.map(func(row: Dictionary) -> Array: return [func(y: float) -> void: cards.setting(I18n.t(row.title), row.field, y), 1])
	lines.append([func(y: float) -> void:
		_status = cards.link(PHOTO_TRANSLATION_RETRY, I18n.t("Retry translation"), y, _translation_status(), "restart", _state.get("translation_enabled", false)).get("value_label"), 1])
	_draw_comic_rows("Comic translation", lines, 0.065)
	_comic_foot(I18n.t("Recognized text is sent to Microsoft"), _backdrop.position.y - _backdrop.mesh.size.y * 0.5 + 0.035)

func _translation_status() -> String:
	if not _state.get("translation_enabled", false): return I18n.t("Off")
	var status: String = _state.get("translation_state", "waiting")
	var count := int(_state.get("translation_count", 0))
	var total := int(_state.get("translation_total", 0))
	if status == "translating": return I18n.t("Translating… %d/%d") % [count, total]
	if status == "error": return I18n.t("Translation unavailable · original shown")
	if status == "partial": return I18n.t("Translated %d/%d · retry available") % [count, total]
	if status == "ready": return I18n.t("Translated dialogues: %d") % count
	return I18n.t({"recognizing": "Reading page…", "no_dialogue": "No stable dialogue", "unsupported": "Flat images only", "unavailable": "Comic reading unavailable", "ready": "No translation needed"}.get(str(_state.get("comic_state", "")), "Reading page…"))

func _activate(target: int) -> void:
	# Camera playback has no originating library page. Its folder button
	# opens the published camera files instead of the last unrelated folder.
	if target==100 and _state.get("camera_review",false): target = PHOTO_GALLERY
	_consume_sample_control(target)
	if _confirm_detail and target not in [PHOTO_SPLAT_CONFIRM, PHOTO_SPLAT_CANCEL]:
		_confirm_detail = false
	if target == 11 and section == 0:
		_expanded_photo_group = PHOTO_PICTURE_GROUP
	if target >= PHOTO_PICTURE_GROUP and target <= PHOTO_READING_GROUP:
		choices.reset()
		section = 1; _expanded_photo_group = target
		refresh()
		return
	if target == CLOSE and (section != 0 or not _adjustment.is_empty()):
		# Close takes away the panel it stands on, not the whole menu.
		_reset_navigation(); refresh()
		return
	if _adjustment == "photo_view" and target in [MIRROR_HORIZONTAL, MIRROR_VERTICAL, MIRROR_RESET]:
		_activate_mirror(target); refresh_values(); return
	if _adjustment == "photo_view" and target in [SCREEN_PUSH, SCREEN_PUSH + 1]:
		if (target == SCREEN_PUSH + 1) != bool(_state.get("screen_push_grows", false)):
			setting_requested.emit("screen_push_grows", target == SCREEN_PUSH + 1)
		refresh(); return
	if target == PHOTO_AUTOPLAY: action_requested.emit("photo_autoplay"); refresh(); return
	if target in [PHOTO_STEADY_ON, PHOTO_STEADY_OFF]:
		setting_requested.emit("photo_edge_steady", target == PHOTO_STEADY_ON); refresh(); return
	if target in [PHOTO_GROUND_VERTICAL_ON, PHOTO_GROUND_VERTICAL_OFF]:
		setting_requested.emit("ground_vertical", target == PHOTO_GROUND_VERTICAL_ON); refresh(); return
	if target == PHOTO_TAP_TURNS:
		setting_requested.emit("photo_tap_turns", not _state.get("tap_turns", false)); refresh(); return
	if target in [GRIP_ROTATION_OFF, GRIP_ROTATION_ON]:
		setting_requested.emit("grip_rotation", target == GRIP_ROTATION_ON); refresh(); return
	if target == PHOTO_ROTATION_RESET:
		adjustment_requested.emit("screen_rotation", 0.0); refresh(); return
	if target == PHOTO_TRANSLATION: _adjustment = "comic_translation"; refresh(); return
	if target == PHOTO_TRANSLATION_RETRY: action_requested.emit("translation_retry"); return
	if target == PHOTO_COMIC: action_requested.emit("comic_toggle"); return
	if target == PHOTO_COMIC_VOICE: _adjustment = "comic_voice"; refresh(); return
	if target == PHOTO_COMIC_PREVIEW: action_requested.emit("comic_stop" if _comic_preview_busy(_state) else "comic_preview"); return
	if target == PHOTO_COMIC_MANAGE: action_requested.emit("comic_voices"); return
	if _adjustment in ["comic_voice", "comic_translation"] and target == PHOTO_ADJUST_BACK:
		choices.reset(); _adjustment = ""; refresh(); return
	if _state.get("archive_mode", false) and (target in [PHOTO_GALLERY, PHOTO_SHUFFLE] or target in [PHOTO_LAYOUT_BASE + 1, PHOTO_LAYOUT_BASE + 2, PHOTO_LAYOUT_BASE + 3]): return
	if _activate_slider_reset_in_wrap(target) or _activate_wrap(target): return
	if target in [SPACE_LOCK, MODE_REUSE] or _adjustment == "bar_transparency": super._activate(target); return
	if target==PHOTO_STATIC:
		action_requested.emit("photo_static"); refresh()
		return
	if target in [PHOTO_CACHE_ONE, PHOTO_CACHE_TWO]:
		setting_requested.emit("photo_cache_each", 1 if target == PHOTO_CACHE_ONE else 2); refresh(); return
	if target >= PHOTO_DEPTH_MODE_BASE and target < PHOTO_DEPTH_MODE_BASE + DEPTH_MODES.size():
		if DEPTH_MODES[target - PHOTO_DEPTH_MODE_BASE][0] == "smart" and not _state.get("smart_depth_choice", false): return
		setting_requested.emit("photo_depth_mode", DEPTH_MODES[target - PHOTO_DEPTH_MODE_BASE][0]); refresh(); return
	if target >= PHOTO_FILL_BASE and target < PHOTO_FILL_BASE + FILL_MODES.size():
		setting_requested.emit("photo_fill_mode", FILL_MODES[target - PHOTO_FILL_BASE][0]); refresh(); return
	if target==PHOTO_SPATIAL:
		var operation:="photo_spatial_on" if _depth_open else "photo_spatial"
		_mode_open=false; action_requested.emit(operation); refresh(); return
	if target==PHOTO_ONLINE: action_requested.emit("online_panoramas"); return
	if online.activate(target): return
	if target==PHOTO_SAVE: action_requested.emit("save_pictures"); refresh_values(); return
	if target == FAVORITE:
		favorite_requested.emit(); refresh_values(); return
	if _activate_footer(target): return
	if _activate_slider_reset(target): return
	if _activate_depth_off(target): return
	if _adjustment == "color_grade":
		_activate_color_grade(target); return
	if target == PHOTO_COLOR:
		if not _state.get("has_image", false): return
		_close_depth_slider(); _mode_open = false; _gallery_open = false
		_grade_page = 0; _adjustment = "color_grade"; refresh(); return
	if _adjustment == "photo_curve":
		_finish_adjustment()
		if target == CLOSE: dismiss(); return
		if target == PHOTO_ADJUST_BACK: _adjustment = ""
		refresh(); return
	if target == PHOTO_AUDIO:
		action_requested.emit("music_open"); return
	if target > PHOTO_WALL_ROWS and target <= PHOTO_WALL_ROWS + 3:
		_layout_open = false; _wall_rows_open = false
		action_requested.emit("photo_wall_rows_%d" % (target - PHOTO_WALL_ROWS))
		refresh(); return
	if target in [PHOTO_MAGAZINE_ORDER, PHOTO_MAGAZINE_ORDER + 1]:
		_layout_open = false; _magazine_order_open = false
		action_requested.emit("photo_magazine_ltr" if target == PHOTO_MAGAZINE_ORDER else "photo_magazine_rtl")
		refresh(); return
	if target >= PHOTO_LAYOUT_BASE and target < PHOTO_LAYOUT_BASE + 5:
		_magazine_order_open = target == PHOTO_LAYOUT_BASE + 4
		if _magazine_order_open:
			_wall_rows_open = false
			# Enter immediately using the saved reading direction; the picker only adjusts it.
			if int(_state.get("layout", 0)) != 4: action_requested.emit("photo_layout_4")
			refresh(); return
		if target == PHOTO_LAYOUT_BASE + 2:
			_wall_rows_open = true; refresh(); return
		_layout_open = false
		_wall_rows_open = false
		action_requested.emit("photo_layout_%d" % (target - PHOTO_LAYOUT_BASE))
		refresh(); return
	if target == PHOTO_LAYOUT:
		_magazine_order_open = false
		_wrap_open = false
		_wall_rows_open = false
		_layout_open = not _layout_open; _gallery_open = false; _mode_open = false; _close_depth_slider()
		refresh(); return
	if target == PHOTO_SPLAT_CANCEL:
		if _confirm_detail:
			_confirm_detail = false
		elif _panorama_loading(): action_requested.emit("photo_panorama_cancel")
		elif _state.get("splat_requested", false):
			action_requested.emit("photo_splat_cancel")
		refresh(); return
	if target == PHOTO_SPLAT_CONFIRM and _panorama_missing(_state):
		if _confirm_detail and _same_splat_photo(_read_state()): action_requested.emit("photo_panorama_download")
		_confirm_detail = false
		refresh(); return
	if target in [PHOTO_SPLAT, PHOTO_SPLAT_DETAIL, PHOTO_SPLAT_CONFIRM]:
		var detail: Dictionary = _state.get("splat_model", {})
		if not _state.get("splat_available", false) or _state.get("splat_requested", false): return
		if target == PHOTO_SPLAT and _state.get("portrait_enabled", false) and not detail.is_empty(): return
		if target == PHOTO_SPLAT_CONFIRM:
			if not _confirm_detail or not _same_splat_photo(_read_state()):
				_confirm_detail = false
				refresh(); return
			_confirm_detail = false
		elif target == PHOTO_SPLAT_DETAIL:
			if detail.is_empty(): return
			if detail.state != "ready":
				_confirm_photo = _splat_photo(_state)
				_confirm_detail = true
				refresh(); return
		_layout_open = false; _gallery_open = false; _mode_open = false; _close_depth_slider()
		action_requested.emit("photo_splat" if target == PHOTO_SPLAT else "photo_splat_detail")
		refresh(); return
	if target == PHOTO_PORTRAIT:
		_layout_open = false; _gallery_open = false; _mode_open = false; _close_depth_slider()
		action_requested.emit("photo_portrait"); refresh(); return
	if target == PHOTO_SHUFFLE:
		action_requested.emit("photo_shuffle"); refresh(); return
	if target == PHOTO_RETURN:
		action_requested.emit("photo_return"); refresh(); return
	_layout_open = false
	if _adjustment == "photo_view":
		_finish_adjustment()
		if target == CLOSE:
			dismiss()
			return
		if target == PHOTO_ADJUST_BACK: _adjustment = ""
		elif target == SPATIAL_FOV and _state.get("spatial_fov_available", false): action_requested.emit("spatial_match_fov")
		refresh()
		return
	if target == PHOTO_ADJUST:
		_close_depth_slider()
		_mode_open = false
		_gallery_open = false
		section = 0
		_adjustment = "photo_view"
		refresh()
		return
	if target in [PHOTO_DEPTH, PHOTO_STRENGTH] and _can_depth() and _panorama_missing(_state):
		section = 0; _gallery_open = false
		# Nothing to ask while it loads, or before the headset's GPU is known a moment after the start.
		if not _panorama_loading() and int(_state.panorama_model.size) > 0:
			_confirm_photo = _splat_photo(_state); _confirm_detail = true
		refresh(); return
	if target in [PHOTO_DEPTH, PHOTO_STRENGTH]:
		section = 0
		_gallery_open = false
		_toggle_depth_slider()
		return
	_close_depth_slider()
	match target:
		CLOSE: dismiss()
		100: recent_requested.emit()
		107: action_requested.emit("stop")
		108: action_requested.emit("recenter")
		10, 11, 12: section = target - 10
		MODE: _mode_open = not _mode_open; _gallery_open = false
		PHOTO_PREVIOUS: action_requested.emit("photo_previous")
		PHOTO_ANIMATION: action_requested.emit("photo_animation")
		PHOTO_NEXT: action_requested.emit("photo_next")
		PHOTO_INSPECT: action_requested.emit("photo_inspect")
		PHOTO_RESET: action_requested.emit("photo_fit")
		PHOTO_CURVE: _adjustment = "photo_curve"
		PHOTO_PAGE_BACK: _gallery_start -= 5
		PHOTO_PAGE_NEXT: _gallery_start += 5
		PHOTO_BACKGROUND: action_requested.emit("global_background")
		PHOTO_GALLERY:
			_gallery_open = not _gallery_open; _mode_open = false
			_gallery_start = maxi(0, int(_state.get("index", 0)) - 2)
		_:
			if _lit_modes.has(target): action_requested.emit("lock_mode")
			elif target >= MODE_PROJECTION and target < MODE_PROJECTION + 4: action_requested.emit("projection_%d" % (target - MODE_PROJECTION))
			elif target == MODE_STEREO: action_requested.emit("stereo_2d")
			elif target == MODE_STEREO + 1: action_requested.emit("stereo_sbs")
			elif target == MODE_STEREO + 2: action_requested.emit("eyes")
			elif target == MODE_STEREO + 3: action_requested.emit("depth")
			elif target == MODE_STEREO + 4: action_requested.emit("stereo_tb")
			elif target >= MODE_LENS and target < MODE_LENS + 4: action_requested.emit("fov_%d" % LENS_FOVS[target - MODE_LENS])
			elif target >= PHOTO_THUMB and target < PHOTO_THUMB + 5:
				if _state.get("camera_review",false): _gallery_open = false
				action_requested.emit("photo_index_%d" % (_gallery_start + target - PHOTO_THUMB))
	refresh()

func _inspect_tip() -> String:
	return I18n.t("Inspect") + "  %.1f×" % float(_state.get("inspect_magnification", Photo.DEFAULT_MAGNIFICATION))

func _fitted_photo_status() -> String:
	if _adjustment == "comic_translation": return _fit_title(_translation_status(), "", 0.50, TEXT_AUX)
	if _adjustment == "comic_voice": return _fit_title(_photo_status(), "", 0.50, TEXT_AUX)
	if section == 0 and _adjustment.is_empty(): return _fit_title(_photo_status(), "", .63, 15)
	return _photo_status()

func _photo_status() -> String:
	var detail: Dictionary = _state.get("splat_model", {})
	if _panorama_missing(_state):
		if _panorama_loading(): return I18n.t("Downloading panorama 3D model… %s") % ("%d%%" % int(_state.panorama_model.percent))
		if _confirm_detail: return I18n.t("Panorama 3D model (%s MB) · Select the checkmark to download and convert") % _state.panorama_model.size
	if _confirm_detail: return I18n.t("Portrait model (%s MB) · Select the checkmark to download and convert") % detail.size
	if _state.get("splat_requested", false):
		if detail.get("detail", false) and detail.state == "loading":
			return I18n.t("Downloading portrait model… %s") % ("%d%%" % int(detail.percent))
		var portrait: bool = detail.get("detail", false) or _state.get("portrait_enabled", false)
		return I18n.t("Creating 3D portrait model…" if portrait else "Creating 3D scene model…")
	if not str(_state.get("background_notice","")).is_empty(): return I18n.t(str(_state.background_notice))
	if _adjustment == "comic_translation" or (_adjustment != "comic_voice" and _state.get("translation_enabled", false)):
		return _translation_status()
	if _adjustment == "comic_voice" or _state.get("comic_enabled", false):
		if _state.get("comic_enabled", false) and _state.get("comic_voiceless", false): return I18n.t("No voice for this language")
		if _state.get("comic_speech") == "preparing": return I18n.t("Preparing speech…")
		if _state.get("comic_speech") == "speaking": return I18n.t("Reading dialogue…")
		if _state.get("comic_speech") == "error": return I18n.t("Unable to read dialogue")
	if _state.get("comic_enabled", false):
		if _state.get("comic_state") == "ready" and int(_state.get("comic_ready_audio", 0)) == 0: return I18n.t("Preparing speech…")
		if _state.get("comic_state") == "ready": return I18n.t("Readable dialogues: %d") % int(_state.get("comic_readable", 0))
		if _state.get("comic_state") == "no_dialogue" and int(_state.get("comic_candidates", 0)) > 0: return I18n.t("Dialogue needs verification")
		var comic_caption: String = {"recognizing": "Reading page…", "ready": "Point to read", "unavailable": "Comic reading unavailable", "unsupported": "Flat images only", "no_dialogue": "No stable dialogue", "speech_error": "Unable to read dialogue"}.get(str(_state.get("comic_state", "")), "")
		if not comic_caption.is_empty(): return I18n.t(comic_caption)
	if not str(_state.get("spatial_error","")).is_empty(): return I18n.t(str(_state.spatial_error))
	if _state.get("spatial_requested",false): return I18n.t("Spatial view" if _state.get("spatial_ready",false) else "Preparing spatial view")
	if not _favorite_notice.is_empty(): return I18n.t(_favorite_notice)
	var saved: Dictionary=_state.get("pictures_save",{})
	if saved.get("state")=="saving": return I18n.t("Saving original image")
	if saved.get("state")=="error": return I18n.t("Could not save image")
	if not str(_state.get("portrait_warmup", "")).is_empty(): return I18n.t(str(_state.portrait_warmup))
	if not str(_state.get("loading_caption", "")).is_empty(): return str(_state.loading_caption)
	if not str(_state.get("portrait_error", "")).is_empty(): return I18n.t(str(_state.portrait_error))
	if _state.get("portrait_requested",false):
		if _state.get("portrait_enabled",false) and not is_equal_approx(float(_state.get("render_strength",-1)),float(_state.get("depth_strength",1))): return I18n.t("Preparing 3D")
		return I18n.t("Portrait passthrough" if _state.get("portrait_enabled",false) else "Preparing portrait")
	if _state.get("directory_loading", false): return I18n.t("Loading images")
	if not str(_state.get("directory_error", "")).is_empty(): return I18n.t(str(_state.directory_error))
	if _state.get("loading", false): return I18n.t(("First use: preparing the model" if _state.get("depth_cold", false) else "Preparing 3D") if _state.get("preparing_depth", false) else "Loading image")
	if not str(_state.get("error", "")).is_empty(): return I18n.t(str(_state.error))
	if (int(_state.get("geometry",0))==0 or _state.get("depth_panorama",false)) and not _state.get("stereo",false) and not str(_state.get("depth_error", "")).is_empty(): return I18n.t(str(_state.depth_error))
	if not str(_state.get("panorama_detail_error", "")).is_empty(): return I18n.t(str(_state.panorama_detail_error))
	if _state.get("animation_failed",false): return I18n.t("Animation unavailable")
	if _state.get("raw_preview",false): return I18n.t("Preview")+" · "+str(_state.get("source_size",""))
	if _state.get("native_stereo",false): return I18n.t("Static 3D")
	if _state.get("depth_requested", false) and not _state.get("depth_enabled", false) and _state.get("depth_cold", false): return I18n.t("First use: preparing the model")
	if _state.get("depth_requested", false): return I18n.t("3D on" if _state.get("depth_enabled", false) else "Preparing 3D")
	return str(_state.get("source_size", ""))

## The ring round the 3D icon while a conversion runs (as the video bar's).
func _depth_preparing() -> bool:
	return _panorama_loading() or _state.get("has_image", false) and _state.get("depth_requested", false) and not _state.get("depth_enabled", false) 		and str(_state.get("depth_error", "")).is_empty()

func _matte_preparing() -> bool:
	return _state.get("portrait_requested", false) and not _state.get("portrait_enabled", false) and str(_state.get("portrait_error", "")).is_empty()

func _update_highlights() -> void:
	if _tips.has(PHOTO_INSPECT) and not _wrapping(): _tips[PHOTO_INSPECT] = _inspect_tip()
	super._update_highlights()

func _surface_color(button: Dictionary, color: Color) -> Color:
	if button.has("card_row") and not button.enabled: return button.base_color
	if button.enabled and highlighted_targets().has(button.target): return color
	if button.target == PHOTO_AUTOPLAY and _state.get("autoplay_enabled", false): return SELECTED
	if (button.target == PHOTO_INSPECT and _state.get("inspect", false)) or (button.target == PHOTO_DEPTH and (_state.get("depth_requested", false) or _state.get("native_stereo",false))):
		return SELECTED
	if button.target == PHOTO_PORTRAIT and button.enabled and _state.get("portrait_requested",false):
		return UiTheme.color("selected")
	return color
