extends SceneTree
## The vertical strip and the wrap-around layout on the PC: pages of every kind and size read beside the picture
## viewer, from files and from a comic archive, and the mouse moving them.
const Files := preload("res://pcvr/files.gd")
const Menu := preload("res://scripts/photo_menu.gd")
const Photo := preload("res://pcvr/photo.gd")
const STRIP := 5
const RING := 6

class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true
	func _pc_present() -> bool: return true
	var scene := false
	func _in_model_scene() -> bool: return scene

var failed := 0
var checks := 0
var app: Node
var photo: Node
var wrap: Node
var folder := ProjectSettings.globalize_path("user://comic-wrap-pc")

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error("PCVR_TEST "+label)

func until(condition: Callable,seconds := 20.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end:
		if condition.call(): return true
		await process_frame
	return false

## Three bands of the page's own colour, bright to dark, whichever way it is long.
static func colour(page: int,part: float) -> Color: return Color.from_hsv(page/8.0,0.8,[1.0,0.7,0.4][clampi(int(part*3),0,2)])

func picture(name: String,size: Vector2i,page: int) -> String:
	var image := Image.create_empty(size.x,size.y,false,Image.FORMAT_RGB8)
	for band in 3: image.fill_rect(Rect2i(0,size.y*band/3,size.x,size.y/3+1),colour(page,(band+0.5)/3))
	var path := folder.path_join(name)
	if name.ends_with(".jpg"): image.save_jpg(path,0.95)
	elif name.ends_with(".webp"): image.save_webp(path,true,0.95)
	else: image.save_png(path)
	return path

static func alike(a: Color,b: Color) -> bool: return absf(a.r-b.r)+absf(a.g-b.g)+absf(a.b-b.b)<0.12

## The pages in the window.
func shown() -> Array:
	if not wrap.pages.span: return []
	var window: Vector2 = wrap._window()
	return wrap._walk(window.x,window.y).map(func(cell): return str(photo.queue[cell.at].uri))

func here() -> bool:
	var uris := shown()
	return not uris.is_empty() and uris.all(func(uri): return wrap.pages.ready(uri) or wrap.pages.failed(uri)) and not wrap.pages.busy()

func whole() -> bool: return shown().all(func(uri): return wrap.pages.ready(uri) and not wrap.pages.failed(uri))

## What the middle of the view shows: the page being read, at the place it is read.
func ahead() -> bool:
	app.xr_camera.look_at(app.xr_camera.global_position+wrap.anchor.basis*Vector3.FORWARD)
	for index in 4: await RenderingServer.frame_post_draw
	var image: Image = app.xr_camera.get_viewport().get_texture().get_image()
	var seen := image.get_pixel(image.get_width()/2,image.get_height()/2)
	var wanted := colour(wrap._page,wrap._part if wrap.strip() else 0.5)
	if not alike(seen,wanted): print("PCVR_SEEN ",seen," wanted ",wanted," page ",wrap._page," ",wrap._part)
	return alike(seen,wanted)

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	reading()
	var config := ConfigFile.new()
	config.set_value("appearance","background","dark")
	config.save("user://pcvr-comic-wrap.cfg")
	app = Harness.new()
	app.settings_path = "user://pcvr-comic-wrap.cfg"
	root.add_child(app)
	current_scene = app
	await process_frame
	photo = app.photo
	wrap = photo.wrap
	await browsing()
	await archive()
	print("PCVR_COMIC_WRAP checks=",checks," failed=",failed)
	app.queue_free()
	await process_frame
	await process_frame
	quit(1 if failed else 0)

## What one page becomes, straight from its file.
func reading() -> void:
	for row in [["long.png",Vector2i(800,16000),true,1024,Vector2i(800,16000)],["wide.jpg",Vector2i(3000,9000),true,1024,Vector2i(1024,3072)],
			["scan.jpg",Vector2i(4200,6000),false,1500,Vector2i(1050,1500)],["sheet.webp",Vector2i(1200,1800),false,1700,Vector2i(1200,1800)]]:
		var path := picture(row[0],row[1],2)
		for data in [PackedByteArray(),FileAccess.get_file_as_bytes(path)]:
			var made: Array = Photo._pc_read_page("smb://a/%s"%row[0] if data.size() else path,data,row[3],row[2])
			check(made[0] is Image and made[0].get_size()==row[4] and Vector2i(made[1])==row[1],"%s: %s of %s"%[row[0],made[0].get_size() if made[0] else null,made[1]])
			if not made[0]: continue
			for part in [0.1,0.5,0.9]:
				check(alike(made[0].get_pixel(made[0].get_width()/2,int(made[0].get_height()*part)),colour(2,part)),"%s: its own picture at %.1f"%[row[0],part])
	check(Photo._pc_read_page(folder.path_join("nothing.png"),PackedByteArray(),1024,true)[0]==null,"A page that is not there")
	check(Photo._pc_read_page("smb://a/b.png","not a picture at all, only words".to_ascii_buffer(),1024,true)[0]==null,"Nor one that is no picture")
	for name in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(name))

