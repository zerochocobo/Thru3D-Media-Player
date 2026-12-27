extends SceneTree
# A looping page, a dead renderer and a dead browser must each cost one page,
# never the browser. Also drags, cross-site text boxes and attachments.
# Set THRU3D_TEST_DOWNLOAD=1 to let attachments reach the real Downloads. The
# names carry this process id, and only those files are removed again.
const Web := preload("res://pcvr/web.gd")
var checks := 0
var failures := 0
var http := TCPServer.new()
var peers := []
var web: Object
var port := 0

const PAGE := """<!doctype html><title>%s</title><style>body{margin:0;background:#1273d1}div,button,a{position:fixed;left:0;width:96vw;height:14vh;display:block}#tick{left:auto;right:0;bottom:0;width:4vw;height:4vh}</style><div id=tick></div>
<script>let n=0;(function f(){document.getElementById('tick').style.background='hsl('+((performance.now()/8)%%360)+',90%%,50%%)';requestAnimationFrame(f)})()</script>
<button style="top:0" onclick="document.title='Busy';setTimeout(()=>{const t=Date.now();while(Date.now()-t<4000);document.title='Back'},60)">Loop</button>
<button style="top:15vh" onclick="document.title='Stuck';setTimeout(()=>{while(true);},60)">Hang</button>
<button style="top:30vh" onclick="document.title='Clicks '+(++n)">Count</button>
<a style="top:45vh" href="/poster-%d.png">Attachment</a><a style="top:60vh" href="/moved">Moved</a><a style="top:75vh" target=_blank href="/window">Window</a>"""

# Nobody clicked. This attachment must never be saved.
const PUSHED := """<!doctype html><title>Pushed</title><script>setTimeout(()=>location.href='/poster-pushed.png',300)</script>"""

const DRAG := """<!doctype html><title>Drag</title><style>body{margin:0;height:400vh}*{box-sizing:border-box}
#map{height:20vh;background:#284;cursor:grab}#range{display:block;width:100vw;height:15vh;margin:0}
#strip{height:20vh;overflow-x:auto;white-space:nowrap}#strip b{display:inline-block;width:300vw;height:15vh;background:linear-gradient(90deg,red,blue)}</style>
<div id=map></div><input id=range type=range min=0 max=100 value=10 oninput="document.title='Range '+this.value"><div id=strip onscroll="document.title='Strip '+Math.round(this.scrollLeft)"><b></b></div>
<script>let at=null,moves=0;map.onmousedown=e=>{at=e.clientX;moves=0;e.preventDefault()};onmousemove=e=>{if(at!==null&&e.buttons)moves++};onmouseup=e=>{if(at!==null)document.title='Map '+Math.round(e.clientX-at)+' '+moves;at=null};
onscroll=()=>document.title='Down '+Math.round(scrollY)</script>"""

# Nothing scrolls up or down here. The strip has a slider's name and is an ordinary scrolling box.
const SLIP := """<!doctype html><title>Slip</title><style>body{margin:0;height:100vh;overflow:hidden}button{width:40vw;height:40vh}#row{overflow-x:auto}.scrollSlider{width:300vw;height:20vh;background:linear-gradient(90deg,red,blue)}</style>
<button onclick="document.title='One '+ ++n">One</button><button onclick="document.title='Two'">Two</button>
<div id=row onscroll="document.title='Row '+Math.round(this.scrollLeft)"><div class=scrollSlider></div></div><p style="height:90vh"></p><script>let n=0</script>"""

# A page of cards that scrolls, as a media server's list of users does.
const CARDS := """<!doctype html><title>Cards</title><style>body{margin:0;height:300vh}.scrollSlider{white-space:nowrap}.card{display:inline-block;width:30vw;height:40vh;background:#456;cursor:pointer}</style>
<div class=scrollSlider><div class=card draggable=true onclick="document.title='Card '+ ++n">A</div><div class=card draggable=true onclick="document.title='Other'">B</div></div>
<script>let n=0;onscroll=()=>document.title='Rolled '+Math.round(scrollY)</script>"""

