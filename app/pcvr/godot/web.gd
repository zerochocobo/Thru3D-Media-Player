extends "res://pcvr/services.gd"
## The same framed pipe as platform services, with a separate single-use browser.
## One window's pages. The first window also keeps the library and the route for the others (web_windows.gd).
var keeper: RefCounted
var base := 0 # tab numbers start above this
var slot := 0
var incognito := 0 # the private session this window is part of, or 0. Its cookies live in memory, for as long as a page of it.
var fresh := false # the first window of its session starts signed out, whatever is still about of the one before
var wait := Callable() # the browser starts once this no longer holds
var failures := 0
var active := false
var hidden := false
var paused := false
var previous_policy := ""
func suspend(value: bool) -> void:
	if not active or paused==value: return
	paused = value
	enqueue({"action":"pause" if paused else "resume"})

func focus(value: bool) -> void:
	if focused==value: return
	focused = value
	suspend(hidden or not focused)

const LOAD_REASON := {"HostNameNotResolved":"dns","Disconnected":"offline","Timeout":"timeout",
	"CannotConnect":"refused","ConnectionAborted":"interrupted","ConnectionReset":"interrupted",
	"ServerUnreachable":"offline","RedirectFailed":"redirect","ValidAuthenticationCredentialsRequired":"blocked",
	"ValidProxyAuthenticationRequired":"proxy","ErrorHttpInvalidServerResponse":"content"}
var _last_failure := ""

static func page_status(page: Dictionary) -> void:
	var issue := str(page.get("error",""))
	if issue.is_empty() or issue in ["page_load_failed","browser_crashed"]: return
	if issue=="RenderProcessExited":
		page.error = "browser_crashed"
		return
	page.error_reason = "certificate" if "Certificate" in issue else LOAD_REASON.get(issue,"")
	page.error = "page_load_failed"

func _fault(reason: String) -> void:
	preload("res://scripts/diagnostic_log.gd").record("pcvr_browser",{"ok":false,"error_code":1 if reason=="Browser timeout" else 2})
	var page := "about:blank" if incognito else str(state.get("url","about:blank"))
	close()
	push_warning("PCVR browser: "+reason)
	state = {"url":page,"title":"","active":false,"loading":false,"error":reason,"operation_error":reason}

var record_history := false:
	set(value):
		if value!=record_history and active and not incognito: close()
		record_history = value
var frame: ImageTexture
var _page: Image # what frame shows, or null while the picture has only been on the graphics card
var frame_number := 0
var capture_stats := {}
var _frame_probe: Callable
# The pipe and JPEG decoder have one owner. At most one pending frame and
# one in-flight decode. Control messages are ordered, including pause/resume.
class FrameLoop:
	var mutex := Mutex.new()
	var wake := Semaphore.new()
	var request := {}
	var reply: Variant
	var stopping := false
	var sleeping := false
	var upload: Object # mapped GL buffers, created and freed on the main thread
	var shared := false # pictures can also come without leaving the graphics card

	# Call with the mutex held. A reply that nobody will show must return its buffer.
	static func forget(page: Variant,buffers: Object) -> void:
		if buffers and page is Dictionary and int(page.get("slot",-1))>=0:
			buffers.page_drop(page.slot)
			page.slot = -1

var _stream: FrameLoop
var viewport := {"width":1440,"height":900,"units":5}
func set_viewport(logical: Vector2i, units: int) -> void:
	if viewport.width==logical.x and viewport.height==logical.y and viewport.units==units: return
	viewport = {"width":logical.x,"height":logical.y,"units":units}
	next = 0

var state := {}
var commands := []
var next := 0
var focused := true
var menu_ref: WeakRef
var _closing := []
var _library := preload("res://pcvr/services.gd").new()
var _snapshot := {}
var _policy := {}
var _operation := {}
var _last_page := ""
var _serial := 0
const STORE := "user://pcvr-web.dat"
var _file := preload("res://pcvr/protected_file.gd").new(STORE)

# Keep optional previews outside the bookmark/history budget, with the same
# per-user protection. URLs and plaintext images never appear in filenames.
var _thumb_file := preload("res://pcvr/protected_file.gd").new("user://pcvr-web-previews.dat")
var _thumbs := {}
var _captures := {}