func open_folder(path := folder) -> void:
	var menu: Node = app.recent_menu
	if not menu.visible: app._show_recent_menu()
	menu.media_filter = 2
	menu.section = menu.Section.LOCAL
	menu._local_stack.assign([{"id":folder.substr(0,3),"title":"Disk"},{"id":path,"title":"Comics"}])
	menu._load_section()

func choose(uri: String) -> void:
	var menu: Node = app.recent_menu
	check(await until(func(): return menu.rows.any(func(row): return row.get("uri","")==uri)),"Pages listed")
	if failed: return
	menu._choose(menu.rows.filter(func(row): return row.get("uri","")==uri)[0])
	check(await until(func(): return app.photo_active and photo._texture!=null and not photo.loading),"The page is on show")
	menu.dismiss()

func browsing() -> void:
	for index in 7: picture("p%d.%s"%[index,["png","jpg","webp"][index%3]],Vector2i(800,[1200,9000,2000,1200,1200,1200,1200][index]),index)
	open_folder()
	await choose(Files.video_uri(folder.path_join("p1.jpg")))
	if failed: return
	app._show_player_menu()
	await process_frame
	var bar: Node = app.photo_menu
	bar._activate(bar.PHOTO_LAYOUT)
	bar._activate(bar.PHOTO_WRAP_LAYOUT+STRIP)
	check(photo.gallery.mode==STRIP and wrap.active() and wrap._page==1,"The strip opens at the page on show")
	bar.dismiss()
	check(await until(here),"Its pages arrive")
	check(whole() and await ahead(),"and are in view")
	check(photo._pc_page.is_empty() and not photo.panel.visible,"and nothing else is being read")
	var entry: Dictionary = wrap.pages.pages[str(photo.queue[1].uri)]
	check(entry.source==Vector2(800,9000) and entry.native.x==800,"The long page keeps its width: %s of %s"%[entry.native,entry.source])
	await furnished(bar)
	# The mouse as the PC sends it: the wheel, then a drag.
	app.mouse_pointer.press(app._head_pose())
	var at := place()
	app._on_external_mouse({"kind":"mouse_scroll","vertical":-1.0,"horizontal":0.0,"device":app.desk.Keys.DEVICE})
	check(await until(func(): return place()>at+0.02,3),"The wheel moves the pages on, from %.3f to %.3f"%[at,place()])
	await create_timer(0.6).timeout
	at = place()
	send({"kind":"mouse","buttons":1})
	check(wrap.has_capture(),"The left button takes hold of them")
	for step in 12:
		send({"kind":"mouse_motion","dx":0.0,"dy":-20.0})
		await process_frame
	check(place()>at+0.02,"Dragging up moves them on")
	send({"kind":"mouse","buttons":0})
	check(not wrap.has_capture() and not bar.visible,"A drag is no click")
	await paged(bar)
	# Far along and back again, faster than pages can be read.
	for target in [6,0,5,2,6]:
		wrap.jump(target)
		await process_frame
	check(await until(here) and wrap._page==6,"The last wish wins")
	check(whole() and await ahead(),"No page was lost on the way")
	photo.set_layout_mode(RING)
	check(await until(here) and wrap._page==6 and photo.gallery.mode==RING and whole() and await ahead(),"The ring shows the same page")
	await furnished(bar)
	photo.set_layout_mode(0)
	check(await until(func(): return not photo.loading and photo.panel.visible) and photo.index==6 and not wrap.active(),"and one picture as well")
	photo.close_image()
	await process_frame
	check(wrap.pages.pages.is_empty(),"Closed")

