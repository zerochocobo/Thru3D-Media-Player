extends RefCounted
## One panel for stills and video. Capture stays live while the encoder drains. Only a
## new saved image crosses the bridge as a thumbnail. Settings are frozen per shutter press.
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const ChoiceFields := preload("res://scripts/choice_fields.gd")
const START := 401
const SETTINGS := 402
const EXIT := 403
const ROLL := 420
const RESET := 421
const PREVIOUS := 422
const NEXT := 423
const FOCUS := 424
const COPY := 425
const VIEW := 426
const LATEST := 427
const VIEW_HEIC := 428
const SECTION := 440
const KEYS := ["grid","blur","skin","light","format","size","fps","sound"]
const TITLES := ["Viewfinder grid","Background blur","Skin smoothing","Fill light","Save as",
	"Resolution","Frame rate","Sound"]
# Sizes and rates come from the camera.
const CHOICES := [["Off","On"],["Off","1","2","3"],
	["Off","1","2","3"],["Off","1","2","3"],["SBS JPG","3D HEIC","Both"],[],[],["Off","On"]]
const FORMATS := ["jpg","heic","both"]
const SIZE := 5
const RATE := 6
const SOUND := 7
const KEPT := ["grid","format","size","fps","sound"]
const PREVIEW := Vector2(-.317,.018)
var values := {"grid":0,"blur":0,"skin":0,"light":0,"format":0,"size":"","fps":30,"sound":1}
var video := false
var _can_record := false
var _asked_sound := false
var _failed_until := 0
var _timer: Label3D
var mode := "finder"
var expanded := false
var section := 4
var fields: RefCounted
# One short-lived request per physical press. Never catch up on stale taps
# after the headset or the camera has been suspended.
var _presses: Array[Dictionary] = []
var exit_until := 0
var _accepted := 0
var _status: Label3D
var _signature := []
var _index := 0
var _count := 0
var _edit := {}
var _focus := Vector2(-1,-1)
var _revision := -1
var _image: ImageTexture
var _thumb: ImageTexture
var _thumb_uri := ""
var _saved := 0
var _saved_until := 0
var _busy_until := 0
var _aspect := 1.0

func reset() -> void:
	mode = "finder"
	expanded = false
	if fields: fields.reset()
	_presses.clear()
	exit_until = 0
	_accepted = 0
	_signature.clear()
	_revision = -1
	_image = null
	_thumb = null
	_thumb_uri = ""
	_saved = 0
	_saved_until = 0
	_busy_until = 0
	video = false
	section = 4
	_asked_sound = false
	_failed_until = 0

func restore(saved: Dictionary) -> void:
	for key in KEPT:
		if saved.has(key) and typeof(saved[key])==typeof(values[key]): values[key] = saved[key]
	values.grid = clampi(values.grid,0,1)
	values.format = clampi(values.format,0,FORMATS.size()-1)
	values.sound = clampi(values.sound,0,1)

func _keep(menu) -> void:
	var kept := {}
	for key in KEPT: kept[key] = values[key]
	menu.camera_settings_changed.emit(kept)

static func records(platform: Object) -> bool:
	return preload("res://scripts/platform_methods.gd").supports(platform,"toolbox_camera_start_video")

func clip_options(ask_sound := false) -> Dictionary:
	var size: PackedStringArray = str(values.size).split("x")
	var chosen: bool = size.size()==2
	return {"width":int(size[0]) if chosen else 0,"height":int(size[1]) if chosen else 0,
		"fps":int(values.fps),"sound":values.sound==1,"ask_sound":ask_sound}

## Nothing may change over while a picture, a clip or the camera itself is still busy.
func _locked(menu) -> bool:
	var info: Dictionary = menu.capture.photo
	return menu.capture.switching or info.exposing or info.pending>0 or not _presses.is_empty() or info.get("recording",false)

func _switch(menu, ask_sound := false) -> void:
	_accepted = -1
	_saved = -1
	_saved_until = 0
	_failed_until = 0
	_asked_sound = ask_sound
	_signature.clear() # the camera can settle within one tick, looking the same as before
	menu.capture.switch_camera(clip_options(ask_sound) if video else {})