func bookmark(crop: Variant = null) -> void:
	var desk: RefCounted = keeper if keeper else self
	var id: int = desk.edit({"action":"toggle_bookmark","url":state.get("url",""),"title":state.get("title","")})
	if id<=0 or not frame or state.get("loading",true) or not focused or hidden or paused or desk._captures.size()>=2: return
	var image := page_image()
	if not image or image.is_empty(): return
	if crop is Array:
		if crop.size()!=4: return
		for n in crop:
			if not (n is float or n is int) or not is_finite(n) or n<0 or n>1: return
		var rect := Rect2i(Vector2i(Vector2(crop[0],crop[1])*Vector2(image.get_size())),
			Vector2i(Vector2(crop[2],crop[3])*Vector2(image.get_size())))
		if not rect.has_area() or not Rect2i(Vector2i.ZERO,image.get_size()).encloses(rect): return
		image = image.get_region(rect)
	var scale := minf(1.0,400.0/maxi(image.get_width(),image.get_height()))
	image.resize(maxi(1,roundi(scale*image.get_width())),maxi(1,roundi(scale*image.get_height())),Image.INTERPOLATE_BILINEAR)
	var data := image.save_jpg_to_buffer(0.84)
	if data.is_empty() or data.size()>96000: return
	desk._requests[-1].preview = Crypto.new().generate_random_bytes(16).hex_encode()
	desk._captures[id] = Marshalls.raw_to_base64(data)

func _preview_state(request: Dictionary) -> void:
	if request.event=="init":
		var stored: Variant = JSON.parse_string(_thumb_file.load_text("{}"))
		_thumbs = stored if stored is Dictionary else {}
	if request.event in ["init","edit"]:
		var updated := {}
		var budget := 2800000
		for entry in _snapshot.get("bookmarks",[]):
			var token := str(entry.get("preview",""))
			if token.length()!=32: continue
			var data: Variant = _captures.get(request.id,"") if request.get("preview")==token else _thumbs.get(token,"")
			if data is String and not data.is_empty() and data.length()<=mini(128000,budget):
				updated[token] = data
				budget -= data.length()
		if request.event=="edit": _captures.erase(request.id)
		if updated!=_thumbs:
			if _thumb_file.write_text(JSON.stringify(updated)):
				_thumbs = updated
			else:
				_thumbs.clear()
				preload("res://scripts/diagnostic_log.gd").record("pcvr_bookmark_preview",{"ok":false})
	for entry in _snapshot.get("bookmarks",[]):
		if _thumbs.has(entry.get("preview","")): entry.preview_path = entry.preview

func bookmark_image(token: String) -> Image:
	var data: Variant = _thumbs.get(token)
	if not data is String or data.length()>128000 or token.length()!=32: return null
	var jpg := Image.new()
	if jpg.load_jpg_from_buffer(Marshalls.base64_to_raw(data))!=OK: return null
	return jpg

# The picture on show, or a part of it. Off the graphics card this waits for the card.
func page_image(area := Rect2i()) -> Image:
	if not frame: return null
	if not area.has_area(): area = Rect2i(Vector2i.ZERO,Vector2i(frame.get_size()))
	if _page: return _page.get_region(area)
	if not _stream or not _stream.shared: return null
	var pixels: PackedByteArray = _stream.upload.page_pixels(RenderingServer.texture_get_native_handle(frame.get_rid()),area)
	return Image.create_from_data(area.size.x,area.size.y,false,Image.FORMAT_RGBA8,pixels) if not pixels.is_empty() else null

func accepts_input() -> bool:
	var menu: Node = menu_ref.get_ref() if menu_ref else null
	return focused and active and menu and menu.web_browser.active() and not menu.system_text_input.active()

# One ordered stream. Never wait on the JVM from a UI/pointer callback.
var _requests := []
var _pending := {}
var _generation := 0
var sites := preload("res://pcvr/sites.gd").new()
var plain := false # an ordinary file in the page, without a site adapter
var _video_page := "" # the last address known to be one video's own page
var _asked_page := ""
var media := ""
var media_referer := ""
var _retry := 0

func _failed() -> void:
	failures += 1
	_captures.clear()
	_policy.clear()
	_library.close()
	_retry = Time.get_ticks_msec()+2000
	_requests.clear()
	_asked_page = ""
	_pending = {}
	if _operation.get("state")=="pending":
		_operation = {"id":_serial,"error":"storage_failed","state":"error"}
	if active: close()

