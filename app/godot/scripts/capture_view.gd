extends RefCounted
## What is kept of a film, the same for every film: the file's own picture with both eyes, one eye, or the view
## ahead as an ordinary flat picture. Screenshots and recordings each have their choice; A-B clips are recordings.
const KEY := "capture_view" # screenshots
const CLIPS := "capture_clip_view"
const TITLES := {KEY: "Screenshots", CLIPS: "Recordings"}
const DEFAULT := "stereo"
const VALUES := {KEY: ["stereo", "left", "right", "view"], CLIPS: ["stereo", "left", "right"]}
const LABELS := {"stereo": "Both eyes", "left": "Left eye", "right": "Right eye", "view": "Current view"}
const INFO := "Current view saves a flat picture of what is in the frame, from 180°, 360° and fisheye films."
## Half the frame's width and height at one metre: 75 degrees across, which every supported headset shows whole
## to both eyes, in the 16:9 of an ordinary picture.
const TANGENT := Vector2(0.7673, 0.4316)

static func normalize(value: Variant, key: String = KEY) -> String:
	return str(value) if str(value) in VALUES[key] else DEFAULT

## Both followed the first choice until 0.20.16. The view ahead never applied to recordings.
static func load_value(settings: ConfigFile, key: String = KEY) -> String:
	return normalize(settings.get_value("video", key, settings.get_value("video", KEY, DEFAULT)), key)

## Always the two together: one that is not there yet would follow the other.
static func store(settings: ConfigFile, pictures: String, clips: String) -> void:
	settings.set_value("video", KEY, pictures)
	settings.set_value("video", CLIPS, clips)

static func options(key: String = KEY) -> Array:
	return VALUES[key].map(func(value): return {"value": value, "label": LABELS[value]})

## The film's picture lies on a sphere this can look into. YouTube's cube layout has seams of its own.
static func can_look(video: Node3D) -> bool:
	return video.geometry != 0 and not (video.has_method("_stream_mesh_active") and video._stream_mesh_active())

## The file keeps its eyes in layers, tracks or alternate frames; read on its own it shows one of them.
static func eyes_apart(video: Node3D) -> bool:
	return video.get("frame_sequential") == true or (video.has_method("is_spatial_video") and video.is_spatial_video())

## Goes with a capture request. Empty keeps the file's own picture whole.
static func request(video: Node3D, choice: String) -> Dictionary:
	var eye := 1 if choice == "right" or (choice == "view" and int(video.get("viewing_eye") if video.get("viewing_eye") != null else 0) == 2) else 0
	var value := {"eye": eye, "apart": eyes_apart(video)}
	if choice == "view":
		if video.geometry != 0:
			if not can_look(video): return {}
			value["look"] = look(video)
			return value if not value.look.is_empty() else {}
	elif choice not in ["left", "right"]: return {}
	return value if video.stereo_sbs else {}

## The head in the film's own axes, lengths in sphere radii, as the picture is drawn: turned, zoomed and shifted.
static func look(video: Node3D) -> Array:
	var camera: Camera3D = video.view_camera
	if not is_instance_valid(camera) or not camera.is_inside_tree() or not is_instance_valid(video.panel) or not video.panel.is_inside_tree(): return []
	var head: Transform3D = video.panel.global_transform.affine_inverse() * camera.global_transform
	var basis := head.basis.orthonormalized()
	var origin: Vector3 = (head.origin / video.SPHERE_RADIUS).limit_length(0.95)
	var mirror: Vector2i = video.active_mirror()
	return [basis.x.x, basis.x.y, basis.x.z, basis.y.x, basis.y.y, basis.y.z, -basis.z.x, -basis.z.y, -basis.z.z,
		origin.x, origin.y, origin.z, TANGENT.x, TANGENT.y, mirror.x, mirror.y]