func _show_video(menu, on: bool) -> void:
	video = on
	section = SIZE if video else 4
	# The other kind has its own latest picture.
	_thumb = null
	_thumb_uri = ""
	menu.capture.photo.erase("latest")
	_switch(menu)

## The shutter without aiming at it: trigger, A / X or a pinch away from the panel.
func trigger(menu) -> void:
	# Hands keep moving while recording. A pinch only ends it on the button itself.
	if video and menu.capture.photo.get("recording",false) and not menu.camera_controller_hint: return
	press(menu,START)

func back(menu) -> void:
	if video and menu.capture.photo.get("recording",false):
		menu.capture.finish_recording()
		menu.refresh()
		return
	if mode == "album":
		menu._platform.toolbox_photo_edit(-1,"")
		_image = null
		_thumb_uri = ""
		mode = "finder"
		menu._sync()
	elif expanded:
		expanded = false
		menu.refresh()
	else:
		menu.leave()

func _options(v: Dictionary) -> Dictionary:
	return {"blur":v.blur,"skin":v.skin,"light":v.light,"format":FORMATS[v.format]}

func _render(menu, export_copy := false) -> bool:
	var opts := _options(_edit)
	opts.merge({"x":_focus.x,"y":_focus.y,"export":export_copy})
	return menu._platform.toolbox_photo_edit(_index,JSON.stringify(opts))

func _load(menu, index: int) -> void:
	_index = index
	_edit = values.duplicate()
	_edit.blur = 0
	_edit.skin = 0
	_edit.light = 0
	_focus = Vector2(-1,-1)
	_image = null
	_revision = int(menu.capture.photo.revision)
	if _render(menu): mode = "album"

func focus(menu, point: Vector2) -> void:
	if not _image: return
	_focus = (point/_size()*Vector2(1,-1)+Vector2.ONE*.5).clamp(Vector2.ZERO,Vector2.ONE)
	if _edit.blur == 0: _edit.blur = 2
	_render(menu)
	menu.refresh()

func _advance(menu, now: int) -> void:
	while not _presses.is_empty() and now-_presses[0].time > 600:
		_presses.pop_front()
		_busy_until = now+950
	if _presses.is_empty() or menu.capture.photo.exposing: return
	if menu.capture.shutter(_presses[0].options): _presses.pop_front()

func _review(menu, output: Dictionary) -> void:
	# Collect siblings before leaving stops the native camera session.
	var entries := []
	if video:
		var clips: Variant = JSON.parse_string(menu._platform.toolbox_video_files())
		if clips is Array: entries = clips.filter(func(item): return item is Dictionary and item.has("uri"))
		menu.leave({"video":output,"camera_review":true,"entries":entries})
		return
	if preload("res://scripts/platform_methods.gd").supports(menu._platform,"toolbox_photo_files"):
		var files: Variant = JSON.parse_string(menu._platform.toolbox_photo_files())
		if files is Array:
			for item in files:
				if not item is Dictionary or not item.has("uri"): continue
				item["retained_source"] = {"projection":"flat","layout":1}
				entries.append(item)
	menu.leave({"photo":output,"panorama":false,"camera_review":true,"entries":entries})

func _record(menu, now: int) -> void:
	var info: Dictionary = menu.capture.photo
	if info.get("recording",false): menu.capture.finish_recording()
	elif menu.capture.record(values.sound==1): expanded = false
	else: _busy_until = now+950
	menu.refresh()

