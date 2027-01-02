extends SceneTree
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	var focused := true
	func _input_focused() -> bool: return focused

class ColdDepth extends RefCounted:
	var worker: RefCounted:
		get: return self
	var active := "depth"
	var depth_flags := 24
	var patient := false
	var force_cpu := false
	var cpu := false
	var verified := false
	var submitted := Time.get_ticks_msec()
	func busy() -> bool: return true

var checks := 0
var failed := false
var http := TCPServer.new()
var peers := []
var routed := false
var origin_only := false
var app: Node
var files: Node

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func _initialize() -> void:
	run.call_deferred()

var defer_next := false
var waiting_page: StreamPeerTCP
var deferred_reply: PackedByteArray

func _process(_dt: float) -> bool:
	if not http.is_listening(): return false
	while http.is_connection_available(): peers.append(http.take_connection())
	for peer: StreamPeerTCP in peers.duplicate():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
			peers.erase(peer)
			continue
		if peer.get_available_bytes()<=0: continue
		var request := peer.get_utf8_string(peer.get_available_bytes())
		if request.begins_with("GET /sample.mp4 "):
			if request.contains("Thru3D PCVR"):
				origin_only = request.to_lower().contains("\r\nreferer: http://127.0.0.1:%d/\r\n"%http.get_local_port()) and not request.to_lower().contains("cookie:")
			var bytes := FileAccess.get_file_as_bytes("res://../../build/output/cinema-desktop-video/samples/synthetic-audio.mp4")
			peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%bytes.size()).to_utf8_buffer())
			peer.put_data(bytes)
			peer.disconnect_from_host()
			peers.erase(peer)
			continue
		var page := """<!doctype html><title>Ready</title>
<style>body{margin:0;background:#1273d1}input,a{display:block;height:30vh;width:90vw}</style>
<div style="position:fixed;right:0;bottom:0;width:4vw;height:4vh;pointer-events:none" id="tick"></div>
<div style="position:fixed;bottom:0;width:80vw;height:10vh" onclick="still=true;document.title='Still';setTimeout(()=>{still=false;document.title='Moving';update()},6200)"></div>
<script>let still=false;function update(){if(still)return;document.getElementById('tick').style.background='hsl('+((performance.now()/8)%360)+',90%,50%)';requestAnimationFrame(update)}update()</script>
<input oninput="document.title=this.value"><a href="/other">Next</a>"""
		if request.begins_with("GET http://pcvr-test.invalid/route "):
			routed = true
			page = "<title>Routed</title><body>Proxied</body>"
		if request.begins_with("GET /dialogs "):
			page = """<title>Dialogs</title><style>body{margin:0}button,select{display:block;height:30vh;width:100vw}</style>
<select onchange="document.title=this.value"><option>First</option><option>Second</option></select>
<button onclick="document.title=confirm('Continue?')?'Accepted':'Cancelled'">Confirm</button>
<a style="display:block;height:20vh" href="/other">Go</a>
<a style="display:block;height:20vh" href="/poster.png">Save image</a>"""
		if request.begins_with("GET /watch "):page = "<title>Watch</title><video controls preload=auto src='/sample.mp4'></video>"
		if request.begins_with("GET /fed "):page = "<title>Fed</title><video muted autoplay loop></video><script>fetch('/sample.mp4').then(r=>r.blob()).then(b=>{document.querySelector('video').src=URL.createObjectURL(b)})</script>"
		if request.begins_with("GET /other "):page = "<title>Next</title><body style='background:#be4805'>Second</body>"
		var response := ("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: %d\r\n\r\n%s"%[page.length(),page]).to_utf8_buffer()
		if defer_next and request.begins_with("GET /other "):
			waiting_page = peer
			deferred_reply = response
			peers.erase(peer)
			defer_next = false
			continue
		peer.put_data(response)
		peer.disconnect_from_host()
		peers.erase(peer)
	return false

func see(title: String,timeout := 8000) -> bool:
	var deadline := Time.get_ticks_msec()+timeout
	while Time.get_ticks_msec()<deadline:
		if files.pc_web.state.get("title","")==title and files.pc_web_frame()!=null: return true
		await process_frame
	return false

