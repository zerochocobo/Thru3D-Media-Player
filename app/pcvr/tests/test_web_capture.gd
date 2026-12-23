extends SceneTree
## Browser frame pipeline without menus or inference. Repeatable in half a minute:
## cold start, static page, focus loss, tabs, a hung compositor and shutdown.
const Web := preload("res://pcvr/web.gd")
var checks := 0
var failures := 0
var http := TCPServer.new()
var peers := []
var web: Object
var changes := 0
var tick := -1
var uploads := []

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_TEST "+label)

# Stands in for the Windows driver, on the reader's own thread.
class FakeDriver extends RefCounted:
	var hold := 0
	var empty := 0
	var refuse := 0
	var calls := 0
	func browser_pixels(window: int,_pid: int,w: int,h: int,_tag: int) -> PackedByteArray:
		if window==0: return PackedByteArray()
		calls += 1
		if hold>0:
			OS.delay_msec(hold)
			hold = 0
		if calls<=empty: return PackedByteArray()
		if refuse>0: return PackedByteArray([refuse])
		var pixels := PackedByteArray()
		pixels.resize(w*h*4)
		pixels.fill(calls%251)
		return pixels

func reader_rules() -> void:
	var fake := FakeDriver.new()
	fake.empty = 3
	var reader := Web.WindowReader.new()
	reader.stop()
	check(reader.thread==null,"Unused reader owns no thread")
	reader.driver = fake
	var got := PackedByteArray()
	var start := Time.get_ticks_msec()
	while got.is_empty() and Time.get_ticks_msec()-start<2000:
		got = reader.pull(5,6,4,4,1,1,1)
		OS.delay_msec(1)
	check(got.size()==64,"A finished frame survives faster polling")
	var frames := 0
	start = Time.get_ticks_msec()
	while Time.get_ticks_msec()-start<300:
		if not reader.pull(5,6,4,4,1,1,1).is_empty(): frames += 1
		OS.delay_msec(1)
	check(frames>20,"Steady window frames")
	reader.pull(5,6,4,4,1,1,1)
	OS.delay_msec(20)
	check(reader.pull(5,6,4,4,1,1,2).is_empty(),"Pixels of the previous navigation are dropped")
	fake.hold = 4000 # far longer than a late wake-up of this thread
	reader.reset()
	start = Time.get_ticks_msec()
	reader.pull(5,6,4,4,2,1,2)
	while not reader.stalled() and Time.get_ticks_msec()-start<3500: OS.delay_msec(5)
	check(reader.stalled(),"A hung compositor is reported")
	var poll := Time.get_ticks_msec()
	var early := reader.pull(5,6,4,4,2,1,2)
	poll = Time.get_ticks_msec()-poll
	check(early.is_empty() and poll<500,"Polling never waits for the compositor %d"%poll)
	got = PackedByteArray()
	while got.is_empty() and Time.get_ticks_msec()-start<8000:
		got = reader.pull(5,6,4,4,2,1,2)
		OS.delay_msec(1)
	check(got.size()==64 and not reader.stalled(),"Window frames return after a hang")
	reader.stop()
	check(reader.thread==null,"Reader thread joined")

