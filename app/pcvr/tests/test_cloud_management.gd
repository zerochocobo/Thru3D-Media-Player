extends SceneTree
## Feed the real PCVR adapter from an in-memory 115 driver. No network, no file mutations.
const Menu := preload("res://pcvr/library.gd")
const Actions := preload("res://scripts/library_file_actions.gd")
const Network := preload("res://pcvr/network.gd")
const Press := preload("res://tests/hold_press.gd")
var failures := 0
var checks := 0

class Drive extends "res://pcvr/cloud.gd":
	var writes := []
	var pending_unlock := 0
	var closed := 0
	var cancelled := []
	var rejection := false
	var calls := []
	var items := [{"name":"Folder","id":"44","folder":true,"modified":1,"size":0,"created":0,"can_delete":true,"can_rename":true},
		{"name":"Movie.mp4","id":"45","folder":false,"modified":2,"size":12,"created":0,"can_delete":true,"can_rename":true}]
	func send(id: int, op: String, _account: Dictionary, args: Dictionary) -> void:
		if op=="list":
			response.emit.call_deferred(id,{"items":items.duplicate(true),"offset":args.offset,"page_size":args.page_size,"next_offset":-1,"total":items.size()})
			return
		if op=="hidden":
			match args.action:
				"unlock": pending_unlock=id
				"resume": response.emit.call_deferred(id,{"page":{"items":[],"folder_name":"Private page","parent":false}})
				"close":
					closed += 1
					response.emit.call_deferred(id,{"locking":true} if rejection else {"closed":true})
			return
		if op!="manage": return
		calls.append(args.duplicate())
		match args.action:
			"delete_prepare":
				response.emit.call_deferred(id,{"state":"ready","plan":"exact-folder","preview":true,"counts_known":false})
			"delete":
				writes.append(args.duplicate())
				if args.object_id=="44" and args.get("plan")=="exact-folder":
					items.pop_front()
					response.emit.call_deferred(id,{"state":"ready","deleted":true})
				else:
					response.emit.call_deferred(id,{"state":"uncertain"})
			"delete_status":
				items.clear()
				response.emit.call_deferred(id,{"state":"ready","exists":false,"deleted":true})
	func cancel(id: int) -> void: cancelled.append(id)

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func tick() -> void:
	for i in 4: await process_frame

func _initialize() -> void: run.call_deferred()

func run() -> void:
	for modern in [false,true]:
		await layout(modern)
	print("PCVR_MANAGEMENT checks=",checks," failures=",failures)
	quit(1 if failures else 0)

func layout(modern: bool) -> void:
	var drive := Drive.new()
	var net := Network.new()
	net._cloud = drive
	net.catalog = "user://test-" + net._id() + ".bin"
	root.add_child(net)
	var id := net._id()
	net._saved[id] = {"id":id,"kind":"cloud","provider":"115_client","name":"Drive","mount":"/23c7ab9c-f575-47f1-a148-f294cb724c1e"}
	var menu := Menu.new()
	if modern: menu.ui_prefs.layout = "modern"
	root.add_child(menu)
	menu.account_panel = preload("res://pcvr/account_panel.gd").new(menu)
	menu.attach_platform(net)
	menu.visible = true
	menu.section = Menu.Section.CLOUD
	menu._cloud_stack = [{"id":"/"+id,"title":"Drive","provider":"115_client"}]
	menu._load_cloud()
	await tick()
	check(menu.rows.size()==2,"Two entries")
	check(menu.cloud_accounts.has_hidden_switch(true),"115 hidden switch in PC layout")
	if menu.rows.size()!=2:
		menu.queue_free()
		net.queue_free()
		await tick()
		return
	var movie: Dictionary = menu.rows[1].duplicate()
	check(net.media_file_delete(JSON.stringify(movie))==0,"Reject disabled")
	menu.file_actions.set_enabled(true)
	menu.refresh()
	movie.cloud_id = "different"
	check(net.media_file_delete(JSON.stringify(movie))==0,"Reject a replacement")
	menu._activate(Actions.EDIT_MODE)
	menu._choose(menu.rows[0])
	menu._activate(Actions.DELETE_FILE)
	check(drive.writes.is_empty() and drive.calls.size()==1,"Confirmation requires preview")
	await tick()
	Press.on(menu,Actions.CONFIRM)
	Press.on(menu,Actions.CONFIRM)
	await tick()
	check(drive.writes.size()==1 and drive.writes[0].folder and drive.writes[0].plan=="exact-folder","Folder plan and single write")
	check(menu.rows.size()==1 and menu.rows[0].title=="Movie.mp4","Reload after a folder deletion")
	if menu.rows.size()==1:
		if not menu.file_actions.editing: menu._activate(Actions.EDIT_MODE)
		menu._choose(menu.rows[0])
		menu._activate(Actions.DELETE_FILE)
		Press.on(menu,Actions.CONFIRM)
		await tick()
		Press.on(menu,Actions.CONFIRM)
		check(drive.writes.size()==2 and menu.file_actions.uncertain,"Unknown result prevents duplicate write")
		menu._activate(Actions.CHECK_STATUS)
		await tick()
		check(drive.writes.size()==2 and drive.calls.back().action=="delete_status" and drive.items.is_empty(),"Read-only status")
	menu.file_actions.reset()
	menu._cloud_stack = [{"id":"/"+id,"title":"Drive","provider":"115_client"}]
	menu.refresh()
	menu.cloud_accounts.open_hidden()
	var panel: RefCounted = menu.account_panel
	check(panel.view=="hidden_key","PIN panel")
	for digit in "123456": panel.input("append",digit)
	check(panel.data.password_length==6 and not str(panel.data).contains("123456"),"Masked PIN")
	panel.command("hidden_unlock")
	check(drive.pending_unlock>0 and not net.account_hidden115_active(id),"Cannot resume pending unlock")
	panel.close()
	drive.response.emit(drive.pending_unlock,{"page":{"items":[],"folder_name":"late"}})
	await tick()
	check(drive.closed==1 and not net.account_hidden115_active(id),"Cancelled late unlock is relocked")
	menu.cloud_accounts.open_hidden()
	for digit in "123456": panel.input("append",digit)
	panel.command("hidden_unlock")
	drive.response.emit(drive.pending_unlock,{"page":{"items":[],"folder_name":"Private page","parent":false}})
	panel.poll()
	check(panel.view=="hidden115","Unlocked menu")
	panel.close()
	net._pending[123456] = {"op":"copy","args":{},"owner":id}
	menu.cloud_accounts.open_hidden()
	await tick()
	panel.poll()
	check(panel.view=="hidden115","Can resume during a transfer")
	drive.rejection=true
	panel.command("hidden_close")
	await tick()
	panel.poll()
	check(123456 in drive.cancelled and panel.view=="hidden_lock" and not str(panel.data).contains("Private page"),"Cancel copy, clear labels and retry lock")
	drive.rejection=false
	panel.command("hidden_close")
	await tick()
	panel.poll()
	check(not net.account_hidden115_active(id) and drive.closed==3,"Final lock")
	net._pending.erase(123456)
	menu.queue_free()
	net.queue_free()
	await tick()