func click(y: float) -> void:
	for op in ["move","down","up"]: files.web_browser_window_pointer(1,op,0.35,y,0.0)

func see_prompt(kind: String) -> bool:
	var end := Time.get_ticks_msec()+5000
	while Time.get_ticks_msec()<end:
		if files.pc_web.state.get("prompt",{}).get("kind")==kind and app.recent_menu.web_browser.prompts.prompt(1).get("kind")==kind: return true
		await process_frame
	return false

func pick_at(y: float) -> Dictionary:
	files.web_browser_window_pointer(1,"context",0.35,y,0.0)
	var end := Time.get_ticks_msec()+6000
	while Time.get_ticks_msec()<end:
		var selected: Dictionary = app.recent_menu.web_browser.prompts.prompt(1)
		if selected.get("kind")=="element": return selected
		await process_frame
	return {}

func stored(web: Object) -> Dictionary:
	web.snapshot()
	var deadline := Time.get_ticks_msec()+15000
	while (web._library.thread or not web._requests.is_empty()) and Time.get_ticks_msec()<deadline:
		web.pump()
		await process_frame
	return JSON.parse_string(web.snapshot())

var changes := 0
var last_tick := -1

func _probe_tick() -> void:
	var web: Object = files.pc_web
	var tick: int = web.page_image(Rect2i(Vector2i(web.frame.get_size()*0.98),Vector2i.ONE)).get_pixel(0,0).to_rgba32()
	if last_tick>=0 and last_tick!=tick: changes+=1
	last_tick = tick

