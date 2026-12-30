extends "res://scripts/ray_menu.gd"
## One modal ray surface for every mode. The parent menu stays intact while hidden.
signal close_requested
signal command(operation: String, value: Variant)
const PollTimer := preload("res://scripts/frame_section_timer.gd")
const Fields := preload("res://scripts/choice_fields.gd")
const SceneLibrary := preload("res://scripts/scene_import/scene_import_library.gd")
static var SELECTED: Color:
	get: return UiTheme.color("selected")
const TextInput := preload("res://scripts/system_text_input.gd")
const SceneBudget := preload("res://scripts/scene_import/scene_import_budget.gd")
const GalleryView := preload("res://scripts/scene_import/scene_gallery_view.gd")
const DecorView := preload("res://scripts/scene_import/scene_decor_view.gd")
const RoomView := preload("res://scripts/co_watch/room_view.gd")
const BUILTINS := [["wireframe","Wireframe space"],["aegean_terrace","Santorini Terrace"],["galaxy_concert","Galaxy Concert"],["magic_cottage","Wizard's Attic"],["cinema","Cinema"],["christmas_cabin","Christmas Cabin"],["private_beach","Private beach"],["belfast","Belfast sunset"],["morning","Morning sky"],
	["night","Milky Way panorama"],["dark","Dark background"],["passthrough","Passthrough"]]
const PREVIEWS := ["magic_cottage","christmas_cabin","galaxy_concert","aegean_terrace","cinema","private_beach","belfast","morning","night"]
## Built-in scenes that are modelled rooms, and the two that are no picture at all.
const BUILTIN_SCENES := ["cinema","private_beach","magic_cottage","christmas_cabin","galaxy_concert","aegean_terrace"]
const BUILTIN_PLAIN := ["dark","passthrough","wireframe"]
const SCREEN_LIGHT_LEVELS := [{"value":0.0,"label":"Off"},{"value":.5,"label":"Low"},{"value":1.0,"label":"Medium"},{"value":1.6,"label":"High"}]
const IMPORT_LIGHT_LEVELS := [{"value":0.0,"label":"Off"},{"value":.35,"label":"Low"},{"value":.7,"label":"Medium"},{"value":1.0,"label":"High"}]
const CARD := 200000
const BACK := 10100
const ADD := 10101
const MANAGE := 10102
const BULK := 10103
const REMOVE := 10104
const CONFIRM := 10105
const RENAME := 10106
const EDIT := 10107
const SAVE := 10108
const ADJUST := 10109
const CURRENT := 10110
const REVIEW := 10111
const APPROVE := 10112
const SKIP := 10113
const SELECT_ALL := 10114
const BEACH_SCREEN := 10115
const BEACH_APPLY := 10116
const BEACH_RESET := 10117
const HELP := 10118
const ISSUES := 10119
## What the add card offers once the viewer can add 3D scenes as well as panoramas.
const ADD_IMAGE := 10120
const ADD_SCENE := 10121
## The two pages of the requirements card.
const HELP_IMAGE := 10122
const HELP_SCENE := 10123
## Makes where the viewer stands the place an imported scene is entered.
const SET_ENTRY := 10124
## Opens the scenes offered for download.
const GALLERY := 10125
const COTTAGE_SCREEN := 10126
const COTTAGE_RESET := 10127
const SIZE_RESET := 10128
const CHOOSE_SEAT := 10129
const FREE_RESET := 10134
const EXIT_SCENE := 10132
const SeatMap := preload("res://scripts/environments/cinema_seat_map.gd")
var seat_map: SeatMap
const CottageFilm := preload("res://environments/magic_cottage/film_screen.gd")
const AtticSkins := preload("res://environments/magic_cottage/skins/catalog.gd")
const Wand := preload("res://scripts/book_wand.gd")
const ADDING_CARD := "adding"
var _followed := ""
## Set whenever the scene page is come to afresh: its list then turns to the scene in use.
var _locate := true
## The gallery keeps its place across visits: its page while the app runs, its first scene across restarts.
var gallery_page := 0
var gallery_anchor := ""
var gallery_placed := false
var gallery_category := ""
var gallery_film := ""
var collection_view := preload("res://scripts/scene_collection_view.gd").new()
var scene_import: Node
## The viewer's own models and pictures standing in a scene; absent where scenes cannot be imported.
var scene_decor: Node
var decor_animation_instance := 0
var drawing_instance := 0
var drawing_compass := {}
var pose_item := ""
## The room code being typed on the co-watch page.
var room_code := ""
var place_pose := ""
## The model file pressed in the file browser, while the menu asks what to do with it: {uri, title, bytes}.
var model_file := {}
const DECOR := 10139
const DRAWING := 10133
## A scene's settings page: from its top to the first row, between rows, and from the last row to
## its bottom (room for a slider's reading, the two buttons and their margin); never taller than this.
const ADJUST_HEAD := .25
const ADJUST_ROW := .13
const ADJUST_FOOT := .27
const ADJUST_TALLEST := 1.16
var screen_edit := preload("res://scripts/environments/private_beach_screen_edit.gd").new()
const BUILTIN_PREVIOUS := 10260
const BUILTIN_NEXT := 10261
## Atmosphere row: off, then the catalog's themes; how much falls; its recording on or off.
const Atmosphere := preload("res://scripts/atmosphere/atmosphere_catalog.gd")
const ATMOSPHERE := 10300
const ATMOSPHERE_AMOUNT := 10320
const ATMOSPHERE_SOUND := 10321
var styles := preload("res://scripts/screen_style_view.gd").new()
## The scene page ends in a row of ways into what goes with the scene.
## Numbered apart from every button above: a shared number sends the press to the other page.
const ENTRY_ATMOSPHERE := 10130
const ENTRY_MOOD := 10131
const ENTRY_ROW := .12
const ENTRY_HEIGHT := .075
var reveal_import_mode := ""
var library: Node
var state_provider: Callable
var decor_poll: Callable
var _decor_key := 0
var mode := "global"
var view := "scene"
var page := 0
var builtin_page := 0
var _new_builtins: Array = []
var _new_on_page: Array = []
var selected: Array = []
var bulk := false
var modal := ""
var draft := ""
var rename_id := ""
var choices := Fields.new(self)
var concert_colors := preload("res://scripts/environments/galaxy_concert/concert_colors.gd").new()
var editor := TextInput.new(self)
var _cards: Array = []
var _state := {}
var _scroll := 0.0
var _drag := {}
var _signature := 0
var _decor_load: Label3D
var _poll := 0.0
var _top := .71
var _bottom := -.71
var _notice := ""
var _help_return := ""
var _help_scene := true
var _issue_index := 0
## Turning ring on the card that is loading; it animates between refreshes.
var _spinner: Node3D
const SPINNER_DOTS := 10
const SPINNER_SPEED := 5.0
const LEFT := -.67
const RIGHT := .67
const CARD_SIZE := Vector2(.43,.28)
## One independently paged row of built-ins, then three personal cards beside Add.
const SCENE_CARD := Vector2(.32,.23)
const SCENE_COLUMNS := 4
const SCENE_PITCH := Vector2(.345,.24)
const SCENE_CUSTOM_PER_PAGE := SCENE_COLUMNS-1
## Scene page rhythm: the title-to-rule gap, rule-to-label, rule-to-first-card centre,
## and the gap from a card row to the next rule.
const SCENE_RULE := Vector4(.165,.05,.215,.035)
## The footer sits below the last rule; its button stays clear of the status line.
const SCENE_FOOTER := Vector2(.065,.12)

func _left(text: String, point: Vector2, size: int = TEXT_BODY, width: float = 1.30, ink: Color = Color(-1, -1, -1, -1), parent: Node = self) -> Label3D:
	var label:=_label(_fit_title(text,"",width,size),Vector3(point.x,point.y,.009),size,parent)
	label.horizontal_alignment=HORIZONTAL_ALIGNMENT_LEFT
	label.render_priority=13
	label.modulate=UiTheme.color("label") if ink.a < 0 else ink
	return label

## What the scene importer reports; empty where it is absent.
func _scene_state() -> Dictionary:
	var state: Variant=_state.get("scene_import")
	return state if state is Dictionary else {}

func _scene_row(id: String) -> Dictionary:
	for row in _scene_state().get("rows",[]):
		if str(row.id)==id: return row
	return {}

func _scene_active() -> bool:
	return mode=="global" and not str(_scene_state().get("active","")).is_empty()

func _uses_scene_light() -> bool:
	return _state.get("choice","") in ["cinema","private_beach"] and not _scene_active()

## Everything the viewer added, newest first: panoramas, and 3D scenes where they can be used
## (the model viewer only offers panoramas).
## A file still being copied in has a card on the main page only; there is nothing to manage yet.
func _custom_rows(everywhere: bool = false) -> Array:
	var rows: Array=library.rows()
	if mode=="global":
		for row in _scene_state().get("rows",[]):
			if everywhere and str(row.id)==ADDING_CARD: continue
			var item: Dictionary=row.duplicate(); item["scene"]=true; item["created"]=int(row.get("added",0)); rows.append(item)
	rows.sort_custom(func(a,b): return int(a.get("created",0))>int(b.get("created",0)))
	return rows

## After a scene file is picked: the main page, where its card leads the viewer's scenes.
func show_added_scene(reveal_import: bool = true) -> void:
	choices.reset()
	mode="global"; view="scene"; modal=""; bulk=false; selected.clear(); page=0; _followed=""
	if reveal_import: reveal_import_mode = mode
	refresh()

## After a thing is picked for decorating: its page, where its card and progress show.
func show_decor(choose_pose_for: String = "") -> void:
	choices.reset()
	mode="global"; view="decor"; bulk=false; selected.clear(); page=0
	pose_item = choose_pose_for
	place_pose = ""
	modal = "decor_pose" if not pose_item.is_empty() else ""
	refresh()

## A model file was pressed in the file browser: ask whether it is the scene or a thing in it.
func ask_model(file: Dictionary) -> void:
	choices.reset()
	model_file=file
	mode="global"; view="scene"; modal="model_file"; bulk=false; selected.clear(); refresh()

## The co-watch page: someone knocks, or the host's scene needs asking about.
func show_room() -> void:
	choices.reset()
	mode="global"; view="room"; modal=""; bulk=false; selected.clear(); refresh()

## Asked from the stance row under any menu: straight to the confirmation, over the scene's own page.
func ask_entry() -> void:
	choices.reset()
	mode="global"; view="adjust"; modal="entry"; bulk=false; selected.clear(); refresh()

## Asked from the shortcut beside the stance button: the settings of the scene in use.
func show_adjust() -> void:
	choices.reset()
	mode="global"; view="adjust"; modal=""; bulk=false; selected.clear(); refresh()

func show_seats(plan: Dictionary, direct: bool = false) -> void:
	if plan.is_empty() or view == "seats" or editor.active() or not modal.is_empty(): return
	seat_map = SeatMap.new(plan, view == "adjust" and mode == "global")
	seat_map.direct = direct
	choices.reset()
	mode="global"; view="seats"; bulk=false; selected.clear(); refresh()

## What is being done to the scene on its way in, in the viewer's language.
func _stage_text() -> String:
	var scenes:=_scene_state()
	var stage:=str(scenes.get("stage",""))
	if stage.is_empty(): return ""
	var progress:=float(scenes.get("stage_progress",-1.0))
	return I18n.t(stage)+(" %d%%"%roundi(progress*100.0) if progress>=0.0 else "…")

## The card that reads as chosen: a 3D scene in use stands in for the dark background beneath it.
func _chosen() -> String:
	if mode=="global":
		for key in ["pending","active"]:
			if not str(_scene_state().get(key,"")).is_empty(): return str(_scene_state()[key])
	var pending:=str(_state.get("pending",""))
	return pending if not pending.is_empty() else str(_state.get("selected",""))

const MILKY_WAY_CREDIT := "ESO/S. Brunier · CC BY 4.0 · "

func _sky_credit(id: String) -> String:
	if id=="night": return MILKY_WAY_CREDIT+I18n.t("Preview adapted")
	return ""

## Gallery and panorama credits remain in the picker. Galaxy Concert credits
## its modified panorama in About, alongside the full notice and licence.
func _credit() -> String:
	var chosen:=_chosen()
	for card in GalleryView.state(self).get("rows",[]):
		if not chosen.is_empty() and str(card.get("id",""))==chosen: return GalleryView.credit(card)
	return _sky_credit(chosen)