# A hang after the first verified frame must bring JPEG previews back, with
# the ordinary control replies passing through the whole time.
func fallback_rules() -> void:
	var fake := FakeDriver.new()
	var capture := Web.Capture.new(6)
	if not capture.driver:
		check(false,"Window capture available")
		return
	capture.driver.driver = fake
	var jpeg := Image.create(4,4,false,Image.FORMAT_RGBA8)
	var reply := func(picture: bool) -> Dictionary:
		var data := {"success":true,"surface":3,"window":5,"pixel_width":4,"pixel_height":4,"state":{"loading":false,"tab_id":1,"navigation":2}}
		if picture: data.image = jpeg
		return data
	check(capture.covers()==-1,"Previews before the first window frame")
	var start := Time.get_ticks_msec()
	while capture.covers()!=3 and Time.get_ticks_msec()-start<2000:
		jpeg.fill(Color8(fake.calls%251,fake.calls%251,fake.calls%251,fake.calls%251))
		capture.accept(reply.call(true))
		OS.delay_msec(2)
	check(capture.covers()==3,"Previews stop after a verified window frame")
	fake.hold = 5200
	start = Time.get_ticks_msec()
	var resumed := false
	var slowest := 0
	while Time.get_ticks_msec()-start<4900:
		var before := Time.get_ticks_msec()
		var data: Dictionary = reply.call(capture.covers()<0)
		capture.accept(data)
		slowest = maxi(slowest,Time.get_ticks_msec()-before)
		if capture.covers()<0 and data.get("image")==jpeg: resumed = true
		OS.delay_msec(4)
	check(resumed and slowest<120,"Hung capture falls back to previews without blocking replies")
	check(capture.disabled==-1,"A slow compositor is awaited, not abandoned")
	start = Time.get_ticks_msec()
	while capture.covers()!=3 and Time.get_ticks_msec()-start<2000:
		capture.accept(reply.call(false))
		OS.delay_msec(4)
	check(capture.covers()==3,"Window frames replace previews again")
	for code in [4,3]:
		fake.refuse = code
		start = Time.get_ticks_msec()
		while capture.disabled!=3 and Time.get_ticks_msec()-start<2000:
			capture.accept(reply.call(false))
			OS.delay_msec(4)
		check(capture.disabled==3 and capture.covers()==-1,"A refused window falls back to previews")
		fake.refuse = 0
		start = Time.get_ticks_msec()
		while capture.covers()!=3 and Time.get_ticks_msec()-start<(4000 if code==4 else 6000):
			jpeg.fill(Color8(fake.calls%251,fake.calls%251,fake.calls%251,fake.calls%251))
			capture.accept(reply.call(true))
			OS.delay_msec(4)
		check(capture.covers()==(3 if code==4 else -1),"Refused for a moment: tried again" if code==4 else "Not supported here: not tried again")
	capture.stop()

func _initialize() -> void:
	run.call_deferred()

func _process(_dt: float) -> bool:
	if web: web.pump()
	if not http.is_listening(): return false
	while http.is_connection_available(): peers.append(http.take_connection())
	for peer: StreamPeerTCP in peers.duplicate():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
			peers.erase(peer)
			continue
		if peer.get_available_bytes()<=0: continue
		var request := peer.get_utf8_string(peer.get_available_bytes())
		var page := """<!doctype html><title>Moving</title><style>body{margin:0;background:#1273d1}</style>
<div style="position:fixed;right:0;bottom:0;width:4vw;height:4vh" id="tick"></div>
<div style="position:fixed;bottom:0;width:80vw;height:10vh" onclick="still=true;document.title='Still';setTimeout(()=>{still=false;document.title='Moving';update()},5200)"></div>
<script>let still=false;function update(){if(still)return;document.getElementById('tick').style.background='hsl('+((performance.now()/8)%360)+',90%,50%)';requestAnimationFrame(update)}update()</script>"""
		if request.begins_with("GET /second "): page = page.replace("Moving","Second")
		peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: %d\r\n\r\n%s"%[page.length(),page]).to_utf8_buffer())
		peer.disconnect_from_host()
		peers.erase(peer)
	return false

func until(rule: Callable,limit: int) -> int:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec()-start<limit:
		if rule.call(): return Time.get_ticks_msec()-start
		await process_frame
	return -1

func probe(image: Image) -> void:
	var now := image.get_pixel(image.get_width()*98/100,image.get_height()*98/100).to_rgba32()
	if tick>=0 and tick!=now: changes += 1
	tick = now
	# The texture is updated right after this probe.
	(func(): uploads.append(int(web.capture_stats.get("upload_us",0)))).call_deferred()

# Draw the page texture and compare it with the pixels it was given.
func shows_page() -> bool:
	var view := SubViewport.new()
	view.size = Vector2i(web.frame.get_size())
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var rect := TextureRect.new()
	rect.texture = web.frame
	view.add_child(rect)
	root.add_child(view)
	for i in 4: await process_frame
	var expected: Image = web._page
	var drawn := view.get_texture().get_image()
	var good: bool = drawn.get_size()==expected.get_size()
	for spot in [Vector2(0.02,0.03),Vector2(0.98,0.02),Vector2(0.5,0.5),Vector2(0.03,0.97),Vector2(0.98,0.98),Vector2(0.95,0.985)]:
		var at := Vector2i(spot*Vector2(expected.get_size()))
		var a := drawn.get_pixelv(at)
		var b := expected.get_pixelv(at)
		good = good and absf(a.r-b.r)<0.02 and absf(a.g-b.g)<0.02 and absf(a.b-b.b)<0.02
	view.queue_free()
	return good

