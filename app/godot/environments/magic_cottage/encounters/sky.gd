extends "model.gd"

func build(id: String,glow) -> void:
	if id == "desert_tent": _shower(glow)
	else: _sunbreak(glow)

func _shower(glow) -> void:
	# Stagger the streaks on a common radiant. Feathered tails and hot cores
	# share a depth so the dunes, ropes and tent naturally occlude the sky.
	var rng := RandomNumberGenerator.new()
	rng.seed = 70437
	for i in (25 if high else 14):
		var hero := i==0
		var v := Vector3(2. if hero else rng.randf_range(-24.,27.),
			9.2 if hero else rng.randf_range(6.,15.),rng.randf_range(-33.,-26.))
		var u := Vector3(.878,.476+.102*sin(i*3.9),0.)
		var r := .16 if hero else rng.randf_range(.041,.094)
		var n := Vector3(-u.y,u.x,0.)
		var span := 11. if hero else rng.randf_range(2.7,7.22)
		var ice := Color("a1dbff") if i%3 else Color("ffc67e")
		glow.mark(19,.5 if hero else rng.randf_range(.13,.90),1.2 if hero else rng.randf_range(.49,.94),span)
		glow.strip(v-r*n,v+r*n,v+span*u+.19*r*n,v+span*u-.19*r*n,
			Color(ice,.96),Color(ice,0.))
		glow.strip(v-r*.34*n,v+r*.34*n,v+span*u,v+span*u*.99,
			Color("fffcec"),Color("fff5cc00"))
		glow.disk(v,X*r*4.,Y*r*4.,Color(ice,.93),Color(ice,0.),12)
		glow.disk(v,X*r*1.3,Y*r*1.3,Color("fffdef"),Color("fff3bd"),10)
	for i in (62 if high else 25):
		var p := Vector3(rng.randf_range(-10.,10.),rng.randf_range(.06,.91),rng.randf_range(-10.,-7.7))
		glow.mark(20,rng.randf_range(.2,1.),rng.randf_range(0.,6.28))
		var v := X*rng.randf_range(.036,.257)
		glow.strip(p,p+Y*.013,p+v+Y*.02,p+v,Color("ffa55e72"),Color("fff4ac00"))

func _sunbreak(glow) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 806
	# A shaft consists of crossing planes with fading edges, reaching the pool.
	for i in (12 if high else 7):
		var p := Vector3(rng.randf_range(-3.5,2.75),-.19,rng.randf_range(-10.51,-8.34))
		var q := p+Vector3(3.26,5.83,.13)
		var width := rng.randf_range(.074,.56)
		glow.mark(21,i*.374)
		for sign_v: float in [-1.,1.]:
			for axis in [X,Z]:
				var v: Vector3 = axis*width*sign_v
				glow.strip(p,q,q+v*.21,p+v,Color("ffefb222"),Color("ffd87600"))
		glow.disk(p,X*width*1.9,Z*width*1.27,Color("ffea98ab"),Color("ffeaa600"))
		for j in 3:
			var m := p+Vector3(j*.05,.002,.176*j)
			glow.disk(m,X*width*.6,Z*.036,Color("fff7dace"),Color("fffcee00"))
	for j in (100 if high else 41):
		var p := Vector3(rng.randf_range(-4.8,4.8),rng.randf_range(.15,3.9),rng.randf_range(-8.39,-6.25))
		var w := rng.randf_range(.012,.028)
		glow.mark(22,j*1.259)
		glow.disk(p,X*w*3.2,Y*w*3.2,Color("ffe9afa5"),Color("ffedc300"),6)
		glow.disk(p,X*w,Y*w,Color("fff9e7"),Color("ffcfa5a6"),5)