func _scene_status() -> String:
	var scenes:=_scene_state()
	var pending:=str(scenes.get("pending",""))
	if not pending.is_empty() and not _stage_text().is_empty(): return "%s · %s"%[str(_scene_row(pending).get("title","")),_stage_text()]
	if _scene_active() and not scenes.get("floor_ready",true): return I18n.t("Finding the floor…")
	return I18n.t(str(scenes.get("error","")))

func _selected_title() -> String:
	if _scene_active(): return str(_scene_row(str(_scene_state().active)).get("title",""))
	var id:=str(_state.get("selected",""))
	if library.assets.has(id): return str(library.assets[id].title)
	for item in BUILTINS:
		if item[0]==id: return I18n.t(item[1])
	return ""

func _danger(target: int,text: String,centre: Vector2,size: Vector2,enabled: bool) -> void:
	_button(target,text,centre,size,enabled)
	var button: Dictionary=_buttons.back()
	button.base_color=UiTheme.color("remove_surface") if enabled else TILE
	button.foreground=UiTheme.color("remove_ink") if enabled else MUTED
	button.node.material_override.set_shader_parameter("surface_color",button.base_color)
	for child in button.node.get_children():
		if child is Label3D: child.modulate=button.foreground

func _ready() -> void:
	super()
	choices.changed.connect(_choice_changed)
	choices.previewed.connect(_choice_previewed)

func _choice_previewed(key: String, value: Variant) -> void:
	if concert_colors.edits(key):
		concert_colors.preview(self, key, value)
		return
	if key == "concert_volume":
		# A cancelled drag restores the previous level after capture has cleared.
		command.emit("preview_concert_volume", value)
		for target in choices.sliders:
			if choices.targets[target].key != key: continue
			var volume: Dictionary = choices.sliders[target]
			composition_nodes_changed.emit([volume.node, volume.nudges[0].node, volume.nudges[1].node])
			break
		return
	if key in ["background_yaw", "beach_volume", "terrace_volume"]:
		var slider: Dictionary = choices.sliders.get(choices.capture.target, {})
		if slider.is_empty(): return
		composition_nodes_changed.emit([slider.node])
		if key != "background_yaw": command.emit("preview_" + key, value)
		else: command.emit("preview_yaw", {"mode": mode, "value": value})

func _choice_changed(key: String,value: Variant) -> void:
	if concert_colors.edits(key):
		value = concert_colors.commit(key, value)
		key = "concert_color"
	if view == "mood" and styles.change(self, key, value): return
	if key == "drawing_instance":
		drawing_instance = int(value)
		refresh()
		return
	if key == "decor_pose":
		place_pose = str(value)
		refresh()
		return
	if key == "decor_animation_instance":
		decor_animation_instance = int(value)
		refresh()
		return
	if key == "decor_animation":
		command.emit("decor_animation", {"instance": decor_animation_instance, "animation": value})
		refresh()
		return
	if view in ["beach_screen","cottage_screen"] and _state.get("screen_edit_locked", false): command.emit("screen_lock_notice", ""); return
	if view=="beach_screen" and screen_edit.values.has(key): screen_edit.values[key]=value
	else: command.emit("adjust", {"mode":mode,"key":key,"value":value})
	refresh()

func begin_beach_screen(head: Transform3D) -> void:
	refresh()
	var parameters: Dictionary = _state.get("beach_screen",{})
	if parameters.is_empty(): return
	screen_edit.begin(parameters,head)
	choices.reset(); view="beach_screen"; _notice=""; refresh()

func open(value: String, new_builtins: Array = []) -> void:
	editor.cancel(concert_colors.HEX)
	# Keep the markers in place throughout this visit, even after acknowledging a page.
	_new_builtins = new_builtins.duplicate()
	choices.reset()
	reveal_import_mode = ""
	mode = value if library.valid_mode(value) else "global"
	view = "scene"; page = 0; modal = ""; bulk = false; selected.clear(); _notice=""
	_help_return=""; _issue_index=0; _locate=true
	visible = true; refresh()

func begin_import() -> void:
	view="import"; page=0; modal=""; bulk=false; selected.clear(); _notice=""; choices.reset(); refresh()
	_issue_index=0

func finish_import(result: Dictionary) -> void:
	modal=""; bulk=false; selected.clear(); page=0
	if int(result.get("added",0))+int(result.get("existing",0))>0 or not library.reviews.is_empty(): reveal_import_mode = mode
	if not library.reviews.is_empty():
		view="review"; selected=library.reviews.keys().duplicate()
	elif int(result.get("added",0))+int(result.get("existing",0))>0:
		view="manage"
		_notice=I18n.t("Added %d scenes")%int(result.added) if int(result.added)>0 else I18n.t("Already in My scenes")
		var rows: Array=library.rows()
		var ids: Array=result.get("ids",[])
		for i in rows.size():
			if ids.has(str(rows[i].id)): page=i/6
	else: view="import_error"
	if int(result.get("failed",0))>0 and view!="import_error":
		_notice+=(" · " if not _notice.is_empty() else "")+I18n.t("%d images could not be added")%int(result.failed)
	refresh()

func dismiss() -> void:
	var was_visible:=visible
	if view == "seats":
		seat_map = null
		view = "scene"
		_clear_layout()
	# Closing the menu on a notice is having read it.
	if modal=="decor_notice": modal=""; command.emit("decor_notice_seen","")
	editor.cancel(); choices.reset(); _drag.clear(); super()
	if was_visible: close_requested.emit()

func text_entry_active() -> bool: return editor.active()
func has_pointer_capture() -> bool: return footer_captured() or not choices.capture.is_empty() or not _drag.is_empty()
func allows_playback_sticks() -> bool: return false

func navigate_back() -> bool:
	if modal == concert_colors.HEX:
		editor.cancel(concert_colors.HEX)
		modal = ""
		refresh()
		return true
	if editor.active(): editor.cancel(); return true
	if not choices.capture.is_empty() or not choices.opened.is_empty(): choices.reset()
	elif collection_view.back(self): pass
	elif modal=="requirements": modal=_help_return; _help_return=""
	elif modal=="issues": modal=""
	elif modal=="add": modal=""
	elif modal=="model_file": dismiss(); return true
	elif modal=="decor_notice": modal=""; command.emit("decor_notice_seen","")
	elif not modal.is_empty(): modal = ""; selected.clear()
	elif view=="seats":
		if seat_map.zone >= 0: seat_map.zone = -1
		elif seat_map.direct:
			dismiss()
			return true
		else:
			view = "adjust" if seat_map.from_adjust else "scene"
			seat_map = null
	elif view=="beach_screen": view="adjust"; screen_edit.values.clear()
	elif view=="cottage_screen": view="adjust"
	elif view=="mood" and _state.get("mood_light",{}).get("pc_open",false):
		dismiss()
		return true
	elif view == "gallery_pick": view = "gallery_films"; page = 0
	elif view == "gallery_films": view = "gallery"; page = gallery_page
	elif view != "scene": view = "scene"; bulk = false; selected.clear(); page = 0; _locate=true
	else: return false
	refresh(); return true

func _process(delta: float) -> void:
	# A shortcut may open the menu and replace the cards with settings in the same frame.
	if not _new_on_page.is_empty() and is_visible_in_tree():
		command.emit("builtins_seen", _new_on_page.duplicate())
		_new_on_page.clear()
	if is_instance_valid(_spinner) and visible: _spinner.rotation.z-=delta*SPINNER_SPEED
	if not visible or not state_provider.is_valid() or has_pointer_capture() or editor.active(): return
	_poll+=delta
	if _poll<.25: return
	_poll=0
	if modal == "drawing": DecorView.update_compass(self)
	var started := PollTimer.start()
	# A steady decoration page only needs live counts, progress and
	# invalidations. Leave gallery, cinema, mood lighting, thumbnails and
	# room details alone until the page or an actual item changes.
	if mode == "global" and view == "decor" and modal.is_empty() and decor_poll.is_valid():
		var current: Dictionary = decor_poll.call()
		if current.has("scene_decor") and _decor_activity(current) == _decor_key:
			if is_instance_valid(_decor_load): DecorView.update_load(self, current.scene_decor)
			PollTimer.stop("scenery.poll", started)
			return
	var latest: Dictionary = state_provider.call(mode)
	var key := _page_key(latest)
	PollTimer.stop("scenery.poll", started)
	if key != _signature:
		_apply_snapshot(latest, key)
	elif is_instance_valid(_decor_load):
		DecorView.update_load(self, latest.get("scene_decor", {}))

func _decor_activity(snapshot: Dictionary) -> int:
	var decor: Dictionary = snapshot.get("scene_decor", {}).duplicate()
	decor.erase("rows") # card_revision, place and shots cover this list.
	return _page_key({"scene_locked": snapshot.get("scene_locked", false),
		"photo_active": snapshot.get("photo_active", false), "scene_decor": decor})

# The value next to the placement count tracks the current view. It may
# change on every head turn. Leave card nodes, hover and selection alone.
func _page_key(snapshot: Dictionary) -> int:
	var data: Variant = snapshot.get("scene_decor")
	if not data is Dictionary or not data.get("load") is Dictionary or not data.load.has("splats"):
		return hash(snapshot)
	var page_state := snapshot.duplicate()
	var decor: Dictionary = data.duplicate()
	var cost: Dictionary = data.load.duplicate()
	cost.erase("splats")
	decor.load = cost
	page_state.scene_decor = decor
	return hash(page_state)

func refresh() -> void:
	if not is_instance_valid(library): return
	var latest: Dictionary = state_provider.call(mode) if state_provider.is_valid() else {}
	_apply_snapshot(latest, _page_key(latest))

func _apply_snapshot(latest: Dictionary, key: int) -> void:
	if not is_instance_valid(library): return
	if _state.get("choice") == "galaxy_concert" and latest.get("choice") != "galaxy_concert":
		editor.cancel(concert_colors.HEX)
		if modal == concert_colors.HEX: modal = ""
		choices.reset()
	_state = latest
	# A thing that could not be placed is said on the page it was asked from, over whatever else is up.
	var noticed: Variant = _state.get("scene_decor",{}).get("notice",{}) if _state.get("scene_decor") is Dictionary else {}
	if noticed is Dictionary and not noticed.is_empty() and modal!="decor_notice": choices.reset(); view="decor"; modal="decor_notice"
	elif modal=="decor_notice" and (not noticed is Dictionary or noticed.is_empty()): modal=""
	if modal == "decor_animation" and DecorView.state(self).get("animations", []).is_empty():
		choices.reset(); modal = ""
	if modal in ["drawing", "drawing_move"] and not DecorView.state(self).get("drawings", []).any(func(row): return row.instance == drawing_instance):
		choices.reset(); modal = ""
	if view=="beach_screen" and _state.get("choice","")!="private_beach":
		view="scene"; screen_edit.values.clear()
	if view=="cottage_screen" and not _state.has("cottage_screen"): view="scene"
	if view=="mood" and _styles_blocked():
		choices.reset(); view="scene"
	if view=="seats" and not _state.get("cinema_seats", false): view="scene"
	if view!="seats": seat_map=null
	_signature = key
	if view == "decor": _decor_key = _decor_activity(latest)
	_draw(); _apply_screen_lock(); arrange_surfaces(); composition_changed.emit()

