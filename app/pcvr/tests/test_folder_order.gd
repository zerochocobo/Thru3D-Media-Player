extends SceneTree
## Sorting a folder by date with the menu's own button: on this PC, on a share and on a WebDAV drive.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Order := preload("res://scripts/library_order.gd")
const NAMES := ["c","a","b"] # in the order they are made
var checks := 0
var failures := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_ORDER "+label)

func until(rule: Callable,limit := 15000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

## What the list shows, by the first letter: folders as they are, files as capitals.
func shown(menu: Node) -> String:
	return "".join(menu.rows.map(func(row): return str(row.title).left(1) if row.has("container") else str(row.title).left(1).to_upper()))

func pick(menu: Node,order: String,label: String) -> void:
	menu._activate(menu.FileActions.SORT)
	var target: int = menu.FileActions.ORDER_BASE+Order.ORDERS.find(order)
	check(menu._buttons.any(func(button): return button.target==target and button.enabled),label+": "+order+" can be picked")
	menu._activate(target)
	await until(func(): return not menu._cloud_busy)

func sorts(menu: Node,label: String,files := true) -> void:
	var both := func(folders: String) -> String: return folders+(folders.to_upper() if files else "")
	for row in [["modified_desc","bac"],["modified_asc","cab"],["name_desc","cba"],["name_asc","abc"]]:
		await pick(menu,row[0],label)
		check(shown(menu)==both.call(row[1]),label+": "+row[0]+" shows "+shown(menu))
	if not files: return
	await pick(menu,"modified_desc",label)
	menu._activate(menu.FileActions.SORT)
	menu._activate(menu.FileActions.FOLDERS_FIRST)
	await until(func(): return not menu._cloud_busy)
	check(shown(menu).to_lower()=="bbaacc" and menu.file_actions.order()=="modified_desc",label+": without folders first, "+shown(menu)+" by "+menu.file_actions.order())
	menu._activate(menu.FileActions.SORT)
	menu._activate(menu.FileActions.FOLDERS_FIRST)
	await until(func(): return not menu._cloud_busy)
	check(shown(menu)=="bacBAC",label+": folders first again, "+shown(menu))

func drives() -> void:
	var cloud := preload("res://pcvr/cloud.gd")
	var entries := [{"id":"/w/c","title":"c","container":true,"modified":1000},{"id":"/w/a","title":"a","container":true,"modified":0},
		{"id":"/w/x10.mp4","title":"x10.mp4","container":false,"uri":"cloud://w/x10.mp4","modified":3000,"size":5},
		{"id":"/w/x9.mp4","title":"x9.mp4","container":false,"uri":"cloud://w/x9.mp4","modified":2000,"size":7}]
	var orders := cloud.orders("webdav")
	for row in [["source","c a x10.mp4 x9.mp4"],["name_asc","a c x9.mp4 x10.mp4"],["modified_desc","c a x10.mp4 x9.mp4"],["modified_asc","c a x9.mp4 x10.mp4"],
			["size_desc","a c x9.mp4 x10.mp4"],["mixed_name_desc","x10.mp4 x9.mp4 c a"],["mixed_modified_desc","x10.mp4 x9.mp4 c a"],
			["mixed_modified_asc","c x9.mp4 x10.mp4 a"],["mixed_source","a c x9.mp4 x10.mp4"]]:
		var page := cloud.dav_page({"path":"/w","order":row[0],"fallback":false,"offset":0,"page_size":48},{"state":"ready","entries":entries.duplicate(true)})
		var got := " ".join(page.entries.map(func(r): return r.title))
		check(row[0] in orders and page.order==row[0] and got==row[1],"WebDAV "+row[0]+": "+got)
	check(cloud.dav_page({"path":"/w","order":"modified_desc","fallback":false,"offset":2,"page_size":1},{"entries":entries.duplicate(true)}).entries[0].title=="x10.mp4","A later page of the same order")

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	drives()
	var base := ProjectSettings.globalize_path("user://order-%d"%Time.get_ticks_usec())
	for name in NAMES:
		DirAccess.make_dir_recursive_absolute(base.path_join("films/"+name+" 文件夹"))
		DirAccess.make_dir_recursive_absolute(base.path_join("only/"+name+" 文件夹"))
		FileAccess.open(base.path_join("films/"+name+".mp4"),FileAccess.WRITE).store_8(0)
		await create_timer(1.2).timeout # files are dated to the second
	var app := Harness.new()
	app.settings_path = "user://order.cfg"
	root.add_child(app)
	current_scene = app
	await process_frame
	var menu: Node = app.recent_menu
	menu.visible = true
	menu.section = menu.Section.LOCAL
	for row in [["films",true],["only",false]]:
		menu._local_stack.assign([{"id":base.path_join(row[0]),"title":row[0]}])
		menu._load_section()
		if await until(func(): return menu.rows.size()==(6 if row[1] else 3)): await sorts(menu,"This PC, "+row[0],row[1])
		else: check(false,"This PC, listed "+shown(menu))
	var share := "localhost/"+base.left(1)+"$"
	if DirAccess.dir_exists_absolute("//"+share+base.substr(2)):
		app.video.sources._saved["near"] = {"id":"near","kind":"smb","name":"near","host":share,"user":"","password":""}
		menu.section = menu.Section.SMB
		menu._smb_server = "near"
		for row in [["films",true],["only",false]]:
			menu._smb_path = base.substr(3).path_join(row[0])
			menu._smb_entries = []
			menu._request("smb_browse",menu._browse_smb("near",menu._smb_path))
			menu.refresh()
			if await until(func(): return menu.rows.size()==(6 if row[1] else 3)): await sorts(menu,"A share, "+row[0],row[1])
			else: check(false,"A share, listed "+shown(menu)+" "+str(menu.status))
	else: print("PCVR_ORDER SKIP a share: this computer shares nothing")
	app.queue_free()
	for i in 4: await process_frame
	for name in NAMES:
		for path in ["films/"+name+" 文件夹","only/"+name+" 文件夹","films/"+name+".mp4"]: DirAccess.remove_absolute(base.path_join(path))
	for path in ["films","only",""]: DirAccess.remove_absolute(base.path_join(path))
	print("PCVR_ORDER checks=",checks," failures=",failures)
	quit(1 if failures else 0)
