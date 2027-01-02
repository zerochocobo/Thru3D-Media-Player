extends RefCounted
## Home of the subtitle tool: add films at the top, one card per whole-film task, and the
## translator and background rule beneath. Progress moves in place; the page is rebuilt only
## when what it is made of changes.
const I18n := preload("res://scripts/i18n.gd")
const Tasks := preload("res://scripts/subtitle_tasks.gd")
const TaskRows := preload("res://scripts/subtitle_task_rows.gd")
const Service := preload("res://scripts/translation_service.gd")
const Live := preload("res://scripts/live_interpretation.gd")
const Targets := preload("res://scripts/comic_translation_protocol.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const BASE := 28300
const ADD := BASE
const SOURCE := BASE + 1
const TARGET := BASE + 2
const SERVICE := BASE + 3
const POLICY := BASE + 4
const PAUSE := BASE + 5
const CLEAR := BASE + 6
const PREVIOUS := BASE + 7
const NEXT := BASE + 8
const CARD := BASE + 20
const PER_SHEET := 6
const CARD_SIZE := Vector2(0.433, 0.315)
const BAR_WIDTH := 0.393

var menu: Node3D
# The settings page owns this page; its back-reference must not keep both alive.
var _owner: WeakRef
var owner: RefCounted:
	get: return _owner.get_ref() as RefCounted
var sheet := 0
var _actions := {}
var _live := {}
var _shape := ""
## "Add films" is waiting on the download it was missing.
var _adding := false

func _init(host: Node3D, settings: RefCounted) -> void:
	menu = host; _owner = weakref(settings)

func defaults() -> Dictionary:
	return menu.settings_provider.call().get("subtitle_defaults", {}) if menu.settings_provider.is_valid() else {}

func supported() -> bool:
	return Methods.supports(menu.platform, "subtitle_tasks_request")

## What a film will be translated into: nothing when only the original is asked for.
static func target_of(state: Dictionary) -> String:
	return str(state.get("listening_target", "")) if state.get("subtitle_task_mode", "original") == "translated" else ""

static func target_choices() -> Array:
	return [{"value": "", "label": "No translation"}] + Targets.target_choices()

static func choice_label(options: Array, value: Variant, fallback: String = "") -> String:
	for option: Dictionary in options:
		if option.value == value: return str(option.label) if option.get("literal", false) else I18n.t(str(option.label))
	return fallback

static func actions(job: Dictionary) -> Array:
	var state := str(job.get("state", "queued"))
	if state == "complete":
		var done := []
		if not str(job.get("uri", "")).is_empty(): done.append({"operation": "play", "icon": "play", "tip": "Play"})
		if job.get("savable", false) and not job.get("saving", false): done.append({"operation": "save", "icon": "save", "tip": "Save beside video"})
		# The recognized text stays; whoever translates now does this language again.
		if not str(job.get("target", "")).is_empty() and not job.get("saving", false): done.append({"operation": "retranslate", "icon": "translate", "tip": "Translate again"})
		return done + [{"operation": "remove", "icon": "trash", "tip": "Remove"}]
	if state == "cancelled": return [{"operation": "resume", "icon": "play", "tip": "Resume"}, {"operation": "remove", "icon": "trash", "tip": "Remove"}]
	var first := {"operation": "pause", "icon": "pause", "tip": "Pause"}
	if state == "error": first = {"operation": "retry", "icon": "refresh", "tip": "Retry"}
	elif state == "paused": first = {"operation": "resume", "icon": "play", "tip": "Resume"}
	return [first, {"operation": "first", "icon": "arrow_up", "tip": "Move to front"}, {"operation": "cancel", "icon": "close", "tip": "Cancel"}]

static func progress(job: Dictionary) -> float:
	if job.get("state", "") == "complete": return 1.0
	if job.get("state", "") == "translating": return clampf(float(job.get("translated", 0)) / maxf(1, float(job.get("total", 0))), 0.0, 1.0)
	return clampf(float(job.get("progress", 0)) / 100.0, 0.0, 1.0)

static func detail(job: Dictionary) -> String:
	var text := Tasks.caption(job)
	if job.get("state", "") == "listening" and float(job.get("speed", 0)) > 0: text += " · %.1f×" % float(job.speed)
	if job.get("state", "") == "complete":
		# What saving did is the news on a finished card. A failure stands alone so that it can
		# be read whole; the file names are on the save button.
		if job.get("saving", false) or save_failed(job): return TaskRows.outcome(job).trim_prefix(" · ")
		if not str(job.get("saved", "")).is_empty(): text = I18n.t("Saved")
		text += " · " + Live.language_name(str(job.get("language", "")))
		if not str(job.get("target", "")).is_empty(): text += " → " + choice_label(target_choices(), str(job.target), str(job.target))
	return text

## What the card has room for: of a finished film, both languages matter more than the word before them.
func line_of(job: Dictionary) -> String:
	var text := detail(job)
	var wide: bool = job.get("state", "") == "complete" and menu.text_width(text, line_size(text)) > BAR_WIDTH
	return text.get_slice(" · ", 1) if wide and " → " in text else text

static func save_failed(job: Dictionary) -> bool:
	return not str(job.get("save_error", "")).is_empty() and str(job.get("saved", "")).is_empty()

## Under the save button's name: what the last save left, one file to a line.
static func save_note(job: Dictionary) -> String:
	var note := TaskRows.outcome(job).trim_prefix(" · ")
	if not str(job.get("saved", "")).is_empty(): note = I18n.t("Saved") + "\n" + str(job.saved).replace(", ", "\n")
	return note

func _tone(job: Dictionary) -> Color:
	if job.get("state", "") == "error" or save_failed(job): return UiTheme.color("danger")
	return menu.ACCENT if job.get("state", "") == "complete" else menu.MUTED

func _summary(state: Dictionary) -> Array:
	var report: Dictionary = state.get("subtitle_tasks", {})
	var policy: String = "Only while idle" if state.get("subtitle_task_policy", "playback") == "idle" else "Playback first"
	return [report.get("paused", false), int(report.get("adding", 0)), str(report.get("add_error", "")),
		film_label(state), target_of(state), policy, _translator_label(), supported()]

## What the page is built from. Numbers that only move (percent, speed, lines done) are left out.
func shape(state: Dictionary) -> String:
	var cards := []
	for job: Dictionary in state.get("subtitle_tasks", {}).get("jobs", []):
		cards.append([str(job.get("id", "")), str(job.get("title", "")), str(job.get("state", "")), actions(job).map(func(action): return action.operation), _tone(job), save_note(job)])
	return str([sheet, _summary(state), cards])

func draw() -> void:
	_actions.clear(); _live.clear()
	var state := defaults()
	var report: Dictionary = state.get("subtitle_tasks", {})
	var jobs: Array = report.get("jobs", [])
	var adding := int(report.get("adding", 0))
	_shape = shape(state)
	if not jobs.is_empty():
		var paused: bool = report.get("paused", false)
		menu._round(PAUSE, "play" if paused else "pause", Vector2(0.60, 0.46), 0.062, true, false, I18n.t("Resume all" if paused else "Pause all"))
		menu._round(CLEAR, "trash", Vector2(0.68, 0.46), 0.062, true, false, I18n.t("Clear finished tasks"))
	_draw_add(state, jobs, adding)
	var slots := []
	if adding > 0: slots.append({"reading": adding})
	slots.append_array(jobs)
	var sheets := maxi(1, int(ceil(slots.size() / float(PER_SHEET))))
	sheet = clampi(sheet, 0, sheets - 1)
	if slots.is_empty():
		menu._icon("subtitle", Vector3(0.13, 0.02, 0.004), 0.11, menu.MUTED)
		menu._label(I18n.t("Add a film to make its subtitles offline"), Vector3(0.13, -0.085, 0.004), menu.TEXT_BODY).modulate = menu.MUTED
	for position in mini(PER_SHEET, slots.size() - sheet * PER_SHEET):
		var centre := Vector2(0.13 + (position % 3 - 1) * 0.4535, 0.14 - int(position / 3) * 0.335)
		var slot: Dictionary = slots[sheet * PER_SHEET + position]
		if slot.has("reading"): _draw_reading(centre, int(slot.reading))
		else: _draw_card(position, slot, centre)
	_draw_status(state, sheets)

func _panel(size: Vector2, centre: Vector2) -> MeshInstance3D:
	var node: MeshInstance3D = menu._quad(size, Vector3(centre.x, centre.y, 0.0012), Color(UiTheme.color("placeholder"), 0.42), 11)
	menu._style_face(node, menu.Finish.BUTTON)
	node.material_override.set_shader_parameter("corner_radius", 0.022)
	menu.add_child(node); menu._decorations.append(node)
	return node

## The language of whole films with the headset's version of it, whatever live captions use.
static func film_label(state: Dictionary) -> String:
	return Live.speech_label(state.merged({"listening_model": state.get("listening_film_model", state.get("listening_model", ""))}, true))

## True while the language listened to has no model here yet.
static func lacks_model(state: Dictionary) -> bool:
	var speech: Dictionary = state.get("listening_speech", {})
	return speech.get("languages", []).any(func(row): return row.value == state.get("listening_source", "ja") and not row.get("films", row.ready))

func _draw_add(state: Dictionary, jobs: Array, adding: int) -> void:
	menu._button(ADD, I18n.t("Add films"), Vector2(-0.405, 0.355), Vector2(0.27, 0.068), supported(), "", true)
	menu._button(SOURCE, menu._fit_title(film_label(state) + (" ↓" if lacks_model(state) else ""), "", 0.38, menu.TEXT_BODY), Vector2(-0.045, 0.355), Vector2(0.41, 0.068))
	menu._tips[SOURCE] = I18n.t("Speech language")
	menu._icon("next", Vector3(0.18, 0.355, 0.004), 0.03, menu.MUTED)
	menu._button(TARGET, menu._fit_title(choice_label(target_choices(), target_of(state), target_of(state)), "", 0.56, menu.TEXT_BODY), Vector2(0.50, 0.355), Vector2(0.60, 0.068))
	menu._tips[TARGET] = I18n.t("Translation")
	var failed := str(state.get("subtitle_tasks", {}).get("add_error", ""))
	var text := ""
	if adding == 0 and not failed.is_empty():
		text = Tasks.add_error_text(failed)
	elif not jobs.is_empty():
		var running := jobs.filter(func(job): return job.get("state", "") in ["listening", "translating"]).size()
		text = I18n.t("%d films · %d running") % [jobs.size(), running] if running > 0 else I18n.t("%d films") % jobs.size()
	if text.is_empty(): return
	var note: Label3D = menu._label(menu._fit_title(text, "", 0.50, menu.TEXT_AUX), Vector3(0.54, 0.46, 0.004), menu.TEXT_AUX)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	note.modulate = UiTheme.color("danger") if adding == 0 and not failed.is_empty() else menu.MUTED

func _draw_reading(centre: Vector2, count: int) -> void:
	_panel(CARD_SIZE, centre)
	menu._icon("refresh", Vector3(centre.x, centre.y + 0.03, 0.004), 0.06, menu.MUTED)
	menu._label(I18n.t("Reading %d films…") % count, Vector3(centre.x, centre.y - 0.05, 0.004), menu.TEXT_BODY).modulate = menu.MUTED

func _draw_card(position: int, job: Dictionary, centre: Vector2) -> void:
	_panel(CARD_SIZE, centre)
	var uri := str(job.get("uri", ""))
	var picture: Texture2D = menu.Thumbnails.texture(uri) if not uri.is_empty() else null
	var area: MeshInstance3D = menu._thumbnail_frame(Vector2(0.413, 0.12), Vector3(centre.x, centre.y + 0.0875, 0.004))
	menu.add_child(area); menu._decorations.append(area); menu._set_thumbnail(area, picture)
	var placeholder: MeshInstance3D = menu._icon("video", Vector3(centre.x, centre.y + 0.0875, 0.006), 0.05, menu.MUTED)
	placeholder.material_override.render_priority = 13; placeholder.visible = picture == null
	var left := centre.x - BAR_WIDTH * 0.5
	var title: Label3D = menu._label(menu._fit_title(str(job.get("title", "")), "", BAR_WIDTH, menu.TEXT_BODY), Vector3(left, centre.y + 0.004, 0.004), menu.TEXT_BODY)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var line: Label3D = menu._label("", Vector3(left, centre.y - 0.03, 0.004), menu.TEXT_AUX)
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; line.modulate = _tone(job)
	_write_line(line, line_of(job))
	var track: MeshInstance3D = menu._decoration(Vector2(BAR_WIDTH, 0.005), Vector2(centre.x, centre.y - 0.056), UiTheme.color("preview_track"))
	track.position.z = 0.004
	var fill: MeshInstance3D = menu._decoration(Vector2(BAR_WIDTH, 0.005), Vector2(centre.x, centre.y - 0.056), UiTheme.color("danger") if job.get("state", "") == "error" else menu.ACCENT)
	fill.position.z = 0.005; fill.material_override.render_priority = 13
	_live[str(job.get("id", ""))] = {"line": line, "fill": fill, "left": left}
	_set_fill(fill, left, progress(job))
	var choices := actions(job)
	for index in choices.size():
		var action: Dictionary = choices[index]
		var id := CARD + position * 4 + index
		_actions[id] = {"operation": str(action.operation), "id": str(job.get("id", "")), "uri": uri, "title": str(job.get("title", ""))}
		var tip := I18n.t(str(action.tip))
		if action.operation == "save" and not save_note(job).is_empty(): tip += "\n" + save_note(job)
		menu._round(id, str(action.icon), Vector2(left + 0.03 + index * 0.072, centre.y - 0.108), 0.06, true, false, tip)
		# Draw order follows distance from the eye, and the card's middle is nearer than its corner.
		var face: MeshInstance3D = menu._buttons.back().node
		face.material_override.render_priority = 12
		for child in face.get_children():
			if child is MeshInstance3D: child.material_override.render_priority = 13
		if index == 0 and not uri.is_empty():
			# The menu fills the picture in when it arrives.
			var button: Dictionary = menu._buttons.back()
			button.thumbnail_row = {"uri": uri}; button.thumbnail_area = area; button.thumbnail_placeholder = placeholder

## The size a card's state line is written at: one step smaller before anything is cut off.
func line_size(text: String) -> int:
	return menu.TEXT_AUX if menu.text_width(text, menu.TEXT_AUX) <= BAR_WIDTH else menu.TEXT_AUX - 1

func _write_line(label: Label3D, text: String) -> bool:
	var size := line_size(text)
	var fitted: String = menu._fit_title(text, "", BAR_WIDTH, size)
	if label.text == fitted and int(label.get_meta("line_size", 0)) == size: return false
	label.text = fitted; label.set_meta("line_size", size); menu.set_label_size(label, size)
	return true

func _set_fill(fill: MeshInstance3D, left: float, ratio: float) -> void:
	fill.visible = ratio > 0.0
	fill.mesh.size.x = maxf(0.001, BAR_WIDTH * ratio)
	fill.position.x = left + fill.mesh.size.x * 0.5

func _translator_label() -> String:
	if Service.ready(): return Service.label("film")
	return "Microsoft" if Service.choice() == "microsoft" else I18n.t("Not finished: subtitles go to Microsoft")

func _draw_status(state: Dictionary, sheets: int) -> void:
	var translator := _translator_label()
	menu._button(SERVICE, menu._fit_title(I18n.t("Translation") + " · " + translator, "", 0.55, menu.TEXT_BODY), Vector2(-0.245, -0.41), Vector2(0.59, 0.07))
	if Service.choice().is_empty(): menu._buttons.back().node.get_child(0).modulate = UiTheme.color("warning")
	menu._tips[SERVICE] = I18n.t("Translation service")
	var policy: String = "Only while idle" if state.get("subtitle_task_policy", "playback") == "idle" else "Playback first"
	menu._button(POLICY, menu._fit_title(I18n.t("Background processing") + " · " + I18n.t(policy), "", 0.49, menu.TEXT_BODY), Vector2(0.335, -0.41), Vector2(0.53, 0.07))
	if sheets <= 1: return
	menu._round(PREVIOUS, menu._back_icon(), Vector2(0.65, -0.41), 0.06, sheet > 0)
	menu._label("%d/%d" % [sheet + 1, sheets], Vector3(0.715, -0.41, 0.004), menu.TEXT_AUX).modulate = menu.MUTED
	menu._round(NEXT, "next", Vector2(0.78, -0.41), 0.06, sheet < sheets - 1)

## Moves the percent, the caption and the bar of each card where they stand. True when the
## page itself has to be drawn again.
func update() -> bool:
	var state := defaults()
	if shape(state) != _shape: return true
	var changed: Array[Node] = []
	for job: Dictionary in state.get("subtitle_tasks", {}).get("jobs", []):
		var card: Dictionary = _live.get(str(job.get("id", "")), {})
		if card.is_empty() or not is_instance_valid(card.line): continue
		if _write_line(card.line, line_of(job)): changed.append(card.line)
		var before: float = card.fill.mesh.size.x
		_set_fill(card.fill, card.left, progress(job))
		if not is_equal_approx(before, card.fill.mesh.size.x): changed.append(card.fill)
	if not changed.is_empty(): menu._repainted(changed)
	return false

func action(target: int) -> bool:
	if target < BASE or target >= CARD + PER_SHEET * 4: return false
	var state := defaults()
	match target:
		ADD:
			if not supported(): return true
			if lacks_model(state): _adding = true; owner.show_page("source"); return true
			menu.begin_film_picker()
		SOURCE, TARGET:
			_adding = false
			owner.show_page("source" if target == SOURCE else "target")
		SERVICE: owner.show_page("settings")
		POLICY: menu.setting_changed.emit("subtitle_task_policy", "playback" if state.get("subtitle_task_policy", "playback") == "idle" else "idle"); menu.refresh()
		PAUSE: menu.setting_changed.emit("subtitle_task_command", {"operation": "resume_all" if state.get("subtitle_tasks", {}).get("paused", false) else "pause_all"})
		CLEAR: menu.setting_changed.emit("subtitle_task_command", {"operation": "clear_done"})
		PREVIOUS, NEXT: sheet = maxi(0, sheet + (1 if target == NEXT else -1)); menu.refresh()
		_:
			if not _actions.has(target): return true
			var chosen: Dictionary = _actions[target]
			if chosen.operation == "play": menu.chosen.emit(str(chosen.uri), str(chosen.title))
			else: menu.setting_changed.emit("subtitle_task_command", {"operation": chosen.operation, "id": chosen.id})
	return true

## The languages a film can be translated into, as ordinary rows of the menu.
func choice_rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var current := target_of(defaults())
	for option: Dictionary in target_choices():
		result.append({"title": str(option.label) if option.get("literal", false) else I18n.t(str(option.label)), "icon": "check" if option.value == current else "next",
			"selected": option.value == current, "subtitle_pick": option.value})
	return result

## A press on the language page changed something. True when the films can be picked now.
func speech_chosen() -> bool:
	if not _adding or lacks_model(defaults()) or defaults().get("listening_speech", {}).get("busy", false): return false
	_adding = false
	menu.begin_film_picker()
	return true

## A language only looked at is dropped with its page; a download goes on.
func leave_speech() -> void:
	_adding = false
	menu.setting_changed.emit("listening_model", "dismiss")

func pick(target: String) -> void:
	if target.is_empty(): menu.setting_changed.emit("subtitle_task_mode", "original")
	else:
		menu.setting_changed.emit("listening_target", target)
		menu.setting_changed.emit("subtitle_task_mode", "translated")
