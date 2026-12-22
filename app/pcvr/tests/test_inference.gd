extends SceneTree

class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

# Exercise the shared LLM request and reply format without contacting a provider.
class FixtureTranslator extends "res://scripts/comic_translation.gd":
	var sent := 0
	func _send(stage: String, _url: String, _headers: PackedStringArray, _method: HTTPClient.Method, body: String = "") -> void:
		_stage = stage
		_sent_at = Time.get_ticks_msec()
		if stage!="llm" or not body.contains("fixture-model"): return
		sent += 1
		var rows := []
		for i in current.size(): rows.append({"id":i+1,"text":"测试译文 "+str(i+1)})
		var message := {"content":JSON.stringify({"lines":rows})}
		var answer := JSON.stringify({"choices":[{"message":message,"finish_reason":"stop"}]}).to_utf8_buffer()
		_reply.call_deferred(HTTPRequest.RESULT_SUCCESS,200,PackedStringArray(),answer,generation,stage)

var errors := 0
var count := 0

func check(ok: bool, label: String) -> void:
	count += 1
	if not ok:
		push_error("PCVR_AI " + label)
		errors += 1

func _initialize() -> void:
	run.call_deferred()

func wait_until(predicate: Callable, duration := 12000) -> bool:
	var end := Time.get_ticks_msec()+duration
	while not predicate.call() and Time.get_ticks_msec()<end: await process_frame
	return predicate.call()

func select_fill(bar: Node) -> bool:
	if not bar.visible: bar.toggle()
	bar._activate(11)
	if not bar._depth_expanded: bar._activate(bar.DEPTH_GROUP)
	for key in bar.choices.targets.keys():
		var option: Dictionary = bar.choices.targets[key]
		if option.get("key")=="depth_render" and option.get("kind")=="open":
			bar._activate(key)
			break
	var picked := false
	for key in bar.choices.targets.keys():
		var option: Dictionary = bar.choices.targets[key]
		if option.get("key")=="depth_render" and option.get("kind")=="choose" and option.get("value")=="fill":
			bar._activate(key)
			picked = true
			break
	if bar.section!=0: bar._activate(bar.SETTINGS_CLOSE)
	return picked

