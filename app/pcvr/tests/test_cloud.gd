extends "res://pcvr_tests/test_network.gd"

func run() -> void:
	net.catalog = "user://test-" + net._id() + ".bin"
	net._cloud.program = OS.get_cmdline_user_args()[0]
	root.add_child(net)
	net.media_list.connect(receive)
	root.add_child(player)
	player.sources = net
	player.audio_muted = true
	for provider in Network.Cloud.PROVIDERS:
		var handle := net.account_open("cloud",provider,"","{}")
		check(handle > 0 and not net.account_snapshot(handle).is_empty(),"Form " + provider)
		net.account_cancel(handle)
	var session := net.account_open("cloud","baidu","","{}")
	net.account_action(session,"web","{}")
	var until := Time.get_ticks_msec() + 20000
	var state: Dictionary = JSON.parse_string(net.account_snapshot(session))
	while state.busy and Time.get_ticks_msec() < until:
		await process_frame
		state = JSON.parse_string(net.account_snapshot(session))
	check(state.state == "done","Cloud fixture mount " + str(state.get("error","")))
	net.account_cancel(session)
	var accounts: Array = JSON.parse_string(net.account_list("cloud"))
	if accounts.size() == 1:
		var id: String = accounts[0].id
		check(not str(accounts).contains("mount") and not str(accounts).contains("fixture-token"),"Public account")
		var first := await wait_result(net.media_cloud_page_options("/" + id,0,true,"name_asc","",48,false))
		check(first.get("raw_ids",[]).size() == 48 and first.get("next_offset") == 48,"48 raw entries")
		var next := await wait_result(net.media_cloud_page_options("/" + id,48,false,"name_asc","",48,false))
		check(next.get("raw_ids",[]).size() == 4 and next.get("next_offset") == -1,"Last page")
		var rows: Array = first.get("entries",[]) + next.get("entries",[])
		check(rows.size()==2 and rows.any(func(row): return str(row.uri).ends_with(".m4a")),"Filtering "+str(rows.size()))
		rows = rows.filter(func(row): return str(row.uri).ends_with(".mp4"))
		if rows.size()==1:
			var uri: String = rows[0].uri
			check(uri.begins_with("cloud://" + id + "/") and uri.contains("%2B"),"Logical file name")
			await play(uri)
			net._cloud._hints.clear()
			await play(uri)
		var search := await wait_result(net.media_cloud_search("/"+id,"片段","current","video","",true))
		check(search.get("entries",[]).size()==1,"Cloud search")
		if not search.get("entries",[]).is_empty():
			var found := await wait_result(net.media_cloud_search_resolve("/"+id,search.entries[0].search_token))
			check(found.get("entry",{}).get("uri")==rows[0].uri,"Search resolution")
		var captions := await wait_result(net.media_cloud_search("/"+id,"text","current","subtitle","",true))
		check(captions.get("entries",[]).size()==1,"Find cloud subtitle")
		if not captions.get("entries",[]).is_empty():
			var location := await wait_result(net.media_cloud_search_resolve("/"+id,captions.entries[0].search_token))
			var result := []
			check(net.fetch_caption(location.get("entry",{}).get("uri",""),func(value): result.append(value))>0,"Fetch subtitle")
			var deadline := Time.get_ticks_msec()+8000
			while result.is_empty() and Time.get_ticks_msec()<deadline: await process_frame
			check(not result.is_empty() and "Cloud subtitle" in str(result),"In memory remote subtitle")
		await test_copy(id)
		await test_hidden()
		await wait_result(net.media_cloud_remove(id))
		check(net.account_list("cloud") == "[]","Remove")
	else: check(false,"Missing account")
	player.queue_free()
	net.queue_free()
	await process_frame
	await process_frame
	if failures == 0: print("PCVR_CLOUD_OK")
	quit(1 if failures else 0)

func finish_copy(id: int) -> Dictionary:
	var until := Time.get_ticks_msec()+16000
	while responses.get(id,{}).get("state","copying") == "copying" and Time.get_ticks_msec() < until: await process_frame
	return responses.get(id,{})

