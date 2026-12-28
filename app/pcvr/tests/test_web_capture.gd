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
	var limit := -1 # pictures this page paints before it comes to rest
	var given := 0
	var sharing := false
	var shows := PackedByteArray() # what the window shows, when set
	func browser_share(_pages: Object,now: bool) -> void: sharing = now
	func browser_pixels(window: int,_pid: int,w: int,h: int,_tag: int) -> PackedByteArray:
		if window==0: return PackedByteArray()
		calls += 1
		if not shows.is_empty(): return shows
		if limit>=0:
			OS.delay_msec(2)
			if given>=limit: return PackedByteArray()
			given += 1
			var numbered := PackedByteArray()
			numbered.resize(w*h*4)
			numbered.fill(100+given)
			return numbered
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
	while not reader.stalled() and Time.get_ticks_msec()-start<3500:
		OS.delay_msec(5)
		reader.pull(5,6,4,4,2,1,2) # as the page does; one poll alone can meet the reset still waiting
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

# From the first verified picture on they stay on the graphics card. The one taken in between
# may be the last of a page at rest, and it has to arrive.
func switch_rules() -> void:
	var lost := 0
	for turn in 40:
		var fake := FakeDriver.new()
		fake.limit = 2+turn%3
		var capture := Web.Capture.new(6,RefCounted.new())
		if not capture.driver: return
		capture.driver.driver = fake
		var jpeg := Image.create(4,4,false,Image.FORMAT_RGBA8)
		jpeg.fill(Color8(101,101,101,101))
		var seen := -1
		var start := Time.get_ticks_msec()
		while Time.get_ticks_msec()-start<60:
			var reply := {"success":true,"surface":3,"window":5,"pixel_width":4,"pixel_height":4,"state":{"loading":false,"tab_id":1,"navigation":2}}
			if capture.covers()<0: reply.image = jpeg
			capture.accept(reply)
			if reply.has("ticket"): seen = reply.image.get_pixel(0,0).r8
			if turn%2: OS.delay_usec(300*(turn%7))
		if seen!=100+fake.limit or not fake.sharing: lost += 1
		capture.stop()
	check(lost==0,"The last picture survives the move to the graphics card, lost %d"%lost)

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

# A window picture is held against the preview before the first use. A page being scrolled differs from its own
# preview; that must not send it down the slow way for as long as it stays open. A blank stand-in is still refused.
func compare_rules() -> void:
	var chance := RandomNumberGenerator.new()
	chance.seed = 31
	var noise := func() -> Image:
		var made := Image.create(18,18,false,Image.FORMAT_RGBA8)
		for y in 18:
			for x in 18: made.set_pixel(x,y,Color8(255*chance.randi_range(0,1),255*chance.randi_range(0,1),255*chance.randi_range(0,1)))
		return made
	var blank := Image.create(18,18,false,Image.FORMAT_RGBA8)
	blank.fill(Color.BLACK)
	var still: Image = noise.call()
	var other: Image = still.duplicate()
	for y in 18:
		for x in 18: other.set_pixel(x,y,still.get_pixel(x,y).inverted())
	# Shows a window picture until it is taken, for so long at most. Previews of a moving page come seldom.
	var taken := func(capture: Object,moving: bool,shown: Image,limit: int) -> bool:
		capture.driver.driver.shows = shown.get_data()
		var start := Time.get_ticks_msec()
		var next := 0
		var preview := still
		while capture.covers()!=3 and Time.get_ticks_msec()-start<limit:
			var reply := {"success":true,"surface":3,"window":5,"pixel_width":18,"pixel_height":18,"state":{"loading":false,"tab_id":1,"navigation":2}}
			if Time.get_ticks_msec()>=next:
				next = Time.get_ticks_msec()+300
				if moving:
					# As far from the window as a page can be, and from the preview before.
					preview = still if preview==other else other
				reply.image = preview
			capture.accept(reply)
			OS.delay_msec(4)
		return capture.covers()==3
	var fresh := func() -> Object:
		var capture := Web.Capture.new(6)
		capture.driver.driver = FakeDriver.new()
		return capture
	var moving: Object = fresh.call()
	var mixed: Image = noise.call()
	# Unlike both previews of the page in most places: grey between their black and white.
	for y in 18:
		for x in 18: mixed.set_pixel(x,y,Color8(110+(x%3)*20,110+(y%3)*20,128))
	check(taken.call(moving,true,mixed,2500),"A moving page is not held against its old preview")
	moving.stop()
	var hidden: Object = fresh.call()
	check(not taken.call(hidden,true,blank,2500) and hidden.reason=="mismatch","A blank stand-in is refused, also for a moving page")
	check(taken.call(hidden,true,mixed,7000),"The window is asked again after a blank stand-in")
	hidden.stop()
	var rest: Object = fresh.call()
	check(not taken.call(rest,false,other,2000) and rest.reason=="mismatch","A page at rest must look like its preview")
	check(taken.call(rest,false,still,7000),"The window is asked again once it shows the page")
	rest.stop()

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
		if request.begins_with("GET /rest"):
			# Paints for a moment, ends in green and never again.
			var name := request.get_slice(" ",1).trim_prefix("/")
			page = """<!doctype html><title>%s</title><style>body{margin:0;background:#1273d1}</style><div style="position:fixed;right:0;bottom:0;width:4vw;height:4vh" id="tick"></div>
<script>const t=document.getElementById('tick').style;function update(){if(performance.now()>%d){t.background='#0a0';return}t.background='hsl('+(300+performance.now()/12%%60)+',90%%,50%%)';requestAnimationFrame(update)}update()</script>"""%[name,name.trim_prefix("rest").to_int()]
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