static func different_eyes(tex: Texture2D) -> bool:
	if not tex: return false
	var image := tex.get_image()
	if not image or image.is_empty(): return false
	var w := image.get_width()/2
	var h := image.get_height()
	var left := image.get_region(Rect2i(0,0,w,h))
	var right := image.get_region(Rect2i(w,0,w,h))
	return not left.is_invisible() and not right.is_invisible() and left.get_data()!=right.get_data()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if not "Thru3D-PCVR-Test" in OS.get_user_data_dir():
		quit(2)
		return
	var app := Harness.new()
	app.settings_path = "user://pcvr-ai.cfg"
	root.add_child(app)
	current_scene = app
	var v: Node = app.video
	var bar: Node = app.video_menu
	v.audio_muted = true
	v.default_auto_depth = false
	v.subtitle_auto_load = false
	check(v.open_local("file://"+args[0].replace("\\","/").uri_encode(),"Sample"),"Open fixture")
	check(await wait_until(func(): return v._drawn_pts>=0),"Presentation")
	v.pause_playback()
	check(v.listening.available(),"ASR available")
	v.preview_picture("exposure",0.5)
	check(is_equal_approx(v.color_grade.values().exposure,0.5),"Exposure adjustment")
	v.preview_picture("exposure",0.0)
	var initial_format: Dictionary = v.media.format.duplicate()
	v.media.format.width = initial_format.height*2
	v.set_projection(2)
	v.set_stereo_layout(1)
	v.set_packed_mask(true)
	check(v.packed_mask_on() and v.material.get_shader_parameter("packed_alpha")==true,"Packed fisheye")
	v.set_stereo_layout(2)
	check(not v.packed_mask_on() and not v.material.get_shader_parameter("packed_alpha"),"Clear incompatible mask")
	v.media.format = initial_format
	v.set_stereo_layout(0)
	v.set_projection(0)
	for layout in ["classic","modern"]:
		app.ui_prefs.layout = layout
		bar.refresh()
		check(bar._enabled("depth") and bar._enabled("alpha"),layout+" model buttons")
		bar._activate(bar.PICTURE_OPEN)
		check(bar._adjustment=="picture",layout+" open color controls")
		bar._activate(bar.PICTURE_OPEN)
		check(bar._adjustment!="picture",layout+" close color controls")
		bar._activate(104)
		check(v.alpha_requested,layout+" matte action")
		if not v.alpha_requested: break
		check(await wait_until(func(): return v.alpha_ready() or not v.alpha_requested),"Matte timeout")
		check(v.alpha_ready() and v.material.get_shader_parameter("alpha_enabled")==true,"Matte bound")
		print("PCVR_AI matte ",v.vision.worker.backend)
		if layout=="classic":
			app._on_setting_changed("matte_backend","cpu")
			app._on_setting_changed("matte_model","fast")
			check(await wait_until(func(): return v.alpha_ready() and v.vision.worker.mode=="rvm" and v.vision.worker.backend=="CPU"),"Standard RVM on CPU")
			app._on_setting_changed("matte_model","lite")
			app._on_setting_changed("matte_backend","gpu")
			check(await wait_until(func(): return v.alpha_ready() and v.vision.worker.mode=="matte"),"Switch back to lightweight")
		v.set_stereo_layout(1)
		check(not v.set_depth(true),"Stereo must not take mono depth")
		check(await wait_until(func(): return v.alpha_ready() and v.vision.layout==1),"Stereo matte")
		v.set_stereo_layout(0)
		v.set_alpha(false)
		bar.refresh()
		bar._activate(112)
		check(v.depth_requested,layout+" depth action")
		if not v.depth_requested: break
		check(await wait_until(func(): return v.depth_ready() or not v.depth_requested),"Depth timeout")
		check(v.depth_ready() and v.material.get_shader_parameter("depth_enabled")==true,"Depth bound")
		print("PCVR_AI depth ",v.vision.worker.backend)
		check(bar._cast_allowed("depth_backend"),layout+" depth execution setting")
		if layout=="classic":
			app._on_setting_changed("depth_backend","cpu")
			check(await wait_until(func(): return v.depth_ready() and v.vision.worker.backend=="CPU"),"Move active depth to CPU")
			app._on_setting_changed("depth_backend","gpu")
			check(await wait_until(func(): return v.depth_ready()),"Restore automatic depth provider")
		if v.depth_ready():
			var map: Image = v.vision.preview.get_image()
			check(map.get_size()==Vector2i(1024,288),"Depth size")
			var bytes := map.get_data()
			var distinct := false
			for b in bytes:
				if absi(b-bytes[0]) > 20:
					distinct = true
					break
			check(distinct,"Depth contrast")
		check(select_fill(bar),layout+" choose fill via playback settings")
		check(v.set_depth_strength(2.5),"Depth 250%")
		check(await wait_until(func(): return v._binding.warped and v.vision.pair.output!=null),"Video layered output")
		check(v.material.get_shader_parameter("stereo_sbs") and not v.material.get_shader_parameter("depth_enabled"),"No second parallax")
		var serial: int = v.vision.pair.serial
		var start_position: int = v._drawn_pts
		v.toggle_play()
		check(await wait_until(func():return v._drawn_pts>start_position+150 and v.vision.pair.serial>serial+2),layout+" moving paired frames")
		v.pause_playback()
		check(different_eyes(v.material.get_shader_parameter("color_texture")),layout+" left and right pixels actually differ")
		var depth_pid := int(v.vision.worker.child.get("pid",0))
		var before_pair: Texture2D = v.vision.pair.output
		check(v.set_alpha(true) and v.depth_ready() and v.vision.pair.output==before_pair,"Mask activation keeps previous depth")
		check(await wait_until(func(): return v.alpha_ready() and v.depth_ready()),"Depth plus matte")
		check(v._binding.warped and v.material.get_shader_parameter("pc_warped_matte") and v.material.get_shader_parameter("alpha_texture")==v.vision.pair.output,"Layered stereo and mask share the same source samples")
		var mixed_serial := int(v.vision.pair.serial)
		v.toggle_play()
		check(await wait_until(func():return v.vision.pair.serial>mixed_serial+3 and v.alpha_ready() and v._binding.warped),"Playing layered stereo with mask")
		v.pause_playback()
		v.set_alpha(false)
		check(v.depth_ready() and v.vision.pair.output==before_pair and not v.alpha_enabled,"Mask release keeps current depth")
		app._on_setting_changed("depth_render","stretch")
		check(await wait_until(func(): return v.depth_ready() and not v._binding.warped and not v.material.get_shader_parameter("pc_warped_matte")),"Return to depth")
		check(depth_pid>0 and v.vision.worker.child.get("pid",0)==depth_pid,"Mask toggle keeps the same depth worker")
		check(v.set_depth_strength(1.2),"Depth control")
		check(v.seek_absolute(250),"Seek while model active")
		# The old picture and its own depth stay up briefly, marked as old.
		check(v.vision.held and v.vision.last==-1,"Old map is only held")
		check(await wait_until(func(): return v.depth_ready() and not v.vision.held),"Restore after seek")
		check(v.set_chroma_key(true) and v.chroma_active() and not v.depth_requested,"Key suspends depth")
		check(v.panel.material_override == v.chroma.material_or_null(),"Chroma on display")
		check(v.set_chroma_preset("blue") and v.chroma.material_or_null().get_shader_parameter("chroma_preset")==1,"Blue key")
		check(v.preview_chroma_parameter("chroma_similarity",14.0),"Key preview")
		check(v.set_chroma_key(false) and v.depth_requested and v.panel.material_override==v.material,"Key restores depth")
		v.set_depth(false)
		check(not v.depth_enabled and not v.alpha_enabled,"Model disabled")
	var original_buses := AudioServer.bus_count
	check(v.listening.model!=null and v.listening.packs!=null,"Model management")
	check(v.listening.packs.installed("zh") and not v.listening.packs.remove("zh"),"Bundled Mandarin")
	check(v.listening.set_option("listening_model","moonshine"),"Select built-in")
	check(v.listening.set_option("listening_source","en"),"English")
	if args.has("sense"):
		check(v.listening.set_option("listening_model","sensevoice") and v.listening.backend()=="sensevoice","Select SenseVoice")
	check(v.listening.set_option("listening_enabled",true),"Enable audio")
	v.toggle_play()
	var ok := await wait_until(func(): return v.listening.samples>1000 and v.listening.worker.backend=="CPU")
	print("PCVR_AI audio ",v.listening.worker.backend," samples=",v.listening.samples," playing=",v.requested_play," pts=",v._drawn_pts," epoch=",v.listening.worker.epoch)
	check(ok,"Audio path")
	if args.has("speech"):
		check(await wait_until(func(): return "hello" in v.caption.text.to_lower() or "test" in v.caption.text.to_lower() or "fox" in v.caption.text.to_lower(),10000),"Recognized line in player")
	var diag: Dictionary = v.layout_snapshot()
	check(not diag.subtitles.has("text") and not diag.subtitles.has("cue"),"No caption content in diagnostics")
	check(v.listening.set_option("listening_enabled",false),"Disable audio")
	check(v._desktop_player.volume_db <= -79.0 and v.audio_muted,"Keep muted on detach")
	check(AudioServer.bus_count==original_buses and not v.caption.visible,"Cleanup")
	await check_film(app,args)
	v.close_video()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_INFERENCE checks=",count," errors=",errors)
	quit(1 if errors else 0)