func _store_tick() -> void:
	if _library.thread:
		if Time.get_ticks_msec()-_library.started>12000:
			_failed()
			return
		var result = _library.poll()
		if result==null: return
		var request := _pending
		_pending = {}
		if not result.has("snapshot") or (result.has("save") and not _save(result.save)):
			_failed()
			return
		_snapshot = result.snapshot
		_preview_state(request)
		match request.event:
			"init": _policy = {"server":result.server,"bypass":result.bypass,"offline":request.offline}
			"page":
				var asker: RefCounted = request.by.get_ref()
				if asker and result.get("video_page",false): asker._video_page = request.url
			"address":
				var asker: RefCounted = request.by.get_ref()
				if asker and asker.active and request.generation==asker._generation and not str(result.get("url","")).is_empty():
					asker.frame = null
					asker.enqueue({"action":"navigate","text":result.url})
			"edit":
				var error := str(result.get("error","storage_failed"))
				if request.id==_serial:
					_operation = {"id":_serial,"error":error,"state":"saved" if error.is_empty() else "error"}
	if _requests.is_empty(): return
	if _library.child.is_empty() or not OS.is_process_running(_library.child.pid):
		_policy.clear()
		_library.close()
	if _policy.is_empty():
		var saved := _file.load_text("")
		if saved.is_empty() and FileAccess.file_exists(STORE):
			_failed()
			return
		var offline := active_policy=="invalid"
		_pending = {"event":"init","policy":"" if offline else active_policy,"saved":saved,"offline":offline}
	else:
		_pending = _requests.pop_front()
		if _pending.event=="init":
			_pending = {}
			return
	var packet := _pending.merged({"op":"web"})
	packet.erase("by")
	if not _library.begin(packet): _failed()

## [row] goes to the one library, and its answer comes back to this window.
func _ask(row: Dictionary) -> void:
	(keeper if keeper else self)._requests.append(row.merged({"by":weakref(self)}))

func snapshot() -> String:
	if (_policy.is_empty() or _library.child.is_empty()) and _requests.is_empty() and Time.get_ticks_msec()>=_retry:
		_requests.append({"event":"init"})
	return JSON.stringify(_snapshot.merged({"operation":_operation}))

func _save(payload: String) -> bool:
	return _file.write_text(payload)

# Only an explicit privacy wipe and application shutdown require confirmation.
func _flush() -> bool:
	var deadline := Time.get_ticks_msec()+4500
	while _library.thread or not _requests.is_empty():
		_store_tick()
		if Time.get_ticks_msec()>deadline:
			_failed()
			return false
		if _library.thread: OS.delay_msec(2)
	return true

## The addresses of the history without what follows the host, the latest first.
func visited() -> Array:
	var found := []
	for row in _snapshot.get("history",[]):
		var origin := "/".join(str(row.get("url","")).split("/").slice(0,3))
		if not origin in found: found.append(origin)
		if found.size()==200: break
	return found

func clear_history() -> bool:
	if _policy.is_empty() and not FileAccess.file_exists(STORE) and _requests.is_empty() and not _library.thread: return true
	return edit({"action":"clear_history"})>0 and _flush() and _operation.state=="saved"

func edit(request: Dictionary) -> int:
	if _requests.size()>=64: return -1
	_serial += 1
	_requests.append({"event":"edit","id":_serial,"request":request})
	_operation = {"id":_serial,"state":"pending"}
	return _serial

func _exchange_frame(pipe: FileAccess,packet: Dictionary, decoder: Object = null) -> Dictionary:
	var reply := super._exchange(pipe,packet)
	var count := int(reply.get("bytes",0))
	if count<0 or count>4000000: return {}
	if count:
		var pixels := pipe.get_buffer(count)
		if pixels.size()!=count: return {}
		var start := Time.get_ticks_usec()
		# Decode the WebView's own JPEG on the pipe worker. WIC converts
		# directly to the same RGBA layout as the window capture path.
		var raw: Dictionary = decoder.decode_photo(pixels) if decoder else {}
		if not raw.is_empty() and raw.width==reply.pixel_width and raw.height==reply.pixel_height:
			reply.image = Image.create_from_data(raw.width,raw.height,false,Image.FORMAT_RGBA8,raw.pixels)
		else:
			var decoded := Image.new()
			if decoded.load_jpg_from_buffer(pixels)==OK: reply.image = decoded
		reply.decode_us = Time.get_ticks_usec()-start
	return reply