func test_copy(account: String) -> void:
	var local := OS.get_cmdline_user_args()[0].get_base_dir().path_join("local").replace("\\","/")
	var page := await wait_result(net.media_local_browse(local))
	check(page.entries.size()==1 and page.entries[0].modified > 0,"Local source metadata")
	if page.entries.is_empty(): return
	var op := {"op":"targets"}
	check(net.media_file_copy(JSON.stringify(op))==0,"File management must start disabled")
	net.media_file_management_enabled(true)
	var targets := await wait_result(net.media_file_copy(JSON.stringify(op)))
	if targets.get("entries",[]).is_empty(): return check(false,"No destination")
	op = {"target":targets.entries[0].target,"op":"folders","path":"/","folder":"","offset":0}
	check(op.target != account,"Opaque destination")
	var root_page := await wait_result(net.media_file_copy(JSON.stringify(op)))
	check(root_page.get("can_copy",false),"Write capable destination")
	op.op = "mkdir"
	op.name = "new"
	var mkdir := await wait_result(net.media_file_copy(JSON.stringify(op)))
	if not mkdir.has("entry"): return check(false,"New folder " + str(mkdir.get("error")))
	op.path = mkdir.entry.path
	op.folder = mkdir.entry.folder
	op.op = "copy"
	op.files = [page.entries[0].duplicate()]
	op.files[0].size += 1
	check(net.media_file_copy(JSON.stringify(op))==0,"Forged file")
	op.files[0].size -= 1
	var copied := await finish_copy(net.media_file_copy(JSON.stringify(op)))
	check(copied.get("done")==1 and copied.get("state")=="ready","Upload and verify " + str(copied))
	var duplicate := await finish_copy(net.media_file_copy(JSON.stringify(op)))
	check(duplicate.get("state")=="error" and duplicate.get("error")=="A file with that name already exists","No overwrite " + str(duplicate))
	net.media_file_management_enabled(false)
	check(net.media_file_copy(JSON.stringify(op))==0,"Revoked target")
	check(net.media_file_delete(JSON.stringify(page.entries[0]))==0,"Delete while disabled")
	net.media_file_management_enabled(true)
	var forged: Dictionary = page.entries[0].duplicate()
	forged.uri += ".other"
	check(net.media_file_delete(JSON.stringify(forged))==0,"Delete unlisted URI")
	var rename: Dictionary = page.entries[0].duplicate()
	rename.new_name = "Renamed"
	rename.include_same_name = true
	var preview := await wait_result(net.media_file_rename_prepare(JSON.stringify(rename)))
	check(preview.get("preview",false) and preview.get("moves",[]).size()==2,"Rename companion preview")
	if preview.has("plan"):
		rename.plan = preview.plan
		var applied := await wait_result(net.media_file_rename(JSON.stringify(rename)))
		check(applied.get("renamed",false) and FileAccess.file_exists(local.path_join("Renamed.srt")) and FileAccess.file_exists(local.path_join("Renamed.mp4")),"Rename by verified handle")
		check(not applied.has("_stamps") and net.media_file_rename_prepare(JSON.stringify(rename))==0,"Old URI revoked")
		if applied.has("new_uri"):
			rename.uri = applied.new_uri
			rename.new_name = "Second"
			var again := await wait_result(net.media_file_rename_prepare(JSON.stringify(rename)))
			check(again.get("preview",false) and again.get("moves",[]).size()==2,"Rename again without reloading")
			check(net._local_files.get(rename.uri,{}).get("name","")=="Renamed.mp4","Copy uses updated name")
		var storage = ClassDB.instantiate("PcvrStorage")
		var clip := local.path_join("Renamed.mp4")
		var text := local.path_join("Renamed.srt")
		check(not storage.rename_file(clip,storage.file_stamp(text),"impostor.mp4"),"File identity mismatch")
		check(not storage.rename_file(clip,storage.file_stamp(clip),"Renamed.srt"),"Never replace an existing file")
	var smb := "smb://example/"
	net._shares[smb+"old.mp4"] = {"local":"old.mp4","stamp":"one"}
	net._shares[smb+"old.jpg"] = {"local":"old.jpg","stamp":"newer"}
	net._follow_rename(smb+"old.mp4",{"_stamps":["one","two"],"moves":[
		{"old_uri":smb+"old.mp4","new_uri":smb+"new.mp4","to":"new.mp4"},
		{"old_uri":smb+"old.jpg","new_uri":smb+"new.jpg","to":"new.jpg"}]})
	check(not net._shares.has(smb+"old.mp4") and net._shares.get(smb+"new.mp4",{}).get("local","")=="new.mp4","SMB rename at share root")
	check(not net._shares.has(smb+"new.jpg") and net._shares.has(smb+"old.jpg"),"SMB stale companion")
	net._shares.clear()
	net.media_file_management_enabled(false)

func wait_panel(handle: int) -> Dictionary:
	var until := Time.get_ticks_msec()+4000
	var data: Dictionary = JSON.parse_string(net.account_snapshot(handle))
	while data.busy and Time.get_ticks_msec()<until:
		await process_frame
		data = JSON.parse_string(net.account_snapshot(handle))
	return data

func test_hidden() -> void:
	var id := net._id()
	net._saved[id] = {"kind":"cloud","name":"private","provider":"115_client","id":id,"mount":"/23c7ab9c-f575-47f1-a148-f294cb724c1e"}
	var panel := net.account_open("cloud","115_client",id,"{}")
	net.account_action(panel,"hidden_key","{}")
	net.account_input(panel,"password","replace","123456")
	check(JSON.parse_string(net.account_snapshot(panel)).password_length==0,"No private paste")
	for digit in "123456": net.account_input(panel,"password","append",digit)
	check(net.account_input_draft(panel,"password")=="" and not net.account_snapshot(panel).contains("123456"),"Never expose private key")
	net.account_action(panel,"hidden_unlock","{}")
	var data := await wait_panel(panel)
	check(data.state=="hidden115" and net.account_hidden115_active(id),"Unlock")
	net.account_action(panel,"hidden_pick",JSON.stringify({"id":"123"}))
	data = await wait_panel(panel)
	check(data.state=="hidden_play" and not str(data).contains("ticket") and not str(data).contains("127.0.0.1"),"Private selection")
	if data.state=="hidden_play":
		check(data.result.uri.begins_with("cloud://hidden115-") and not preload("res://scripts/media_privacy.gd").record_allowed(data.result.uri),"Anonymous history")
	net.account_cancel(panel)
	panel = net.account_open("cloud","115_client",id,"{}")
	net.account_action(panel,"hidden_key","{}")
	check((await wait_panel(panel)).state=="hidden115","Resume")
	net.account_action(panel,"hidden_close","{}")
	check(not net.account_snapshot(panel).contains("private directory"),"Clear names before waiting")
	check((await wait_panel(panel)).state=="hidden_closed" and not net.account_hidden115_active(id) and net._tickets.is_empty(),"Revoke")
	net.account_cancel(panel)
	net._saved.erase(id)