## Degrees from straight ahead to the top of the page being read, or of the one after it.
func top(at: int) -> float:
	for cell in wrap._walk(-40.0,40.0):
		if cell.at==at: return rad_to_deg(cell.from/wrap._k())
	return INF

## Held for a while, read by the player's own frames; then in the middle again.
func stick(value: Vector2,seconds: float) -> float:
	var from := place()
	app._debug_sticks["right_hand"] = [Vector2.ZERO,Time.get_ticks_msec()+200]
	await create_timer(0.15).timeout
	app._debug_sticks["right_hand"] = [value,Time.get_ticks_msec()+int(seconds*1000)]
	await create_timer(seconds+0.45).timeout
	app._debug_sticks.erase("right_hand")
	return place()-from

## The stick's speed, and a page at a time.
func paged(bar: Node) -> void:
	wrap.jump(1)
	check(await until(here),"The long page")
	var slow := await stick(Vector2(0,-1),1.0)
	wrap.set_speed(3.0)
	var fast := await stick(Vector2(0,-1),1.0)
	check(slow>0.03 and fast>slow*2.0,"Three times the speed moves it further, %.3f and %.3f of a page"%[slow,fast])
	wrap.set_speed(1.0)
	wrap.jump(2)
	check(await until(here),"The page after it")
	app._show_player_menu()
	await process_frame
	bar._activate(bar.PHOTO_LAYOUT)
	bar._activate(bar.PHOTO_WRAP_LAYOUT+STRIP)
	bar._activate(bar.PHOTO_WRAP_PAGED)
	check(wrap.by_page(),"Page by page from the layouts")
	bar.dismiss()
	await process_frame
	for page in [[1,3],[1,4],[-1,3],[-1,2]]:
		photo.navigate(page[0])
		await create_timer(0.5).timeout
		# The third page is a little longer than the window: it has a second stop on the way.
		if page[1]==3 and page[0]==1 and absf(top(3)+12.0)>0.5:
			photo.navigate(1)
			await create_timer(0.5).timeout
		if page[1]!=2: check(absf(top(page[1])+12.0)<0.5,"Page %d begins where pages begin, at %.1f"%[page[1],top(page[1])])
	check(top(2)<=-11.5 and top(3)>0.0,"and back into the one before, at %.1f"%top(2))
	wrap.jump(3)
	check(await until(here),"An ordinary page")
	await stick(Vector2(0,-1),0.3)
	check(absf(top(4)+12.0)<0.5,"One push of the stick, one page, at %.1f"%top(4))
	wrap.restore_defaults()

func shot() -> Image:
	for index in 5: await RenderingServer.frame_post_draw
	return app.xr_camera.get_viewport().get_texture().get_image()