func _draw() -> void:
	_decor_load = null
	_new_on_page.clear()
	_clear_layout(); choices.begin(mode + view + modal)
	collection_view.stars.clear()
	drawing_compass.clear()
	_spinner=null
	var height:=1.42
	if modal.is_empty() and view=="scene": height=_scene_height()
	elif modal in ["decor_animation", "decor_pose"]: height = .80
	elif modal == "drawing": height = .72
	elif modal=="model_file": height=.78 if DecorView.can_view(model_file) else .56
	elif not modal.is_empty(): height=1.02 if modal=="requirements" else .82 if modal=="issues" else .76 if modal=="delete" else .70 if modal=="decor_notice" else .58
	elif view in ["manage","review"]:
		var count: int=library.reviews.size() if view=="review" else _custom_rows(true).size()
		height=.46+clampi(ceili(count/3.0),1,2)*.30
	elif view in ["gallery","gallery_pick","gallery_films"]: height=GalleryView.HEIGHT
	elif view=="decor": height=DecorView.height(self)
	elif view=="room": height=RoomView.height(self)
	elif view=="atmosphere": height=.44
	elif view=="mood": height=styles.height(self)
	elif view=="adjust":
		if _scene_active(): height = _scene_adjust_height()
		elif _state.get("choice") == "galaxy_concert": height = 1.18
		elif _state.get("choice") == "aegean_terrace": height = .84 if _state.get("photo_active", false) else .97
		elif _uses_scene_light(): height = .74 if _state.get("photo_active", false) else 1.0
		else: height = .62
	elif view=="beach_screen": height=1.12
	elif view=="seats": height=seat_map.height(self)
	elif view=="cottage_screen": height=.70 if _state.has("cabin") else .96
	elif view in ["import","import_error"]: height=.82
	if view=="adjust" and modal.is_empty() and not _scene_active() and _state.has("cinema_free_screen"): height += .13
	if view=="adjust" and modal.is_empty() and not _scene_active() and _state.has("cottage_screen"):
		height=1.0 if _state.has("attic_lift") or _state.has("cabin") else .87
		if _state.has("attic_world"): height=1.09 if _state.get("photo_active",false) else 1.17
		if _state.has("seat_forward"): height+=.08 if _state.has("attic_world") else .13
	if modal in ["collection_tags","collection_filter","collection_edit"]:
		var count: int = library.collection.tags.size() + (3 if modal=="collection_filter" else 0)
		height=.455 + .102 * (clampi(ceili(count/2.0),1,3)-1)
	_top=height/2; _bottom=-_top
	_set_backdrop(Vector2(1.50,height))
	var header_y:=_top-.10
	_button(CLOSE,"",Vector2(.64,header_y),Vector2(.075,.075),true,"close")
	_modern_panel(_backdrop, _buttons.back())
	var back:=view!="scene" or not modal.is_empty()
	if back: _glyph(BACK,"up",Vector2(-.65,header_y),.07,true,I18n.t("Back"))
	var title:=I18n.t("Scene")
	if modal.begins_with("collection_"): title=collection_view.title(self)
	elif modal=="gallery_categories": title=I18n.t("All scenes")
	elif modal=="delete": title=I18n.t("Remove")
	elif modal=="rename": title=I18n.t("Rename")
	elif modal == concert_colors.HEX: title = I18n.t("Light stick color")
	elif modal=="requirements": title=I18n.t("Format requirements")
	elif modal=="issues": title=I18n.t("Images not added")
	elif modal=="add": title=I18n.t("Add")
	elif modal=="entry": title=I18n.t("Set as entry point")
	elif modal=="decor_add": title=I18n.t("Add")
	elif modal=="decor_animation": title=I18n.t("Animation")
	elif modal=="decor_pose": title=I18n.t("Place in this scene")
	elif modal=="decor_delete": title=I18n.t("Remove")
	elif modal=="decor_notice": title=I18n.t("Cannot be placed")
	elif modal in ["drawing", "drawing_move"]: title=I18n.t("Drawings in this scene")
	elif view=="decor": title=I18n.t("Decorate")
	elif view=="room": title=I18n.t("Watch together")
	elif view=="gallery": title=I18n.t("Scene gallery")
	elif view=="gallery_films": title=I18n.t("Movie picks")
	elif view=="gallery_pick": title=I18n.t(GalleryView.FILMS.get(gallery_film,"Movie picks"))
	elif view=="atmosphere": title=I18n.t("Atmosphere")
	elif view=="mood": title=I18n.t("Screen style")
	elif view=="manage": title=I18n.t("Manage my scenes")
	elif view=="review": title=I18n.t("Confirm panoramas")
	elif view=="adjust": title=_selected_title()
	elif view in ["beach_screen","cottage_screen"]: title=I18n.t("Screen placement")
	elif view in ["import","import_error"]: title=I18n.t("Add panorama")
	if modal=="model_file": DecorView.file_header(self, header_y)
	elif view=="seats" and modal.is_empty(): seat_map.header(self, header_y)
	else: _left(title,Vector2(-.54 if back else LEFT,header_y),TEXT_PAGE_TITLE,.36 if view=="gallery" and modal.is_empty() else .80).font=ui_bold_font()
	if modal.is_empty() and view == "scene" and _scene_active():
		_exit_scene_button(Vector2(.39,header_y))
	elif modal.is_empty() and mode == "model":
		var scope_label := _label(I18n.t("Model viewer"),Vector3(.51,header_y,.009),TEXT_AUX)
		scope_label.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT; scope_label.modulate=MUTED
	if modal.begins_with("collection_"): collection_view.draw(self)
	elif modal=="gallery_categories": GalleryView.draw_categories(self)
	elif modal=="requirements": _draw_requirements()
	elif modal=="issues": _draw_import_failure()
	elif modal == "delete": _draw_delete()
	elif modal == "add": _draw_add()
	elif modal == "decor_add": DecorView.draw_add(self)
	elif modal == "decor_animation": DecorView.draw_animation(self)
	elif modal == "decor_pose": DecorView.draw_pose(self)
	elif modal == "decor_delete": DecorView.draw_delete(self)
	elif modal == "model_file": DecorView.draw_model_file(self)
	elif modal == "decor_notice": DecorView.draw_notice(self)
	elif modal in ["drawing", "drawing_move"]: DecorView.draw_drawing(self)
	elif modal == "entry":
		_left(I18n.t("Start here, facing this way, whenever this scene opens."),Vector2(LEFT,_top-.24),TEXT_BODY)
		_left(I18n.t("The scene's picture is retaken from this view."),Vector2(LEFT,_top-.32),TEXT_BODY,1.30,MUTED)
		_button(BACK,I18n.t("Cancel"),Vector2(.16,_bottom+.09),Vector2(.30,.075))
		_button(CONFIRM,I18n.t("Confirm"),Vector2(.51,_bottom+.09),Vector2(.30,.075),_scene_active(),"",true)
	elif modal == concert_colors.HEX: concert_colors.draw_hex(self)
	elif modal == "rename":
		_button(EDIT,"",Vector2(0,_top-.27),Vector2(1.34,.09))
		_left(draft,Vector2(LEFT+.02,_top-.27),TEXT_BODY,1.25)
		_button(SAVE,I18n.t("Save"),Vector2(.51,_bottom+.09),Vector2(.30,.075),not draft.strip_edges().is_empty(),"",true)
		_button(BACK,I18n.t("Cancel"),Vector2(.16,_bottom+.09),Vector2(.30,.075))
	elif view == "adjust": _draw_adjust()
	elif view == "seats": seat_map.draw(self)
	elif view == "beach_screen": _draw_beach_screen()
	elif view == "cottage_screen": _draw_cottage_screen()
	elif view in ["import","import_error"]: _draw_import()
	elif view in ["gallery","gallery_pick"]: GalleryView.draw(self)
	elif view == "gallery_films": GalleryView.draw_films(self)
	elif view == "decor": DecorView.draw(self)
	elif view == "room": RoomView.draw(self)
	elif view == "atmosphere": _draw_atmosphere(_top-.25)
	elif view == "mood": styles.draw(self)
	else: _draw_cards()
	if view not in ["import","import_error","beach_screen","cottage_screen","seats"] and modal not in ["requirements","issues"]:
		# Why images were turned down belongs with the lists of scenes, not on a scene's own page.
		var show_issues: bool=modal.is_empty() and view in ["scene","manage","review"] and not library.import_progress.get("errors",[]).is_empty()
		var status:=DecorView.status(self) if view=="decor" or modal=="model_file" else RoomView.status(self) if view=="room" else _scene_status()
		if status.is_empty(): status=_notice if not _notice.is_empty() else I18n.t(str(_state.get("status","")))
		_left(status,Vector2(LEFT,_bottom+.055),TEXT_AUX,.65 if not modal.is_empty() else .94 if show_issues else 1.30,MUTED)
		if show_issues: _button(ISSUES,I18n.t("View reasons"),Vector2(.52,_bottom+.055),Vector2(.30,.06))
	# The corner line credits whoever made the scene in use, on every page of this menu.
	if modal.is_empty() and not _credit().is_empty(): _left(_credit(),Vector2(LEFT,_bottom+.018),12,1.30,MUTED)
	choices.finish()

## Two kinds of thing can be added; each opens its own file picker.
func _draw_add() -> void:
	var scenes:=_scene_state()
	var offered:=is_instance_valid(scene_import)
	for option in [[ADD_IMAGE,"panorama","Panorama image","JPG / PNG / WebP · 360° 2:1 · VR180 1:1",-.345,not _state.get("busy",false)],
			[ADD_SCENE,"cube","3D scene","GLB · FBX · Unity · 3DGS" if SceneLibrary.GAUSSIAN_SCENES else "GLB · FBX · Unity",.345,offered and not scenes.get("busy",false) and str(scenes.get("pending","")).is_empty()]]:
		_button(option[0],"",Vector2(option[4],_top-.30),Vector2(.65,.22),option[5])
		var node: Node3D=_buttons.back().node
		_icon(option[1],Vector3(0,.035,.007),.085,UiTheme.color("label") if option[5] else MUTED,node)
		_label(I18n.t(option[2]),Vector3(0,-.065,.009),TEXT_BODY,node).modulate=UiTheme.color("label") if option[5] else MUTED
		if offered or option[0]==ADD_IMAGE: _tips[option[0]]=I18n.t(option[3])

func _draw_import() -> void:
	var progress: Dictionary=_state.get("import_progress",{})
	if view=="import_error":
		_draw_import_failure()
		return
	_label(I18n.t("Preparing panorama previews"),Vector3(0,.12,.009),TEXT_TITLE)
	_label(_fit_title(str(progress.get("title","")),"",1.20,TEXT_BODY),Vector3(0,.02,.009),TEXT_BODY).modulate=MUTED
	var total:=maxi(1,int(progress.get("total",1)))
	var completed:=int(progress.get("completed",0))
	_label("%d / %d"%[completed,total],Vector3(0,-.09,.009),TEXT_TITLE)
	var track:=_quad(Vector2(1.02,.012),Vector3(0,-.18,.009),TILE,12); add_child(track); _decorations.append(track)
	var fraction:=maxf(.015,float(completed)/total)
	var fill:=_quad(Vector2(1.02*fraction,.012),Vector3(-.51+fraction*.51,-.18,.012),ACCENT,13); add_child(fill); _decorations.append(fill)

func _paragraph(text: String,point: Vector2,width: float = 1.30) -> Label3D:
	var label:=_label(text,Vector3(point.x,point.y,.009),TEXT_BODY)
	label.horizontal_alignment=HORIZONTAL_ALIGNMENT_LEFT
	label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	label.width=width/label.pixel_size
	label.modulate=MUTED
	return label

func _draw_requirements() -> void:
	# One page per kind of thing that can be added; the scene page only where scenes can be.
	var scenes:=is_instance_valid(scene_import)
	var scene:=scenes and _help_scene
	if scenes:
		_button(HELP_IMAGE,I18n.t("Panorama image"),Vector2(.085,_top-.10),Vector2(.33,.065),true,"",not scene)
		_button(HELP_SCENE,I18n.t("3D scene"),Vector2(.41,_top-.10),Vector2(.30,.065),true,"",scene)
	var limits: Dictionary=SceneBudget.limits(str(_scene_state().get("tier",SceneBudget.LOW)))
	var rows: Array=[
		["3D model",".glb · .fbx"],
		["Unity scene bundle",".unity3d · .assetbundle · .bundle · .ab · .vrcw · .omission"],
		["Limits","≤%d MB · "%(int(limits.file_bytes)/1048576)+I18n.t("≤%s triangles")%I18n.t("%d0K")%(int(limits.triangles)/10000)],
		["Textures",I18n.t("Embedded in the file")],
		["Lights and animation",I18n.t("≤%d lights · No animation")%int(limits.lights)]] if scene else [
		["File format","JPG / JPEG · PNG · WebP"],
		["Per-eye projection","360° · 2:1   /   VR180 · 1:1"],
		["Resolution limit",I18n.t("≤16384 px per side · ≤134.2 MP")],
		["File size",I18n.t("≤256 MiB per image")],
		["Example","12288 × 6144 · 16384 × 8192"]]
	if scene and SceneLibrary.GAUSSIAN_SCENES: rows.append(["Gaussian splat",".splat · .spz · .sog · .ply"])
	var spacing:=.088 if rows.size() == 6 else .105
	for i in rows.size():
		var y:=_top-.27-i*spacing
		_left(I18n.t(rows[i][0]),Vector2(LEFT,y),TEXT_BODY,.34,MUTED)
		_left(rows[i][1],Vector2(-.28,y),TEXT_BODY,.95)
	# What makes such a file, for someone who has never made one.
	if scene:
		_left(I18n.t("Exported from Blender, Maya, 3ds Max…"),Vector2(.14,_top-.27),TEXT_AUX,.53,MUTED)
		_left(I18n.t("Far objects are left out beyond that"),Vector2(.14,_top-.27-2*spacing),TEXT_AUX,.53,MUTED)
		# Blender's glTF export leaves lights out unless this box is ticked; its FBX export keeps them.
		_left(I18n.t("For .glb, tick Punctual Lights when exporting"),Vector2(.14,_top-.27-4*spacing),TEXT_AUX,.53,MUTED)
	_rule(_top-.27-rows.size()*spacing+.03)
	_left(I18n.t("New to modelling? Let an AI drive Blender for you, then export .glb." if scene else "Stretching an ordinary image does not make it a panorama."),Vector2(LEFT,_top-.27-rows.size()*spacing-.035),TEXT_AUX,1.30,MUTED)
	_button(BACK,I18n.t("Got it"),Vector2(.47,_bottom+.09),Vector2(.40,.075))

