extends RefCounted
## Which files open in the reading mode, apart from the reader itself: the library asks this about every row.
const MediaUri := preload("res://scripts/media_uri.gd")
const EXTENSIONS := ["epub", "txt", "mobi", "azw3", "azw", "prc"]

static func offered() -> bool:
	return true

static func named(path: String, name: String = "") -> bool:
	var extension := name.get_extension().to_lower()
	if extension.is_empty(): extension = MediaUri.filename(path).get_extension().to_lower()
	return extension in EXTENSIONS