func block(size: Vector3,distance: float,tint: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = BoxMesh.new()
	node.mesh.size = size
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = tint
	node.material_override = material
	root.add_child(node)
	node.global_transform = app.xr_camera.global_transform.translated_local(Vector3(0,0,-distance))
	return node

## A wall between the reader and the comic: in a scene it hides nothing of it, and what is in front stays in front.
func furnished(bar: Node) -> void:
	var name := "strip" if wrap.strip() else "ring"
	check(await ahead(),name+": looking at the page")
	var middle := func(image: Image) -> Color: return image.get_pixel(image.get_width()/2,image.get_height()/2)
	var page: Color = middle.call(await shot())
	app._show_player_menu()
	await create_timer(0.6).timeout
	var bare := await shot()
	bar.dismiss()
	var wall := block(Vector3(6,6,0.02),0.95,Color.RED)
	check(alike(middle.call(await shot()),Color.RED),name+": a wall hides the comic")
	app.scene = true
	check(alike(middle.call(await shot()),page),name+": not one of a scene")
	app._show_player_menu()
	await create_timer(0.6).timeout
	var walled := await shot()
	bar.dismiss()
	var other := 0
	for x in range(4,bare.get_width(),8):
		for y in range(4,bare.get_height(),8):
			# The wall itself shows beside the comic only.
			if not alike(walled.get_pixel(x,y),bare.get_pixel(x,y)) and not alike(walled.get_pixel(x,y),Color.RED): other += 1
	check(other*64.0/(bare.get_width()*bare.get_height())<0.01,name+": the bar is over it as before, %d other places"%other)
	if other>200: bare.save_png("user://wrap-bare.png"); walled.save_png("user://wrap-walled.png")
	var hand := block(Vector3(0.1,0.1,0.1),0.5,Color.GREEN)
	check(alike(middle.call(await shot()),Color.GREEN),name+": a hand stays in front")
	hand.queue_free()
	wall.queue_free()
	app.scene = false

func send(data: Dictionary) -> void: app._on_external_mouse(data.merged({"device":app.desk.Keys.DEVICE}))
func place() -> float: return wrap._page+wrap._part

func open_book(label: String) -> void:
	var menu: Node = app.recent_menu
	var books: RefCounted = menu.archives
	if not menu.visible: app._show_recent_menu()
	await process_frame
	# Closing the picture may have led back to the folder.
	if not menu.rows.any(func(row): return str(row.get("uri","")).begins_with("comic://")):
		open_folder(folder.path_join("books"))
		check(await until(func(): return menu.rows.any(func(row): return row.get("kind")=="archive")),"The archive is listed")
		if failed: return
		menu._choose(menu.rows.filter(func(row): return row.get("kind")=="archive")[0])
		check(await until(func(): return books.browsing and books.entries.size()==7),"Its pages are listed "+books.message)
	if failed: return
	menu._choose(menu.rows.filter(func(row): return str(row.get("uri","")).begins_with("comic://"))[0])
	check(await until(func(): return app.photo_active and photo.archive_mode and (photo.gallery.wrapping() or not photo.loading and photo._texture!=null)),label)
	menu.dismiss()

func archive() -> void:
	var writer := ZIPPacker.new()
	DirAccess.make_dir_recursive_absolute(folder.path_join("books"))
	var file := folder.path_join("books/book.cbz")
	check(writer.open(file)==OK,"A comic archive")
	for index in 7:
		var name := "p%d.%s"%[index,["png","jpg","webp"][index%3]]
		writer.start_file(name)
		writer.write_file(FileAccess.get_file_as_bytes(folder.path_join(name)))
		writer.close_file()
	writer.close()
	await open_book("The book opens")
	if failed: return
	photo.set_layout_mode(STRIP)
	check(await until(here) and str(photo.queue[0].uri).begins_with("comic://") and whole() and await ahead(),"The pages of the archive in a strip")
	for target in [4,1,6,3]:
		wrap.jump(target)
		await process_frame
	check(await until(here) and whole(),"Asked for quickly, all are read")
	check(wrap._page==3,"and the last one asked for is ahead")
	await create_timer(0.3).timeout
	photo.close_image()
	await process_frame
	# Opened again it is the strip once more.
	await open_book("and once more")
	if failed: return
	check(await until(func(): return photo.gallery.mode==STRIP and wrap.active()) and await until(here),"The book remembers its layout")
	photo.close_image()