func check_film(app: Node, args: PackedStringArray) -> void:
	var library: Node = app.recent_menu
	var tasks: RefCounted = app.subtitle_tasks
	var v: Node = app.video
	v.pause_playback()
	for layout in ["classic","modern"]:
		app.ui_prefs.layout = layout
		library.section = library.Section.TOOLBOX
		library._load_section()
		var slot: int = library.ToolCards.ITEMS.find_custom(func(t):return t.kind=="translation")
		check(slot>=0,layout+" find subtitle card by action")
		if slot>=0: library._activate(library.ToolCards.BASE+slot)
		check(library.translation_settings.opened and library.translation_settings.home.supported(),layout+" subtitle toolbox")
		library.begin_film_picker()
		check(library._picker_sections()==[library.Section.LOCAL],"Local film selector")
		library.finish_film_picker()
		library.translation_settings.leave()
	check(tasks.supported(),"Film engine")
	tasks.mode = "original"
	check(not tasks.enqueue_file("cloud://hidden115-private/item","Private"),"No private source")
	check(tasks.enqueue(),"Generate from playback")
	if tasks.jobs.is_empty(): return
	var job: Dictionary = tasks.jobs[0]
	tasks.command({"operation":"pause","id":job.id})
	check(job.state=="paused","Task pause")
	tasks.command({"operation":"resume","id":job.id})
	check(await wait_until(func(): return job.state in ["complete","error"],20000),"Task finished")
	check(job.state==("complete" if args.has("speech") else "error"),"Film result "+job.state+" "+str(job.get("reason","")))
	if job.state=="complete":
		var rows: Array = tasks._load_cues(job)
		check(rows.size()>0 and "hello" in str(rows).to_lower(),"Recognized film")
		tasks.command({"operation":"attach","id":job.id})
		check(await wait_until(func(): return tasks.attaching.is_empty() and v._captions.tracks.size()>0,3000),"Use cached film subtitles")
		var restored = preload("res://pcvr/film_tasks.gd").new(v)
		restored.load_settings(app.settings)
		check(not restored.jobs.is_empty() and restored.jobs[0].state=="complete","Restore finished jobs")
		restored.shutdown()
		# Export only to a disposable copy of the fixture, never to a supplied video.
		var copy := ProjectSettings.globalize_path("user://pcvr-film-test-"+str(Time.get_ticks_usec())+".mp4")
		check(DirAccess.copy_absolute(args[0],copy)==OK,"Prepare export fixture")
		var uri := "file://"+copy.uri_encode()
		check(tasks.enqueue_file(uri,"Export"),"Enqueue picker result")
		var picked: Dictionary = tasks.jobs.back()
		if picked.id!=job.id:
			check(await wait_until(func(): return picked.state=="complete",20000),"Picker completed")
			v.sources.media_file_management_enabled(false)
			tasks.command({"operation":"save","id":picked.id})
			check(picked.get("save_error")=="export_disabled","Management gate")
			v.sources.media_file_management_enabled(true)
			tasks.command({"operation":"save","id":picked.id})
			var out := copy.get_basename()+".en.srt"
			check(FileAccess.file_exists(out) and "hello" in FileAccess.get_file_as_string(out).to_lower(),"Save SRT")
			var digest := FileAccess.get_sha256(out)
			tasks.command({"operation":"save","id":picked.id})
			check(picked.get("save_error")=="" and digest==FileAccess.get_sha256(out),"Reuse own SRT")
			picked.erase("exports")
			tasks.command({"operation":"save","id":picked.id})
			check(picked.get("save_error")=="export_exists" and digest==FileAccess.get_sha256(out),"Keep existing SRT")
			# Preserve existing files and remember the actual retranslated name.
			picked.target = "zh"
			var translated_rows := rows.duplicate(true)
			for line in translated_rows: line.translation = "初版"
			tasks.transient[picked.id] = translated_rows
			picked.exports = {"en":tasks.storage.file_stamp(out)}
			tasks.command({"operation":"save","id":picked.id})
			check(picked.save_error=="","Export pair")
			for line in translated_rows: line.translation = "新版"
			tasks.command({"operation":"save","id":picked.id})
			var revised := str(picked.get("saved",""))
			check(picked.save_error=="" and "-zh.srt" in revised,"Separate retranslation")
			tasks.command({"operation":"save","id":picked.id})
			check(picked.save_error=="" and picked.saved==revised,"Same retranslation stored once")
			v.sources.media_file_management_enabled(false)
			tasks.command({"operation":"remove","id":picked.id})
		await check_translation(v,tasks,job,rows)
	tasks.command({"operation":"remove","id":job.id})
	check(tasks.jobs.is_empty(),"Clear job list")
	if job.state=="complete":
		var cached: String = tasks._cache(job)
		check(FileAccess.file_exists(cached),"Keep cache after removing task")
		app._clear_file_settings(true)
		check(FileAccess.file_exists(cached),"Network-only cleanup preserves local captions")
		app._clear_file_settings(false)
		check(not FileAccess.file_exists(cached) and not FileAccess.file_exists(tasks.INDEX),"Clear orphaned captions and jobs")