func press(menu, target: int, gaze := false) -> void:
	var now := Time.get_ticks_msec()
	var info: Dictionary = menu.capture.photo
	if target == EXIT:
		if mode == "finder" and gaze and now >= exit_until:
			exit_until = now+2200
			menu.refresh()
			return
		menu.leave()
		return
	if exit_until:
		exit_until = 0
		menu.refresh()
	if fields and fields.action(target): return
	if target == SETTINGS:
		if mode == "album":
			back(menu)
			return
		expanded = not expanded
	elif target == START and video:
		if menu.capture.switching: return
		if menu._head != null or info.get("recording",false): _record(menu,now)
		return
	elif target == START and menu._head != null and mode=="finder":
		if menu.capture.switching: return
		if info.pending+int(info.exposing)+_presses.size() >= info.limit:
			_busy_until = now+950
			return
		_busy_until = 0
		_presses.append({"time":now,"options":_options(values)})
		_advance(menu,now)
		return
	elif target >= SECTION and target < SECTION+KEYS.size() and expanded:
		section = target-SECTION
	elif target == ROLL and info.recent>0 and not info.exposing and _presses.is_empty():
		_count = int(info.recent)
		_load(menu,0)
	elif target == PREVIOUS and _index>0: _load(menu,_index-1)
	elif target == NEXT and _index+1<_count: _load(menu,_index+1)
	elif target == RESET: _load(menu,_index)
	elif target == LATEST and info.has("latest") and mode=="finder":
		if info.exposing or not _presses.is_empty() or menu.capture.switching or info.get("recording",false): return
		_review(menu,info.latest)
		return
	elif target in [VIEW,VIEW_HEIC] and info.has("view"):
		var output: Dictionary = info.view
		if target==VIEW_HEIC:
			if not output.has("heic"): return
			output = output.heic
		_review(menu,output)
		return
	elif target == COPY and _render(menu,true):
		mode = "finder"
		_image = null
	menu._sync()
	menu.refresh()

static func clock(ms: int) -> String:
	var s := ms/1000
	return "%02d:%02d"%[s/60,s%60] if s<3600 else "%d:%02d:%02d"%[s/3600,s/60%60,s%60]

func _video_message(info: Dictionary, now: int, controller: bool) -> String:
	if info.get("recording",false): return I18n.t("Trigger to stop" if controller else "Pinch the stop button")
	if now<_busy_until: return I18n.t("Camera busy · Try again")
	if info.pending>0: return I18n.t("Saving…")
	if info.notice=="save": return I18n.t("Could not save video")
	if info.notice=="storage": return I18n.t("Not enough storage space")
	if now<_saved_until:
		if info.notice=="sound": return I18n.t("Saved without sound")
		if info.notice=="limit": return I18n.t("Storage or size limit · Saved")
		var ms := int(info.get("latest",{}).get("duration_ms",0))
		return I18n.t("Saved")+(" · "+clock(ms) if ms>0 else "")
	if _asked_sound and info.get("sound","")=="denied": return I18n.t("Allow microphone access in system settings")
	return I18n.t("Pinch or trigger to record")

func _message(menu, info: Dictionary, now: int) -> String:
	if exit_until: return I18n.t("Confirm exit")
	if menu.capture.switching:
		return I18n.t("Allow access to continue" if menu.capture.awaiting_permission else "Starting camera…")
	if now<_failed_until: return I18n.t("Video unavailable · Photo mode")
	if video: return _video_message(info,now,menu.camera_controller_hint)
	if now<_busy_until: return I18n.t("Camera busy · Try again")
	if info.exposing: return I18n.t("Capturing…")
	if info.notice=="save": return I18n.t("Could not save photo")
	if info.notice=="timeout": return I18n.t("Camera timed out")
	if info.pending>=info.limit: return I18n.t("Saving…")
	if info.pending>0: return I18n.t("Saving · Ready to shoot")
	if now<_saved_until:
		if info.notice=="original": return I18n.t("No subject · Original saved")
		if info.notice=="jpg": return I18n.t("HEIC unavailable · JPG saved")
		return _saved_label(info)
	if expanded and values.blur+values.light+values.skin>0:
		return I18n.t("Originals saved alongside effects")
	return I18n.t("Pinch or trigger to shoot")

func _saved_label(info: Dictionary) -> String:
	var latest: Dictionary = info.get("latest",{})
	if latest.is_empty(): return I18n.t("Saved")
	var format := "JPG + HEIC" if latest.has("heic") else str(latest.name).get_extension().to_upper()
	return I18n.t("Saved")+" · "+format

