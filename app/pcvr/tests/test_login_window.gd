extends SceneTree
## No network, credentials, or installed player data. Exercise the real account
## state machine while a fake login helper stalls, retries and delivers late frames.
class Stub extends "res://pcvr/cloud.gd":
	var cancelled := []
	var attempts := []
	func send(id: int, op: String, _account: Dictionary, _args: Dictionary) -> void:
		if op=="login": attempts.append(id)
	func cancel(id: int) -> void:
		cancelled.append(id)

var failed := false
func check(ok: bool, label: String) -> void:
	if not ok:
		push_error("PCVR_TEST "+label)
		failed = true

func _initialize() -> void:
	var net := preload("res://pcvr/network.gd").new()
	var stub := Stub.new()
	net._cloud = stub
	var session: int = net.account_open("cloud","115_open","","{}")
	net.account_action(session,"web","{}")
	var form: Dictionary = net._forms[session]
	var first: int = form.job
	check(form.view.state=="web" and form.view.busy,"Enter login window before first frame")
	form.last_web_ms = Time.get_ticks_msec()-31000
	net.account_snapshot(session)
	check(stub.cancelled==[first] and not form.view.busy and form.view.state=="form" and not form.view.error.is_empty(),"Recover from missing first frame")
	net.account_action(session,"web","{}")
	check(stub.attempts.size()==2,"Retry same account form")
	var frame := {"web":true,"frame":Marshalls.raw_to_base64(PackedByteArray([123]))}
	net._cloud_response(first,frame)
	net._cloud_response(first,{"error":"late"})
	check(form.view.busy and form.view.error.is_empty() and net.account_web_frame(session).is_empty(),"Ignore late response from previous attempt")
	net._cloud_response(form.job,frame)
	check(not form.view.busy and net.account_web_frame(session)==PackedByteArray([123]),"Accept current frame")
	check(not net.account_snapshot(session).contains("\"editing\":true"),"No keyboard before a text box is pressed")
	net._cloud_response(form.job,frame.merged({"editing":true}))
	check(net.account_snapshot(session).contains("\"editing\":true"),"A pressed text box asks for the keyboard")
	form.last_web_ms = Time.get_ticks_msec()-31000
	net.account_snapshot(session)
	check(form.view.state=="form" and not form.has("frame") and not form.view.has("web"),"Clear stalled preview")
	net.account_cancel(session)
	net.free()
	if not failed: print("PCVR_LOGIN_WINDOW_OK")
	quit(1 if failed else 0)
