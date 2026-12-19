extends RefCounted
## Capture stays live while the encoder drains. Only a new saved image
## crosses the bridge as a thumbnail. Settings are frozen per shutter press.
const I18n := preload("res://scripts/i18n.gd")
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
const OPTIONS := 440
const KEYS := ["grid","blur","skin","light","format"]
const TITLES := ["Viewfinder grid","Background blur","Skin smoothing","Fill light","Save as"]
const CHOICES := [["Off","On"],["Off","1","2","3"],
	["Off","1","2","3"],["Off","1","2","3"],["SBS JPG","3D HEIC","Both"]]
const FORMATS := ["jpg","heic","both"]
const PREVIEW := Vector2(-.317,.018)
var values := {"grid":0,"blur":0,"skin":0,"light":0,"format":0}
var mode := "camera"
# One short-lived request per physical press. Never catch up on stale taps
# after the headset or the camera has been suspended.
var _presses: Array[int] = []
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
	mode = "camera"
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

func back(menu) -> void:
	var from_album := mode == "album"
	if from_album:
		menu._platform.toolbox_photo_edit(-1,"")
		_image = null
	elif mode == "camera":
		menu.leave()
		return
	reset()
	if from_album: mode = "finder"
	_accepted = int(menu.capture.photo.accepted)
	_saved = int(menu.capture.photo.saved_count)
	menu._sync()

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
	while not _presses.is_empty() and now-_presses[0] > 600:
		_presses.pop_front()
		_busy_until = now+950
	if _presses.is_empty() or menu.capture.photo.exposing: return
	if menu.capture.shutter(_options(values)): _presses.pop_front()

func _review(menu, output: Dictionary) -> void:
	# Collect siblings before leaving stops the native camera session.
	var entries := []
	if preload("res://scripts/platform_methods.gd").supports(menu._platform,"toolbox_photo_files"):
		var files: Variant = JSON.parse_string(menu._platform.toolbox_photo_files())
		if files is Array:
			for item in files:
				if not item is Dictionary or not item.has("uri"): continue
				item["retained_source"] = {"projection":"flat","layout":1}
				entries.append(item)
	menu.leave({"photo":output,"panorama":false,"camera_review":true,"entries":entries})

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
	if target == SETTINGS:
		back(menu)
		return
	if target == START and menu._head != null:
		if mode == "camera":
			mode = "finder"
		elif mode == "finder":
			if info.pending+int(info.exposing)+_presses.size() >= info.limit:
				_busy_until = now+950
				return
			_busy_until = 0
			_presses.append(now)
			_advance(menu,now)
		menu._sync()
		return
	if target >= OPTIONS and target < OPTIONS+KEYS.size()*4:
		var row := (target-OPTIONS) >> 2
		var choice := (target-OPTIONS)%4
		var v := _edit if mode=="album" else values
		v[KEYS[row]] = choice
		if mode=="album" and KEYS[row] in ["blur","skin","light"]: _render(menu)
	elif target == ROLL and info.recent>0:
		_count = int(info.recent)
		_load(menu,0)
	elif target == PREVIOUS and _index>0: _load(menu,_index-1)
	elif target == NEXT and _index+1<_count: _load(menu,_index+1)
	elif target == RESET: _load(menu,_index)
	elif target == LATEST and info.has("latest") and mode=="finder":
		if info.exposing or not _presses.is_empty(): return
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

func _message(info: Dictionary, now: int) -> String:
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
	if mode=="camera" and values.blur+values.light+values.skin>0:
		return I18n.t("Originals saved alongside effects")
	return I18n.t("Pinch or trigger to shoot" if mode=="finder" else "Auto-save after each shot")

func _saved_label(info: Dictionary) -> String:
	var latest: Dictionary = info.get("latest",{})
	if latest.is_empty(): return I18n.t("Saved")
	var format := "JPG + HEIC" if latest.has("heic") else str(latest.name).get_extension().to_upper()
	return I18n.t("Saved")+" · "+format