func _draw_import_failure() -> void:
	var errors: Array=library.import_progress.get("errors",[])
	_issue_index=clampi(_issue_index,0,maxi(0,errors.size()-1))
	var issue: Dictionary=errors[_issue_index] if not errors.is_empty() else {"title":"","reason":library.error}
	_left(str(issue.get("title","")),Vector2(LEFT,_top-.23),TEXT_BODY,1.30)
	_paragraph(I18n.t(str(issue.get("reason",""))),Vector2(LEFT,_top-.39))
	if errors.size()>1:
		_glyph(PREVIOUS,"previous",Vector2(-.12,_bottom+.23),.06,_issue_index>0)
		_glyph(NEXT,"next",Vector2(.12,_bottom+.23),.06,_issue_index<errors.size()-1)
		_label("%d / %d"%[_issue_index+1,errors.size()],Vector3(0,_bottom+.23,.009),TEXT_AUX)
	_button(BACK,I18n.t("Back"),Vector2(-.48,_bottom+.10),Vector2(.34,.075))
	_button(HELP,I18n.t("Format requirements"),Vector2(-.07,_bottom+.10),Vector2(.40,.075))
	_button(ADD,I18n.t("Choose images"),Vector2(.43,_bottom+.10),Vector2(.48,.075))

func _draw_cards() -> void:
	_cards.clear()
	if view == "scene":
		for item in BUILTINS:
			if library.allowed(mode,item[0]): _cards.append({"id":item[0],"title":I18n.t(item[1]),"builtin":true})
		var builtin_count:=_cards.size()
		var builtin_rule := _top - SCENE_RULE.x
		_rule(builtin_rule)
		var builtin_label_y := builtin_rule - SCENE_RULE.y
		_left(I18n.t("Built-in scenes"), Vector2(LEFT,builtin_label_y), TEXT_BODY, .90)
		var builtin_y := builtin_rule - SCENE_RULE.z
		var builtin_pages := ceili(builtin_count / float(SCENE_COLUMNS))
		if _locate:
			var chosen_builtin := _cards.find_custom(func(row): return str(row.id) == _chosen())
			if mode == "global" and not _new_builtins.is_empty():
				var first_new := _cards.find_custom(func(row): return row.id in _new_builtins)
				if first_new >= 0: chosen_builtin = first_new
			builtin_page = maxi(0,chosen_builtin) / SCENE_COLUMNS
		builtin_page = clampi(builtin_page,0,maxi(0,builtin_pages-1))
		_paging(builtin_pages,builtin_label_y,RIGHT-.23,true)
		var first_builtin := builtin_page * SCENE_COLUMNS
		for i in range(first_builtin,mini(first_builtin+SCENE_COLUMNS,builtin_count)):
			_card(_cards[i],i,_scene_slot(i-first_builtin,builtin_y),SCENE_CARD)
			if mode == "global" and _cards[i].id in _new_builtins:
				_new_on_page.append(_cards[i].id)
		# Favourite built-ins remain eligible for the personal row on every built-in page.
		var rows: Array = collection_view.filtered(self, _custom_rows(), _cards)
		var custom_rule := builtin_y - SCENE_CARD.y*.5 - SCENE_RULE.w
		_rule(custom_rule)
		var label_y:=custom_rule-SCENE_RULE.y
		var custom_y:=custom_rule-SCENE_RULE.z
		var filter := personal_filter()
		dropdown_button(collection_view.FILTER, collection_view.filter_name(self,filter), Vector2(LEFT+.15,label_y),.30)
		_button(MANAGE,I18n.t("Manage"),Vector2(.52,label_y),Vector2(.30,.065))
		# More scenes to add to these come from the gallery: its way in sits with the viewer's own scenes, left of Manage.
		var gallery_shown: bool=mode=="global" and not GalleryView.state(self).get("rows",[]).is_empty()
		if gallery_shown:
			_button(GALLERY,"",Vector2(.20,label_y),Vector2(.31,.065))
			var gallery_button: Node3D=_buttons.back().node
			var gallery_text:=I18n.t("Scene gallery")
			var gallery_width:=text_width(gallery_text,TEXT_BODY)
			_icon("download",Vector3(-gallery_width*.5-.012,0,.006),.034,UiTheme.color("label"),gallery_button)
			_label(gallery_text,Vector3(.022,0,.006),TEXT_BODY,gallery_button).modulate=UiTheme.color("label")
		_glyph(HELP,"info",Vector2(-.01 if gallery_shown else .29,label_y),.055,true,I18n.t("Format requirements"))
		var per_page := SCENE_CUSTOM_PER_PAGE
		# A scene on its way in is followed to its card once, wherever the viewer had paged to.
		var arriving:=str(_scene_state().get("pending","")) if mode=="global" else ""
		if arriving!=_followed:
			_followed=arriving
			var at:=rows.find_custom(func(row): return str(row.id)==arriving)
			if at>=0: page=at/per_page
		elif _locate:
			# Coming to this page: start where the scene in use is, however many pages in that is.
			var chosen:=_chosen()
			var here:=rows.find_custom(func(row): return str(row.id)==chosen)
			if here>=0: page=here/per_page
		_locate=false
		var pages:=ceili(rows.size()/float(per_page))
		page=clampi(page,0,maxi(0,pages-1))
		for item in rows.slice(page*per_page,page*per_page+per_page): _cards.append(item)
		var start := _cards.size() - mini(per_page,rows.size()-page*per_page)
		for i in range(start,_cards.size()): _card(_cards[i],i,_scene_slot(i-start,custom_y),SCENE_CARD)
		if rows.is_empty() and not filter.is_empty():
			_left(I18n.t("Star a scene to see it here" if filter=="favorites" else "No scenes in this collection"),Vector2(-.30,custom_y),TEXT_BODY,.95,MUTED)
		# The add card follows the backgrounds on this page, settling in the last column once it fills.
		_button(ADD,"",_scene_slot(_cards.size()-start,custom_y),SCENE_CARD,not _state.get("busy",false))
		var add_card: Node3D=_buttons.back().node
		var add_layout := _card_layout(SCENE_CARD)
		_icon("plus",Vector3(0,add_layout.image_y,.007),.06,MUTED,add_card)
		_left(I18n.t("Add"),add_layout.caption,TEXT_AUX,add_layout.caption_width,MUTED if _state.get("busy",false) else UiTheme.color("label"),add_card)
		_tips[ADD]=I18n.t("Panorama image")+" · "+I18n.t("3D scene")
		_paging(pages,label_y,-.31 if gallery_shown else -.04)
		var entry_rule:=custom_y-SCENE_CARD.y*.5-SCENE_RULE.w
		_rule(entry_rule)
		_draw_entries(entry_rule-ENTRY_ROW*.5)
		var extra_y:=entry_rule-ENTRY_ROW-EXTRA_ROW*.5+.01
		var links: Array = []
		if not library.reviews.is_empty():
			links.append({"target": REVIEW, "text": I18n.t("Review")+" (%d)"%library.reviews.size()})
		elif _state.get("can_import",false) and not _state.get("scene_locked",false):
			links.append({"target": CURRENT, "text": I18n.t("Use current panorama"), "enabled": not _state.get("busy",false)})
		if DecorView.offered(self) and not _state.get("photo_active",false):
			links.append({"target": DECOR, "text": DecorView.entry_text(self), "icon": "cube",
				"on": DecorView.state(self).get("decorating", false), "tip": I18n.t("Put your own models and pictures in this scene")})
			links.append({"target": DRAWING, "text": I18n.t("Spatial drawing"), "icon": "tool_doodle", "enabled": _can_draw()})
		if RoomView.offered(self):
			links.append({"target": RoomView.ENTRY, "text": RoomView.entry_text(self), "icon": "watch_together",
				"on": str(RoomView.state(self).get("state","")) == "open"})
		_draw_links(extra_y, links)
	else:
		_cards=library.review_rows() if view=="review" else _custom_rows(true)
		var pages:=maxi(1,ceili(_cards.size()/6.0)); page=clampi(page,0,pages-1)
		if view=="review":
			_left(I18n.t("Are these panorama images?"),Vector2(LEFT,_top-.23),TEXT_BODY,1.15,MUTED)
			_glyph(HELP,"info",Vector2(.64,_top-.23),.055,true,I18n.t("Format requirements"))
			_button(APPROVE,I18n.t("Confirm adding (%d)")%selected.size(),Vector2(.43,_bottom+.12),Vector2(.47,.07),not selected.is_empty(),"",true)
			_button(SKIP,I18n.t("Skip selected"),Vector2(-.05,_bottom+.12),Vector2(.42,.07),not selected.is_empty())
		else:
			_left(I18n.t("%d selected")%selected.size() if bulk else "",Vector2(LEFT,_top-.23),TEXT_AUX,.45,MUTED)
			if not bulk:
				_left(I18n.t("%d scenes")%_cards.size(),Vector2(LEFT,_top-.23),TEXT_AUX,.45,MUTED)
				_button(ADD,I18n.t("Add"),Vector2(.13,_top-.23),Vector2(.32,.065),not _state.get("busy",false))
				_tips[ADD]=I18n.t("Panorama image")+" · "+I18n.t("3D scene")
				_glyph(HELP,"info",Vector2(-.16,_top-.23),.055,true,I18n.t("Format requirements"))
			else: _button(SELECT_ALL,I18n.t("Select all"),Vector2(.13,_top-.23),Vector2(.32,.065))
		if view!="review": _button(BULK,I18n.t("Done" if bulk else "Select multiple"),Vector2(.51,_top-.23),Vector2(.32,.065),not _state.get("busy",false))
		if bulk and view!="review": _danger(REMOVE,I18n.t("Remove selected"),Vector2(.47,_bottom+.12),Vector2(.40,.07),not selected.is_empty() and not _state.get("busy",false))
		if bulk and view=="manage": _button(collection_view.TAGS,I18n.t("Tags"),Vector2(.05,_bottom+.12),Vector2(.34,.07),not selected.is_empty())
		for i in range(page*6,mini(_cards.size(),page*6+6)):
			var slot:=i-page*6
			_card(_cards[i],i,Vector2(-.47+(slot%3)*.47,_top-.42-(slot/3)*.30))
		_paging(pages,_bottom+.12)

const EXTRA_ROW := .085

func _can_draw() -> bool:
	return DecorView.offered(self) and not _state.get("photo_active", false) and not _state.get("scene_locked", false) and str(_state.get("pending", "")).is_empty() \
		and str(_scene_state().get("pending", "")).is_empty()

func _in_builtin_row(y: float) -> bool:
	var rule := _top - SCENE_RULE.x
	return view == "scene" and y < rule and y > rule-SCENE_RULE.z-SCENE_CARD.y*.5-SCENE_RULE.w

## Both card rows reserve the same space on every page, including a single trailing card.
func _scene_height() -> float:
	var row_height := SCENE_RULE.z + SCENE_CARD.y*.5 + SCENE_RULE.w
	var height := SCENE_RULE.x + 2*row_height + ENTRY_ROW + SCENE_FOOTER.y
	if not library.reviews.is_empty() or _state.get("can_import",false) or DecorView.offered(self) or RoomView.offered(self): height+=EXTRA_ROW
	return height

func _styles_blocked() -> bool:
	return not _state.has("mood_light") or _state.mood_light.get("cutout", false)