# Use only the verified, off-screen WebView2 host from this pipe. Start with
# a committed JPEG on every navigation. Recreate the frame pool on tab/size
# changes, stop when hidden and fall back if Windows stops producing pixels.
# DWM can block in StartCapture, Map and Close for seconds. Keep the
# WinRT apartment and every capture on one thread, separate from WebView
# control, JPEG fallback and its watchdog. One job at a time: a second
# poll would replace the pixels of the first with an empty result.
class WindowReader:
	const STALL := 1200
	var driver: Object
	var thread: Thread
	var mutex := Mutex.new()
	var wake := Semaphore.new()
	var request := {}
	var answer := {}
	var held := {}
	var began := 0
	var busy := false
	var generation := 0
	var stopping := false
	var active := false
	var pages: Object # takes pictures on the graphics card, once a page has been verified by its pixels
	var sharing := false # not part of the job: a picture already taken as pixels is still the newest

	func _run() -> void:
		if not driver: driver = ClassDB.instantiate("PcvrStorage")
		var told := false
		if pages: driver.browser_share(pages,false)
		while true:
			wake.wait()
			mutex.lock()
			if stopping:
				mutex.unlock()
				break
			var job := request
			request = {}
			busy = true
			mutex.unlock()
			# Wait here for the next compositor frame, not one pipe round trip
			# per poll. Any newer request ends the wait.
			while true:
				mutex.lock()
				began = maxi(1,Time.get_ticks_msec())
				var share := sharing
				mutex.unlock()
				if pages and share!=told:
					told = share
					driver.browser_share(pages,told)
				var pixels: PackedByteArray = driver.browser_pixels(job.window,job.pid,job.w,job.h,job.tag)
				mutex.lock()
				began = 0
				var current: bool = job.generation==generation and job.window!=0 and request.is_empty() and not stopping
				if current and not pixels.is_empty(): answer = {"job":job,"pixels":pixels}
				if not current or not pixels.is_empty():
					busy = false
					mutex.unlock()
					break
				mutex.unlock()
				OS.delay_msec(3)
		driver.browser_pixels(0,-1,0,0,0)

	func _post(job: Dictionary) -> void:
		var notify := request.is_empty()
		request = job
		if notify: wake.post()

	func pull(hwnd: int,pid: int,w: int,h: int,tag: int,tab: int,nav: int,shared := false) -> PackedByteArray:
		if not thread:
			thread = Thread.new()
			if thread.start(_run)!=OK:
				thread = null
				return PackedByteArray()
		mutex.lock()
		var result := answer
		answer = {}
		var job := {"window":hwnd,"pid":pid,"w":w,"h":h,"tag":tag,"tab":tab,"nav":nav,"generation":generation}
		sharing = shared
		active = true
		if request.is_empty() and (not busy or job!=held): _post(job)
		held = job
		mutex.unlock()
		return result.pixels if result.get("job")==job else PackedByteArray()

	# DWM has not returned yet. The page keeps moving through JPEG previews.
	func stalled() -> bool:
		mutex.lock()
		var late := began>0 and Time.get_ticks_msec()-began>STALL
		mutex.unlock()
		return late

	# A browser put away for a film also gives back its graphics memory.
	func reset(away := false) -> void:
		mutex.lock()
		if active or (away and thread):
			active = false
			generation += 1
			answer = {}
			_post({"window":0,"pid":-1 if away else 0,"w":0,"h":0,"tag":0,"generation":generation})
		mutex.unlock()

	func stop() -> void:
		if not thread: return
		mutex.lock()
		stopping = true
		wake.post()
		mutex.unlock()
		# Never abandon it: the engine crashes on exit with a live script thread.
		thread.wait_to_finish()
		thread = null

