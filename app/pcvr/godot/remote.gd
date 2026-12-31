extends Node
## A single child owns the session. A UI epoch can outlive the helper which
## produced it. Never reissue a failed command to another host or another child.
const Protected := preload("res://pcvr/protected_file.gd")
const MASK := [4096,8192,16384,32768,32,1024,16,64,128,256,512,1,2,4,8]
const ACTIONS := ["scan","probe","pair","repair","start","stop","quit","forget"]
var _pairs := Protected.new("user://pcvr-remote.dat")
var _host := Pipe.new()
var _epoch := 0
var _sent := 0
var _command := {}
var _status := {"state":"idle","epoch":0}
var _events := []
var _ack := {}
var _focused := true
var _next := 0
var _shown := false
var _player: VideoStreamPlayer
var _stream: VideoStream
var texture: Texture2D
var frame_number := 0
var discovery := true
## Both VR controllers as the one gamepad the computer sees: buttons, left stick, right stick, triggers.
const CONTROLLERS := 15
var _held := [0,0,0,0,0,0,0]
var _motors := 0 # what the game asks now, heavy << 8 | light
var _shaken := 0 # and the most it asked since somebody last looked

class Pipe extends "res://pcvr/services.gd":
	func _exchange(pipe: FileAccess,packet: Dictionary) -> Dictionary:
		var target: VideoStream = packet.get("_stream")
		packet.erase("_stream")
		var reply := super._exchange(pipe,packet)
		if target and reply.has("packets"):
			reply.merge(preload("res://pcvr/airplay.gd")._decode(target,reply.packets))
		reply.erase("packets")
		return reply

class Page extends RefCounted:
	var material := ShaderMaterial.new()
	var source: Node
	var screen: Node3D # pc_screen.gd
	var _picture := preload("res://pcvr/page_picture.gd").new()

	func _init(node: Node, shown_on: Node3D = null) -> void:
		source = node
		screen = shown_on
		var shader := Shader.new()
		shader.code = preload("res://shaders/web_browser_page.gdshader").code.replace("samplerExternalOES","sampler2D").replace("1.0 - at.y","at.y")
		material.shader = shader
		material.set_shader_parameter("pc_desktop",true)
		material.render_priority = 1

	func present(_pose: Transform3D,_size: Vector2,crop: Rect2) -> bool:
		var frame: Texture2D = source.texture if is_instance_valid(source) else null
		if frame and is_instance_valid(screen):
			# Picture quality mode. Each eye of a side by side desktop is worked on by itself.
			var size := Vector2i(frame.get_size())
			frame = _picture.apply(source,frame,screen.picture_values,2 if screen.sbs!=screen.SBS.OFF else 1,false,source.frame_number,
				screen.Video.upscale_size(size,0,1,1,screen.picture_level,3840))
		material.set_shader_parameter("page",frame)
		if not frame: return false
		material.set_shader_parameter("page_size",frame.get_size())
		material.set_shader_parameter("crop",Vector4(crop.position.x,crop.position.y,crop.size.x,crop.size.y))
		return true

	func destroy() -> void:
		material.set_shader_parameter("page",null)
		_picture.clear()
		source = null
		screen = null

func pc_page(screen: Node3D = null) -> RefCounted:
	return Page.new(self,screen)

## 3D and the cut-out for the shared screen (pc_screen.gd).
func pc_effect(screen: Node3D) -> RefCounted:
	if not preload("res://pcvr/inference.gd").available(): return null
	var node := preload("res://pcvr/remote_effect.gd").new()
	node.source = self
	node.screen = screen
	add_child(node)
	return node.Producer.new(node)

func _clear() -> void:
	if is_instance_valid(_player):
		_player.stop()
		_player.stream = null
		_player.queue_free()
	_player = null
	_stream = null
	texture = null
	_events = []
	_held = [0,0,0,0,0,0,0]
	_motors = 0
	_shaken = 0
	_shown = false

func pc_command(operation: String,args: String) -> int:
	if operation not in ACTIONS or (not _focused and operation!="stop"): return -1
	var params: Variant = JSON.parse_string(args)
	if not params is Dictionary: return -1
	if operation=="quit" and int(params.get("epoch",-1))!=_epoch: return -1
	if operation=="scan" and _status.state=="playing": return -1
	_clear()
	_epoch += 1
	_status = {"epoch":_epoch,"state":"stopping" if operation in ["stop","quit"] else "checking"}
	_command = {"action":operation,"args":params}
	_next = 0
	if operation=="start":
		_stream = ClassDB.instantiate("PcvrLiveStream")
		_stream.use_desktop()
	if operation=="stop" and _host.child.is_empty():
		_command = {}
		_status.state = "idle"
	return _epoch