func _adjust_entry() -> Dictionary:
	return {"target":ADJUST,"icon":"settings","text":I18n.t("Adjust")+" · "+_selected_title(),
		"enabled":_state.get("choice","") not in BUILTIN_PLAIN or _scene_active()}

func _draw_entries(y: float) -> void:
	var entries: Array=[_adjust_entry()]
	if _state.has("atmosphere"):
		var chosen:=str(_state.atmosphere.get("theme",""))
		var shown: Dictionary={"label":"Off","icon":"atmosphere_off"}
		for theme in Atmosphere.THEMES:
			if str(theme.id)==chosen: shown=theme
		entries.append({"target":ENTRY_ATMOSPHERE,"icon":str(shown.icon),"text":I18n.t("Atmosphere")+" · "+I18n.t(str(shown.label)),"on":not chosen.is_empty()})
	if _state.has("mood_light"):
		var blocked := _styles_blocked()
		var scene_light := _uses_scene_light()
		var lit: bool=_state.mood_light.on and not scene_light
		for scope in ["video", "web", "pc"]:
			var style: Dictionary = _state.mood_light.get(scope, {})
			if not style.is_empty() and styles.Style.active(style): lit = true
			if not scene_light and _state.mood_light.get("lights",{}).get(scope,{}).get("light_style","off") != "off": lit = true
		entries.append({"target":ENTRY_MOOD,"icon":"ambient_light","text":I18n.t("Screen style"),"on":lit and not blocked,
			"enabled":not blocked,"tip":I18n.t("Unavailable during background removal") if blocked else I18n.t("Video borders, TVs and backdrops don't apply to the cinema, beach, attic or cabin screens.")})
	_draw_links(y, entries)

func _draw_links(y: float, entries: Array) -> void:
	var gap:=.025
	var columns:=maxi(3, entries.size())
	var width:=(RIGHT-LEFT-gap*(columns-1))/columns
	for i in entries.size():
		var entry: Dictionary=entries[i]
		var left:=LEFT+i*(width+gap)
		var enabled: bool=entry.get("enabled",true)
		if not entry.has("icon"):
			_button(int(entry.target), _fit_title(entry.text, "", width-.035, TEXT_BODY), Vector2(left+width*.5,y), Vector2(width, ENTRY_HEIGHT), enabled)
			_tips[int(entry.target)] = entry.text
			continue
		_button(int(entry.target),"",Vector2(left+width*.5,y),Vector2(width,ENTRY_HEIGHT),enabled)
		var button: Dictionary=_buttons.back()
		if entry.target == ENTRY_MOOD and not enabled: button["hover_disabled"] = true
		var on: bool=entry.get("on",false)
		var ink:=ACCENT if on else UiTheme.color("label") if enabled else UiTheme.color("disabled_ink")
		_icon(str(entry.icon),Vector3(-width*.5+.04,0,.006),.036,ink,button.node)
		_left(str(entry.text),Vector2(-width*.5+.075,0),TEXT_AUX,width-.125,ink,button.node)
		_tips[int(entry.target)]=entry.get("tip",entry.text)
		_icon("next",Vector3(width*.5-.03,0,.006),.026,ink if enabled else UiTheme.color("disabled_ink"),button.node)

## The themes, how much of one, and its sound.
func _draw_atmosphere(y: float) -> void:
	if not _state.has("atmosphere"): return
	var air: Dictionary=_state.atmosphere
	var themes: Array=[{"id":"","label":"Off","icon":"atmosphere_off"}]+Atmosphere.THEMES
	for i in themes.size():
		_button(ATMOSPHERE+i,"",Vector2(LEFT+.046+i*.105,y),Vector2(.092,.072),true,str(themes[i].icon),str(themes[i].id)==str(air.get("theme","")))
		# A picture's folder keeps its own choice.
		_tips[ATMOSPHERE+i]=I18n.t(str(themes[i].label))+(" · "+I18n.t("This folder") if air.get("folder",false) else "")
	var amount:=int(air.get("amount",Atmosphere.DEFAULT_AMOUNT))
	_glyph(ATMOSPHERE_AMOUNT,"amount_%d"%amount,Vector2(.49,y),.07,true,I18n.t("Amount")+" · "+I18n.t(["Low","Medium","High"][amount]))
	_glyph(ATMOSPHERE_SOUND,"volume_low" if air.get("sound",true) else "mute",Vector2(.60,y),.07,true,I18n.t("Ambient sound"))

func _rule(y: float) -> void:
	var line:=_quad(Vector2(1.34,.003),Vector3(0,y,.006),UiTheme.color("divider"),11); add_child(line); _decorations.append(line)

func _scene_slot(column: int,y: float) -> Vector2:
	return Vector2(-SCENE_PITCH.x*(SCENE_COLUMNS-1)*.5+column*SCENE_PITCH.x,y)

## Picture, caption and badge placement for a card of this size; text keeps its size.
static func _card_layout(size: Vector2) -> Dictionary:
	var image := Vector2(size.x-.016,(size.x-.016)*9.0/16.0)
	var image_y := size.y*.5-.008-image.y*.5
	return {"image":image,"image_y":image_y,"caption":Vector2(-size.x*.5+.03,image_y-image.y*.5-.024),
		"caption_width":size.x-.06,"badge":Vector2(size.x*.5-.045,size.y*.5-.045)}

func _card(item: Dictionary,index: int,point: Vector2,size: Vector2 = CARD_SIZE) -> void:
	var id:=str(item.id)
	var scene: bool = item.get("scene",false)
	var pending := str(_scene_state().get("pending","")) if scene else str(_state.get("pending",""))
	var loading: bool = not bulk and view!="review" and id==pending
	# A press answers at once: the chosen card takes the highlight while its scene loads.
	var active: bool = selected.has(id) if bulk or view=="review" else id == _chosen()
	_button(CARD+index,"",point,size,id!=ADDING_CARD)
	var node: Node3D=_buttons.back().node
	var layout := _card_layout(size)
	if active:
		_buttons.back().base_color=ACCENT; node.material_override.set_shader_parameter("surface_color",ACCENT)
		var inset:=_quad(size-Vector2.ONE*.005,Vector3(0,0,.003),TILE,11)
		inset.material_override.set_shader_parameter("corner_radius",.012); node.add_child(inset)
	# Keep optional previews with their scene assets.
	var preview_path: String="res://environments/"+id+"/preview.jpg" if id in ["private_beach","christmas_cabin","galaxy_concert","aegean_terrace"] else "res://backgrounds/previews/"+id+".jpg"
	var texture: Texture2D = load(preview_path) if item.get("builtin",false) and id in PREVIEWS else library.texture(id)
	if scene: texture = scene_import.thumbnail(id) if item.get("thumb",false) and is_instance_valid(scene_import) else null
	if texture:
		var image:=MeshInstance3D.new(); var mesh:=QuadMesh.new(); mesh.size=layout.image; image.mesh=mesh
		image.position=Vector3(0,layout.image_y,.006); image.material_override=_material(Color.WHITE,12); image.material_override.albedo_texture=texture
		if texture.get_width()>texture.get_height()*1.78:
			var crop: float=(16.0/9.0)/(float(texture.get_width())/texture.get_height())
			image.material_override.uv1_scale=Vector3(crop,1,1); image.material_override.uv1_offset=Vector3((1-crop)/2,0,0)
		node.add_child(image)
	elif not (scene and loading): _icon("cube" if scene else "passthrough" if id=="passthrough" else "wireframe" if id=="wireframe" else "circle",Vector3(0,layout.image_y,.007),.065,MUTED,node)
	if loading: _loading_overlay(node,layout,_stage_text() if scene else "")
	var caption:=str(item.title)
	if view=="review": caption+=" · "+("VR180" if item.get("geometry",3)==1 else "360°")
	var has_actions:=view=="manage" and not bulk
	var can_star:=view=="scene" and id!=ADDING_CARD and id not in BUILTIN_PLAIN
	_left(caption,layout.caption,TEXT_AUX,layout.caption_width-(.04 if has_actions or can_star else 0.0),UiTheme.color("label"),node)
	_tips[CARD+index]=str(item.title)
	if item.get("builtin",false) and not _sky_credit(id).is_empty(): _tips[CARD+index]+=" · "+_sky_credit(id)
	var kind_right:=-size.x*.5+.01
	if view!="review":
		# Every card says what it is: a 3D scene, or a panorama and its projection. The built-in
		# ones say so too; the plain backgrounds are only that.
		var builtin: bool=item.get("builtin",false)
		var solid: bool=scene or id in BUILTIN_SCENES
		var plain: bool=builtin and id in BUILTIN_PLAIN
		var kind:="" if plain else "3D" if solid else "VR180" if item.get("geometry",3)==1 else "360°"
		if builtin: kind+=("" if plain else " · ")+I18n.t("Built-in")
		var kind_width:=text_width(kind,14)+(.03 if plain else .066)
		var kind_centre:=Vector3(-size.x*.5+.02+kind_width*.5,layout.badge.y+.002,.012)
		var chip:=_quad(Vector2(kind_width,.042),kind_centre,PANEL,14)
		chip.material_override.set_shader_parameter("corner_radius",.008); node.add_child(chip)
		if not plain: _icon("cube" if solid else "panorama",kind_centre+Vector3(-kind_width*.5+.025,0,.003),.026,UiTheme.color("label"),node).material_override.render_priority=16
		_label(kind,kind_centre+Vector3(0.0 if plain else .015,0,.003),14,node).render_priority=16
		kind_right=kind_centre.x+kind_width*.5
		if not plain: _tips[CARD+index]+=" · "+I18n.t("3D scene" if solid else "Panorama image")
	if scene:
		# The card names the scene; its cost and whether it was cut down to fit stay in the tooltip.
		var summary: Dictionary = item.get("summary",{}).get(str(_scene_state().get("tier","")),{}) if item.get("summary") is Dictionary else {}
		if int(summary.get("splats",0))>0: _tips[CARD+index]+=" · "+I18n.t("%s splats")%str(int(summary.splats))
		elif not summary.is_empty(): _tips[CARD+index]+=" · "+I18n.t("%d triangles")%int(summary.get("triangles",0))
		if int(summary.get("culled",0))>0 or not (summary.get("over_budget",[]) as Array).is_empty():
			_tips[CARD+index]+=" · "+I18n.t("Reduced to fit this headset")
			_icon("info",Vector3(kind_right+.025,layout.badge.y+.002,.012),.03,UiTheme.color("remove_ink"),node)
	if active:
		var badge:=_quad(Vector2(.035,.035),Vector3(layout.badge.x,layout.badge.y,.012),ACCENT,14)
		badge.material_override.set_shader_parameter("corner_radius",.0175); node.add_child(badge)
		_icon("check",Vector3(layout.badge.x,layout.badge.y,.015),.024,UiTheme.color("scene_check"),node).material_override.render_priority=16
	elif mode == "global" and view == "scene" and item.get("builtin", false) and id in _new_builtins:
		_scene_notice_dot(node, Vector3(layout.badge.x, layout.badge.y, .012))
	if has_actions: collection_view.draw_more(self,index,point+Vector2(size.x*.5-.035,layout.caption.y))
	if can_star: collection_view.draw_star(self,index,point,size,layout.caption.y,library.collection.key(item))
	if view == "manage" and not item.get("modes",[]).is_empty():
		var names: Array=[]
		for binding in item.modes:
			for descriptor in library.visible_modes():
				if descriptor.id==binding: names.append(I18n.t(descriptor.label))
		if not names.is_empty():
			var caption_width:=minf(.22,text_width(" · ".join(names),12)+.025)
			var badge_centre: float=kind_right+.01+caption_width/2
			var badge:=_quad(Vector2(caption_width,.036),Vector3(badge_centre,.097,.012),PANEL,14)
			badge.material_override.set_shader_parameter("corner_radius",.008); node.add_child(badge)
			_label(" · ".join(names),Vector3(badge_centre,.097,.015),12,node).render_priority=16