class Capture:
	var driver: WindowReader
	var child_pid: int
	var epoch := -1
	var disabled := -1
	var retry_at := 0
	var retried := -1
	var last := 0
	var reference: Image
	var count := 0
	var pending := {}
	var reason := "init"
	var seen := PackedColorArray() # the last preview of this surface
	var seen_tag := -1
	var moved := 0 # when two previews in a row last had little in common

	func _init(pid: int,pages: Object = null) -> void:
		child_pid = pid
		if OS.get_environment("THRU3D_PCVR_WEB_CAPTURE")!="jpeg" and ClassDB.class_exists("PcvrStorage"):
			if ClassDB.class_has_method("PcvrStorage","browser_pixels"):
				driver = WindowReader.new()
				driver.pages = pages

	func stop() -> void:
		if driver: driver.stop()

	func reset(away := false) -> void:
		if driver: driver.reset(away)
		epoch = -1
		reference = null
		pending = {}

	static func dots(image: Image) -> PackedColorArray:
		var found := PackedColorArray()
		for y in range(1,9):
			for x in range(1,9): found.append(image.get_pixel(x*image.get_width()/9,y*image.get_height()/9))
		return found

	static func apart(a: PackedColorArray,b: PackedColorArray) -> int:
		var found := 0
		for i in mini(a.size(),b.size()):
			if absf(a[i].r-b[i].r)+absf(a[i].g-b[i].g)+absf(a[i].b-b[i].b)>0.5: found+=1
		return found

	# A page being scrolled, or playing a film, looks different in every preview, and so in the window too.
	func watch(tag: int,preview: Image) -> void:
		var now_seen := dots(preview)
		if tag!=seen_tag: moved = 0
		elif apart(seen,now_seen)>16: moved = Time.get_ticks_msec()
		seen = now_seen
		seen_tag = tag

	# Tells the browser which surface no longer needs JPEG previews.
	func covers() -> int:
		return epoch if reference==null and not (driver and driver.stalled()) else -1

	func confirm(reply: Dictionary) -> void:
		if pending.is_empty(): return
		var snapshot := pending
		pending = {}
		if not reply.get("success",false) or not reply.has("state"): return
		if snapshot.hwnd!=reply.window or snapshot.epoch!=reply.surface or reply.state.loading: return
		if snapshot.tab!=reply.state.tab_id or snapshot.nav!=reply.state.navigation: return
		if snapshot.size!=Vector2i(reply.pixel_width,reply.pixel_height): return
		reply.image = snapshot.image
		reply.ticket = snapshot.ticket
		reply.page_size = snapshot.size
		reply.decode_us = 0
		count+=1

	func accept(reply: Dictionary) -> void:
		if not driver: return
		var tag := int(reply.get("surface",-1))
		if reply.get("image"): watch(tag,reply.image)
		# The HWND can change independently after the response is sent.
		# Only publish the previous pull if the host still owns this page.
		confirm(reply)
		var hwnd := int(reply.get("window",0))
		if epoch!=tag or not hwnd: reset()
		if not hwnd or tag<0:
			reason = "unavailable"
			return
		if disabled==tag:
			if retry_at==0 or Time.get_ticks_msec()<retry_at: return
			retried = tag
			disabled = -1
			retry_at = 0
		var w := int(reply.pixel_width)
		var h := int(reply.pixel_height)
		if epoch<0:
			if not reply.has("image") or reply.image.get_size()!=Vector2i(w,h): return
			reference = reply.image
			last = Time.get_ticks_msec()
			epoch = tag
		elif reference and reply.has("image") and reply.image.get_size()==Vector2i(w,h):
			reference = reply.image
		var pixels := driver.pull(hwnd,child_pid,w,h,tag,reply.state.tab_id,reply.state.navigation,driver.pages!=null and reference==null)
		var now := Time.get_ticks_msec()
		# A cold DWM session may take seconds to start. JPEG keeps
		# flowing until the first verified frame. A verified static page
		# produces no WGC frames. Keep its session alive until it changes.
		if pixels.is_empty() and driver.stalled():
			last = now
			return
		if pixels.is_empty() and (not reference or now-last<4000): return
		var ticket := pixels.decode_s64(2) if pixels.size()==10 else 0
		if ticket==0 and pixels.size()!=w*h*4:
			reason = "timeout" if pixels.is_empty() else "unsupported-"+str(pixels[0])
			if pixels.size()==9: reason += "-%dx%d"%[pixels.decode_s32(1),pixels.decode_s32(5)]
			disabled = tag
			# A busy desktop refuses a window (4) for a while, at no cost. Only 3, no such capture in this Windows, is for good.
			var refused := pixels[0] if pixels.size()==1 else 0
			retry_at = 0 if refused==3 else now+(5000 if tag==retried and refused!=4 else 1500)
			reset()
			return
		var image := Image.create_from_data(w,h,false,Image.FORMAT_RGBA8,pixels) if ticket==0 else null
		if reference:
			# Some compositors supply a solid black/white placeholder for an
			# occluded window. Do not replace a valid WebView frame with it.
			var taken := dots(image)
			if apart(dots(reference),taken)>42:
				if now-last<=650: return
				# The preview of a moving page is up to seconds old and proves nothing against a real picture.
				if moved==0 or now-moved>5000 or taken.count(taken[0])==taken.size():
					reason = "mismatch"
					disabled = tag
					retry_at = now+(5000 if tag==retried else 1500)
					reset()
					return
			reference = null
		last = now
		pending = {"image":image,"ticket":ticket,"size":Vector2i(w,h),"hwnd":hwnd,"epoch":tag,"tab":reply.state.tab_id,"nav":reply.state.navigation}
		reason = "window"