func tick(menu) -> void:
	var info: Dictionary = menu.capture.photo
	var now := Time.get_ticks_msec()
	if menu.capture.switch_failed:
		menu.capture.switch_failed = false
		_show_video(menu,false)
		_failed_until = now+3500
	if menu.capture.switching:
		# The status on show is still the previous camera's.
		if exit_until and now>=exit_until: exit_until = 0
		_presses.clear()
	else:
		if _accepted != int(info.accepted):
			var fresh := _accepted>=0
			_accepted = int(info.accepted)
			if fresh and not menu._last_hand.is_empty(): menu.confirmed.emit(menu._last_hand)
		if _saved != int(info.saved_count):
			if _saved>=0: _saved_until = now+(1250 if info.notice=="" else 3000)
			_saved = int(info.saved_count)
	if mode=="finder":
		if menu._head==null: _presses.clear()
		var uri := str(info.get("latest",{}).get("path",""))
		if uri!=_thumb_uri:
			_thumb_uri = uri
			_thumb = null
			if not uri.is_empty():
				var pixels: PackedByteArray = menu._platform.toolbox_photo_preview()
				if pixels.size()==128*128*3:
					_thumb = ImageTexture.create_from_image(Image.create_from_data(128,128,false,Image.FORMAT_RGB8,pixels))
		if exit_until and now>=exit_until:
			exit_until = 0
			menu.refresh()
		_advance(menu,now)
	if mode=="album" and int(info.revision)!=_revision:
		_revision = int(info.revision)
		var rgb: PackedByteArray = menu._platform.toolbox_photo_preview()
		if rgb.size()==512*512*3:
			_image = ImageTexture.create_from_image(Image.create_from_data(512,512,false,Image.FORMAT_RGB8,rgb))
			_aspect = float(info.get("edit_aspect",1.0))
		else: _image = null
	var signature := [mode,info.eye_width,info.eye_height,info.recent>0,info.rendering,info.revision,info.issue,
		_thumb_uri,menu.camera_controller_hint,mode=="album" and info.pending>=info.limit,
		str(info.get("view",{}).get("path","")),video,menu.capture.switching,info.get("recording",false),
		info.get("sound",""),_rate(info)]
	if signature!=_signature:
		_signature = signature
		menu.refresh()
	if is_instance_valid(_status) and mode!="album":
		var text := _message(menu,info,now)
		if text!=_status.text:
			_status.text = text
			menu.composition_changed.emit()
	if is_instance_valid(_timer):
		var time := clock(int(info.get("elapsed_ms",0)))
		if time!=_timer.text:
			_timer.text = time
			menu.composition_changed.emit()

func _changed(key: String, value: Variant, menu) -> void:
	if mode=="album":
		_edit[key] = int(value)
		if key in ["blur","skin","light"]: _render(menu)
		return
	var info: Dictionary = menu.capture.photo
	# These reopen the camera, so they wait for whatever it is doing.
	if key in ["video","size","fps"] or (key=="sound" and value and info.get("sound","") in ["off","denied"]):
		if _locked(menu):
			_busy_until = Time.get_ticks_msec()+950
			return
		if key=="video":
			if bool(value)!=video: _show_video(menu,bool(value))
			return
		values[key] = str(value) if key=="size" else int(value)
		var unchanged: bool = values[key]==_current(key,info) and key!="sound"
		if not unchanged: _switch(menu,key=="sound")
	else: values[key] = int(value)
	_keep(menu)

## What the camera really runs at, which can differ from what was asked for.
func _current(key: String, info: Dictionary) -> Variant:
	match key:
		"size": return "%dx%d"%[info.eye_width,info.eye_height]
		"fps": return int(info.get("fps",0))
		"sound": return int(values.sound==1 and info.get("sound","")!="denied")
	return values[key]

## A camera without a fixed rate shows the one it reaches.
func _rate(info: Dictionary) -> int:
	var fps := int(info.get("fps",0))
	var measured := float(info.get("measured_fps",0))
	return roundi(measured) if measured>0 and measured<fps*.9 else fps