func _loading_overlay(card: Node3D,layout: Dictionary,stage: String = "") -> void:
	var shade:=MeshInstance3D.new(); var mesh:=QuadMesh.new(); mesh.size=layout.image; shade.mesh=mesh
	shade.position=Vector3(0,layout.image_y,.008); shade.material_override=_material(Color(0,0,0,.45),13); card.add_child(shade)
	# With a stage to name, the spinner moves up and the stage reads beneath it.
	_spinner=Node3D.new(); _spinner.position=Vector3(0,layout.image_y+(.022 if not stage.is_empty() else 0.0),.010); card.add_child(_spinner)
	if not stage.is_empty():
		var words:=_label(_fit_title(stage,"",layout.image.x-.02,12),Vector3(0,layout.image_y-.045,.012),12,card)
		words.render_priority=15; words.modulate=Color.WHITE # On the dark shade in every palette, like the dots.
	for index in SPINNER_DOTS:
		var angle := TAU*index/SPINNER_DOTS
		var dot:=_quad(Vector2.ONE*.014,Vector3(cos(angle),sin(angle),0)*.036,Color(1,1,1,.15+.85*index/float(SPINNER_DOTS-1)),14)
		dot.material_override.set_shader_parameter("corner_radius",.007); _spinner.add_child(dot)
		dot.material_override.set_shader_parameter("keep_opacity",true) # The fading tail is what shows it turning.

func _builtin_title(id: String) -> String:
	for item in BUILTINS:
		if item[0]==id: return I18n.t(item[1])
	return id

func _paging(pages: int,y: float,x: float = -.63,builtins: bool = false) -> void:
	if pages<=1: return
	var current := builtin_page if builtins else page
	_glyph(BUILTIN_PREVIOUS if builtins else PREVIOUS,"previous",Vector2(x,y),.06,current>0)
	_glyph(BUILTIN_NEXT if builtins else NEXT,"next",Vector2(x+.20,y),.06,current<pages-1)
	_label("%d / %d"%[current+1,pages],Vector3(x+.10,y,.009),TEXT_AUX)

func personal_filter() -> String:
	return "" if reveal_import_mode == mode else str(library.collection.filters.get(mode,""))

func dropdown_button(target: int, caption: String, centre: Vector2, width: float) -> void:
	_button(target,"",centre,Vector2(width,.066))
	var node: Node3D=_buttons.back().node
	_left(caption,Vector2(-width*.5+.018,0),TEXT_AUX,width-.074,UiTheme.color("label"),node)
	_icon("chevron_down",Vector3(width*.5-.028,0,.007),.027,UiTheme.color("label"),node)
	_tips[target]=caption

func _update_highlights() -> void:
	super()
	collection_view.highlight(self)

func _draw_delete() -> void:
	_left(I18n.t("Remove selected scenes?"),Vector2(LEFT,_top-.24),TEXT_TITLE)
	_left(I18n.t("Original images are kept" if selected.any(func(id): return _scene_row(str(id)).is_empty()) else "Original files are kept"),Vector2(LEFT,_top-.33),TEXT_BODY,1.30,MUTED)
	var y:=_top-.43
	for descriptor in library.MODES:
		if selected.has(str(library.bindings.get(descriptor.id,{}).get("id",""))):
			_left(I18n.t(descriptor.label)+" → "+_builtin_title(str(descriptor.default)),Vector2(LEFT,y),TEXT_BODY); y-=.07
	_button(BACK,I18n.t("Cancel"),Vector2(.16,_bottom+.10),Vector2(.30,.075))
	_danger(CONFIRM,I18n.t("Remove"),Vector2(.51,_bottom+.10),Vector2(.30,.075),not _state.get("busy",false))

## The settings of the viewer's own scene, in order: what each row is called and what it holds. The
## page is laid out from this list, so a row added here needs no other change.
func _scene_adjust_rows() -> Array:
	var scenes:=_scene_state()
	var rows: Array=[]
	var names: Array=[]
	rows.append({"key":"scene_play_dim","value":scenes.get("play_dim",1.0),"choices":[{"value":1.0,"label":"100%"},{"value":.5,"label":"50%"},{"value":.25,"label":"25%"},{"value":.1,"label":"10%"}]})
	# Some scenes arrive with everything too big or too small for a person standing in them.
	# A coarse row steps from 1/100 to ×100; the fine row scales that stop by 50%–200%.
	var stops: Array[String]=SceneLibrary.SIZE_STOP_NAMES
	rows.append({"key":"scene_size_coarse","value":int(scenes.get("size_stop",SceneLibrary.ONE_STOP)),"slider":true,"span":Vector3(0,stops.size()-1,1),"unit":"","decimals":0,
		"nudge_step":1,"nudge_sides":true,"value_labels":stops,"ticks":[SceneLibrary.ONE_STOP]})
	rows.append({"key":"scene_size_fine","value":roundf(float(scenes.get("size_fine",1.0))*100.0),"slider":true,"span":Vector3(SceneLibrary.SIZE_FINE.x*100,SceneLibrary.SIZE_FINE.y*100,1),"unit":"%","decimals":0,
		"nudge_step":1,"nudge_sides":true,"ticks":[100],"times":SceneLibrary.SIZE_STOPS[clampi(int(scenes.get("size_stop",SceneLibrary.ONE_STOP)),0,stops.size()-1)]})
	names=["Scene brightness during playback","Adjust scene size","Fine-tune scene size"]
	if not _state.get("photo_active",false) and not scenes.get("gaussian",false):
		rows.push_front({"key":"scene_screen_light","value":scenes.get("screen_light",.7),"choices":IMPORT_LIGHT_LEVELS,"compact":true})
		names.push_front("Reflected screen light")
	if scenes.get("daylight",false):
		var kind:=str(scenes.get("lighting","day"))
		rows.append({"key":"scene_lighting","value":kind,"compact":true,"choices":[
			{"value":"day","label":"Sunlight"}, {"value":"moon","label":"Moonlight"},
			{"value":"warm","label":"Warm light"}, {"value":"off","label":"Off"}]})
		names.append("Room lighting")
		if kind!="off":
			rows.append({"key":"scene_light_direction","value":str(scenes.get("direction","auto")),"compact":true,"choices":[
				{"value":"auto","label":"Automatic"}, {"value":"front","label":"Front"},
				{"value":"back","label":"Behind"}, {"value":"left","label":"Left"}, {"value":"right","label":"Right"}]})
			names.append("Lighting scene" if scenes.get("turning",false) else "Lighting failed" if scenes.get("turn_failed",false) else "Light direction")
			var levels: Array=[]
			for percent in SceneLibrary.LIGHT_LEVELS: levels.append({"value":percent,"label":str(percent)+"%"})
			rows.append({"key":"scene_light_percent","value":int(scenes.get("light_percent",100)),"choices":levels,"compact":true})
			names.append("Light brightness")
	if scenes.get("baked",false):
		rows.append({"key":"scene_bake","value":scenes.get("bake",1.0),"choices":[{"value":0.0,"label":"Off"},{"value":.5,"label":"50%"},{"value":1.0,"label":"100%"}]})
		names.append("Baked lighting")
	rows.append({"key":"scene_screen_pin","value":scenes.get("screen_pinned",false),"choices":[],"switch":true,"hint":"The screen stays here while you walk"})
	names.append("Pin screen in scene")
	if not scenes.get("own_sky",true):
		# A scene that came without a sky can have any panorama behind it.
		var skies: Array=[{"value":"","label":"Dark background"}]
		if scenes.get("daylight",false): skies=[{"value":"","label":"Automatic"},{"value":"dark","label":"Dark background"}]
		for item in BUILTINS:
			if item[0] in ["belfast","morning","night"]: skies.append({"value":item[0],"label":item[1]})
		for row in library.rows(): skies.append({"value":str(row.id),"label":str(row.title)})
		var behind:=str(scenes.get("backdrop",""))
		rows.append({"key":"scene_backdrop","value":behind if skies.any(func(option): return option.value==behind) else "","choices":skies})
		names.append("Background")
	var result: Array=[]
	for index in rows.size():
		if _state.get("photo_active", false) and rows[index].key in ["scene_screen_pin", "scene_play_dim"]: continue
		result.append([names[index],rows[index]])
	return result

## Rows of a scene's settings stand this far apart, closing up only when there are so many that
## the page would outgrow the menu.
func _scene_adjust_height() -> float:
	var count:=_scene_adjust_rows().size()
	return ADJUST_HEAD+_scene_adjust_lead()+maxf(0.0,count-1.0)*_scene_adjust_step(count)+ADJUST_FOOT

## What the scene and the things put in it ask of the headset: {scene, items, total, smooth, over}.
func _scene_load() -> Dictionary:
	var decor: Variant=_state.get("scene_decor")
	return decor.get("load",{}) if decor is Dictionary else {}

## Room above the rows for the line that says the headset is being asked for too much.
func _scene_adjust_lead() -> float:
	return DecorView.WARNING if int(_scene_load().get("over",0))>0 else 0.0

func _scene_adjust_step(count: int) -> float:
	return minf(ADJUST_ROW,(ADJUST_TALLEST-ADJUST_HEAD-_scene_adjust_lead()-ADJUST_FOOT)/maxf(1.0,count-1.0))

func _can_exit_scene() -> bool:
	var scenes := _scene_state()
	return _scene_active() and not _state.get("scene_locked",false) and not scenes.get("busy",false) and str(scenes.get("pending","")).is_empty()

func _exit_scene_button(at: Vector2) -> void:
	var enabled := _can_exit_scene()
	_button(EXIT_SCENE,"",at,Vector2(.34,.075),enabled)
	var button: Dictionary = _buttons.back()
	button.caption_grown = true
	var label := I18n.t("Exit scene")
	var left := -(text_width(label,TEXT_BODY)+.054)*.5
	_icon("undo",Vector3(left+.018,0,.007),.037,ACCENT if enabled else MUTED,button.node)
	_left(label,Vector2(left+.054,0),TEXT_BODY,.255,button.foreground if enabled else MUTED,button.node)

static func _volume_row(key: String, value: float) -> Dictionary:
	return {"key":key,"value":value,"slider":true,"span":Vector3(0,100,5),
		"unit":"%","decimals":0,"nudge_step":5,"nudge_sides":true}

