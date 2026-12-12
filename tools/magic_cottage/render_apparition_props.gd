extends SceneTree
## Inspect the production meshes and wing animation in the actual hall. Pass an output directory.
const Workshop:=preload("res://environments/magic_cottage/workshop.gd")
const Raid:=Workshop.WandSpells.Raid
var camera:=Camera3D.new()
var stage:=Workshop.new()
var output: String

func _initialize() -> void: run.call_deferred()

func shot(label: String,at: Vector3,offset: Vector3) -> void:
	camera.position=at+offset
	camera.look_at(at)
	await process_frame
	await RenderingServer.frame_post_draw
	var image:=root.get_texture().get_image()
	if image.save_jpg(output.path_join(label+".jpg"),.96)!=OK: push_error(label)

func run() -> void:
	output=OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(output)
	var world:=Environment.new()
	world.background_mode=Environment.BG_COLOR
	world.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	world.ambient_light_color=Color("#fce5cf")
	world.ambient_light_energy=.48
	root.world_3d.environment=world
	stage.archive.directory=""
	root.add_child(stage)
	root.add_child(camera)
	camera.fov=40.
	stage.align_to(Transform3D(Basis.IDENTITY,Workshop.SEAT))
	# The new arch and its vines must stay outside the furthest projection plane.
	stage.display_spell(8)
	for playing in [false,true]:
		stage.set_film(playing)
		stage.tick(2.75 if not playing else 1.25,stage.archive.last_ms,camera.global_transform)
		var frame:=stage.wall_ivy.global_transform*stage.wall_ivy.mesh.get_aabb()
		assert(frame.end.z<=-4.815 and frame.end.y>=4.76)
		var center:=Vector3(-2.69,1.76,-4.86) if playing else Vector3(1.87,3.83,-4.89)
		await shot("ivy-pillar" if playing else "ivy-arch",center,Vector3(.44,-.3,1.74))
	stage.set_film(false)
	for id in [4,9]:
		stage.display_spell(id)
		stage.tick(2.43,stage.archive.last_ms,camera.global_transform)
		var actor:=stage.show_fx.art.multimesh
		var tr:=actor.get_instance_transform(1)
		var offset:=Vector3(.17,.43,-.21) if id==4 else Vector3(.26,.16,1.45)
		await shot("moth" if id==4 else "lantern",tr.origin,tr.basis.orthonormalized()*offset)
	stage.display_spell(Workshop.WandSpells.FIRE)
	var ink:=stage.magic
	var count:=ink.inks.size()
	for breed: Raid.Foe in [Raid.Foe.BAT,Raid.Foe.SCARAB,Raid.Foe.RAVEN]:
		var raid:=Raid.new(breed,stage.sound)
		stage.magic.raid=raid
		for i in 4:
			raid.advance(3.21 if i==0 else .12)
			ink.begin()
			raid.draw(ink)
			ink.finish()
			var foe:=raid.foes[0]
			var axis:=Basis.looking_at(foe.heading,Vector3.UP)
			var offset:=axis*Vector3(.34,.35 if i<3 else .79,-1.)
			await shot("intruder-%d-%d"%[breed,i],foe.position,offset)
		ink.clear_magic()
		assert(ink.inks.size()==count and not is_instance_valid(raid.figures))
		stage.display_spell(Workshop.WandSpells.FIRE)
	stage.reset_spell()
	stage.queue_free()
	await create_timer(.18).timeout
	quit()