func probe() -> void:
	uploads.append(int(web.capture_stats.get("upload_us",0)))
	var now := pixel(Vector2(0.98,0.98)).to_rgba32()
	if tick>=0 and tick!=now: changes += 1
	tick = now

func pixel(at: Vector2) -> Color:
	var one: Image = web.page_image(Rect2i(Vector2i(at*web.frame.get_size()),Vector2i.ONE))
	return one.get_pixel(0,0) if one else Color.TRANSPARENT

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
	var expected: Image = web.page_image()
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
		switch_rules()
		fallback_rules()
		compare_rules()
	check(http.listen(0,"127.0.0.1")==OK,"Loopback HTTP")
	web = Web.new()
	var url := "http://127.0.0.1:%d/"%http.get_local_port()
	web.set_viewport(Vector2i(1440,900),5)
	web.action("resume")
	web.action("navigate",url)
	var first := await until(func(): return web.state.get("title")=="Moving" and web.frame!=null,20000)
	check(first>=0,"First page pixels")
	# Previews carry the page meanwhile. A busy shell took 40 s to know a new window; until then Windows refuses it.
	var cold := await window_after(0,120000)
	check(cold>=0,"Verified window capture starts")
	var active := await rate(2.0)
	uploads.sort()
	if OS.get_environment("THRU3D_PCVR_WEB_UPLOAD")!="direct": check(web.capture_stats.get("mapped",false),"Pages upload without a main thread copy")
	check(web.capture_stats.get("shared",false)==(OS.get_environment("THRU3D_PCVR_WEB_UPLOAD").is_empty()),"Pages stay on the graphics card")
	# The page is one blue but for a coloured tick at the lower right.
	var blue := Color8(0x12,0x73,0xd1)
	for at in [Vector2(0.02,0.02),Vector2(0.98,0.02),Vector2(0.5,0.5),Vector2(0.02,0.98)]:
		var seen := pixel(at)
		check(absf(seen.r-blue.r)<0.02 and absf(seen.g-blue.g)<0.02 and absf(seen.b-blue.b)<0.02 and seen.a==1.0,"Colours and rows of the page %s %s"%[at,seen])
	check(pixel(Vector2(0.98,0.98))!=pixel(Vector2(0.5,0.5)),"The tick is at the bottom")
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
	var stale := []
	for stop in [150,300,450,600,900]:
		web.action("navigate",url+"rest%d"%stop)
		check(await until(func(): return web.state.get("title")=="rest%d"%stop and web.frame!=null and windows()>0,6000)>=0,"Page %d opens"%stop)
		if await until(func(): return pixel(Vector2(0.98,0.98)).is_equal_approx(Color8(0,0xaa,0)),2500)<0: stale.append([stop,pixel(Vector2(0.98,0.98)),web.capture_stats])
	check(stale.is_empty(),"A page at rest shows its last picture %s"%str(stale))
	web.action("navigate",url+"second")
	check(await until(func(): return web.state.get("title")=="Second" and web.frame!=null,6000)>=0,"Moving page again")
	# Taller than the desktop here, as the usual page is on a 1440p screen. Windows used to cut the hidden window
	# short, and a window that does not have the size of its page is not captured.
	web.set_viewport(Vector2i(675,1920),5)
	check(await until(func(): return web.frame!=null and web.frame.get_size()==Vector2(1125,3200),8000)>=0,"A page taller than the desktop")
	var tall := await window_after(0,20000)
	print("PCVR_CAPTURE tall_window_ms=",tall," ",web.capture_stats)
	check(tall>=0 and web.frame.get_size()==Vector2(1125,3200),"Window capture of a page taller than the desktop")
	web.set_viewport(Vector2i(1440,900),5)
	check(await until(func(): return web.frame!=null and web.frame.get_size()==Vector2(2400,1500),8000)>=0,"Back to the usual page")
	check(await window_after(0,20000)>=0,"Window capture of the usual page again")
	web.action("hibernate")
	await create_timer(0.8).timeout
	if web._stream.shared: check(web._stream.upload.page_held()==0,"A browser put away holds no graphics memory")
	web.action("resume")
	var woken := await window_after(windows())
	var awake := await rate(1.0)
	print("PCVR_CAPTURE woken_ms=",woken," fps=",awake," ",web.capture_stats)
	check(woken>=0 and awake>20.0 and web.capture_stats.get("shared",false)==web._stream.shared,"Window capture after the browser was put away")
	if web._stream.shared:
		# OpenGL refuses a picture: the page goes on by way of its pixels.
		web._stream.upload.page_show(0,1,1,1)
		var lost := await until(func(): return web.capture_stats.get("shared")==false and web.capture_stats.get("reason")=="window",9000)
		var plain := await rate(2.0)
		print("PCVR_CAPTURE without sharing after ms=",lost," fps=",plain," ",web.capture_stats)
		check(lost>=0 and plain>10.0 and not web.capture_stats.shared and pixel(Vector2(0.5,0.5)).b>0.7,"The page survives a refused picture")
		check(web._stream.upload.page_held()==0,"What cannot be used is given back")
	var closing := Time.get_ticks_msec()
	web.shutdown()
	print("PCVR_CAPTURE shutdown_ms=",Time.get_ticks_msec()-closing)
	check(web._closing.is_empty() and web.thread==null and Time.get_ticks_msec()-closing<6000,"Reader and pipe threads joined")
	web = null
	http.stop()
	await process_frame
	print("PCVR_CAPTURE checks=",checks," failures=",failures)
	quit(mini(1,failures))