func _receive_frames(pipe: FileAccess, stream: FrameLoop,pid: int) -> void:
	var capture := Capture.new(pid,stream.upload if stream.shared else null)
	var decoder: Object = ClassDB.instantiate("PcvrStorage") if ClassDB.class_exists("PcvrStorage") else null
	var packet := {}
	var idle := false
	while true:
		stream.mutex.lock()
		if stream.stopping:
			stream.mutex.unlock()
			capture.stop()
			return
		if not stream.request.is_empty():
			packet = stream.request
			stream.request = {}
			idle = packet.get("sleep",false)
			packet.erase("sleep")
		elif idle or packet.is_empty():
			stream.sleeping = true
			stream.mutex.unlock()
			stream.wake.wait()
			continue
		stream.mutex.unlock()
		var begin_us := Time.get_ticks_usec()
		# Keep streaming until a real, matching window frame has arrived.
		packet.capture = capture.covers()
		var reply := _exchange_frame(pipe,packet,decoder)
		if idle: capture.reset(true)
		else: capture.accept(reply)
		reply.window_frames = capture.count
		reply.capture_reason = capture.reason
		reply.capture_epoch = capture.epoch
		packet.commands = []
		var done: bool = not reply.has("state") or not reply.get("success",false)
		var pixels := reply.has("image")
		reply.exchange_us = Time.get_ticks_usec()-begin_us
		if pixels and stream.upload and reply.image and reply.image.get_format()==Image.FORMAT_RGBA8:
			reply.slot = stream.upload.page_stage(reply.image.get_data(),reply.image.get_width(),reply.image.get_height())
		stream.mutex.lock()
		var prior: Variant = stream.reply
		if prior is Dictionary and prior.has("sites") and reply.has("sites"): reply.sites = prior.sites+reply.sites
		if prior is Dictionary and prior.get("session") and reply.has("sites") and not reply.get("session"): reply.session = prior.session
		# Only carry a pending frame through an empty poll of the same page.
		if not done and not idle and not pixels and prior is Dictionary and prior.has("image") \
				and reply.surface==prior.surface and reply.state.tab_id==prior.state.tab_id and reply.state.navigation==prior.state.navigation \
				and reply.state.viewport_width==prior.state.viewport_width and reply.state.viewport_height==prior.state.viewport_height:
			reply.image = prior.image
			reply.decode_us = prior.decode_us
			reply.slot = prior.get("slot",-1)
			reply.ticket = prior.get("ticket",0)
			reply.page_size = prior.get("page_size",Vector2i.ZERO)
		else: FrameLoop.forget(prior,stream.upload)
		stream.reply = reply
		stream.mutex.unlock()
		if done:
			capture.stop()
			return
		if not pixels and not idle: OS.delay_msec(20 if reply.state.url=="about:blank" else 4)
		elif not idle and capture.epoch>=0: OS.delay_msec(1)

func _request_frames() -> bool:
	if not thread:
		if not _open(): return false
		_stream = FrameLoop.new()
		if OS.get_environment("THRU3D_PCVR_WEB_UPLOAD")!="direct" and ClassDB.class_has_method("PcvrStorage","page_prepare"):
			_stream.upload = ClassDB.instantiate("PcvrStorage")
			_stream.shared = OS.get_environment("THRU3D_PCVR_WEB_UPLOAD")!="mapped" and _stream.upload.has_method("page_join") and _stream.upload.page_join()
		thread = Thread.new()
		started = Time.get_ticks_msec()
		if thread.start(_receive_frames.bind(child.stdio,_stream,child.pid))!=OK:
			thread = null
			_stream = null
			return false
	var packet := {"commands":commands,"viewport":viewport,"private":not record_history,"sleep":paused,"first":base,"slot":slot,"incognito":incognito>0,"fresh":fresh}.merged(keeper._policy if keeper else _policy)
	commands = []
	_stream.mutex.lock()
	if not _stream.request.is_empty():
		packet.commands = _stream.request.commands + packet.commands
		if packet.commands.size()>192:
			_stream.mutex.unlock()
			return false
	_stream.request = packet
	if _stream.sleeping:
		_stream.sleeping = false
		_stream.wake.post()
	_stream.mutex.unlock()
	return true

func _retire() -> void:
	for job in _closing.duplicate():
		if not job.stream.stopping:
			if job.keep.is_valid() and job.keep.call() and job.thread.is_alive() and Time.get_ticks_msec()-job.at<20000: continue
			_end(job)
		if job.thread.is_alive():
			if Time.get_ticks_msec()-job.at<6000: continue
			if OS.is_process_running(job.child.pid): preload("res://pcvr/children.gd").end(job.child.pid)
			continue
		job.thread.wait_to_finish()
		job.child.clear()
		_closing.erase(job)