func run() -> void:
	var guard := preload("res://pcvr/web.gd").Capture.new(0)
	var marker := Image.create(4,4,false,Image.FORMAT_RGBA8)
	var packet := {"success":true,"surface":1,"window":2,"pixel_width":4,"pixel_height":4,
		"state":{"loading":false,"tab_id":1,"navigation":23}}
	var previous := {"image":marker,"ticket":0,"size":Vector2i(4,4),"hwnd":2,"epoch":1,"tab":1,"nav":22}
	guard.pending = previous
	guard.confirm(packet)
	check(not packet.has("image") and guard.pending.is_empty(),"Reject pixels pulled during navigation")
	packet.state.navigation = 22
	guard.pending = previous
	guard.confirm(packet)
	check(packet.get("image")==marker,"Commit verified page pixels")
	app = Harness.new()
	app.settings_path = "user://pcvr-web-tests.cfg"
	root.add_child(app)
	current_scene = app
	app._show_recent_menu()
	var library: Node = app.recent_menu
	files = library.platform
	files.set_playback_privacy("local",false)
	files.pc_web.clear_history() # an earlier run ends with some
	check(http.listen(0,"127.0.0.1")==OK,"Loopback HTTP")
	library._activate(library.NAV_BASE+library.Section.WEB)
	check(library.section==library.Section.WEB and library.web_browser.supported(),"Original web section")
	library.web_video.address = "127.0.0.1:%d/"%http.get_local_port()
	check(library.web_video.home.action(library.web_video.home.BASE+1),"Original address submit action")
	check(await see("Ready",20000),"HTML into Windows page texture")
	if not failed:
		await create_timer(0.8).timeout
		var window: Node = library.web_browser.windows[1]
		check(window.surface.hole.visible and window.surface.page.get_shader_parameter("page")==files.pc_web_frame(),"VR window shows live browser page")
		var expected: Vector2i = window.surface.pixels_at(window.render_size(),library.web_browser.pixel_units)
		var settle := Time.get_ticks_msec()+5000
		while Vector2i(files.pc_web_frame().get_size())!=expected and Time.get_ticks_msec()<settle: await process_frame
		var warmup := Time.get_ticks_msec()+6500
		while files.pc_web.capture_stats.get("window",0)<3 and Time.get_ticks_msec()<warmup: await process_frame
		var had_wgc := int(files.pc_web.capture_stats.get("window",0))>=3
		changes = 0
		files.pc_web._frame_probe = _probe_tick
		var before_idle := Time.get_ticks_msec()
		await create_timer(2.0).timeout
		files.pc_web._frame_probe = Callable()
		var active_fps := 1000.0*changes/(Time.get_ticks_msec()-before_idle)
		print("PCVR_TEST web_before_idle_fps=",active_fps)
		click(0.95)
		check(await see("Still"),"Static page")
		await create_timer(5.1).timeout
		check(await see("Moving"),"Animation resumes without navigation")
		changes = 0
		var start := Time.get_ticks_msec()
		var captures: int = files.pc_web.frame_number
		var begin_stats: Dictionary = files.pc_web.capture_stats.duplicate()
		files.pc_web._frame_probe = _probe_tick
		await create_timer(4.0).timeout
		files.pc_web._frame_probe = Callable()
		print("PCVR_TEST web_changed_fps=",1000.0*changes/(Time.get_ticks_msec()-start))
		check(changes>2,"Animated pixels actually change")
		if had_wgc:
			var resumed := 1000.0*changes/(Time.get_ticks_msec()-start)
			check(files.pc_web.capture_stats.window-begin_stats.window>5 and resumed>=active_fps*0.65 and (active_fps<18.0 or resumed>16.0),"Verified WGC resumes after static page")
		print("PCVR_TEST web_texture_fps=",1000.0*(files.pc_web.frame_number-captures)/(Time.get_ticks_msec()-start))
		print("PCVR_TEST counters ",begin_stats," -> ",files.pc_web.capture_stats)
		var image: Image = files.pc_web_frame().get_image()
		print("PCVR_TEST raster=",image.get_size()," expected=",expected," effective=",files.pc_web.state.get("viewport_width")," request=",files.pc_web.viewport)
		check(image.get_size()==window.surface.pixels_at(window.render_size(),library.web_browser.pixel_units),"WebView2 raster matches clarity and window aspect")
		check(library.web_browser.beta_available(library.web_browser.data) and not library.web_browser.beta_media_ready(library.web_browser.data),"Play Beta present before detection")
		check(library.web_browser.play_buttons(window,library.web_browser.window_state(1))==[true,false],"Beta replaces unavailable legacy button")
		await filters(window,library.web_browser)
		window._activate(library.web_browser.BASE+16)
		check(window.depth.enabled,"Shared 3D button toggles the page effect")
		var until := Time.get_ticks_msec()+20000
		while window.depth.state=="preparing" and Time.get_ticks_msec()<until: await process_frame
		if window.depth.state!="ready": print("PCVR_TEST depth state=",window.depth.state," reason=",window.depth.error)
		check(window.depth.state=="ready" and window.surface.page.get_shader_parameter("stereo") and (window.surface.page.get_shader_parameter("pc_depth")!=null or window.surface._web_pair.output!=null),"Live 3D depth reaches page shader")
		var old_strength: float = window.depth.strength
		var mode: String = window.depth.render_mode
		window.depth.render_mode = "fill"
		window.depth.strength = 3.5
		await process_frame
		await process_frame
		var shift: Vector2 = window.surface.page.get_shader_parameter("pc_parallax")
		check(is_equal_approx(shift.x,0.02625) and is_equal_approx(window.surface._web_pair.last.get("shift",-1.0),0.0525),"Web 300 percent cap, pair gradient and half disparity per eye")
		check(window.surface._web_pair.output!=null and window.surface.page.get_shader_parameter("pc_desktop"),"Web layered pair")
		library.web_browser.picture_quality = true
		await process_frame
		await process_frame
		check(window.surface._picture.passes.size()==3 and window.surface.page.get_shader_parameter("page")==window.surface._picture.output
			and window.surface._picture.recipe[2]==2,"Picture filters keep to one eye of the pair")
		# The strength of the 3D shows on a page that stands still.
		var pair_drawn: int = window.surface._web_pair.serial
		var filtered: int = window.surface._picture.serial-2*files.pc_web.frame_number
		window.depth.strength = 1.5
		await process_frame
		await process_frame
		check(window.surface._web_pair.serial>pair_drawn and window.surface._picture.serial-2*files.pc_web.frame_number>filtered,"Picture filters follow a changed pair")
		library.web_browser.picture_quality = false
		window.depth.render_mode = "stretch"
		await process_frame
		await process_frame
		check(window.surface._web_pair.output==null and window.surface.page.get_shader_parameter("pc_depth")!=null and not window.surface.page.get_shader_parameter("pc_desktop"),"Restore web edge stretch")
		window.depth.render_mode = mode
		window.depth.strength = old_strength
		if OS.get_environment("THRU3D_PCVR_AI")=="cpu":
			check(window.browser.download_notice.get("text","")==window.browser.I18n.t("Using CPU"),"Web depth CPU fallback reaches address bar")
		window._activate(library.web_browser.BASE+16)
		await create_timer(0.15).timeout
		check(not window.surface.page.get_shader_parameter("stereo"),"3D toggle releases depth")
		var cold := ColdDepth.new()
		var surface: Node = window.surface
		var size := Vector2i(512,288)
		surface._early("depth",cold,files.pc_web,size)
		check(surface._stand_ins.is_empty(),"Fast startup does not launch a preview")
		cold.submitted -= 3000
		until = Time.get_ticks_msec()+15000
		var early: Dictionary = {}
		while not early.has("data") and Time.get_ticks_msec()<until:
			early = surface._early("depth",cold,files.pc_web,size)
			await process_frame
		check(early.get("backend")=="CPU" and early.get("data",[]).size()==2*size.x*size.y,"CPU preview while GPU initializes")
		var preview_pid := int(surface._stand_ins.depth.worker.child.get("pid",0)) if surface._stand_ins.has("depth") else 0
		app.focused = false
		app._sync_xr()
		await process_frame
		await process_frame
		check(surface._stand_ins.is_empty() and preview_pid>0,"Temporary inference released on focus loss")
		app.focused = true
		app._sync_xr()
		until = Time.get_ticks_msec()+4000
		while OS.is_process_running(preview_pid) and Time.get_ticks_msec()<until: await process_frame
		check(not OS.is_process_running(preview_pid),"No abandoned preview process")
		var rgb := image.get_pixel(image.get_width()/2,image.get_height()*4/5)
		check(rgb.b>0.65 and rgb.r<0.25,"WebView2 pixels")
		var prior_frame: int = files.pc_web.frame_number
		until = Time.get_ticks_msec()+5000
		while files.pc_web.frame_number<=prior_frame and Time.get_ticks_msec()<until: await process_frame
		check(files.pc_web.frame_number>prior_frame,"Resume page pixels after focus")
		click(0.15)
		var deadline := Time.get_ticks_msec()+6000
		while not files.pc_web.state.get("keyboard_visible",false) and Time.get_ticks_msec()<deadline: await process_frame
		files.web_browser_input("custom",JSON.stringify({"command":"insert","text":"输入ABC","navigation":files.pc_web.state.navigation,"epoch":files.pc_web.state.keyboard_epoch}))
		var inserted := await see("输入ABC")
		if not inserted: print("PCVR_TEST fixture title ",files.pc_web.state.get("title")," keyboard ",files.pc_web.state.get("keyboard_visible")," epoch ",files.pc_web.state.get("keyboard_epoch")," accepts ",files.pc_web.accepts_input())
		check(inserted,"Keyboard to focused HTML field")
		files.web_browser_input("close","")
		var old_nav := int(files.pc_web.state.navigation)
		defer_next = true
		click(0.45)
		deadline = Time.get_ticks_msec()+3500
		while (not waiting_page or int(files.pc_web.state.get("navigation",0))==old_nav) and Time.get_ticks_msec()<deadline:
			await process_frame
		await create_timer(0.42).timeout
		print("PCVR_TEST pending=",waiting_page!=null," old=",old_nav," nav=",files.pc_web.state.get("navigation")," loading=",files.pc_web.state.get("loading")," frame=",files.pc_web_frame()!=null)
		check(waiting_page!=null and files.pc_web_frame()==null,"Old pixels hidden until document commit")
		if waiting_page:
			waiting_page.put_data(deferred_reply)
			waiting_page.disconnect_from_host()
		check(await see("Next"),"Ray tap link")
		files.web_browser_action("back")
		# WebView may restore the live document from its back-forward cache.
		var back_until := Time.get_ticks_msec()+8000
		while (files.pc_web.state.get("title","") not in ["Ready","Moving","输入ABC"] or files.pc_web_frame()==null) and Time.get_ticks_msec()<back_until: await process_frame
		check(files.pc_web.state.get("title","") in ["Ready","Moving","输入ABC"] and files.pc_web_frame()!=null,"History back")
		files.web_browser_action("forward")
		check(await see("Next"),"History forward")
		files.web_browser_command('{"action":"bookmark"}')
		var saved: Dictionary = await stored(files.pc_web)
		check(saved.bookmarks.size()==1 and saved.history.size()>=2,"Shared bookmark and session history")
		var record: Dictionary = saved.bookmarks[0] if not saved.bookmarks.is_empty() else {}
		var token := str(record.get("preview_path",""))
		var cover: Texture2D = library.web_browser.library.preview(record) if not record.is_empty() else null
		check(token.length()==32 and cover!=null and cover.get_width()<=400,"Shared library displays protected thumbnail")
		var verify := preload("res://pcvr/web.gd").new()
		var restored: Dictionary = await stored(verify)
		check(restored.bookmarks.size()==1 and restored.history.is_empty(),"Sealed bookmark, ephemeral history")
		check(verify.bookmark_image(token)!=null,"Protected thumbnail survives restart")
		files.set_playback_privacy("all",false)
		check(not files.pc_web.active and files.pc_web.state.is_empty(),"Private browsing session closed on mode change")
		files.web_browser_navigate("http://127.0.0.1:%d/"%http.get_local_port())
		check(await see("Ready",20000),"History recording enabled")
		click(0.45)
		check(await see("Next"),"New recorded page")
		await stored(files.pc_web)
		files.pc_web._library.close()
		var after: Dictionary = await stored(files.pc_web)
		check(after.bookmarks.size()==1 and after.history.size()>=2,"Restore history and bookmarks after service restart")
		check(not verify.clear_history(),"A stale writer cannot clear newer history")
		verify.shutdown()
		files.pc_web._library.close()
		var active := preload("res://pcvr/services.gd").active_policy
		preload("res://pcvr/services.gd").active_policy = "invalid"
		check(files.clear_playback_private_data(),"History cleanup even with invalid proxy configuration")
		preload("res://pcvr/services.gd").active_policy = active
		files.pc_web._library.close()
		var clean: Dictionary = await stored(files.pc_web)
		check(clean.history.is_empty() and clean.bookmarks.size()==1,"Clear history leaves bookmarks")
		files.web_browser_command('{"action":"bookmark"}')
		files.web_browser_navigate("file:///C:/")
		await create_timer(0.5).timeout
		check(str(files.pc_web.state.get("url","")).ends_with("/other"),"Local file navigation denied")
		files.web_browser_navigate("http://127.0.0.1:%d/watch"%http.get_local_port())
		check(await see("Watch"),"Open movie page")
		deadline = Time.get_ticks_msec()+8000
		while not library.web_browser.data.get("pc_media",false) and Time.get_ticks_msec()<deadline: await process_frame
		check(library.web_browser.beta_available(library.web_browser.data),"Beta button on real HTML5 media")
		check(not files.web_browser_status().contains("sample.mp4"),"Stream URL stays private")
		window.toggle_video_focus()
		deadline = Time.get_ticks_msec()+4000
		while not window.is_video_focused() and Time.get_ticks_msec()<deadline: await process_frame
		check(window.is_video_focused(),"Focus the HTML5 movie rectangle")
		if window.is_video_focused(): window.toggle_video_focus()
		window._activate(library.web_browser.BASE+18)
		deadline = Time.get_ticks_msec()+9000
		while not app.video._frame_ready and Time.get_ticks_msec()<deadline: await process_frame
		check(app.video._web_handoff and app.video._frame_ready and app.video.local_uri.begins_with("webvideo://capture/"),"Beta starts native playback")
		check(origin_only,"Native web playback sends only the browser-provided origin")
		app._close_current_media()
		await create_timer(0.6).timeout
		check(library.web_browser.active() and await see("Watch"),"Return to the same web page")
		# A video the page's own script feeds: no address, but it still pauses for the player and goes on after it.
		files.web_browser_navigate("http://127.0.0.1:%d/fed"%http.get_local_port())
		var shown := func(playing: bool) -> bool:
			var end := Time.get_ticks_msec()+8000
			while Time.get_ticks_msec()<end:
				var rows: Array = files.pc_web.state.get("videos",[])
				if files.pc_web.state.get("title")=="Fed" and rows.size()==1 and rows[0].playing==playing: return true
				await process_frame
			return false
		check(await shown.call(true) and not files.pc_web.state.pc_media,"Script-fed video is seen without an address")
		var hold := {"action":"pause_tab","tab":int(files.pc_web.state.tab_id),"navigation":int(files.pc_web.state.navigation),
			"origin":files.pc_web.state.url,"pause_token":7}
		files.web_browser_command(JSON.stringify(hold))
		check(await shown.call(false) and files.pc_web.state.pause_confirmed and int(files.pc_web.state.pause_token)==7,"Script-fed video pauses for the player")
		files.web_browser_command(JSON.stringify(hold.merged({"action":"resume_tab","was_playing":true,"position_ms":500},true)))
		check(await shown.call(true) and int(files.pc_web.state.pause_token)==0,"Script-fed video goes on after the player")
		# The address button and Play Beta are separate offers, by what each page has.
		var offer := func(state: Dictionary) -> Array: return library.web_browser.play_buttons(window,state)
		var there := {"url":"https://www.youtube.com/watch?v=aqz-KE-bpKQ","window":1}
		check(offer.call(there.merged({"pc_media":false,"native_supported":true}))==[false,true],"A video page offers the player by address")
		check(offer.call(there.merged({"pc_media":true,"native_supported":true}))==[true,true],"A page with both keeps both buttons")
		check(offer.call(there.merged({"pc_media":true,"native_supported":false}))==[true,false],"Plain media keeps Play Beta alone")
		files.web_browser_navigate("http://127.0.0.1:%d/watch"%http.get_local_port())
		check(await see("Watch"),"Back to the plain movie page")
	library.web_browser.close()
	await create_timer(0.5).timeout
	check(files.pc_web.paused and files.pc_web.active,"Menu hides without closing browser")
	var before := int(files.pc_web.frame_number)
	await create_timer(0.3).timeout
	check(before==files.pc_web.frame_number,"No hidden capture")
	library.web_browser.open()
	check(await see("Watch"),"Resume retained page")
	var original_tab := int(files.pc_web.state.tab_id)
	files.web_browser_command('{"action":"new"}')
	var tab_deadline := Time.get_ticks_msec()+4000
	while files.pc_web.state.get("tab_list",[]).size()!=2 and Time.get_ticks_msec()<tab_deadline: await process_frame
	check(files.pc_web.state.get("tab_list",[]).size()==2,"Separate tab")
	files.web_browser_command(JSON.stringify({"action":"select","tab":original_tab}))
	check(await see("Watch"),"Return to first tab")
	library.web_browser.close()
	var cfg: Dictionary = JSON.parse_string(files.network_proxy_settings())
	cfg.merge({"browser_mode":"manual","browser_host":"127.0.0.1","browser_port":http.get_local_port(),"playback_mode":"default","playback_port":7890},true)
	var host := preload("res://pcvr/services.gd")
	var original := str(host.active_policy)
	files.pc_web.shutdown()
	files.pc_web = preload("res://pcvr/web.gd").new()
	files.pc_web.menu_ref = weakref(library)
	host.active_policy = JSON.stringify(cfg)
	library.web_browser.open("http://pcvr-test.invalid/route")
	var viewed := await see("Routed",18000)
	if not viewed: print("PCVR_TEST proxy init=",files.pc_web._policy.has("server")," routed=",routed," active=",files.pc_web.active," error=",files.pc_web.state.get("error",""))
	check(viewed and routed,"Original browser policy reaches a real loopback proxy")
	files.web_browser_navigate("http://127.0.0.1:%d/dialogs"%http.get_local_port())
	check(await see("Dialogs"),"Dialog fixture")
	var prompts: RefCounted = library.web_browser.prompts
	click(0.15)
	var picker := await see_prompt("single")
	check(picker,"HTML select opens shared list")
	if picker:
		prompts.action(prompts.ROW+1)
		var changed := await see("Second")
		if not changed: print("PCVR_TEST select result focus=",library.web_browser.focused_window," prompt=",files.pc_web.state.get("prompt",{}).get("kind","")," title=",files.pc_web.state.get("title"))
		check(changed,"Shared selection fires DOM change")
	click(0.45)
	var confirm := await see_prompt("confirm")
	if not confirm: print("PCVR_TEST dialog result focus=",library.web_browser.focused_window," prompt=",files.pc_web.state.get("prompt",{}).get("kind","")," busy=",files.pc_web.thread!=null)
	check(confirm,"JavaScript confirmation opens shared dialog")
	if confirm:
		prompts.action(prompts.DONE)
		check(await see("Accepted"),"Reply to JavaScript confirmation")
	files.web_browser_command(JSON.stringify({"action":"pick_mode","window":1,"on":true}))
	var picked := await pick_at(0.9)
	var offered: Array = picked.get("items",[]).map(func(row):return row.id)
	check("save_link" in offered and "copy_link" in offered and "copy_link_text" in offered,"Media actions in shared element panel")
	if not picked.is_empty():
		prompts.dismiss(1)
		var until := Time.get_ticks_msec()+4000
		while files.pc_web.state.get("element",{}).get("id",0)>0 and Time.get_ticks_msec()<until: await process_frame
		var target := await pick_at(0.70)
		var actions: Array = target.get("items",[]).map(func(row):return row.id)
		check("open_link" in actions and "save_link" not in actions,"Page link has no media download")
		if "open_link" in actions:
			files.web_browser_command(JSON.stringify({"action":"element_action","window":1,"tab":int(files.pc_web.state.tab_id),"element":picked.id,"choice":"open_link"}))
			files.web_browser_command(JSON.stringify({"action":"element_action","window":2,"tab":int(files.pc_web.state.tab_id),"element":target.id,"choice":"dismiss"}))
			prompts.action(prompts.ROW+actions.find("open_link"))
			check(await see("Next"),"Only the active element can open a link")
			check(files.pc_web.state.get("element",{}).is_empty(),"Navigation clears the element menu")
	library.web_browser.close()
	host.active_policy = original
	http.stop()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