func _choices(menu, row: int, centre: Vector2, width: float, v: Dictionary) -> void:
	var options := []
	var key: String = KEYS[row]
	var value: Variant = v[key]
	if row>=SIZE:
		var info: Dictionary = menu.capture.photo
		value = v[key] if menu.capture.switching else _current(key,info)
		if row==SIZE:
			for size in info.get("sizes",[]):
				options.append({"value":"%dx%d"%[size[0],size[1]],"label":"%d × %d"%[size[0],size[1]],"literal":true})
		elif row==RATE:
			for fps in info.get("rates",[]): options.append({"value":int(fps),"label":"%d fps"%fps,"literal":true})
	for i in CHOICES[row].size():
		options.append({"value":i,"label":CHOICES[row][i]})
	var toggle := row in [0,SOUND]
	fields.field(null,{"key":key,"value":value,"choices":options,"compact":true,
		"switch":toggle,"hint":TITLES[row]},centre,.098 if toggle else width,.054)

func _row(menu, row: int, x: float, y: float, v: Dictionary) -> void:
	var label: Label3D = menu._label(I18n.t(TITLES[row]),Vector3(x,y,.006),16)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.modulate = menu.MUTED
	_choices(menu,row,Vector2(x+.398,y),.428,v)

func _rows(info: Dictionary) -> Array:
	if not video: return [0,1,2,3,4]
	var rows := [0,SIZE]
	if info.get("rates",[]).size()>1: rows.append(RATE)
	# No switch in packages that never ask for a microphone.
	if info.get("sound","none")!="none": rows.append(SOUND)
	return rows

func _settings(menu) -> void:
	var rows := _rows(menu.capture.photo)
	if section not in rows: section = rows[1]
	var step := .84/rows.size()
	for i in rows.size():
		var row: int = rows[i]
		var title := I18n.t(TITLES[row])
		menu._button(SECTION+row,title,Vector2((i-(rows.size()-1)*.5)*step,-.35),Vector2(step-.004,.052))
		var label: Label3D = menu._buttons.back().node.get_child(0)
		menu.set_label_size(label,15 if menu.text_width(title,17)>step-.012 else 17)
		menu._tab_face(row==section)
	_choices(menu,section,Vector2(0,-.421),.55,values)

func _size() -> Vector2:
	return Vector2(_aspect,1.0)*(.444/maxf(_aspect,1.0))

func _picture(parent: Node3D, texture: ImageTexture, size: Vector2) -> void:
	var quad := MeshInstance3D.new()
	var plane := QuadMesh.new()
	plane.size = size
	quad.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = texture
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.render_priority = 12
	quad.material_override = mat
	quad.position.z = .003
	parent.add_child(quad)