func tick(menu) -> void:
	var info: Dictionary = menu.capture.photo
	var now := Time.get_ticks_msec()
	if _accepted != int(info.accepted):
		_accepted = int(info.accepted)
		if not menu._last_hand.is_empty(): menu.confirmed.emit(menu._last_hand)
	if _saved != int(info.saved_count):
		_saved = int(info.saved_count)
		_saved_until = now+(1250 if info.notice=="" else 3000)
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
		_thumb_uri,mode=="camera" and menu.camera_controller_hint,mode=="album" and info.pending>=info.limit,
		str(info.get("view",{}).get("path",""))]
	if signature!=_signature:
		_signature = signature
		menu.refresh()
	if is_instance_valid(_status) and mode!="album":
		var text := _message(info,now)
		if text!=_status.text:
			_status.text = text
			menu.composition_changed.emit()

func _row(menu, row: int, x: float, y: float, v: Dictionary) -> void:
	var label: Label3D = menu._label(I18n.t(TITLES[row]),Vector3(x,y,.006),16)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.modulate = menu.MUTED
	var count: int = CHOICES[row].size()
	var step := .416/count
	for i in count:
		var centre := Vector2(x+.186+step*(i+.5),y)
		var title := I18n.t(CHOICES[row][i])
		menu._button(OPTIONS+4*row+i,title,centre,Vector2(step-.009,.052),true,"",v[KEYS[row]]==i)
		var caption: Label3D = menu._buttons.back().node.get_child(0)
		menu.set_label_size(caption,15 if menu.text_width(title,17)>step-.023 else 17)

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
	if mode=="finder":
		# The reticle follows the lens. Controls stay below head-forward at
		# the same gaze angles, independent of sensor size or camera pitch.
		menu._set_backdrop(Vector2(.55,.16),Vector2(0,-.27))
		menu._button(LATEST,"",Vector2(-.205,-.245),Vector2(.084,.084),info.has("latest"),"image" if not _thumb else "")
		if _thumb and info.has("latest"):
			var aspect := float(info.latest.get("aspect",1.0))
			_picture(menu._buttons.back().node,_thumb,Vector2(aspect,1.0)*(.071/maxf(aspect,1.0)))
		menu._round(SETTINGS,"settings",Vector2(-.103,-.245),.078,true,false,I18n.t("Settings"))
		menu._round(START,"tool_stereo",Vector2(0,-.245),.09,true,true,"")
		menu._button(EXIT,I18n.t("Confirm exit" if exit_until else "Exit"),Vector2(.17,-.245),Vector2(.163,.079))
		_status = menu._label(_message(info,Time.get_ticks_msec()),Vector3(0,-.318,.006),17)
		return
	if mode=="album":
		_album(menu,info)
		return
	menu._set_backdrop(Vector2(.67,.60))
	menu._icon("tool_stereo",Vector3(-.27,.24,.005),.052,menu.ACCENT)
	var title: Label3D = menu._label(I18n.t("Spatial photo"),Vector3(-.228,.24,.005),22)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	title.font = menu.ui_bold_font()
	menu._round(EXIT,"close",Vector2(.277,.24),.076,true,false,I18n.t("Exit"))
	var resolution := "%d × %d" % [info.eye_width,info.eye_height]
	menu._label(resolution+"  ·  "+I18n.t("Per eye"),Vector3(.1,.24,.005),16).modulate = menu.ACCENT
	for row in KEYS.size(): _row(menu,row,-.3,.156-.068*row,values)
	_status = menu._label(_message(info,Time.get_ticks_msec()),Vector3(0,-.176,.006),16)
	_status.modulate = menu.MUTED
	menu._button(ROLL,I18n.t("Recent shots"),Vector2(-.196,-.24),Vector2(.208,.075),info.recent>0)
	var enter := I18n.t("Viewfinder")+("    A / X" if menu.camera_controller_hint else "")
	menu._button(START,enter,Vector2(.113,-.24),Vector2(.377,.075),true,"",true)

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
