extends SceneTree

const EyeLight := preload("res://scripts/environments/eye_film_light.gd")

class Source extends Node:
	var platform: Object = self
	var media := {"last_pair":{"session_id":1,"slot_token":8,"generation":2,"source_epoch":3}}
	var polls := 0
	var request := 0
	var failure := false
	var busy := false
	var retried_token := 0
	func request_mpv_eye_light(session: int, token: int) -> int:
		if session != 1: return 0
		if busy:
			busy = false
			return -1
		retried_token = token
		polls = 0
		request += 1
		return request
	func take_mpv_eye_light(session: int, id: int) -> PackedByteArray:
		if session != 1 or id != request or failure: return PackedByteArray([0])
		polls += 1
		if polls == 1: return PackedByteArray()
		var image := Image.create(16,9,false,Image.FORMAT_RGBA8)
		image.fill(Color.RED)
		return image.get_data()

var checks := 0
var failures := 0
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var video := Source.new()
	root.add_child(video)
	check(EyeLight.supported(video), "The eye sampler recognises its own platform methods")
	check(not EyeLight.supported(root), "A missing plugin leaves the previous path available")
	var pair: Dictionary = video.media.last_pair
	var image := await EyeLight.capture(root,video,pair)
	check(image and image.get_size()==Vector2i(16,9) and image.get_pixel(0,0)==Color.RED and video.polls==2, "A pending read is collected once it is ready")
	video.failure = true
	check(await EyeLight.capture(root,video,pair)==null, "A rejected sample does not create an image")
	video.failure = false
	video.busy = true
	process_frame.connect(func(): video.media.last_pair = pair.merged({"slot_token":10},true), CONNECT_ONE_SHOT)
	image = await EyeLight.capture(root,video,pair)
	check(image != null and video.retried_token == 10, "A pending read from the old scene retries with the current token")
	for field in ["session_id","source_epoch","generation","slot_token"]:
		video.media.last_pair = pair
		var next := pair.duplicate()
		next[field] += 1
		process_frame.connect(func(): video.media.last_pair=next,CONNECT_ONE_SHOT)
		image = await EyeLight.capture(root,video,pair)
		check((image != null)==(field=="slot_token"), "Only normal frame advancement may keep a pending sample: "+field)
	video.free()
	print("Eye film light: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