static func _end(job: Dictionary) -> void:
	job.at = Time.get_ticks_msec()
	job.stream.mutex.lock()
	job.stream.stopping = true
	job.stream.wake.post()
	job.stream.mutex.unlock()

## A browser of another private session is still on its way out.
func parting(session: int) -> bool: return _closing.any(func(job): return job.session not in [0,session])

func shutdown() -> void:
	close()
	if not keeper: _flush()
	_library.close()
	sites.shutdown()
	while not _closing.is_empty():
		_retire()
		if not _closing.is_empty(): OS.delay_msec(10)


func _open() -> bool:
	if not child.is_empty(): return true
	var exe := program().get_base_dir().path_join("Thru3D-Login.exe")
	if not FileAccess.file_exists(exe): return false
	child = preload("res://pcvr/children.gd").start(exe,["--vr-page"])
	return not child.is_empty()

## The window is gone at once. While [keep] holds, its browser stays behind, silent.
func close(keep := Callable()) -> void:
	if thread and keep.is_valid():
		commands = [{"action":"pause"}]
		paused = true
		_request_frames()
	hidden = false
	paused = false
	active = false
	_generation += 1
	var desk: RefCounted = keeper if keeper else self
	desk._requests = desk._requests.filter(func(r): return r.event!="address" or r.by.get_ref()!=self)
	frame = null
	commands.clear()
	state.clear()
	media = ""
	media_referer = ""
	plain = false
	sites.reset()
	_last_page = ""
	if thread:
		# Keep the mapped buffers until the reader thread has been joined.
		_closing.append({"thread":thread,"child":child,"stream":_stream,"at":Time.get_ticks_msec(),"session":incognito,"keep":keep})
		if not keep.is_valid(): _end(_closing[-1])
		_stream = null
		thread = null
	child = {}
	incognito = 0
	fresh = false
	wait = Callable()

func action(op: String, text := "") -> void:
	if op in ["pause","hibernate"]:
		hidden = true
		suspend(true)
		return
	if op in ["close_window","close_all"]:
		close()
		return
	if op in ["resume","navigate"]:
		var desk: RefCounted = keeper if keeper else self
		if not focused or active_policy=="invalid" or text.length()>8192 or desk._requests.size()>=64: return
		if not keeper and previous_policy!=active_policy and active:
			close()
			_policy.clear()
			_library.close()
		if not keeper: previous_policy = active_policy
		hidden = false
		suspend(false)
		desk.snapshot()
		active = true
		if state.is_empty(): state = {"active":true,"loading":true,"url":"about:blank","tab_id":base+1,"max_windows":1,"private":incognito>0}
	if not active or text.length()>8192: return
	if op=="navigate":
		_generation += 1
		if text!="about:blank":
			_ask({"event":"address","url":text,"generation":_generation})
			return
		frame = null
	enqueue({"action":op,"text":text})

func enqueue(packet: Dictionary) -> void:
	if not active: return
	if packet.get("command")=="move" and not commands.is_empty() and commands[-1].get("command")=="move":
		commands.pop_back()
	if packet.get("action")=="pointer" and state.has("navigation"):
		packet = packet.merged({"tab":state.tab_id,"navigation":state.navigation})
	if commands.size()>=96:
		# Pointer travel is the only thing a busy page may miss.
		var spare := commands.find_custom(func(c): return c.get("command")=="move")
		if spare<0: spare = commands.find_custom(func(c): return not str(c.get("action","")).begins_with("site_"))
		commands.remove_at(maxi(0,spare))
	commands.append(packet)
	if packet.get("command")!="move": next = 0

func _accept_page(value: Dictionary) -> void:
	# A navigation acknowledgement may arrive before the compositor has pixels.
	# Never draw the previous account or tab underneath the new address.
	if state.get("tab_id")!=value.get("tab_id") or state.get("navigation")!=value.get("navigation"):
		frame = null
	var press: Dictionary = value.get("press",{})
	if int(press.get("serial",0))!=_press:
		_press = int(press.get("serial",0))
		if _press: preload("res://scripts/diagnostic_log.gd").record("pcvr_web_press",press)
	state = value

var _press := 0