func draw(menu) -> void:
	var info: Dictionary = menu.capture.photo
	_status = null
	menu._hint = null
	menu._stats = null
	if not fields:
		fields = ChoiceFields.new(menu)
		fields.changed.connect(_changed.bind(menu))
	fields.begin(mode+str(expanded)+str(section)+str(video))
	if mode=="album":
		_album(menu,info)
		return
	_timer = null
	_can_record = records(menu._platform)
	var switching: bool = menu.capture.switching
	var recording: bool = info.get("recording",false)
	# Keep the shutter fixed relative to the head, also when the controls expand.
	var top := -.112 if _can_record else -.173
	var bottom := -.467 if expanded else -.323
	menu._set_backdrop(Vector2(.88 if expanded else .62,top-bottom),Vector2(0,(top+bottom)*.5))
	if recording:
		menu._icon("record",Vector3(-.062,-.147,.006),.03,UiTheme.color("record"))
		_timer = menu._label(clock(int(info.get("elapsed_ms",0))),Vector3(.018,-.147,.006),20)
	else:
		menu._button(LATEST,"",Vector2(-.241,-.228),Vector2(.084,.084),info.has("latest"),("video" if video else "image") if not _thumb else "")
		menu._tips[LATEST] = I18n.t("View in 3D")
		if _thumb and info.has("latest"):
			var aspect := float(info.latest.get("aspect",1.0))
			_picture(menu._buttons.back().node,_thumb,Vector2(aspect,1.0)*(.071/maxf(aspect,1.0)))
		if not video: menu._round(ROLL,"photo_wall",Vector2(-.142,-.228),.078,info.recent>0 and not switching,false,I18n.t("Recent shots"))
		menu._round(SETTINGS,"adjust",Vector2(.142,-.228),.078,true,false,I18n.t("Settings"))
		menu._round(EXIT,"check" if exit_until else "close",Vector2(.241,-.228),.078,true,false,I18n.t("Exit"))
	if video:
		menu._round(START,"stop" if recording else "record",Vector2(0,-.228),.09,not switching,false,I18n.t("Stop recording" if recording else "Record video"))
		if not switching: menu._buttons.back().node.get_child(1).material_override.albedo_color = UiTheme.color("record")
	else: menu._round(START,"tool_stereo",Vector2(0,-.228),.09,not switching,true,I18n.t("Take photo"))
	var hint := "A / X   ·   " if menu.camera_controller_hint else ""
	var detail := "%d fps"%_rate(info) if video and info.has("fps") else I18n.t("Per eye")
	menu._label(hint+"%d × %d  ·  "%[info.eye_width,info.eye_height]+detail,Vector3(-.154,-.296,.006),15).modulate = menu.MUTED
	_status = menu._label(_message(menu,info,Time.get_ticks_msec()),Vector3(.144,-.296,.006),15)
	if recording: return
	if expanded: _settings(menu)
	# Between the view and the shutter, where phone cameras keep it too.
	if _can_record: fields.field(null,{"key":"video","value":video,"choices":[
		{"value":false,"label":"Photo"},{"value":true,"label":"Video"}]},Vector2(0,-.147),.27,.043)

func _album(menu, info: Dictionary) -> void:
	menu._set_backdrop(Vector2(1.18,.68))
	menu._label(I18n.t("Recent shots")+"   %d / %d"%[_index+1,_count],Vector3(PREVIEW.x,.275,.006),18)
	menu._button(PREVIOUS,"‹",Vector2(-.504,.276),Vector2(.075,.057),_index>0)
	menu._button(NEXT,"›",Vector2(-.13,.276),Vector2(.075,.057),_index+1<_count)
	menu._text_button(FOCUS,"",PREVIEW,_size())
	if _image:
		_picture(menu._buttons.back().node,_image,_size())
		if _focus.x>=0:
			var p := PREVIEW+(_focus-Vector2(.5,.5))*_size()*Vector2(1,-1)
			menu._label("◎",Vector3(p.x,p.y,.012),24).modulate = menu.ACCENT
	for i in 4: _row(menu,i+1,-.059,.178-.084*i,_edit)
	var hint := "Tap to focus"
	if info.rendering: hint = "Processing…"
	elif info.issue=="person": hint = "No person detected"
	elif info.issue=="focus": hint = "Try a different point"
	elif info.issue=="read": hint = "Could not open photo"
	menu._label(I18n.t(hint),Vector3(.239,.271,.006),18).modulate = menu.ACCENT
	menu._button(RESET,I18n.t("Reset effects"),Vector2(.235,-.165),Vector2(.285,.063))
	menu._button(SETTINGS,I18n.t("Back to camera"),Vector2(-.432,-.269),Vector2(.246,.076))
	var shot: Dictionary = info.get("view",{})
	if shot.has("heic"):
		menu._button(VIEW,"3D · JPG",Vector2(-.217,-.269),Vector2(.15,.076))
		menu._button(VIEW_HEIC,"3D · HEIC",Vector2(-.047,-.269),Vector2(.164,.076))
	else:
		var format := str(shot.get("name","")).get_extension().to_upper()
		menu._button(VIEW,I18n.t("View in 3D")+" · "+format,Vector2(-.133,-.269),Vector2(.32,.076),info.has("view"))
	var ready: bool = _image!=null and not info.rendering and info.issue=="" and info.pending<info.limit
	menu._button(COPY,I18n.t("Save a copy"),Vector2(.235,-.269),Vector2(.388,.076),ready,"",true)
