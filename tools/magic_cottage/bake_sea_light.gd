extends SceneTree
## Refract a parallel bundle through a periodic surface. The density of
## arrivals, not a drawing of lines, gives the bright, branching caustics.
const SIZE := 384
const RAYS := SIZE*4
const PERIOD := "res://environments/magic_cottage/vistas/deep_sea/focus.png"

func _initialize() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 59203
	var slopes: Array[PackedVector2Array] = []
	var directions: Array[Vector2i] = []
	for i in 19:
		var k := Vector2i((Vector2.from_angle(random.randf()*TAU)*random.randf_range(2.,10.)).round())
		var table := PackedVector2Array()
		var offset := random.randf()*TAU
		for j in RAYS:
			table.append(Vector2(k).normalized()*(3.7*cos(TAU*j/RAYS+offset)))
		directions.append(k)
		slopes.append(table)
	var density := PackedFloat32Array()
	density.resize(SIZE*SIZE)
	for y in RAYS:
		for x in RAYS:
			var hit := Vector2(x,y)*.25
			for i in directions.size():
				var k := directions[i]
				hit += slopes[i][posmod(k.x*x+k.y*y,RAYS)]
			var ix := floori(hit.x)
			var iy := floori(hit.y)
			var f := hit-Vector2(ix,iy)
			var a := posmod(ix,SIZE)
			var b := posmod(ix+1,SIZE)
			var c := posmod(iy,SIZE)*SIZE
			var d := posmod(iy+1,SIZE)*SIZE
			density[c+a] += (1.-f.x)*(1.-f.y)
			density[c+b] += f.x*(1.-f.y)
			density[d+a] += (1.-f.x)*f.y
			density[d+b] += f.x*f.y
	var image := Image.create_empty(SIZE,SIZE,false,Image.FORMAT_L8)
	for y in SIZE:
		for x in SIZE:
			var light := clampf((density[y*SIZE+x]/16.-.35)*.295,0.,1.)
			image.set_pixel(x,y,Color(light,light,light))
	quit(image.save_png(PERIOD))