func rate(seconds: float) -> float:
	changes = 0
	uploads.clear()
	tick = -1
	var start := Time.get_ticks_msec()
	web._frame_probe = probe
	await create_timer(seconds).timeout
	web._frame_probe = Callable()
	return 1000.0*changes/(Time.get_ticks_msec()-start)

func windows() -> int: return int(web.capture_stats.get("window",0))
var longest := 0
func window_after(count: int,limit := 12000) -> int:
	var latest := {"frame":web.frame_number,"at":Time.get_ticks_msec(),"gap":0}
	var result := await until(func():
		if web.frame_number!=latest.frame:
			latest.gap = maxi(latest.gap,Time.get_ticks_msec()-latest.at)
			latest.frame = web.frame_number
			latest.at = Time.get_ticks_msec()
		return windows()>count and web.capture_stats.get("reason")=="window",limit)
	longest = maxi(latest.gap,Time.get_ticks_msec()-latest.at)
	return result

func run() -> void:
	if OS.get_environment("CAPTURE_LIVE_ONLY")!="1":
		reader_rules()
		fallback_rules()
	check(http.listen(0,"127.0.0.1")==OK,"Loopback HTTP")
	web = Web.new()
	var url := "http://127.0.0.1:%d/"%http.get_local_port()
	web.set_viewport(Vector2i(1440,900),5)
	web.action("resume")
	web.action("navigate",url)
	var first := await until(func(): return web.state.get("title")=="Moving" and web.frame!=null,20000)
	check(first>=0,"First page pixels")
	var cold := await window_after(0,15000) # previews carry the page meanwhile
	check(cold>=0,"Verified window capture starts")
	var active := await rate(2.0)
	uploads.sort()
	if OS.get_environment("THRU3D_PCVR_WEB_UPLOAD")!="direct": check(web.capture_stats.get("mapped",false),"Pages upload without a main thread copy")
	print("PCVR_CAPTURE first_ms=",first," window_ms=",cold," fps=",active," upload_us median=",uploads[uploads.size()/2]," p95=",uploads[uploads.size()*95/100]," ",web.capture_stats)
	for op in ["move","down","up"]: web.enqueue({"action":"pointer","command":op,"x":0.35,"y":0.95,"scroll":0.0})
	check(await until(func(): return web.state.get("title")=="Still",4000)>=0,"Static page")
	await create_timer(0.8).timeout
	check(await shows_page(),"Texture matches the captured pixels")
	check(await until(func(): return web.state.get("title")=="Moving",8000)>=0,"Page moves again")
	var after := await rate(2.0)
	print("PCVR_CAPTURE resumed_fps=",after," ",web.capture_stats)
	check(after>=active*0.65,"Same frame rate after a static page")
	for turn in 3:
		web.focus(false)
		await create_timer(0.4).timeout
		var shown: int = web.frame_number
		await create_timer(0.3).timeout
		check(shown==web.frame_number,"No frames without focus")
		web.focus(true)
		var back := await until(func(): return web.frame_number>shown,5000)
		var taken := await window_after(windows())
		print("PCVR_CAPTURE focus_ms=",back," window_ms=",taken," gap_ms=",longest)
		check(back>=0 and taken>=0 and longest<1500,"Pixels return after focus loss")
	web.action("navigate",url+"second")
	check(await until(func(): return web.state.get("title")=="Second" and web.frame!=null,6000)>=0,"Second page")
	var again := await window_after(windows())
	print("PCVR_CAPTURE navigation_window_ms=",again," gap_ms=",longest," ",web.capture_stats)
	check(again>=0 and longest<1500,"Window capture after navigation")
	print("PCVR_CAPTURE second_fps=",await rate(2.0))
	var closing := Time.get_ticks_msec()
	web.shutdown()
	print("PCVR_CAPTURE shutdown_ms=",Time.get_ticks_msec()-closing)
	check(web._closing.is_empty() and web.thread==null and Time.get_ticks_msec()-closing<6000,"Reader and pipe threads joined")
	web = null
	http.stop()
	await process_frame
	print("PCVR_CAPTURE checks=",checks," failures=",failures)
	quit(mini(1,failures))