# Forty squares of their own colour. The one pressed says so.
const SQUARES := """<!doctype html><title>Squares</title><style>body{margin:0;display:grid;grid-template:repeat(5,20vh)/repeat(8,1fr)}</style><body><script>
for(let i=0;i<40;i++){const d=document.createElement('div');d.style.background='rgb('+(i%8*32+16)+','+((i>>3)*48+24)+',128)';d.onclick=()=>document.title='Square '+i;document.body.append(d)}</script>"""

const FRAMES := """<!doctype html><title>Frames</title><style>body{margin:0}iframe{display:block;border:0;width:100vw;height:50vh}</style>
<iframe src="http://localhost:%d/inner"></iframe><p style="height:30vh">Plain</p><script>onmessage=e=>document.title='Typed '+e.data</script>"""
const INNER := """<!doctype html><style>body{margin:0}input{display:block;width:100vw;height:25vh}</style><input oninput="parent.postMessage(this.value,'*')"><p>Plain</p>"""

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error("PCVR_FAULTS "+label)

func _initialize() -> void:
	run.call_deferred()

func _process(_dt: float) -> bool:
	if web: web.pump()
	while http.is_listening() and http.is_connection_available(): peers.append(http.take_connection())
	for peer: StreamPeerTCP in peers.duplicate():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
			peers.erase(peer)
			continue
		if peer.get_available_bytes()<=0: continue
		var path := peer.get_utf8_string(peer.get_available_bytes()).get_slice(" ",1)
		var kind := "text/html; charset=utf-8"
		var body: PackedByteArray
		if path in ["/moved","/window"]:
			peer.put_data(("HTTP/1.1 302 Found\r\nLocation: /poster-%s-%d.png\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"%[path.trim_prefix("/"),OS.get_process_id()]).to_utf8_buffer())
			peer.disconnect_from_host()
			peers.erase(peer)
			continue
		if path.begins_with("/poster"):
			kind = "image/png\r\nContent-Disposition: attachment; filename="+path.get_file()
			body = Image.create(16,16,false,Image.FORMAT_RGB8).save_png_to_buffer()
		else:
			body = {"/drag":DRAG,"/slip":SLIP,"/cards":CARDS,"/squares":SQUARES,"/frames":FRAMES%port,"/inner":INNER,"/pushed":PUSHED}.get(path,PAGE%[path.trim_prefix("/").to_upper(),OS.get_process_id()]).to_utf8_buffer()
		peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: %s\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%[kind,body.size()]).to_utf8_buffer())
		peer.put_data(body)
		peer.disconnect_from_host()
		peers.erase(peer)
	return false

func until(rule: Callable,limit: int) -> int:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec()-start<limit:
		if rule.call(): return Time.get_ticks_msec()-start
		await process_frame
	return -1

func titled(text: String,limit := 8000) -> int:
	return await until(func(): return str(web.state.get("title","")).begins_with(text),limit)

func send(op: String,x: float,y: float) -> void:
	web.enqueue({"action":"pointer","command":op,"x":x,"y":y,"scroll":0.0})

func click(x: float,y: float) -> void:
	for op in ["move","down","up"]: send(op,x,y)

func drag(x: float,y: float,to_x: float,to_y: float) -> void:
	send("down",x,y)
	for i in range(1,13):
		send("move",lerpf(x,to_x,i/12.0),lerpf(y,to_y,i/12.0))
		await create_timer(0.03).timeout
	send("up",to_x,to_y)

func drawing(limit := 8000) -> int:
	var shown: int = web.frame_number
	return await until(func(): return web.frame_number>shown+3,limit)

func open(path: String) -> void:
	web.action("navigate","http://127.0.0.1:%d/%s"%[port,path])

# Every process below our own browser host, by its role.
func kill(role: String) -> int:
	var script := "$all=Get-CimInstance Win32_Process;$ids=@(%d);$hit=@();for($i=0;$i -lt 6;$i++){$next=@($all|?{$ids -contains $_.ParentProcessId});$hit+=$next;$ids=@($next|%%{$_.ProcessId})};$hit=@($hit|?{$_.Name -eq 'msedgewebview2.exe' -and $(if('%s' -eq 'renderer'){$_.CommandLine -match '--type=renderer'}else{$_.CommandLine -notmatch '--type='})}|Sort-Object ProcessId -Unique);$hit|%%{Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue};'killed='+$hit.Count"%[OS.get_process_id(),role]
	var out := []
	OS.execute("powershell.exe",["-NoProfile","-Command",script],out)
	# A process that ended by itself in between can add its own message.
	return int(str(out[0]).get_slice("killed=",1)) if out and str(out[0]).contains("killed=") else 0

