extends SceneTree

const Frames := preload("res://scripts/toolbox/tool_frames.gd")
const Session := preload("res://scripts/toolbox/tool_session.gd")
const Identity := Transform3D.IDENTITY

var checks := 0
var failures := 0
var result := {}

func check(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error(message)

class Device:
	var starts := 0
	var stops := 0
	var phase := "idle"
	var packet := PackedByteArray()
	var saved := PackedByteArray()
	var stereo := false
	var estimated := false
	var finder := {}
	var clears := 0
	var missing := 24
	var finishes := []
	var eye_height := 1536
	var sphere_cfg := {}
	var planes := []
	var saved_size := Vector2i.ZERO
	func toolbox_camera_start(pair: bool) -> void:
		starts += 1
		stereo = pair
		phase = "permission"
	func toolbox_camera_stop() -> void:
		phase = "idle"
		stops += 1
	func toolbox_camera_status() -> String:
		return JSON.stringify({"state":phase,"finder":finder,"baseline_estimated":estimated,"path":"content://test/photo","name":"sample.jpg","directory":"Pictures/Thru3D","layout":2 if saved_size.x == saved_size.y and stereo else (1 if stereo else 0)})
	func toolbox_camera_take() -> PackedByteArray:
		return packet
	func toolbox_resample(data: PackedByteArray, _cfg: String) -> PackedByteArray:
		return data
	func toolbox_sphere(data: PackedByteArray, cfg: String) -> PackedByteArray:
		var grid := PackedByteArray()
		if cfg == "clear":
			clears += 1
			return grid
		if cfg in ["finish_caps","finish"]:
			finishes.append(cfg)
			var eye_bytes := 2*eye_height*eye_height*3
			grid.resize(eye_bytes*(2 if stereo else 1))
			grid[0] = 43
			if stereo: grid[eye_bytes] = 117
			return grid
		sphere_cfg = JSON.parse_string(cfg)
		planes = [data.size(),data[0],data[-1]]
		grid.resize(48*24)
		if missing >= 0: grid[missing] = 1
		return grid
	func toolbox_camera_save(data: PackedByteArray, w: int, h: int, _pano: bool) -> void:
		saved = data
		saved_size = Vector2i(w,h)
		phase = "saved"

class DirectPhotoDevice extends Device:
	var panoramas := 0
	func toolbox_camera_start_panorama(pair: bool) -> void:
		panoramas += 1
		toolbox_camera_start(pair)
	var shutters := 0
	var transfers := 0
	var photos := 0
	func toolbox_camera_start_photo() -> void:
		photos += 1
		toolbox_camera_start(true)
	func toolbox_camera_status() -> String:
		var status: Dictionary = JSON.parse_string(super.toolbox_camera_status())
		status.direct_photo = true
		return JSON.stringify(status)
	func toolbox_camera_take() -> PackedByteArray:
		transfers += 1
		return PackedByteArray()
	func toolbox_camera_save_photo() -> bool:
		shutters += 1
		if shutters == 1: return false
		phase = "saving"
		saved_size = Vector2i(3840,1920)
		return true

func _direct_photo_test() -> void:
	var device := DirectPhotoDevice.new()
	var capture := preload("res://scripts/toolbox/tool_capture.gd").new()
	capture.begin(device,"stereo")
	device.phase = "ready"
	capture.tick(Identity)
	check(device.photos == 1 and device.shutters == 0 and capture.state == "ready","no automatic exposure on camera open")
	capture.start(Identity)
	capture.tick(Identity)
	check(capture.state == "capture" and device.shutters == 1,"wait for a valid synchronized photo")
	capture._next = 0
	capture.tick(Identity)
	capture.tick(Identity)
	check(capture.state == "saving" and device.shutters == 2 and device.transfers == 0,"direct save hands off once without RGB transfer")
	device.phase = "saved"
	capture.tick(Identity)
	check(capture.state == "saved" and capture.saved.layout == 1,"direct save keeps full SBS layout")
	capture.close()
	capture.begin(device,"panorama",true)
	check(device.photos == 1 and device.panoramas == 1 and device.stereo,"high resolution stereo panorama retains the packet path")
	device.eye_height = 1728
	var pair := Frames.finish_sphere(device,true,true)
	check(pair.w == 3456 and pair.h == 3456 and pair.rgb[3456*1728*3] == 117,"Quest panorama keeps both complete top/bottom eyes")
	capture.close()
	capture.begin(device,"panorama")
	check(device.photos == 1 and device.panoramas == 2 and not device.stereo,"2D panorama selects high resolution without a second eye")
	capture.close()
	capture.begin(device,"scan")
	check(device.photos == 1 and device.panoramas == 2 and device.stereo,"depth scanner retains the standard stream")
	capture.close()

class DetailDevice:
	var requests: Array[int] = []
	func toolbox_resample(source: PackedByteArray, cfg: String) -> PackedByteArray:
		var config: Dictionary = JSON.parse_string(cfg)
		requests.append(config.width)
		var pixels := PackedByteArray()
		pixels.resize(int(config.width)*int(config.height)*3)
		pixels.fill(source[0])
		return pixels

class DetailScanner:
	var source: Image
	func add(frame: Dictionary) -> int:
		if frame.has("detail_eye"): source = frame.detail_eye.call()
		return 0

func _detail_test() -> void:
	var device := DetailDevice.new()
	var scanner := DetailScanner.new()
	var raw := PackedByteArray()
	raw.resize(1024*1024*6)
	raw[0] = 91
	raw[1024*1024*3] = 29
	var lens := {"w":1024,"h":1024,"fx":718.0,"fy":718.0,"cx":511.5,"cy":511.5}
	var packet := {"w":1024,"h":1024,"start":0,"bytes":raw,"lenses":[
		{"lens":lens,"pose":Identity},{"lens":lens,"pose":Transform3D(Basis.IDENTITY,Vector3.RIGHT*.063)}]}
	Frames.process(device,packet,Identity,Basis.IDENTITY,scanner,false,false)
	check(device.requests==[512,512,1024],"keep live depth at 512 and use a native detail eye")
	check(scanner.source!=null and scanner.source.get_size()==Vector2i(1024,1024) and scanner.source.get_data()[0]==91,"detail always comes from the left eye")
	var photos := preload("res://scripts/toolbox/tool_scan_photos.gd").new()
	var low := Image.create(512,512,false,Image.FORMAT_RGB8)
	var depth := PackedFloat32Array()
	depth.resize(36)
	depth.fill(.6)
	var indices := PackedInt32Array([7,8,9,13,15,19,20,21])
	var grid := Rect2i(12,20,6,6)
	var fetch := func(): return scanner.source
	photos.remember(Identity,Vector3.FORWARD,Vector2(180,-180),Vector2(128,128),grid,low,indices,depth,depth,fetch)
	var view = photos.views[0]
	check(view.pitch==8 and view.size==Vector2i(5,5) and view.centre==Vector2(58,54),"crop shifts lens by exact cell count")
	check(view.rgb.get_pixel(16,16).r==0 and view.rgb.get_pixel(8,8).r>0,"missing cells stay unobserved")
	photos.remember(Transform3D(Basis.IDENTITY,Vector3(.6,0,0)),Vector3.FORWARD,Vector2(180,-180),Vector2(128,128),grid,low,indices,depth,depth)
	var bytes := photos.pack(Basis.IDENTITY)
	check(bytes.decode_u32(0)==0x32565354 and bytes.decode_u32(16)==8 and bytes.size()==8+160+25*196+36*52,"mixed detail and ordinary observations")
	var scan := preload("res://scripts/toolbox/tool_scan.gd")
	var model := {}
	var points := PackedFloat32Array()
	for i in 24:
		points.append_array(PackedFloat32Array([i*.001,0,0,0,.0001,0,0,.0001,0,.0001,1,0,.4,.5,.6,0]))
	var cut := AABB(Vector3(-.001,-.1,-.1),Vector3(.0215,.2,.2))
	check(scan._install_fit(model,points.to_byte_array(),cut) and model.points.size()==21,"split points obey the crop")
	points[12] = NAN
	check(not scan._install_fit(model,points.to_byte_array()) and model.points.size()==21,"invalid refinement leaves previous output intact")

func _packet(pair: bool = true, scan: bool = false) -> PackedByteArray:
	var cfg := {"stereo":pair,"w":256,"h":192,"fx":128,"fy":128,"cx":127.5,"cy":95.5,
		"q":[0,0,0,1],"t":[-.03,0,0],"right_fx":132,"right_fy":130,"right_cx":125.5,"right_cy":94,
		"right_q":[0,.05,0,.99875],"right_t":[.03,.001,0],"age_ms":0}
	var meta := JSON.stringify(cfg).to_utf8_buffer()
	var data := PackedByteArray()
	data.resize(4)
	data.encode_u32(0,meta.size())
	data.append_array(meta)
	for side in (2 if pair else 1):
		var image := Image.create(256,192,false,Image.FORMAT_RGB8)
		if scan:
			for y in 192:
				for x in 256:
					var v := float(hash(Vector2i(x+side*12,y))&255)/255
					image.set_pixel(x,y,Color(v,v,v))
		else: image.fill(Color.RED if side == 0 else Color.BLUE)
		data.append_array(image.get_data())
	return data

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var fake := Device.new()
	fake.packet = _packet()
	_direct_photo_test()
	_detail_test()
	var frame := Frames.unpack(fake.packet)
	var rect := Frames.rectification(frame,128)
	check(rect.w == 128 and rect.h == 96 and rect.fx > 66,"common crop corrects both eyes")
	check(rect.pose.basis.x.y > .01 and rect.pose.basis.determinant() > .999,"rectification follows baseline")
	check(rect.configs[0].r != rect.configs[1].r,"toed-out camera rotation")
	check(Frames.unpack(fake.packet.slice(0,-1)).is_empty(),"truncated RGB")
	check(Frames.rectification(Frames.unpack(_packet(false)),512).is_empty(),"mono cannot substitute for stereo")
	check(Frames.process(fake,Frames.unpack(_packet(false)),Identity,Basis.IDENTITY,null,false,true,true).is_empty(),"3D panorama must have both eyes")
	var side_view := Transform3D(Basis(Vector3.UP,-PI*.5),Vector3.ZERO)
	var moving := Transform3D(side_view.basis,Vector3(.25,.08,-.2))
	var centre := Basis(Vector3.UP,.37)
	Frames.process(fake,frame,moving,centre,null,false,true)
	var eye: Array = fake.sphere_cfg.eye_m
	check(Vector3(eye[0],eye[1],eye[2]).is_equal_approx(centre.inverse()*(moving*frame.lenses[0].pose.origin)), "mono uses the optical centre in panorama axes")
	var sweep := Frames.process(fake,frame,side_view,Basis.IDENTITY,null,false,true,true)
	check(not fake.sphere_cfg.has("eye_m"),"stereo retains the original baseline")
	check(sweep.grid.size() == 48*24 and fake.planes == [256*192*6,255,255],"both original RGB planes reach the stitcher in order")
	check(is_equal_approx(fake.sphere_cfg.yaw,PI*.5) and fake.sphere_cfg.r != fake.sphere_cfg.right.r and fake.sphere_cfg.right.fx == 132,"optical axes independent of sweep heading")
	var tilted := Transform3D(Basis(Vector3.BACK,.30),Vector3.ZERO)
	check(Frames.process(fake,frame,tilted,Basis.IDENTITY,null,false,true,true).get("tilted",false),"reject excessive vertical stereo disparity")
	var pitch := Quaternion(Vector3.RIGHT,deg_to_rad(-11.0))
	var q := [pitch.x,pitch.y,pitch.z,pitch.w]
	var rig := {"q":q,"right_q":q,"t":[-.032,-.018,-.062],"right_t":[.032,-.018,-.062]}
	var aim := Frames.finder_pose(rig)
	check(aim.basis.is_equal_approx(Basis(pitch)) and aim.origin.is_equal_approx(Vector3(0,-.018,-.062)),"tilted stereo midpoint")
	check(Frames.finder_pose({})==Identity,"missing pose falls back to head forward")
	var panel := Session.new()
	root.add_child(panel)
	panel.completed.connect(func(output: Dictionary): result = output)
	panel.begin("doodle",fake,Identity)
	check(not panel.visible and fake.starts == 0,"drawing never enters the camera session")
	panel.begin("doodle",fake,Identity,"Stop recording before using tools")
	panel.action("right_hand")
	check(panel.visible and panel._phase == "blocked" and panel.capture == null and fake.starts == 0,"recording lock for drawing never starts camera")
	panel._activate(panel.PRIMARY)
	check(not panel.visible,"return from drawing recording lock")
	panel.begin("ruler",fake,Identity)
	check(fake.starts == 0,"ruler never starts camera")
	panel.tick(Identity,{"right_hand":Vector3.ZERO})
	panel.action("right_hand")
	panel.tick(Identity,{"right_hand":Vector3(.3,.4,0)})
	panel.action("right_hand")
	panel.tick(Identity,{})
	check(panel.ruler.readout.text == "50.0 cm" and panel.ruler.line.visible,"world distance persists when tracking lost")
	panel._activate(panel.PRIMARY)
	check(panel.ruler.marks.is_empty() and not panel.ruler.line.visible and panel.ruler.history_count()==1,"retain segment")
	panel._activate(panel.SECONDARY)
	check(panel.ruler.marks.size()==2,"restore previous measurement")
	panel._activate(panel.THIRD)
	check(not panel.ruler.can_undo(),"clear ruler")
	panel.leave()
	panel.begin("stereo",fake,Identity)
	check(panel._phase == "permission" and fake.stereo,"stereo permission")
	fake.phase = "denied"
	panel.tick(Identity,{})
	check(panel._phase == "error" and fake.stops == 1,"denial closes")
	panel._activate(panel.PRIMARY)
	panel.tick(Identity,{})
	panel.capture._wait = -1
	fake.phase = "starting"
	panel.tick(Identity,{})
	check(panel._phase == "starting" and panel.capture._wait > Time.get_ticks_msec(),"time spent granting permission does not consume startup timeout")
	fake.finder = rig
	fake.phase = "ready"
	panel.tick(Identity,{})
	panel.tick(Identity,{})
	check(panel._reticle.global_position.is_equal_approx(aim*Vector3.FORWARD),"finder aligns with rectified camera centre")
	check(panel._head == Identity,"finder offset never changes the tracking pose")
	fake.finder = {}
	check(panel._phase == "ready" and fake.saved.is_empty(),"permission alone cannot take photo")
	check(panel._reticle.visible and panel.device_status == null,"finder without unrelated library controls")
	panel._activate_hit({"target":panel.PRIMARY,"enabled":true,"hand":"right_hand"})
	panel.request_close()
	check(panel._phase == "ready" and panel.visible,"back cancels photo countdown")
	panel._activate_hit({"target":panel.PRIMARY,"enabled":true,"hand":"right_hand"})
	check(panel._phase == "aim" and fake.saved.is_empty(),"panel gives time to aim")
	panel.tick(null,{})
	check(panel._phase == "ready","loss of tracking cancels countdown")
	panel.tick(Identity,{})
	panel.action("right_hand")
	for i in 100:
		panel.tick(Identity,{})
		if panel._phase == "saved": break
		await process_frame
	check(panel._phase == "saved" and fake.saved.size() == 512*192*3,"stereo photo saved")
	if not fake.saved.is_empty(): check(fake.saved[0] == 255 and fake.saved[256*3+2] == 255,"left then right in each row")
	panel._activate(panel.PRIMARY)
	check(not panel.visible and result.has("photo") and not result.panorama,"open saved stereo")
	fake.saved.clear()
	fake.packet = _packet(false)
	fake.missing = 10*48+30
	var previous := fake.starts
	panel.begin("panorama",fake,Identity)
	check(panel._phase == "choose" and fake.starts == previous,"wait for 2D before opening the camera")
	check(panel._hint.text == panel.I18n.t("First turn · Rotate slowly without looking up or down"),"explain the horizontal first pass before starting")
	var stereo_buttons := panel._buttons.filter(func(button): return button.target == Session.SECONDARY)
	check(stereo_buttons.size() == 1 and not stereo_buttons[0].enabled and stereo_buttons[0].node.get_child(0).text == panel.I18n.t("3D panorama · In development"),"show 3D as in development")
	panel._activate(panel.SECONDARY)
	check(panel._phase == "choose" and not panel.capture and fake.starts == previous,"direct 3D action cannot open a camera")
	panel._activate_hit({"target":panel.PRIMARY,"enabled":true,"hand":"right_hand"})
	panel.tick(Identity,{})
	check(panel._phase == "permission" and not fake.stereo,"ordinary panorama requests one camera")
	fake.phase = "ready"
	panel.tick(Identity,{})
	check(panel._phase == "ready" and fake.saved.is_empty(),"granting permission must not fire a shutter")
	panel._activate(panel.PRIMARY)
	for i in 80:
		panel.tick(Identity,{})
		if not panel.capture.progress.is_empty(): break
		await process_frame
	check(not fake.stereo and panel.capture.progress == "99%  →","horizontal gap cannot round to complete")
	check(not panel._show_fill and not panel.capture.ring_ready,"missing horizon is never synthesised")
	var horizontal := panel.I18n.t("Turn slowly · Don’t look up or down")
	check(panel._labels.any(func(label): return label.text == horizontal),"keep horizontal guidance at 99 percent")
	panel._activate(panel.FILL_PANORAMA)
	check(panel._phase == "capture" and fake.finishes.is_empty(),"cannot force early finish")
	check(panel._map.visible,"live panorama coverage")
	panel._activate(panel.PRIMARY)
	check(panel._phase == "paused","pause panorama")
	panel.request_close()
	check(panel._phase == "discard" and fake.clears == 0,"back protects unfinished panorama")
	panel.request_close()
	check(panel._phase == "paused","return to paused panorama")
	panel._activate(panel.PRIMARY)
	check(panel._phase == "capture","resume panorama")
	panel.request_close()
	panel._activate(panel.SECONDARY)
	check(not panel.visible and not panel._map.visible,"explicit discard releases map")
	check(fake.saved.is_empty() and fake.clears == 1,"discard unfinished panorama")
	for mode in ["active","paused","interrupted","complete"]:
		var complete: bool = mode == "complete"
		fake.eye_height = 2048 if mode in ["active","complete"] else 1536
		fake.packet = _packet(false)
		fake.missing = -1 if complete else 24
		fake.saved.clear()
		fake.finishes.clear()
		panel.begin("panorama",fake,Identity)
		panel._activate_hit({"target":panel.PRIMARY,"enabled":true,"hand":"right_hand"})
		fake.phase = "ready"
		panel.tick(Identity,{})
		check(panel._phase == "aim" and not fake.stereo,"one-tap 2D countdown with permission "+mode)
		panel._aim_until = Time.get_ticks_msec()-1
		for i in 120:
			panel.tick(Identity,{})
			if panel._show_fill or panel._phase == "saved": break
			await process_frame
		if not complete:
			check(panel.capture.progress == "100%" and panel._show_fill,"poles optional "+mode)
			check(not panel._labels.any(func(label): return label.text == horizontal),"horizontal reminder ends when the ring is complete "+mode)
			check(fake.saved.is_empty() and fake.finishes.is_empty(),"no fill without a tap")
			if mode == "paused": panel._activate(panel.PRIMARY)
			if mode == "interrupted":
				fake.phase = "idle"
				panel.tick(Identity,{})
			check(panel._phase == ("capture" if mode == "active" else mode) and panel._show_fill,"can save when "+mode)
			panel._activate(panel.FILL_PANORAMA)
			check(panel._phase == "finishing","finish on worker")
			for i in 180:
				panel.tick(Identity,{})
				if panel._phase == "saved": break
				await process_frame
		var size := Vector2i(2*fake.eye_height,fake.eye_height)
		check(panel._phase == "saved" and fake.saved_size == size and fake.saved.size() == size.x*size.y*3 and fake.saved[0] == 43,"saved panorama "+mode)
		check(fake.finishes == ["finish" if complete else "finish_caps"],"exactly one sphere saved "+mode)
		panel._activate(panel.PRIMARY)
		check(not panel.visible and result.panorama and result.photo.layout == 0,"reopen panorama "+mode)
	panel.begin("panorama",fake,Identity)
	panel._activate(panel.PRIMARY)
	fake.phase = "unsupported"
	panel.tick(Identity,{})
	check(panel._phase == "error" and not panel.capture.stereo_sphere,"unavailable 2D camera shows an error")
	previous = fake.starts
	panel._activate(panel.PRIMARY)
	check(fake.starts == previous + 1 and not fake.stereo,"retry opens only one camera")
	panel.leave()
	fake.saved.clear()
	fake.estimated = true
	panel.begin("scan",fake,Identity)
	fake.phase = "ready"
	panel.tick(Identity,{})
	check(panel._phase == "ready" and panel._message() == panel.I18n.t("Centre a still subject · Model scale is approximate"),"estimated baseline warns before scanning")
	panel.leave()
	fake.estimated = false
	panel.begin("scan",fake,Identity)
	fake.packet = _packet(true,true)
	fake.phase = "ready"
	panel.tick(Identity,{})
	check(panel._message() == panel.I18n.t("Centre the object with its base in view"),"calibrated camera keeps the base in view")
	check(not panel._buttons.any(func(button): return button.target == panel.SECONDARY),"no scene scanner offered")
	panel._activate(panel.SECONDARY)
	check(panel._phase == "ready" and panel.capture._scanner == null,"stale scene action cannot start scanning")
	panel.action("right_hand")
	check(panel._phase == "capture" and panel.capture._scanner != null,"trigger directly starts object scanning")
	for i in 250:
		panel.tick(Identity,{})
		if panel._phase == "scanning": break
		await process_frame
	check(panel._phase == "scanning","pose-linked frame accepted")
	check(panel.capture.matched_pct>0 and panel.capture.matched_pct<=100 and "/8" in panel._stats.text and panel._scan_map.visible,"show direction coverage instead of interpolated point count")
	var previous_volume: RefCounted = panel.capture._scanner
	var old_views: int = panel.capture.views
	var old_stops := fake.stops
	var old_mask: int = panel.capture.guide.mask
	panel._activate(panel.PRIMARY)
	for i in 450:
		panel.tick(Identity,{})
		if panel._phase == "review" and panel._mini.visible: break
		await process_frame
	check(panel._phase == "review" and panel._mini.visible and panel._scan_map.visible,"open miniature without leaving the tool")
	check(panel.capture.paused and fake.stops==old_stops and panel.capture.views==old_views,"preview pauses camera fusion without ending the session")
	panel._activate(panel.TURN_RIGHT)
	check(panel._mini._step==1,"turn miniature right")
	panel._activate(panel.TURN_LEFT)
	check(panel._mini._step==0,"turn miniature back")
	panel.request_close()
	check(panel._phase=="discard","close in review protects the scan")
	panel._activate(panel.PRIMARY)
	check(panel._phase=="review","cancel close restores preview")
	panel._activate(panel.PRIMARY)
	check(panel._phase=="scanning" and panel.capture._scanner==previous_volume and not panel._mini.visible and panel.capture.guide.mask==old_mask,"resume reuses the exact same scan")
	for i in 300:
		panel.tick(Identity,{})
		if panel.capture.views>old_views: break
		await process_frame
	check(panel.capture.views>old_views and panel.capture._scanner==previous_volume and panel.capture.guide.mask==old_mask,"additional sampling in the same direction does not advance the ring")
	var distant := Frames.unpack(_packet(true,true))
	# Same image shift, four times the baseline represents a target > 2 m away.
	distant.lenses[0].pose.origin.x = -.11
	distant.lenses[1].pose.origin.x = .11
	var scanner := Session.Capture.Scan.new()
	var miss := Frames.process(fake,distant,Identity,Basis.IDENTITY,scanner,false,false)
	check(miss.get("too_far",false) and miss.added==0 and scanner.preview().is_empty(),"distant centre reports range and does not lock")
	var sensor := Session.Capture.new()
	sensor._accept_scan(miss,0)
	check(sensor.too_far and sensor.views==0,"report a range failure separately from low texture")
	sensor.kind = "scan"
	sensor._poses = [{"time":0,"pose":Identity},{"time":45,"pose":Identity},{"time":90,"pose":Identity}]
	var turned := Identity.rotated(Vector3.UP,deg_to_rad(3))
	check(sensor._too_fast(45,turned) and not sensor._too_fast(45,Identity.rotated(Vector3.UP,deg_to_rad(1))),"only reject fast head turns")
	check(sensor._too_fast(45,Identity.translated(Vector3(.03,0,0))) and not sensor._too_fast(45,Identity.translated(Vector3(.012,0,0))),"reject rapid translation")
	sensor._poses[0].pose = turned
	check(sensor._too_fast(45,Identity) and not sensor._too_fast(90,Identity),"motion uses shutter time, next still frame accepted")
	sensor.kind = "stereo"
	check(not sensor._too_fast(45,turned.rotated(Vector3.UP,.5)),"still camera shutter unaffected")
	sensor.kind = "panorama"
	sensor._last = Identity
	check(sensor._moved(Identity.rotated(Vector3.UP,deg_to_rad(6))) and not sensor._moved(turned),"even the first mono turn gets tight overlap")
	sensor.kind = "scan"
	sensor._accept_scan({"added":50,"snapshot":{},"matched_pct":67,"direction":Vector3.UP},0)
	check(sensor.top_only and not sensor.too_far and sensor.views == 1,"floor object gets a side view hint")
	sensor._accept_scan({"added":0,"matched_pct":6},5)
	check(sensor.top_only and sensor.poor_match and sensor.views == 1 and sensor._last == null,"bad frames do not count towards side coverage")
	sensor._accept_scan({"added":25,"snapshot":{},"matched_pct":52,"direction":Vector3.RIGHT},10)
	sensor._accept_scan({"added":31,"snapshot":{},"matched_pct":71,"direction":Vector3.UP},15)
	check(not sensor.top_only and not sensor.poor_match and sensor.views == 3,"side views remain counted after going back overhead")
	check(panel._preview.visible and panel.capture.snapshot.get("count",0)>0,"show fused points in world space")
	panel._activate(panel.SECONDARY)
	check(panel._phase == "paused","pause keeps model")
	panel.request_close()
	panel._activate(panel.PRIMARY)
	check(panel._phase == "paused" and panel._preview.visible,"cancel exit without losing scan")
	panel._activate(panel.PRIMARY)
	fake.phase = "idle"
	panel.tick(Identity,{})
	check(panel._phase == "interrupted" and panel._preview.visible,"camera interrupted after a good view preserves scan")
	panel.request_close()
	panel.request_close()
	check(panel._phase == "interrupted","can back out of discard after interruption")
	panel._activate(panel.PRIMARY)
	for i in 250:
		panel.tick(Identity,{})
		if not panel.visible: break
		await process_frame
	check(result.has("generated") and not result.generated.points.is_empty(),"scan passed to model viewer")
	check(not panel._preview.visible and panel._preview.multimesh == null,"preview released")
	panel.begin("scan",fake,Identity)
	fake.phase = "ready"
	panel.tick(Identity,{})
	panel.action("right_hand")
	for i in 400:
		panel.tick(Identity,{})
		if panel._phase=="scanning": break
		await process_frame
	var info := {"measured":150,"area":12,"bottom":true}
	for i in 8: panel.capture.guide.accept(Vector3.BACK.rotated(Vector3.UP,i*PI/4),info)
	panel.capture.guide.accept(Vector3.UP,info)
	panel.tick(Identity,{})
	check(panel.capture.guide.ready and panel._phase=="scanning" and panel._hint.text==panel.I18n.t("All angles captured · Check the model"),"explicit ready message does not automatically end capture")
	panel._activate(panel.SECONDARY)
	panel._activate(panel.SECONDARY)
	for i in 300:
		panel.tick(Identity,{})
		if panel._phase=="review": break
		await process_frame
	check(panel._phase=="review","review also opens from pause")
	result = {}
	panel._activate(panel.SECONDARY)
	for i in 350:
		panel.tick(Identity,{})
		if not panel.visible: break
		await process_frame
	check(not panel.visible and result.has("generated") and not panel._mini.visible,"finish from preview opens the full model")
	panel.begin("scan",null,Identity)
	check(panel._phase == "error","unavailable device")
	panel.leave()
	panel.free()
	print("Toolbox: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