func pc_status() -> String:
	return JSON.stringify(_status)

func pc_input(epoch: int,type: int,x: int,y: int,text: String) -> void:
	if not _focused or epoch!=_epoch or _status.state!="playing" or type<0 or type>14: return
	if type==0 and not _events.is_empty() and _events.back()[0]==0: _events.pop_back()
	_queue([type,x,y,text.left(512)])

func _queue(row: Array) -> void:
	if _events.size()>=255:
		# Never leave held keys or a borrowed controller behind after an overflow.
		pc_command("stop","{}")
		return
	_events.append(row)

## The names are the headset plugin's: a PS5 there, a computer on both.
func ps5_xr(epoch: int,buttons: int,lx: int,ly: int,rx: int,ry: int) -> void:
	_controllers(epoch,[buttons,lx,ly,rx,ry,_held[5],_held[6]])

## No resistance comes back: an Xbox gamepad has none.
func ps5_triggers(epoch: int,left: int,right: int) -> PackedByteArray:
	_controllers(epoch,_held.slice(0,5)+[left,right])
	return PackedByteArray()

## Samples waiting for the next packet become one, unless a key or a trigger changed between them.
func _controllers(epoch: int,now: Array) -> void:
	if not _focused or epoch!=_epoch or _status.state!="playing" or now==_held: return
	_held = now
	if not _events.is_empty() and _events.back()[0]==CONTROLLERS and _presses(_events.back().slice(1))==_presses(now): _events.pop_back()
	_queue([CONTROLLERS]+now)

static func _presses(pad: Array) -> Array:
	return [pad[0],signi(pad[5])+int(pad[5]>127),signi(pad[6])+int(pad[6]>127)]

func ps5_rumble(epoch: int) -> int:
	if epoch!=_epoch or _status.state!="playing": return 0
	var felt := _stronger(_shaken,_motors)
	_shaken = 0
	return felt

static func _stronger(a: int,b: int) -> int:
	return maxi(a>>8,b>>8)<<8 | maxi(a&255,b&255)

func focus(value: bool) -> void:
	if value==_focused: return
	_focused = value
	if not value and _status.state not in ["idle","stopping"]:
		pc_command("stop","{}")

func _pad() -> Array:
	var pads := Input.get_connected_joypads()
	if pads.is_empty(): return []
	var id: int = pads[0]
	var keys := 0
	for i in MASK.size():
		if Input.is_joy_button_pressed(id,i): keys |= MASK[i]
	var sample := [id,keys]
	for axis in 6: sample.append(Input.get_joy_axis(id,axis))
	return sample

func _present(data: Dictionary) -> void:
	texture = _stream.present(data.picture,data.audio)
	if texture and not data.picture.is_empty():
		_shown = true
		frame_number += 1
		if not is_instance_valid(_player):
			_player = VideoStreamPlayer.new()
			_player.bus = preload("res://pcvr/ears.gd").bus()
			_player.visible = false
			_player.expand = true
			add_child(_player)
			_player.stream = _stream
			_player.play()

func _failed(code: String) -> void:
	_host.close()
	_clear()
	_command = {}
	_ack = {}
	_status = {"epoch":_epoch,"state":"error","error":code}

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if _host.thread:
		if now-_host.started>12000:
			_failed("stream")
			return
		var reply: Variant = _host.poll()
		if reply==null: return
		if _sent==_epoch:
			if not reply.has("status") or int(reply.status.get("epoch",-1))!=_epoch:
				_failed("unavailable")
				return
			_status = reply.status
			_motors = int(reply.get("motors",0))
			_shaken = _stronger(_shaken,_motors)
			if reply.has("store"):
				_ack.saved = _pairs.write_text(reply.store)
			if _status.state=="playing" and _stream and _focused:
				_present(reply)
			elif _status.state in ["idle","error"]:
				_clear()
				if _status.state=="idle": _host.close()
			_next = now+(0 if _status.state=="playing" or not _ack.is_empty() else 45)
	if _command.is_empty() and (_status.state not in ["checking","stopping","scanning","pin","playing"] or now<_next):
		return
	var packet := {"op":"remote","client":_epoch,"focus":_focused,"events":_events,"shown":_shown,"_stream":_stream}
	if _host.child.is_empty():
		packet.pairs = _pairs.load_text("{}")
		if packet.pairs.is_empty():
			_failed("storage")
			return
	if _status.state=="playing" and _focused: packet.pad = _pad()
	packet.merge(_command)
	packet.merge(_ack)
	packet.discover = discovery
	_events = []
	_command = {}
	_ack = {}
	_shown = false
	_sent = _epoch
	if not _host.begin(packet): _failed("unavailable")

func _exit_tree() -> void:
	_clear()
	_host.close()