func check_translation(v: Node,tasks: RefCounted,job: Dictionary,rows: Array) -> void:
	const Service := preload("res://scripts/translation_service.gd")
	var sample := "pcvr-test-only-key"
	check(v.sources.translation_key_save(sample) and v.sources.translation_key_load()==sample,"Windows protected keys")
	check(not FileAccess.get_file_as_bytes(v.sources.TRANSLATION_KEYS).hex_encode().contains(sample.to_utf8_buffer().hex_encode()),"Encrypted data")
	check(v.sources.translation_key_save("") and v.sources.translation_key_load().is_empty(),"Forget test key")
	check(Service.accept_test({"provider":"ollama","model":"fixture-model","base_url":"http://127.0.0.1:11434/v1"},""),"Set test translator")
	var client := FixtureTranslator.new(v,false)
	client.llm_allowed = true
	client.use = "film"
	tasks.translator = client
	var translated := job.duplicate(true)
	translated.target = "zh-Hans"
	translated.id = tasks._id(translated)
	translated.persistent = false
	var repeated := rows.duplicate(true)
	while repeated.size()<27:
		var row: Dictionary = rows[repeated.size()%rows.size()].duplicate()
		row.a = int(repeated.back().b) + 1000
		row.b = row.a + 2000
		repeated.append(row)
	tasks.transient[translated.id] = repeated
	tasks.jobs.append(translated)
	for i in 2:
		tasks.command({"operation":"retranslate","id":translated.id})
		check(await wait_until(func(): return translated.state=="complete",8000),"Translate film")
		check(client.sent==i+1 and "测试译文" in tasks._srt(tasks._load_cues(translated),true),"Store translated cues")
		check(tasks._load_cues(translated).size()==repeated.size(),"Retain every occurrence with a distinct timestamp")
		if translated.state!="complete": break
	tasks.command({"operation":"remove","id":translated.id})
	Service.apply({"mode":"microsoft"})
