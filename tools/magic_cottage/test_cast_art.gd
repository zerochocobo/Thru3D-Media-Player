extends SceneTree
## The ten wand effects at their maximum legal casting cadence. Run with --headless.
const Magic := preload("res://environments/magic_cottage/wand_spells.gd")
const BROTH := preload("res://environments/magic_cottage/workshop.gd").BROTH
var errors := 0

func check(ok: bool, why: String) -> void:
	if not ok:
		errors += 1
		push_error(why)

func _initialize() -> void: run.call_deferred()

func run() -> void:
	var spells := Magic.new()
	var props := Node3D.new()
	var sound := Magic.Sound.new()
	root.add_child(sound)
	root.add_child(props)
	root.add_child(spells)
	spells.sound = sound
	var materials := spells.inks.size()
	check(spells.counts.count(0)==spells.counts.size(),"initially dormant")
	spells.activate(Magic.STARS)
	spells.track("head",Vector3.ZERO,Vector3.FORWARD,false)
	spells.cast("head",Vector3.ZERO,Vector3.FORWARD,props)
	check(spells.bare.has("head") and spells.marks.size()==1,"a hidden wand can cast without its tip flashing")
	for id in range(Magic.FIRE,Magic.MOON+1):
		spells.activate(id)
		spells.track("head",Vector3.ZERO,Vector3.FORWARD,false)
		spells.step(.21,BROTH)
		check(spells.counts.count(0)==spells.counts.size(),"no tip on a gaze ray")
		var peaks := PackedInt32Array()
		peaks.resize(spells.counts.size())
		var total := 0
		for frame in 108:
			if frame % 9 == 0 and frame < 81:
				var hand := "right" if frame % 18 else "left"
				var origin := Vector3(.16 if hand=="right" else -.16,1.4,-.4)
				var aim := origin.direction_to(Vector3(2.45*cos(.21*frame),1.98+sin(.35*frame),-4.97))
				spells.cast(hand,origin,aim,props)
				if id == Magic.FISH: spells.release_fish(hand,origin,aim,props)
			var start := Time.get_ticks_usec()
			spells.step(1./30.,BROTH)
			total += Time.get_ticks_usec()-start
			for batch in spells.batches.size():
				peaks[batch]=maxi(peaks[batch],spells.counts[batch])
				check(spells.batches[batch].visible_instance_count == spells.counts[batch],"stale strokes")
		print(Magic.Sound.CASTS[id-Magic.FIRE], " avg us ",total/108," peak instances ",peaks)
		check(peaks[Magic.GLOW]>6 and peaks[Magic.GLOW]<Magic.LIMITS[Magic.GLOW],"luminous budget %d" % id)
		if id == Magic.FISH: check(peaks[Magic.FISH_BODY]>0,"koi skin")
		if id == Magic.ROSES: check(peaks[Magic.BLOOM]>0,"roses")
		if id == Magic.MOON: check(peaks[Magic.CRESCENT]>0,"crescent")
		spells.clear_magic()
		sound.quiet()
		check(spells.inks.size()==materials and spells.counts.count(0)==spells.counts.size(),"all batches restored")
		await process_frame
	props.queue_free()
	spells.queue_free()
	sound.queue_free()
	await process_frame
	print("Cast art: 10 spells, ",errors," failures")
	quit(int(errors>0))
