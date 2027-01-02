extends SceneTree
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var count := 0
var failed := 0

func check(ok: bool,label: String) -> void:
	count += 1
	if not ok:
		failed += 1
		push_error("PCVR_AUDIT "+label)

func _initialize() -> void: run.call_deferred()

func wait_for(test: Callable) -> bool:
	var end := Time.get_ticks_msec()+15000
	while not test.call() and Time.get_ticks_msec()<end: await process_frame
	return test.call()

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var app := Harness.new()
	app.settings_path = "user://audit.cfg"
	root.add_child(app)
	current_scene = app
	var ui := preload("res://scripts/i18n.gd")
	var pc := preload("res://pcvr/locale.gd")
	var previous: String = ui.choice
	for language in ui.ids():
		ui.use(language)
		var translated := true
		for key in pc.STRINGS:
			if ui.t(key).is_empty() or (language!="en" and ui.t(key)==key and key!="Magenta"): translated = false
		check(translated,"PC messages "+language)
		check(ui.t("Headset only")==ui.t("Unavailable on Windows") and ui.t(preload("res://scripts/depth_backend.gd").GPU_LABEL)=="GPU" \
			and ui.t(preload("res://scripts/matte_backend.gd").INFO).contains("DirectML") and ui.t("clip-headset.mp4")=="clip-headset.mp4","PC strings "+language)
	ui.use(previous)
	var files: Node = app.video.sources
	var sample_layout := preload("res://scripts/media_naming.gd").from_metadata("demo_FS3D.mp4",{})
	app.video._pc_check_stereo(sample_layout)
	check(sample_layout.has("stereo") and not sample_layout.stereo and app.video._pc_caption_until==0,"One eye at a time is not side-by-side")
	var views_shown: Texture2D = app.video._desktop_texture
	app.video._desktop_texture = ImageTexture.new()
	app.video._desktop_texture.set_meta("pcvr_stereo",{"refused":"interlaced"})
	app.video._pc_check_stereo({})
	check(app.video._pc_caption_until>0,"Says that two coded views stay unpaired")
	app.video._desktop_texture.set_meta("pcvr_stereo",{})
	app.video._pc_check_stereo({})
	check(app.video._pc_caption_until==0,"Next clip resets format warning")
	app.video._desktop_texture = views_shown
	var listed := {"stamp":"test"}
	var ticket := "smb://demo/share/movie.mp4"
	files._shares[ticket] = listed
	check(files._current_share(ticket,listed),"SMB entry is current")
	files._shares[ticket] = listed.duplicate()
	check(not files._current_share(ticket,listed),"Reject stale SMB listing")
	files._shares.erase(ticket)
	var shares := preload("res://pcvr/sources.gd")
	check(not shares.share_error(1219).get("auth_required",false) and str(shares.share_error(1219).error).contains("another account"),"Windows share credential conflict")
	check(shares.share_error(1326).get("auth_required",false) and shares.share_error(53).error!=shares.ERROR.error,"SMB login and path errors")
	for untrusted in ["smb://unknown/share/movie.mp4","file:////host/share/movie.mp4","smb://unknown/../movie.mp4"]:
		var ref := int(files.local_thumbnail_request(JSON.stringify({"uri":untrusted,"kind":"video"})))
		check(ref>0 and JSON.parse_string(files.local_thumbnail_state(ref)).get("state")=="failed" and files.local_thumbnail_take(ref).is_empty(),"Reject unknown UNC thumbnail")
	var sample := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	var clip := sample.path_join("pcvr-multi.mkv")
	var uri: String = files.video_uri(clip)
	var ask := int(files.local_thumbnail_request(JSON.stringify({"uri":files.video_uri(sample.path_join("pcvr-dark-start.mp4")),"kind":"video"})))
	check(await wait_for(func(): return JSON.parse_string(files.local_thumbnail_state(ask)).get("state")!="reading"),"Picture of a film that starts black")
	var dark := Image.new()
	check(dark.load_jpg_from_buffer(files.local_thumbnail_take(ask))==OK,"It has one")
	var brightest := 0.0
	for x in range(8,dark.get_width(),16):
		for y in range(8,dark.get_height(),16): brightest = maxf(brightest,dark.get_pixel(x,y).get_luminance())
	check(brightest>0.4,"Taken past the black "+str(brightest))
	check(files._index.request({"action":"local_locations","paths":[sample]}).state=="ready","Choose a library folder")
	files._index.request({"action":"local_scan"})
	check(await wait_for(func(): return files._index.worker==null),"Scan")
	check(files._index.entries.any(func(row):return row.uri==uri),"Indexed movie")
	check(files._index.entries.any(func(row):return row.kind=="image"),"Indexed photo")
	var local := preload("res://pcvr/local_index.gd").new()
	local.setup(files)
	check(await wait_for(func(): return local.loading==null),"Index parsed in the background")
	check(local.entries.size()==files._index.entries.size(),"Index persisted")
	# Simulate a removed volume in this isolated profile without touching any real files.
	var offline := sample.get_base_dir().path_join("offline-"+str(Time.get_ticks_usec()))
	var lost := offline.path_join("stored.mkv")
	local.roots.append({"path":offline,"name":"Offline"})
	local.entries.append({"id":lost,"title":"stored.mkv","uri":files.video_uri(lost),"kind":"video"})
	local.request({"action":"local_scan"})
	check(await wait_for(func():return local.worker==null),"Offline scan")
	check(local.entries.filter(func(row):return row.id==lost).size()==1 and local.roots.back().state=="missing" and local.roots.back().files==1,"Keep inaccessible volume")
	check(local.request({"action":"local_locations","paths":[sample]}).state=="ready" and not local.entries.any(func(row):return row.id==lost),"Explicitly removing location forgets its entries")
	local.shutdown()
	var menu: Node = app.recent_menu
	var browser: RefCounted = menu.server_browser
	var prefix := str(browser.server.get("id",""))+"/poster-test-"
	for i in 3:
		browser.pending[-11-i] = {"action":"cover","scene_id":"poster-test-"+str(i),
			"generation":browser.generation if i!=1 else browser.generation-1,"server_id":browser.server.get("id","")}
		menu.accept_cover(-11-i,Image.create(96,144,false,Image.FORMAT_RGB8))
	check(menu._poster_uploads.size()==3,"Defer poster burst")
	await process_frame
	check(browser.textures.has(prefix+"0") and not browser.textures.has(prefix+"2"),"One poster upload per frame")
	await process_frame
	check(browser.textures.has(prefix+"2") and not browser.textures.has(prefix+"1") and menu._poster_uploads.is_empty(),"Stale poster skipped")
	var rows: Array = menu._diagnostic_rows({})
	check(rows.any(func(row):return row.get("setting")==["diagnostic_log","save"]),"Report save action")
	check(menu.ToolCards.ITEMS.any(func(card):return card.kind=="pc"),"Remote card")
	var request := {"op":"dlna","args":{"action":"browse","path":"TEST_SECRET_PATH"},"begin_ms":Time.get_ticks_msec()-190}
	# Earlier cases of the suite share this log and may stream in the open.
	var log_start := floorf(Time.get_unix_time_from_system())
	files._trace_source(request,{"http_status":403,"error":"TEST_SECRET_ADDRESS"})
	files._trace_source({"op":"hidden","args":{}},{})
	files._trace_source({"op":"stream","args":{"ticket":"TEST_SECRET_TICKET"}},{})
	files._trace_source({"op":"stream","args":{"private_replay":true}},{})
	files._trace_source({"op":"cloud","args":{"action":"TEST_SECRET_PHASE"}},{},true)
	var log_file := preload("res://scripts/diagnostic_log.gd")
	log_file.record("media_failed",{"session_id":4,"code":"MPV_READ_STALL","error":preload("res://scripts/i18n.gd").t("Seek failed"),
		"reason":"TEST_SECRET movie.mp4","title":"test_secret_title","source":"test_secret_source","account_id":912345678,
		"stats":{"size":[1920,1080],"state":"stalled","host_port":912345678}})
	if not FileAccess.file_exists("user://pcvr.log"):
		var engine_log := FileAccess.open("user://pcvr.log",FileAccess.WRITE)
		engine_log.store_string("WARNING: PCVR C:/Users/TEST_SECRET/file.mkv\n     at: push_warning (core/variant/variant_utility.cpp:1034)\nERROR: Cannot open 'TEST_SECRET'\n   at: run (C:/Users/TEST_SECRET/tool.gd:3)\n")
		engine_log.close()
	app._on_setting_changed("diagnostic_log","save")
	var zip := ZIPReader.new()
	check(zip.open(str(app.diagnostic_state.get("path","")))==OK and zip.get_files().has("events.jsonl"),"Open saved log")
	var exported := zip.read_file("events.jsonl").get_string_from_utf8()
	check(exported.contains("pcvr_source_dlna_browse") and exported.contains("pcvr_source_cloud_request") and not exported.contains("TEST_SECRET"),"Source stage diagnostics without private data")
	var stalls: Array = Array(exported.split("\n")).filter(func(line): return line.contains("media_failed"))
	var data: Dictionary = JSON.parse_string(stalls[-1]).data if stalls else {}
	check(data.get("code")=="MPV_READ_STALL" and data.get("error")=="Seek failed" and int(data.get("session_id",0))==4 and data.get("stats",{}).get("state")=="stalled" and data.stats.get("size",[]).size()==2,"Error codes and reasons in the report "+str(data))
	check(not exported.to_lower().contains("test_secret") and not exported.contains("912345678"),"No free text or identifiers in the report")
	var now: Variant = JSON.parse_string(zip.read_file("session.json").get_string_from_utf8())
	check(now is Dictionary and now.get("video",{}).get("state") is String and now.video.has("geometry"),"Player state in the report")
	var notes := zip.read_file("warnings.txt").get_string_from_utf8()
	check(notes.contains("PCVR · core/variant/variant_utility.cpp:1034"),"Engine source line in the report")
	check(not zip.read_file("warnings.txt").get_string_from_utf8().contains("TEST_SECRET"),"No warning text in the report")
	var fresh := Array(exported.split("\n",false)).map(func(line): return JSON.parse_string(line)).filter(func(row): return row is Dictionary and float(row.get("unix_seconds",row.get("time",0)))>=log_start)
	var sources := fresh.map(func(row): return str(row.get("event",""))).filter(func(name): return name.begins_with("pcvr_source"))
	check(sources==["pcvr_source_dlna_browse","pcvr_source_cloud_request"],"Private playback leaves no source event "+str(sources))
	zip.close()
	var v: Node = app.video
	v.default_auto_depth = false
	check(v.open_local(uri,"Test") and await wait_for(func():return v._frame_ready),"Open video")
	var eye: Image = await v.pc_eye_light(app,{"session_id":v.media.session_id})
	check(eye and eye.get_size()==Vector2i(16,9) and not eye.is_invisible(),"Real frame lighting sample")
	v.set_stereo_layout(3)
	check(v.mode_memory.lookup(uri).get("stereo_half",false),"Saved half SBS")
	v.close_video()
	check(v.open_local(uri,"Test") and await wait_for(func():return v._frame_ready),"Reopen")
	check(v.stereo_sbs and v.stereo_half and not v.top_bottom,"Restored half SBS")
	v.close_video()
	check(v.open_local(uri,"Test",0,false) and await wait_for(func():return v._frame_ready),"Temporary video")
	v.set_stereo_layout(0)
	check(not v._remember_file and v.mode_memory.lookup(uri).get("stereo_half",false),"Temporary does not overwrite")
	v.close_video()
	var sidecar := preload("res://pcvr/captions.gd").new()
	var sup := sample.path_join("synthetic-pgs.sup")
	check(menu.SubtitleSources.valid_uri(sidecar.source_uri(sample.path_join("different.idx"))) and menu.SubtitleSources.valid_uri("smb://server/dir/different.idx") and not menu.SubtitleSources.valid_uri("file:////server/dir/different.sup"),"Restrict bitmap captions to local drives")
	check(v.open_local(uri,"Test",0,false) and await wait_for(func():return v._frame_ready),"Video for external bitmap picker")
	app.settings.set_value("subtitles","browse_location",{"source":"local","local":[{"id":sample.substr(0,3),"title":"Root"},{"id":sample,"title":"Sample"}]})
	app._begin_subtitle_browse()
	var find_sup := func():return menu.rows.find_custom(func(row):return row.get("title","")=="synthetic-pgs.sup")
	if await wait_for(func():return find_sup.call()>=0):
		var row_index: int = find_sup.call()
		menu._set_scroll(float(row_index/menu._cols()))
		menu._activate(menu.ROW_BASE+menu._row_slot(row_index))
		check(await wait_for(func():return not menu.subtitle_picker_mode and v._captions.tracks.any(func(t):return t.get("path","")==sup and v._captions.loaded(t.id))),"Select and decode unrelated SUP through original menu")
	else:
		check(false,"External SUP listed in original picker")
		app._on_subtitle_picker_cancelled()
	v.close_video()
	# A film cut to 2.40:1 with letters drawn for 16:9: they keep their shape and stay inside.
	var drawn := {"canvas_width":1920,"canvas_height":1080,"x":660,"y":980,"width":600,"height":60}
	check(is_same(sidecar.shaped(drawn,16.0/9.0),drawn) and is_same(sidecar.shaped(drawn,0.0),drawn),"Same shape: as it was")
	var disc := drawn.merged({"canvas_width":720,"canvas_height":480},true)
	check(is_same(sidecar.shaped(disc,2.4),disc),"A DVD's are left alone")
	var wide: Dictionary = sidecar.shaped(drawn,2.4)
	check(is_equal_approx(wide.canvas_width/wide.canvas_height,2.4) and is_equal_approx(wide.x+300.0,wide.canvas_width/2.0) and is_equal_approx(wide.y,980.0),"Wider film "+str(wide))
	var tall: Dictionary = sidecar.shaped(drawn.merged({"x":0,"width":1900},true),4.0/3.0)
	check(tall.canvas_width>=1900.0 and is_equal_approx(tall.canvas_width/tall.canvas_height,4.0/3.0) and tall.x>=0.0 and tall.y+60.0<=tall.canvas_height,"A line wider than the picture fits "+str(tall))
	var side_id := sidecar.accept(sidecar.read_files(sup,false,true))
	var white := sidecar.bitmap(side_id,2000,0xffffff,100)
	var half := sidecar.bitmap(side_id,2000,0xffffff,50)
	check(side_id>0 and white.get("width")==64 and white.get("height")==12 and white.get("canvas_width")==960,"Local SUP uses same PGS canvas")
	check(not half.is_empty() and half.pixels[3] in [127,128] and sidecar.bitmap(side_id,5500,0xffffff,50).is_empty(),"SUP opacity and clear")
	var dvd_id := sidecar.accept(sidecar.read_files(sample.path_join("synthetic-vob.idx"),false,true))
	var dvd_image := sidecar.bitmap(dvd_id,2000,0xffffff,100)
	check(dvd_id>0 and dvd_image.get("width")==64 and dvd_image.get("height")==12 and dvd_image.get("canvas_width")==960,"IDX locates the matching SUB packet")
	check(sidecar.bitmap(dvd_id,500,0xffffff,100).is_empty() and sidecar.bitmap(dvd_id,5500,0xffffff,100).is_empty(),"VobSub timing and clear")
	var pgs := sample.path_join("synthetic-pgs.mkv")
	check(FileAccess.file_exists(pgs),"Prepare the PGS fixture with pgs_fixture.py")
	if FileAccess.file_exists(pgs):
		check(v.open_local(files.video_uri(pgs),"PGS") and await wait_for(func():return v._frame_ready),"Open PGS")
		check(v._captions.tracks.size()>0 and v.set_subtitle_track(v._captions.tracks[0].id),"Select PGS")
		check(await wait_for(func():return v.bitmap_subtitles.texture!=null),"PGS drawn on material")
		if v.bitmap_subtitles.texture:
			var info: Dictionary = v._desktop_texture.get_meta("pcvr_bitmap")
			check(info.width==64 and info.height==12 and info.canvas_width==960 and info.x==400 and info.y==440,"PGS pixel placement")
			v.subtitle_transparency = 50.0
			check(await wait_for(func():return v.bitmap_subtitles.image and v.bitmap_subtitles.image.get_data()[3] in [127,128]),"PGS update alpha on same cue")
			check(await wait_for(func():return not v.bitmap_subtitles.texture),"PGS clear cue")
		v.close_video()
	for trc in ["pq","hlg"]:
		var movie := sample.path_join("test-hdr-"+trc+".mp4")
		check(FileAccess.file_exists(movie),"Missing 10-bit "+trc+" fixture")
		if not FileAccess.file_exists(movie): continue
		v.set_hdr_to_sdr("on")
		check(v.open_local(files.video_uri(movie),trc) and await wait_for(func():return v._frame_ready),"Open "+trc)
		if v._frame_ready:
			check(await wait_for(func():return v.material.get_shader_parameter("pc_hdr")== (1 if trc=="pq" else 2)),"Correct HDR transfer "+trc)
			print("PCVR_HDR ",trc," ",v._desktop_texture.get_meta("pcvr_hdr",0)," ",v.media.playback.details.pcvr_transfer," ",v._desktop_texture.get_meta("pcvr_gpu_fallback",""))
			v.set_hdr_to_sdr("off")
			check(await wait_for(func():return v.material.get_shader_parameter("pc_hdr")==0),"Toggle mapping "+trc)
		v.close_video()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_AUDIT checks=",count," failed=",failed)
	quit(1 if failed else 0)
