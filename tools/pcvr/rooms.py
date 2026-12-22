"""Reuse the original Debug WebRTC client. Never ship it in a Release."""
import hashlib
from pathlib import Path
import zipfile
from isolation import ROOT, safe

SOURCE = "app/godot/addons/webrtc_native"
DLL = "libwebrtc_native.windows.template_debug.x86_64.dll"
SHA = "0faff9c71966de25c09b6959d2b436c62452c661498de8f0bf85f5ece0cb32cd"
NOTICE = "WebRTC-Dependencies.zip"
CONFIG = "pcvr/decoder/rooms.gdextension"


def stage(project, enabled, libs):
    entries = ["res://pcvr/decoder/player.gdextension"]
    if enabled:
        target = project / CONFIG
        data = safe(ROOT / SOURCE / "lib" / DLL).read_bytes()
        if hashlib.sha256(data).hexdigest() != SHA:
            raise ValueError("Review updated WebRTC extension")
        target.with_name(DLL).write_bytes(data)
        target.write_text('[configuration]\nentry_symbol = "webrtc_extension_init"\ncompatibility_minimum = "4.3"\n\n'
                          '[libraries]\nwindows.debug.x86_64 = "res://pcvr/decoder/'+DLL+'"\n', encoding="utf8")
        libs[DLL] = SHA
        entries.append("res://"+CONFIG)
    (project / ".godot/extension_list.cfg").write_text("\n".join(entries)+"\n", encoding="utf8")


def notices(folder):
    if not (folder / DLL).exists():
        return
    with zipfile.ZipFile(folder / NOTICE, "x", zipfile.ZIP_DEFLATED) as z:
        licenses = sorted((ROOT/SOURCE).glob("LICENSE.*"))
        if len(licenses) < 7:
            raise ValueError("Missing WebRTC notices")
        for f in licenses:
            z.write(safe(f), f.name)