func _show(image: Image,slot: int) -> bool:
	var buffers: Object = _stream.upload if _stream else null
	var size := image.get_size()
	_page = image
	if not frame or frame.get_size()!=Vector2(size) or frame.get_format()!=image.get_format():
		if buffers and slot>=0: buffers.page_drop(slot)
		frame = ImageTexture.create_from_image(image)
		if buffers and image.get_format()==Image.FORMAT_RGBA8: buffers.page_prepare(size.x,size.y)
		return false
	if buffers and buffers.page_present(RenderingServer.texture_get_native_handle(frame.get_rid()),slot,size.x,size.y): return true
	frame.update(image)
	return false

# The picture is in a texture both sides know. One copy on the graphics card puts it on the page.
func _show_shared(ticket: int,size: Vector2i) -> bool:
	var shown := frame
	if not shown or Vector2i(shown.get_size())!=size or shown.get_format()!=Image.FORMAT_RGBA8:
		shown = ImageTexture.create_from_image(Image.create_empty(size.x,size.y,false,Image.FORMAT_RGBA8))
	if not _stream or not _stream.upload.page_show(RenderingServer.texture_get_native_handle(shown.get_rid()),ticket,size.x,size.y): return false
	frame = shown
	_page = null
	return true

func pump() -> void:
	_retire()
	if not keeper: _store_tick()
	sites.pump(state,active and not paused and focused,enqueue)
	var desk: RefCounted = keeper if keeper else self
	if not active or desk._policy.is_empty() or desk._policy.offline: return
	if not thread and wait.is_valid() and wait.call(): return
	var now := Time.get_ticks_msec()
	if thread:
		if _stream.shared: _stream.upload.page_collect()
		_stream.mutex.lock()
		var reply: Variant = _stream.reply
		_stream.reply = null
		var sleeping := _stream.sleeping
		_stream.mutex.unlock()
		if sleeping or reply!=null: started = now
		if now-started>18000:
			_fault("Browser timeout")
			return
		if reply==null:
			if not commands.is_empty() or next==0:
				next = 1
				if not _request_frames(): _fault("Browser unavailable")
			return
		if not reply.has("state"):
			_fault(str(reply.get("failure","WebView2 Runtime unavailable")))
			return
		sites.report(reply.get("sites",[]))
		if reply.get("session"): sites.session(reply.session)
		plain = bool(reply.state.get("pc_media",false))
		if sites.live(reply.state):
			reply.state.merge(sites.state,true)
			reply.state.erase("pc_media")
			reply.state.private = incognito>0
		reply.state.native_supported = not _video_page.is_empty() and reply.state.get("url")==_video_page
		_accept_page(reply.state)
		var issue := str(state.get("error",""))
		if issue!=_last_failure:
			_last_failure = issue
			if not issue.is_empty(): preload("res://scripts/diagnostic_log.gd").record("pcvr_navigation",{"ok":false,"error_code":LOAD_REASON.keys().find(issue)})
		page_status(state)
		media = str(reply.get("media",""))
		media_referer = str(reply.get("referer",""))
		# An extension's own page is no place on the web: neither asked about nor remembered.
		var extension := not str(state.get("extension_page","")).is_empty()
		if not extension and state.get("url","") not in ["",_asked_page,"about:blank"] and desk._requests.size()<64:
			_asked_page = state.url
			_ask({"event":"page","url":state.url})
		if not extension and not state.get("loading",true) and state.get("error","")=="" and state.url!=_last_page:
			_last_page = state.url
			if _last_page!="about:blank" and not incognito and desk._requests.size()<64:
				_ask({"event":"visit","url":state.url,"title":state.title,"record":record_history})
		if state.get("url","")=="about:blank":
			frame = null
		elif reply.has("image") and not paused and focused:
			capture_stats = {"arrived":reply.arrived,"delivered":reply.delivered,"previews":reply.previews,
				"decode_us":reply.decode_us,"exchange_us":reply.exchange_us,"window":reply.window_frames,"surface":reply.capture_epoch,"reason":reply.capture_reason,"size":reply.get("client",[])}
			var image: Image = reply.image
			var before_upload := Time.get_ticks_usec()
			capture_stats.shared = image==null
			capture_stats.mapped = _show(image,int(reply.get("slot",-1))) if image else _show_shared(int(reply.get("ticket",0)),reply.page_size)
			if image or capture_stats.mapped: frame_number += 1 # else a newer one is about to come
			reply.slot = -1
			capture_stats.upload_us = Time.get_ticks_usec()-before_upload
			if OS.has_feature("editor") and _frame_probe.is_valid(): _frame_probe.call()
		if _stream: FrameLoop.forget(reply,_stream.upload)
	if thread and commands.is_empty() and next!=0: return
	next = 1
	if not _request_frames(): _fault("Browser unavailable")
