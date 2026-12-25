extends SceneTree
## Run against a staged OpenGL project with the PC picture extension. Only the display clock is simulated.
class ClockedBetween extends "res://pcvr/between.gd":
	var display := 0
	func advance(_now_ns: int, _rate: float) -> int: return display

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var driver: Object = ClassDB.instantiate("PcvrPicture")
	if not driver or not driver.supported():
		push_error("PC picture extension needs a GL context")
		quit(1)
		return
	var size := Vector2i(320, 180)
	var pixels := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	var frame := ImageTexture.create_from_image(pixels)
	var ok := true
	for hz: int in [72, 90, 120]:
		var video := ClockedBetween.new()
		video._period = 1e9 / hz
		var pts := -1
		for second in 3:
			var total := video.total
			var made := video.made
			var changed := 0
			var limited := second != 2
			for i in hz:
				var tick := second * hz + i
				video.display = 1_000_000_000 + tick * 1_000_000_000 / hz
				var source := tick * 24 / hz
				var next := roundi(source * 1000.0 / 24)
				if next != pts:
					pixels.fill(Color.BLACK)
					pixels.fill_rect(Rect2i(source * 3, 35, 60, 110), Color.WHITE)
					frame.update(pixels)
					pts = next
				if video.tick(driver, frame, size, 1, pts, 0, 1.0, true, limited): changed += 1
			if second == 0: continue # warm-up and source-frame delay
			var expected := 60 if limited else hz
			print("PCVR ", hz, " Hz, limit=", limited, ", drawn=", changed, ", output=", video.total - total, ", between=", video.made - made)
			if changed != expected or video.total - total != expected or video.made == made or video.failed: ok = false
		if video.timeline.pushed() != 72 or video.timeline.overloaded: ok = false
		video.clear(driver)
	quit(0 if ok else 1)