def adapt(name, text, change):
    if name == "scripts/co_watch/co_watch.gd":
        text = change(text, 'if list.is_empty() or room.state != Room.State.OPEN:', '''if list.is_empty() and room.state == Room.State.OPEN:
		room.leave()
		_set_notice("unshown")
		return
	if list.is_empty() or room.state != Room.State.OPEN:''')
        text = change(text,'if not shown and not visit.failed.is_empty():','if not shown:')
    if name == "scripts/co_watch/room.gd":
        # Windows cannot replace a file while a host still holds it for early reads.
        text = change(text,'showing = info\n\tmedia_streams.clear()', '''showing = info
	for server in _media_servers.values():
		server._handles.clear()
	media_streams.clear()''')
        text = change(text, 'return OS.is_debug_build() and FileAccess.file_exists("res://addons/webrtc_native/webrtc_native.gdextension") and ClassDB.class_exists("WebRTCPeerConnection")',
                      'return OS.is_debug_build() and FileAccess.file_exists("res://'+CONFIG+'") and ClassDB.class_exists("WebRTCPeerConnection")')
        # Do not pass remotely supplied URLs or arbitrary scene files to the
        # decoder. A guest only opens the room's own per-session loopback stream.
        text = change(text, 'var list := SceneRoom.read(text)', '''var list := SceneRoom.read(text)
	if not list.is_empty() and (not list.files.is_empty() or list.background not in ["cinema","private_beach"] or list.has("scene") or list.has("decor")):
		list = {"v":list.v,"background":"cinema","yaw":0.0,"files":[],"settings":{},"items":{},"panoramas":{},"save":false}''')
        text = change(text, 'func _showing(info: Dictionary) -> void:', '''func _showing(info: Dictionary) -> void:
	if not info.is_empty():
		if info.get("kind")!="video" or info.has("url") or not info.has("stream") or not info.has("size") or not info.get("id") is String:
			info = {}
		elif not info.stream is int or not info.size is int or info.stream<1 or info.stream>65535 or info.size<=0 or info.size>1125899906842624 or info.id.length()>512:
			info = {}
		elif not info.get("layout",0) is int or not info.get("geometry",0) is int or not info.get("fov",0) is int or info.get("layout",0) not in range(5) or info.get("geometry",0) not in range(4):
			info = {}
		else:
			info = {"kind":"video","id":info.id,"stream":info.stream,"size":info.size,"name":"Video.mp4","layout":info.get("layout",0),"geometry":info.get("geometry",0),"fov":clampi(info.get("fov",0),0,360)}''')
    if name == "scripts/co_watch/scene_files.gd":
        # No file cache for built-ins. In particular never redirect a directory
        # sweep to user://. Unit tests may still inject their own private store.
        text = change(text, 'root = directory.path_join("files")',
                      'if directory=="user://co_watch": return\n\troot = directory.path_join("files")')
        for signature in ('func clear() -> void:', 'func trim(keep: Array = [], limit := LIMIT) -> void:'):
            text = change(text, signature, signature+'\n\tif root=="user://co_watch/files": return')
    if name == "scripts/co_watch/scene_room.gd":
        text = change(text,'return scenes.movable() and not scenes.is_gaussian()', 'return false')
        text = change(text,'var scenery: Node = app.get("scenery")\n\tvar panoramas: Object',
                      '''if result.background in ["cinema","private_beach"]:
		result.save = false
		return {"manifest":result,"paths":paths}
	var scenery: Node = app.get("scenery")
	var panoramas: Object''')
        text = change(text,'const JOURNAL := "user://co_watch/visit.json"','const JOURNAL := "user://pcvr-visit.json"\nvar _pc_backup := {}')
        text = change(text,'if visiting or app == null:', '''if not list.get("files",[1]).is_empty() or list.has("scene") or list.has("decor") or not list.get("items",{}).is_empty() or not list.get("panoramas",{}).is_empty(): return false
	if FileAccess.file_exists(JOURNAL) or FileAccess.file_exists(JOURNAL+".new"): return false
	if visiting or app == null:''')
        text = change(text,'_write_journal()\n\tvisiting = true','''_write_journal()
	if _pc_backup.is_empty() or Files._read_json(JOURNAL)!=_pc_backup:
		app.room_scene_changing = false
		return false
	visiting = true''')
        text = change(text,'Files._write_json(JOURNAL, {"settings": saved})','''var payload := JSON.stringify(saved)
	_pc_backup = {"settings":JSON.parse_string(payload), "pcvr_visit":1,"digest":payload.sha256_text()}
	Files._write_json(JOURNAL,_pc_backup)''')
        text = change(text,'var journal := Files._read_json(JOURNAL)','var journal := _pc_backup')
        text = change(text,'_restore(app.settings, journal)\n\tapp.settings.save(app.settings_path)',
                      '_restore(app.settings, journal)\n\tvar pc_restored: bool = app.settings.save(app.settings_path)==OK')
        text = change(text,'DirAccess.remove_absolute(JOURNAL)\n\t_clear_viewing()\n\tapp.room_scene_changing',
                      '''if pc_restored and Files._read_json(JOURNAL)==_pc_backup: DirAccess.remove_absolute(JOURNAL)
	_pc_backup = {}
	app.room_scene_changing''')
        text = change(text,'_restore(settings, Files._read_json(JOURNAL))\n\tsettings.save(path)\n\tDirAccess.remove_absolute(JOURNAL)',
                      '''var journal := Files._read_json(JOURNAL)
	if journal.get("pcvr_visit")!=1 or not journal.get("settings") is Dictionary or JSON.stringify(journal.settings).sha256_text()!=journal.get("digest"): return false
	_restore(settings, journal)
	if settings.save(path)==OK and Files._read_json(JOURNAL)==journal: DirAccess.remove_absolute(JOURNAL)''')
        text = change(text,'\t_clear_viewing()\n','\t# PC built-ins never allocate a viewing directory.\n')
    if name == "scripts/co_watch/share.gd":
        text = change(text,'var described := _describe()', 'var described := preload("res://pcvr/rooms.gd").local_movie(app,self)')
        text = change(text, 'func _guest_tick(delta: float) -> void:', '''var _pc_source := ""
func _guest_tick(delta: float) -> void:''')
        text = change(text,'if _opened == "video":\n\t\t_sync_video(delta)', '''if _opened == "video" and not app.photo_active and app.video.local_uri==_pc_source and not _pc_source.is_empty():
		_sync_video(delta)''')
        text = change(text,'if _opened == "video" or _opened == "picture":\n\t\tapp._close_current_media(false)', '''if _opened == "video":
		app.video.cancel_room_stream(_pc_source)
		if app.video.local_uri.begins_with("pcvr-room://") and not app.photo_active: app._close_current_media(false)
		_pc_source = ""''')
        start = text.index('\n', text.index('func _open_video('))
        end = text.index('\n\t\t_opened = "video"', start)
        text = text[:start]+'''
	if room.state!=room.State.OPEN or room.showing!=info: return
	var video: Node = app.video
	if video.open_room_stream(uri,info,maxi(0,_host_estimate()),_host_playing or _host_position<0,app):
		_pc_source = video.room_pending'''+text[end:]
    if name == "scripts/co_watch/voice.gd":
        text = change(text, 'if not native.get("running", false) and running:', '''if platform.has_method("pc_muted") and problem!=str(native.get("problem","")):
				problem = str(native.get("problem",""))
				changed.emit()
			if not native.get("running", false) and running:''')
        text = change(text,'if Engine.has_singleton("QuestPlayer"):', '''if owner.get("video") and owner.video.get("pc_device"):
		platform = preload("res://pcvr/rooms.gd").new()
	elif Engine.has_singleton("QuestPlayer"):''')
        text = change(text,'return bool(app.settings.get_value("co_watch", "muted", false))',
                      'if platform and platform.has_method("pc_muted"): return platform.pc_muted()\n\treturn bool(app.settings.get_value("co_watch", "muted", false))')
        text = change(text,'func set_muted(value: bool) -> void:', '''func set_muted(value: bool) -> void:
	if platform and platform.has_method("pc_muted"):
		platform.co_watch_voice_set(value,style(),tone)
		changed.emit()
		return''')
    return text
