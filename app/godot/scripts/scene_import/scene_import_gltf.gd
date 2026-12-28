extends GLTFDocumentExtension
## The engine's reader copies a whole buffer view for every accessor it reads out of it. Sketchfab
## and others put all the meshes of a file into a handful of views, so a scene of 1500 objects in
## 50 MB had some hundred gigabytes copied: minutes on a computer, far longer on a headset. Here
## every accessor gets a view of its own over the same bytes before the reader starts.
const WIDTHS := {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16}
const BYTES := {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
## Set on a state whose file should be read this way; the reader is shared by the whole app.
const WANTED := &"scene_import_views"

static var _registered := false

static func attach(state: GLTFState) -> void:
	state.set_meta(WANTED, true)
	if _registered: return
	_registered = true
	GLTFDocument.register_gltf_document_extension(new(), true)

func _import_preflight(state: GLTFState, _extensions: PackedStringArray) -> Error:
	if state.has_meta(WANTED): split(state.json)
	# Nothing more to do in this file.
	return ERR_SKIP

## Gives each accessor its own view. Anything unusual is left as it is, for the reader to judge.
static func split(json: Dictionary) -> int:
	var views: Variant = json.get("bufferViews")
	var accessors: Variant = json.get("accessors")
	if not views is Array or not accessors is Array: return 0
	var given: int = views.size()
	var made := 0
	for accessor in accessors:
		if not accessor is Dictionary or not _whole(accessor.get("bufferView")) or not _whole(accessor.get("count")): continue
		var index := int(accessor.bufferView)
		var element: int = WIDTHS.get(accessor.get("type"), 0) * BYTES.get(int(accessor.componentType) if _whole(accessor.get("componentType")) else 0, 0)
		if index >= given or int(accessor.count) < 1 or element == 0 or not views[index] is Dictionary: continue
		# Columns of small matrices are padded: not worth telling apart here.
		if str(accessor.type).begins_with("MAT") and int(accessor.componentType) != 5126: continue
		var view: Dictionary = views[index]
		if not _whole(view.get("byteOffset", 0)) or not _whole(accessor.get("byteOffset", 0)) or not _whole(view.get("byteStride", element)) or not _whole(view.get("byteLength")): continue
		var start := int(accessor.get("byteOffset", 0))
		var length := int(view.get("byteStride", element)) * (int(accessor.count) - 1) + element
		# Reaching past its view is an error the reader reports.
		if start + length > int(view.byteLength): continue
		var own := view.duplicate()
		own["byteOffset"] = int(view.get("byteOffset", 0)) + start
		own["byteLength"] = length
		accessor.erase("byteOffset")
		accessor["bufferView"] = views.size()
		views.append(own)
		made += 1
	return made

static func _whole(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value) and value >= 0