func _draw_adjust() -> void:
	var choice:=str(_state.get("choice",""))
	var rows: Array=[]
	var names: Array=["Direction","Brightness"]
	if _scene_active():
		names=[]
		for item in _scene_adjust_rows():
			names.append(item[0]); rows.append(item[1])
		_exit_scene_button(Vector2(-.49,_bottom+.13))
		_button(CURRENT,I18n.t("Return to start"),Vector2(-.04,_bottom+.13),Vector2(.46,.075))
		_button(SET_ENTRY,I18n.t("Set as entry point"),Vector2(.44,_bottom+.13),Vector2(.46,.075))
		_tips[SET_ENTRY]=I18n.t("Start here, facing this way, whenever this scene opens.")
	elif choice=="galaxy_concert":
		concert_colors.draw(self, _state)
		var volume := _volume_row("concert_volume", _state.get("concert_volume", 25.))
		volume.release_only = true
		_left(I18n.t("Ambient sound"),Vector2(LEFT,-.475),TEXT_BODY,.43)
		choices.field(null,volume,Vector2(.25,-.475),.82,.07)
		return
	elif choice=="cinema":
		names=["Cinema lighting","Cinema interaction","Viewing brightness"]
		rows=[{"key":"cinema_lights","value":_state.get("cinema_lights","auto"),"choices":[{"value":"auto","label":"Auto lights"},{"value":"on","label":"Lights on"},{"value":"off","label":"Lights off"}]},
			{"key":"cinema_interaction","value":_state.get("cinema_interaction","watch"),"choices":[{"value":"watch","label":"Watch"},{"value":"move","label":"Free movement"}]},
			{"key":"cinema_viewing_brightness","value":_state.get("cinema_viewing_brightness","low"),"choices":[{"value":"soft","label":"Soft light"},{"value":"dim","label":"Dim"},{"value":"low","label":"Low light"}]}]
		if _state.get("cinema_seats", false):
			_button(CHOOSE_SEAT,I18n.t("Halls & seats"),Vector2(-.22,_bottom+.13),Vector2(.46,.075))
		_button(CURRENT,I18n.t("Return to start"),Vector2(.44,_bottom+.13),Vector2(.46,.075),bool(_state.get("cinema_ready",true)))
	elif choice=="private_beach":
		names=["Time of day","Cinema interaction","Ambient sound"]
		rows=[{"key":"beach_time_mode","value":_state.get("beach_time_mode","auto"),"choices":[{"value":"auto","label":"Auto"},{"value":"day","label":"Day"},{"value":"night","label":"Night"}]},
			{"key":"cinema_interaction","value":_state.get("cinema_interaction","watch"),"choices":[{"value":"watch","label":"Watch"},{"value":"move","label":"Free movement"}]},
			_volume_row("beach_volume",_state.get("beach_volume",60.0))]
		if not _state.get("cinema_free_screen",false) and not _state.get("photo_active",false):
			_button(BEACH_SCREEN,I18n.t("Screen placement"),Vector2(-.22,_bottom+.13),Vector2(.46,.075),bool(_state.get("cinema_ready",false)))
		_button(CURRENT,I18n.t("Return to start"),Vector2(.44,_bottom+.13),Vector2(.46,.075),bool(_state.get("cinema_ready",false)))
	elif choice=="aegean_terrace":
		var terrace: Dictionary = _state.get("terrace",{})
		names=["Time of day","Pool reflection","Ambient sound"]
		rows=[{"key":"terrace_time","value":terrace.get("time","auto"),"choices":[{"value":"auto","label":"Auto"},{"value":"dusk","label":"Dusk"},{"value":"night","label":"Nightfall"}]},
			{"key":"terrace_pool","value":terrace.get("pool",true),"choices":[],"switch":true,"hint":"Pool reflection"},
			_volume_row("terrace_volume",terrace.get("volume",0.))]
		if not _state.get("photo_active",false):
			# One or the other: with a glow around the picture none of the film's light falls on the walls.
			var glowing: bool = _state.get("mood_light",{}).get("on",false)
			rows.insert(1,{"key":"cinema_screen_light","value":_state.get("cinema_screen_light",1.0),"choices":SCREEN_LIGHT_LEVELS.map(func(level: Dictionary) -> Dictionary:
				return level.merged({"disabled":true,"hint":"Off while screen ambient light is on"}) if glowing else level)})
			names.insert(1,"Reflected screen light")
		if not _state.get("photo_active",false):
			_button(FREE_RESET,I18n.t("Reset picture"),Vector2(-.04,_bottom+.13),Vector2(.46,.075),bool(_state.get("cinema_ready",false)))
		_button(CURRENT,I18n.t("Return to start"),Vector2(.44,_bottom+.13),Vector2(.46,.075),bool(_state.get("cinema_ready",false)))
	elif choice in ["magic_cottage","christmas_cabin"]:
		rows=[{"key":"background_brightness","value":_state.get("brightness",1.0),"choices":[{"value":.5,"label":"50%"},{"value":.75,"label":"75%"},{"value":1.0,"label":"100%"},{"value":1.25,"label":"125%"}]}]
		names=["Brightness"]
		if _state.has("cabin"):
			var cabin: Dictionary = _state.cabin
			rows.append({"key":"cabin_style","value":cabin.style,"choices":[{"value":"classic","label":"Classic"},{"value":"warm","label":"Warm"},{"value":"cool","label":"Cool"}]})
			names.append("Style")
			rows.append({"key":"cabin_lift","value":roundi(cabin.seat_lift * 100.),"slider":true,"span":Vector3(0,60,5),
				"unit":"cm","decimals":0,"nudge_step":5,"nudge_sides":true,"ticks":[0]})
			names.append("Floating seat")
			rows.append(_volume_row("cabin_volume",cabin.volume))
			names.append("Music volume")
		if _state.has("attic_wand"):
			var wands: Array=[]
			for style in Wand.STYLES: wands.append({"value":style,"label":Wand.NAMES[style],"picture":Wand.picture(style)})
			rows.append({"key":"attic_wand","value":_state.attic_wand,"choices":wands,"swatches":true})
			names.append("Wand")
		if _state.has("attic_style") and not AtticSkins.SKINS.is_empty():
			# The attic and each of its skins, as the view from the seat.
			var styles: Array=[{"value":"","label":"Wizard's Attic","picture":load("res://backgrounds/previews/magic_cottage.jpg")}]
			for id in AtticSkins.SKINS:
				var titles: Dictionary=AtticSkins.SKINS[id].titles
				styles.append({"value":id,"label":titles.get(I18n.language,titles.en),"picture":load("res://environments/magic_cottage/skins/%s/preview.jpg"%id)})
			rows.append({"key":"attic_style","value":_state.attic_style,"choices":styles,"swatches":true})
			names.append("Style")
		if _state.has("attic_lift"):
			rows.append({"key":"attic_lift","value":_state.attic_lift,"slider":true,"span":Vector3(0,_state.get("attic_lift_max",60),5),
				"unit":"cm","decimals":0,"nudge_step":5,"nudge_sides":true,"ticks":[0]})
			names.append("Floating seat")
		if _state.has("seat_forward"):
			var slot := names.find("Floating seat") + 1
			rows.insert(slot, {"key":"seat_forward","value":_state.seat_forward,"slider":true,"span":Vector3(-50,50,5),
				"unit":"cm","decimals":0,"nudge_step":5,"nudge_sides":true,"ticks":[0]})
			names.insert(slot, "Seat forward/back")
		if _state.has("attic_world"):
			var world: Dictionary = _state.attic_world
			var times := []
			const Times = preload("res://environments/magic_cottage/vistas/conditions.gd").TIMES
			for mode in Times: times.append({"value":mode,"label":Times[mode]})
			rows.append({"key":"attic_time","value":world.time,"choices":times})
			names.append("Time of day")
			rows.append({"key":"attic_weather","value":world.weather,"choices":[{"value":"auto","label":"Auto"},
				{"value":"clear","label":"Clear skies"},{"value":"mist","label":"Mist"},{"value":"storm","label":world.heavy}]})
			names.append("Weather")
			rows.append(_volume_row("attic_volume",world.volume))
			names.append("Ambient sound")
			if not _state.get("photo_active",false):
				rows.append({"key":"attic_screen_light","value":world.get("screen_light",true),"choices":[],"switch":true,"hint":"Reflected screen light"})
				names.append("Reflected screen light")
	elif choice not in ["dark","passthrough"]:
		rows=[{"key":"background_yaw", "value":_state.get("yaw", 0), "slider":true, "span":Vector3(0, 359, 1),
			"unit":"°", "decimals":0, "nudge_step":1, "nudge_sides":true, "wrap":true, "ticks":range(0, 360, 45)},
			{"key":"background_brightness","value":_state.get("brightness",1.0),"choices":[{"value":.5,"label":"50%"},{"value":.75,"label":"75%"},{"value":1.0,"label":"100%"},{"value":1.25,"label":"125%"}]}]
	if _uses_scene_light() and not _state.get("photo_active",false):
		var key := "beach_screen_light" if choice=="private_beach" else "cinema_screen_light"
		rows.append({"key":key,"value":_state.get(key,1.0),"choices":SCREEN_LIGHT_LEVELS})
		names.append("Reflected screen light")
	elif not _scene_active() and _state.has("cottage_screen") and not _state.get("photo_active", false):
		rows.append({"key":"cabin_play_dim" if _state.has("cabin") else "cottage_play_dim","value":_state.cottage_screen.play_dim,"choices":[{"value":1.,"label":"100%"},{"value":.5,"label":"50%"},{"value":.25,"label":"25%"},{"value":.1,"label":"10%"}]})
		names.append("Scene brightness during playback")
		_button(COTTAGE_SCREEN,I18n.t("Screen placement"),Vector2(.44,_bottom+.13),Vector2(.46,.075))
	if _state.get("photo_active", false):
		# Keep environmental controls. Movie-screen placement and locomotion do not operate on photos.
		for i in range(rows.size()-1, -1, -1):
			if rows[i].key == "cinema_interaction":
				rows.remove_at(i)
				names.remove_at(i)
	# Leave room for the buttons even with all three automatic lighting controls.
	var step:=_scene_adjust_step(rows.size()) if _scene_active() else .13 if rows.size()<=4 or _state.has("cottage_screen") else .115
	if _state.has("attic_world") and not _scene_active(): step = .080
	var lead:=_scene_adjust_lead() if _scene_active() else 0.0
	if lead>0.0: DecorView.warn(self,DecorView.load_text(_scene_load())+" · "+DecorView.over_text(_scene_load()),_top-.215)
	for i in rows.size():
		var y:=_top-.25-lead-i*step
		# Use the shared inline reading when a raised slider value would touch
		# the row above it. Keep the same limits, notches and press behaviour.
		if step<.09 and rows[i].get("nudge_sides",false):
			rows[i].nudge_sides=false
			rows[i].value_width=.19
		if _state.has("attic_world") and not _scene_active():
			if i >= 3: y -= .018
			if i >= (7 if _state.has("seat_forward") else 6): y -= .019
		_left(I18n.t(names[i]),Vector2(LEFT,y),TEXT_BODY,.43)
		# Keep short, fixed choices visible in one row.
		if (_uses_scene_light() or choice == "aegean_terrace") and rows[i].has("choices"): rows[i].compact = true
		choices.field(null,rows[i],Vector2(.61 if rows[i].get("switch",false) else .25,y),.11 if rows[i].get("switch",false) else .82,.07)
		# Between the name and the − key: puts the scene back at the size it was modelled at.
		if rows[i].key=="scene_size_coarse":
			_glyph(SIZE_RESET,"refresh",Vector2(-.205,y),.06,not is_equal_approx(float(_scene_state().get("size",1.0)),1.0),I18n.t("Reset scene size"))
	if not _scene_active() and _state.has("cinema_free_screen"):
		draw_free_screen(_top-.25-rows.size()*step)
	if (_uses_scene_light() or choice == "aegean_terrace") and not _state.get("cinema_ready",true):
		for button in _buttons:
			if not choices.targets.has(button.target): continue
			button.enabled=false; button.foreground=MUTED
			for child in button.node.get_children():
				if child is Label3D: child.modulate=MUTED

func draw_free_screen(y: float) -> void:
	var enabled: bool = _state.cinema_free_screen
	var busy: bool = _state.choice == "private_beach" and _state.get("beach_screen_loading",false)
	_left(I18n.t("Free screen"),Vector2(-.62 if view == "seats" else LEFT,y),TEXT_BODY,.63)
	choices.field(null,{"key":"cinema_free_screen","value":enabled,"choices":[],"switch":true,"hint":"Free screen"},Vector2(.61,y),.11,.07)
	if enabled: _glyph(FREE_RESET,"refresh",Vector2(.385,y),.064,not busy,I18n.t("Reset"))
	if busy:
		for button in _buttons:
			if choices.targets.get(button.target,{}).get("key") == "cinema_free_screen": button.enabled = false

func _draw_cottage_screen() -> void:
	if _state.has("cabin"):
		var span: Vector3 = _state.cabin_distance_range
		_left(I18n.t("Screen distance"), Vector2(LEFT, _top-.26), TEXT_BODY, .45)
		choices.field(null, {"slider":true,"key":"cabin_screen_distance","value":_state.cabin_screen_distance,
			"span":span,"unit":"m","decimals":2,"nudge_step":span.z,"nudge_sides":true}, Vector2(.25,_top-.26), .82,.07)
		_left(I18n.t("Picture size"), Vector2(LEFT, _top-.39), TEXT_BODY, .45)
		choices.field(null, {"slider":true,"key":"cinema_picture_size","value":_state.cinema_picture_size,
			"span":Vector3(40,100,5),"unit":"%","decimals":0,"nudge_step":5,"nudge_sides":true}, Vector2(.25,_top-.39), .82,.07)
		_button(COTTAGE_RESET,I18n.t("Reset picture"),Vector2(.37,_bottom+.13),Vector2(.59,.075))
		return
	var labels := ["Nearest screen position","Farthest screen position","Minimum picture size","Maximum picture size"]
	var keys := ["near","far","minimum","maximum"]
	for i in keys.size():
		var key: String = keys[i]
		var span: Vector3 = CottageFilm.RANGES[key]
		if key=="near": span.y=minf(span.y,_state.cottage_screen.far-.1)
		if key=="far": span.x=maxf(span.x,_state.cottage_screen.near+.1)
		var y := _top-.26-i*.13
		_left(I18n.t(labels[i]),Vector2(LEFT,y),TEXT_BODY,.45)
		choices.field(null,{"slider":true,"key":"cottage_"+key,"value":_state.cottage_screen[key],
			"span":span,"unit":"m" if i<2 else "%","decimals":1 if i<2 else 0,"nudge_step":span.z},Vector2(.25,y),.82,.07)
	_button(COTTAGE_RESET,I18n.t("Return screen to arch"),Vector2(.37,_bottom+.13),Vector2(.59,.075))