func tabs() -> Array: return web.state.get("tab_list",[])

func done(prefix: String) -> bool:
	return web.state.get("downloads",[]).any(func(d): return d.state=="done" and str(d.name).begins_with(prefix))

func attachments() -> void:
	open("files")
	check(await titled("FILES")>=0,"Attachment page")
	var home: int = web.state.tab_id
	var count := tabs().size()
	for link in [[0.5,"poster-%d"%OS.get_process_id(),"Attachment"],[0.65,"poster-moved","Redirected attachment"],[0.82,"poster-window","Attachment in a new window"]]:
		click(0.3,link[0])
		var saved := await until(func(): return done(link[1]),9000)
		var back := await until(func(): return web.state.get("tab_id")==home and tabs().size()==count and not web.state.loading and web.state.title=="FILES" and str(web.state.get("error","")).is_empty(),6000)
		check(saved>=0 and back>=0 and await drawing()>=0,link[2]+" saves without leaving the page "+str([saved,back,web.state.get("tab_id"),home,tabs().size(),web.state.title,web.state.get("error")]))
	for name in ["poster-%d.png","poster-moved-%d.png","poster-window-%d.png"]:
		var saved := OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS).path_join(name%OS.get_process_id())
		check(FileAccess.get_file_as_bytes(saved).size()>50,"Saved file "+name)
		DirAccess.remove_absolute(saved)
	print("PCVR_FAULTS downloads=",web.state.downloads.map(func(d): return [d.name,d.state]))

# The page as the viewer sees it. Its texture stays on the graphics card, so it is drawn once.
func seen_page() -> Image:
	var view := SubViewport.new()
	view.size = Vector2i(480,300)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var picture := TextureRect.new()
	picture.texture = web.frame
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.size = Vector2(view.size)
	view.add_child(picture)
	root.add_child(view)
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	view.queue_free()
	return image

# What the ray points at in the picture is what gets the click, all over the page.
func squares() -> void:
	open("squares")
	check(await titled("Squares")>=0 and await drawing()>=0,"Page of squares")
	await create_timer(0.6).timeout
	for at: Vector2 in [Vector2(0.06,0.1),Vector2(0.94,0.1),Vector2(0.44,0.5),Vector2(0.06,0.9),Vector2(0.94,0.9),Vector2(0.56,0.78)]:
		var picture := await seen_page()
		var seen := picture.get_pixelv(Vector2i(at*Vector2(picture.get_size())))
		var square := roundi((seen.r8-16)/32.0)+8*roundi((seen.g8-24)/48.0)
		click(at.x,at.y)
		check(await until(func(): return web.state.title=="Square %d"%square,3000)>=0,"The square under the ray is pressed "+str([at,square,web.state.title]))
	var told: Dictionary = web.state.get("press",{})
	check(told.get("wide")==1440 and told.get("tall")==900 and told.get("fixed")==true,"The page has the size asked for "+str(told))