func _tone(frame: Texture2D) -> Color:
	var image := frame.get_image()
	image.convert(Image.FORMAT_RGBA8)
	image.resize(1,1,Image.INTERPOLATE_TRILINEAR)
	return image.get_pixel(0,0)

## Sharpening and denoising leave the page's overall colour alone, a colour setting does not.
func filters(window: Node, browser: Object) -> void:
	var look := {"picture_sharpness":0.9,"picture_denoise":2,"color_grade":{}}
	browser.picture_provider = func() -> Variant: return look.duplicate(true)
	browser.picture_quality = true
	for i in 3: await process_frame
	var kept: Object = window.surface._picture
	var shown: Texture2D = window.surface.page.get_shader_parameter("page")
	check(kept.passes.size()==2 and shown==kept.output and shown.get_size()==files.pc_web_frame().get_size(),"Page denoised and sharpened at its own size")
	await RenderingServer.frame_post_draw
	var plain := _tone(files.pc_web_frame())
	var filtered := _tone(shown)
	check(absf(plain.get_luminance()-filtered.get_luminance())<0.03 and filtered.a>0.99,"Same page through the filters %s %s"%[plain,filtered])
	var grade := preload("res://scripts/color_grade.gd").new()
	grade.adjust("saturation",0.0)
	look.color_grade = grade.snapshot()
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	var grey := _tone(window.surface.page.get_shader_parameter("page"))
	check(kept.passes.size()==3 and absf(grey.r-grey.g)<0.02 and absf(grey.g-grey.b)<0.02,"Colour setting reaches the page "+str(grey))
	browser.picture_quality = false
	for i in 2: await process_frame
	check(kept.passes.is_empty() and window.surface.page.get_shader_parameter("page")==files.pc_web_frame(),"Filters released")