func _draw_beach_screen() -> void:
	var busy: bool = _state.get("beach_screen_loading",false)
	var rows := [
		["width","Screen width",Vector3(1,20,.5),"m"],
		["distance","Forward / back",Vector3(-40,40,.5),"m"],
		["tilt","Tilt",Vector3(-15,15,1),"°"]]
	for i in rows.size():
		var row: Array=rows[i]; var y:=_top-.26-i*.13
		_left(I18n.t(row[1]),Vector2(LEFT,y),TEXT_BODY,.40)
		choices.field(null,{"slider":true,"key":row[0],"value":screen_edit.values.get(row[0],0),"span":row[2],"unit":row[3],"nudge_step":row[2].z},Vector2(.25,y),.82,.07)
	if busy:
		for button in _buttons:
			if choices.targets.has(button.target): button.enabled=false
	_button(BEACH_RESET,I18n.t("Reset"),Vector2(-.38,_bottom+.15),Vector2(.26,.075),not busy)
	_button(BACK,I18n.t("Back" if busy else "Cancel"),Vector2(0,_bottom+.15),Vector2(.26,.075))
	_button(BEACH_APPLY,I18n.t("Apply"),Vector2(.44,_bottom+.15),Vector2(.46,.075),not busy and _state.get("cinema_ready",false))
	var error:=str(_state.get("beach_screen_error",""))
	var status: String="Applying…" if busy else ""
	if not busy and not error.is_empty():
		if "water" in error or "ground" in error: status="Keep the screen on dry sand"
		elif "intersects" in error or "reachable" in error: status="Not enough space here"
		elif "tracking" in error: status="Head tracking unavailable"
		else: status="Could not move screen"
	_left(I18n.t(status),Vector2(LEFT,_bottom+.045),TEXT_AUX,1.30,MUTED)

func _activate(target: int) -> void:
	if _screen_lock_target(target): command.emit("screen_lock_notice", ""); return
	if choices.action(target): return
	if target==FREE_RESET: _choice_changed("cinema_free_reset", true); return
	if target==COTTAGE_SCREEN: view="cottage_screen"; choices.reset(); refresh(); return
	if target==COTTAGE_RESET: _choice_changed("cabin_screen_reset" if _state.has("cabin") else "cottage_reset", true); return
	if target==SIZE_RESET: _choice_changed("scene_size",100.0); refresh(); return
	if target in [BEACH_APPLY,BEACH_RESET] and has_pointer_capture(): return
	if target==BEACH_SCREEN: command.emit("edit_beach_screen",null); return
	if target==BEACH_APPLY: command.emit("apply_beach_screen",screen_edit.candidate()); refresh(); return
	if target==BEACH_RESET: screen_edit.reset(_state.beach_screen_default); refresh(); return
	if target==CLOSE: dismiss(); return
	if target==DRAWING:
		if view=="scene" and modal.is_empty() and _can_draw(): command.emit("spatial_drawing", null)
		return
	if target==EXIT_SCENE:
		if modal.is_empty() and view in ["scene","adjust"] and _can_exit_scene(): command.emit("scene_exit",null)
		return
	if target==CHOOSE_SEAT: session_control_requested.emit("cinema_seats"); return
	if view=="seats" and modal.is_empty() and target!=BACK:
		seat_map.activate(self,target); return
	if collection_view.action(self,target) or GalleryView.action(self,target): return
	if DecorView.activate(self,target): return
	if RoomView.activate(self,target): return
	if target==DECOR: view="decor"; page=0; bulk=false; selected.clear(); refresh(); return
	if target==BACK: navigate_back(); return
	if target==ADD_SCENE and not is_instance_valid(scene_import): return
	if target in [ADD_IMAGE,ADD_SCENE]:
		modal=""; command.emit("add" if target==ADD_IMAGE else "scene_add",null); refresh(); return
	if target==HELP:
		# Opens on 3D scenes, except from where a panorama is being confirmed or was turned down.
		_help_scene=modal!="issues" and view not in ["review","import_error"]
		_help_return=modal; modal="requirements"; refresh(); return
	if target in [HELP_IMAGE,HELP_SCENE]: _help_scene=target==HELP_SCENE; refresh(); return
	if target==SET_ENTRY: modal="entry"; refresh(); return
	if target==GALLERY: view="gallery"; page=gallery_page; bulk=false; selected.clear(); refresh(); return  # GalleryView.draw places the first visit
	if target==CONFIRM and modal=="entry":
		modal=""; _notice=I18n.t("Entry point saved"); command.emit("scene_set_entry",null); refresh(); return
	if target==ISSUES: modal="issues"; _issue_index=0; refresh(); return
	if target in [BUILTIN_NEXT,BUILTIN_PREVIOUS]:
		builtin_page += 1 if target==BUILTIN_NEXT else -1
		refresh(); return
	if target in [NEXT,PREVIOUS]:
		if modal=="issues" or view=="import_error": _issue_index+=1 if target==NEXT else -1
		else: page+=1 if target==NEXT else -1
		refresh(); return
	if target==ENTRY_ATMOSPHERE: view="atmosphere"; refresh(); return
	if target==ENTRY_MOOD:
		if not _styles_blocked(): styles.enter(self)
		return
	if styles.activate(self, target): return
	if target>=ATMOSPHERE and target<=ATMOSPHERE+Atmosphere.THEMES.size():
		command.emit("atmosphere",{"mode":mode,"key":"theme","value":"" if target==ATMOSPHERE else str(Atmosphere.THEMES[target-ATMOSPHERE-1].id)}); refresh(); return
	if target==ATMOSPHERE_AMOUNT:
		command.emit("atmosphere",{"mode":mode,"key":"amount","value":(int(_state.get("atmosphere",{}).get("amount",Atmosphere.DEFAULT_AMOUNT))+1)%Atmosphere.AMOUNTS.size()}); refresh(); return
	if target==ATMOSPHERE_SOUND:
		command.emit("atmosphere",{"mode":mode,"key":"sound","value":not _state.get("atmosphere",{}).get("sound",true)}); refresh(); return
	if target==MANAGE: view="manage"; page=0
	elif target==ADD:
		modal="add"
	elif target==CURRENT:
		command.emit("scene_home" if view=="adjust" and _scene_active() else "home" if view=="adjust" else "use_current",mode); return
	elif target==ADJUST: view="adjust"
	elif target==REVIEW: view="review"; page=0; selected=library.reviews.keys().duplicate()
	elif target==APPROVE:
		var count:=selected.size()
		if library.approve_reviews(selected):
			_notice=I18n.t("Added %d scenes")%count
			selected=library.reviews.keys().duplicate(); view="manage" if selected.is_empty() else "review"; page=0
	elif target==SKIP:
		library.skip_reviews(selected); selected=library.reviews.keys().duplicate()
		if selected.is_empty(): view="manage"; page=0
	elif target==BULK: bulk=not bulk; selected.clear()
	elif target==SELECT_ALL: selected=_cards.map(func(card): return str(card.id))
	elif target==REMOVE: modal="delete"
	elif target==CONFIRM:
		var scenes: Array=selected.filter(func(id): return not _scene_row(str(id)).is_empty())
		var images: Array=selected.filter(func(id): return not scenes.has(id))
		if not images.is_empty(): command.emit("remove",images)
		if not scenes.is_empty(): command.emit("scene_remove",scenes)
		modal=""; selected.clear(); bulk=false
	elif target == EDIT and view == "adjust" and mode == "global" and _state.get("choice") == "galaxy_concert" and modal in ["", concert_colors.HEX]:
		concert_colors.edit_hex(self)
	elif target == SAVE and modal == concert_colors.HEX:
		concert_colors.save_hex(self)
		return
	elif target==EDIT: _edit_name()
	elif target==SAVE: _save_name()
	elif target>=CARD and target<CARD+_cards.size():
		var id:=str(_cards[target-CARD].id)
		if bulk or view=="review":
			if selected.has(id): selected.erase(id)
			else: selected.append(id)
		elif id==ADDING_CARD: return
		elif view in ["gallery","gallery_pick"]: GalleryView.activate(self,_cards[target-CARD])
		elif _cards[target-CARD].get("scene",false): command.emit("scene_select",id)
		else: command.emit("select",{"mode":mode,"id":id})
	refresh()

func _edit_name() -> void:
	var target := rename_id
	editor.begin("background_name",draft,80,func(value): draft=value; refresh(),func(value): draft=value; _save_name(), Callable(),
		func(): return visible and modal == "rename" and rename_id == target)
	if editor.custom: editor.editor.select_all()

func _save_name() -> void:
	draft=editor.finish("background_name",draft).strip_edges()
	if not _scene_row(rename_id).is_empty():
		if not draft.is_empty(): command.emit("scene_rename",{"id":rename_id,"title":draft}); modal=""; refresh()
		return
	if library.rename_asset(rename_id,draft): modal=""; refresh()

func stick_scroll(y: float,delta: float) -> void:
	if choices.stick_scroll(y,delta) or not modal.is_empty() or has_pointer_capture(): return
	if not is_finite(y) or absf(y)<.3: _scroll=0; return
	_scroll-=y*delta*3
	if absf(_scroll)>=1:
		var step := 1 if _scroll>0 else -1
		var hovered := _hover.values()
		if view=="scene" and (not _buttons.any(func(b): return b.target==NEXT) or _buttons.any(func(b): return hovered.has(b.target) and _in_builtin_row(b.rect.get_center().y))):
			builtin_page += step
		else:
			page += step
		_scroll=0; refresh()

func press_pointer(hand: String,origin: Vector3,direction: Vector3,tracked: bool) -> bool:
	if tracked and _screen_lock_target(int(ray_hit(origin,direction).get("target",NONE))): command.emit("screen_lock_notice", hand); return true
	if choices.press(hand,origin,direction,tracked): return true
	var hit:=ray_hit(origin,direction) if tracked else {}
	if modal.is_empty() and view in ["scene","manage","review","gallery","gallery_pick","decor"] and not hit.is_empty() and hit.point.y<_top-.17 and hit.point.y>_bottom+.17:
		var id := _card_at_target(int(hit.target))
		var builtins := _in_builtin_row(hit.point.y)
		_drag={"hand":hand,"target":int(hit.target),"id":id,"y":hit.point.y,"page":builtin_page if builtins else page,"builtins":builtins,"moved":false}; return true
	return super(hand,origin,direction,tracked)

func update_pointer(hand: String,origin: Vector3,direction: Vector3,tracked: bool) -> void:
	super(hand,origin,direction,tracked); choices.update(hand,origin,direction,tracked)
	if _drag.get("hand","")!=hand: return
	if not tracked: _drag.clear(); return
	var point: Variant=project_pointer(origin,direction,Transform3D.IDENTITY)
	if point==null: return
	if absf(point.y-float(_drag.y))>.04:
		_drag.moved=true
		var dragged_page := int(_drag.page)+roundi((point.y-float(_drag.y))/.18)
		if _drag.builtins: builtin_page=dragged_page
		else: page=dragged_page
		refresh()

func release_pointer(hand: String,origin: Vector3,direction: Vector3,tracked: bool) -> void:
	_release_footer(hand, origin, direction, tracked)
	if choices.capture.get("hand","")==hand: choices.release(hand,origin,direction,tracked); return
	if _drag.get("hand","")!=hand: return
	var drag:=_drag.duplicate(); _drag.clear()
	var hit:=ray_hit(origin,direction) if tracked else {}
	if not drag.moved and int(hit.get("target",NONE))==int(drag.target):
		if not str(drag.get("id","")).is_empty() and _card_at_target(int(drag.target))!=str(drag.id): return
		_activate(int(drag.target))

func _card_at_target(target: int) -> String:
	for first: int in [CARD,collection_view.STARS,collection_view.MORE]:
		var index := target-first
		if index>=0 and index<_cards.size(): return str(_cards[index].id)
	return ""

func cancel_pointer(hand: String) -> void:
	choices.cancel(hand)
	if _drag.get("hand","")==hand: _drag.clear()
	super(hand)


func _screen_lock_target(target: int) -> bool:
	if target == FREE_RESET or choices.targets.get(target,{}).get("key") == "cinema_free_screen":
		return bool(_state.get("free_screen_locked",false))
	return bool(_state.get("screen_edit_locked", false)) and (target in [BEACH_SCREEN, BEACH_APPLY, BEACH_RESET, COTTAGE_SCREEN, COTTAGE_RESET] or (view in ["beach_screen","cottage_screen"] and choices.targets.has(target)))

func _apply_screen_lock() -> void:
	for button in _buttons:
		if not _screen_lock_target(int(button.target)): continue
		button.enabled = false; button["hover_disabled"] = true
		_tips[button.target] = I18n.t("Unlock to adjust")
		for child in button.node.get_children():
			if child is Label3D: child.modulate = MUTED