func run() -> void:
	check(http.listen(0,"127.0.0.1")==OK,"Loopback HTTP")
	port = http.get_local_port()
	web = Web.new()
	web.set_viewport(Vector2i(1440,900),5)
	web.action("resume")
	open("one")
	check(await titled("ONE",20000)>=0 and await drawing()>=0,"First page")

	# A script that runs for four seconds. The click made meanwhile is not lost.
	click(0.3,0.05)
	check(await titled("Busy")>=0,"Long script starts")
	await create_timer(2.5).timeout
	click(0.3,0.35)
	check(await titled("Clicks 1",9000)>=0,"Input waits for a busy page")
	check(await drawing()>=0,"Busy page draws again")

	# The same, but the page recovers while another tab is in front.
	var home: int = web.state.tab_id
	click(0.3,0.05)
	check(await titled("Busy")>=0,"Second long script starts")
	await create_timer(1.6).timeout
	web.enqueue({"action":"copy_selection"})
	web.enqueue({"action":"locate_video","request":1})
	web.enqueue({"action":"new"})
	var away := await until(func(): return web.state.get("tab_id")!=home,4000)
	check(away>=0,"Controls do not wait for a busy page %d"%away)
	await create_timer(4.5).timeout
	var spare: int = web.state.tab_id
	web.enqueue({"action":"select","tab":home})
	check(await until(func(): return web.state.get("tab_id")==home,4000)>=0,"Back to the first tab")
	click(0.3,0.35)
	check(await titled("Clicks 2",5000)>=0 and await drawing()>=0,"A page that recovered in the background works")
	web.enqueue({"action":"close_tab","tab":spare})
	check(await until(func(): return tabs().size()==1,4000)>=0,"Spare tab closed")

	# An endless loop. Other tabs open, show and close; reload recovers.
	click(0.3,0.2)
	check(await titled("Stuck")>=0,"Endless script starts")
	var stuck: int = web.state.tab_id
	await create_timer(1.5).timeout
	web.enqueue({"action":"new"})
	var opened := await until(func(): return web.state.get("tab_id")!=stuck and tabs().size()==2,8000)
	open("two")
	var shown := await titled("TWO")
	check(opened>=0 and shown>=0 and await drawing()>=0,"A new tab works beside a hung one")
	print("PCVR_FAULTS beside_hung tab_ms=",opened," title_ms=",shown)
	web.enqueue({"action":"select","tab":stuck})
	check(await until(func(): return web.state.get("tab_id")==stuck,6000)>=0,"Return to the hung tab")
	await create_timer(2.5).timeout
	web.enqueue({"action":"reload"})
	var back := await until(func(): return web.state.get("title")=="ONE" and not web.state.loading,12000)
	check(back>=0 and web.state.tab_id==stuck and await drawing()>=0,"Reload replaces the hung page")
	print("PCVR_FAULTS hung_reload_ms=",back)

	# Renderers die, including the hidden tab's.
	var before: int = web.state.navigation
	var killed := kill("renderer")
	var alive := await until(func(): return web.state.get("navigation",0)>before and web.state.get("title")=="ONE" and not web.state.loading,10000)
	check(killed>0 and alive>=0 and tabs().size()==2 and await drawing()>=0,"Dead renderer reloads its page")
	print("PCVR_FAULTS renderer killed=",killed," back_ms=",alive)
	var other: int = tabs().filter(func(t): return t.id!=stuck)[0].id
	web.enqueue({"action":"select","tab":other})
	check(await titled("TWO")>=0 and await drawing()>=0,"Hidden tab reloads when shown")
	killed = kill("renderer")
	check(killed>0 and await until(func(): return web.state.get("error")=="browser_crashed",8000)>=0,"Repeated crash stops the page")
	web.enqueue({"action":"reload"})
	check(await until(func(): return web.state.get("title")=="TWO" and str(web.state.get("error","")).is_empty(),8000)>=0 and await drawing()>=0,"Manual reload after repeated crashes")

	# The shared browser process dies. Both addresses return with their ids.
	before = web.state.navigation
	killed = kill("browser")
	alive = await until(func(): return web.state.get("navigation",0)>before and web.state.get("title")=="TWO" and web.state.tab_id==other and tabs().size()==2 and not web.state.loading,20000)
	check(killed>0 and alive>=0 and await drawing(12000)>=0,"Browser process restarts with its tabs")
	print("PCVR_FAULTS browser killed=",killed," back_ms=",alive," ",web.capture_stats)

	open("drag")
	check(await titled("Drag")>=0,"Drag page")
	await drag(0.3,0.1,0.5,0.1)
	check(await titled("Map ")>=0 and absi(int(str(web.state.title).get_slice(" ",1))-288)<=6 and int(str(web.state.title).get_slice(" ",2))>2,"Map follows the pointer "+str(web.state.title))
	await drag(0.115,0.275,0.6,0.275)
	await create_timer(0.5).timeout
	check(str(web.state.title).begins_with("Range ") and absi(int(str(web.state.title).trim_prefix("Range "))-60)<=4,"Slider follows the pointer "+str(web.state.title))
	await drag(0.7,0.42,0.3,0.42)
	await create_timer(0.5).timeout
	check(str(web.state.title).begins_with("Strip ") and int(str(web.state.title).trim_prefix("Strip "))>300,"Sideways drag scrolls a strip "+str(web.state.title))
	await drag(0.5,0.9,0.5,0.65)
	await create_timer(0.5).timeout
	check(str(web.state.title).begins_with("Down ") and int(str(web.state.title).trim_prefix("Down "))>120,"Vertical drag scrolls the page "+str(web.state.title))

	# A hand slips while the trigger closes. That is still a click where nothing could have scrolled.
	open("slip")
	check(await titled("Slip")>=0,"Slip page")
	await drag(0.2,0.2,0.21,0.24)
	check(await titled("One 1",3000)>=0,"A small slip still clicks "+str(web.state.title))
	await drag(0.2,0.1,0.2,0.35)
	await create_timer(0.5).timeout
	check(web.state.title=="One 1","A long drag does not "+str(web.state.title))
	await drag(0.395,0.2,0.43,0.2)
	await create_timer(0.5).timeout
	check(web.state.title=="One 1","Nor one that ends on another button "+str(web.state.title))
	await drag(0.7,0.5,0.3,0.5)
	await create_timer(0.5).timeout
	check(str(web.state.title).begins_with("Row ") and int(str(web.state.title).trim_prefix("Row "))>300,"A scrolling box named after a slider scrolls "+str(web.state.title))

	# Where the page scrolls, a small slip is still a click, and a longer pull scrolls.
	open("cards")
	check(await titled("Cards")>=0,"Card page")
	await drag(0.15,0.2,0.15,0.217)
	check(await titled("Card 1",3000)>=0,"A small slip clicks on a page that scrolls "+str(web.state.title))
	await drag(0.15,0.2,0.163,0.2)
	check(await titled("Card 2",3000)>=0,"Sideways too "+str(web.state.title))
	check(web.state.get("press",{}).get("end")=="click" and int(web.state.press.across)>7,"The log hears of it "+str(web.state.get("press")))
	await drag(0.15,0.38,0.15,0.18)
	check(await titled("Rolled ",3000)>=0 and int(str(web.state.title).trim_prefix("Rolled "))>100,"A longer pull scrolls "+str(web.state.title))
	check(await until(func(): return web.state.get("press",{}).get("end")=="scroll",2000)>=0,"And is no click "+str(web.state.get("press")))

	await squares()

	open("frames")
	check(await titled("Frames")>=0 and await until(func(): return not web.state.loading,4000)>=0,"Cross-site frame page")
	await create_timer(0.5).timeout
	click(0.3,0.1)
	check(await until(func(): return web.state.get("keyboard_visible",false),4000)>=0,"Keyboard opens for a cross-site text box")
	web.enqueue({"action":"custom","command":"insert","text":"字A","tab":web.state.tab_id,"navigation":web.state.navigation,"epoch":web.state.keyboard_epoch})
	check(await titled("Typed 字A",4000)>=0,"Text reaches the frame")
	click(0.3,0.65)
	check(await until(func(): return not web.state.get("keyboard_visible",true),4000)>=0,"Keyboard closes outside the text box")

	open("pushed")
	check(await until(func(): return web.state.get("downloads",[]).any(func(d): return str(d.name).begins_with("poster-pushed")),8000)>=0,"Unasked attachment noticed")
	await create_timer(1.0).timeout
	check(web.state.downloads.all(func(d): return not str(d.name).begins_with("poster-pushed") or d.state=="failed"),"Unasked attachment refused")
	if OS.get_environment("THRU3D_TEST_DOWNLOAD")=="1":
		await attachments()
	web.shutdown()
	check(web._closing.is_empty() and web.thread==null,"Threads joined")
	web = null
	http.stop()
	await process_frame
	print("PCVR_FAULTS checks=",checks," failures=",failures)
	quit(mini(1,failures))
