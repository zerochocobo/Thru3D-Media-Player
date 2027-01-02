extends SceneTree
## Godot 4.7.2 replays system keyboard edits as Backspace/character keys at Godot's own caret.
## A caret moved inside the system keyboard's field never reaches Godot, so the draft must
## follow the Android field (user, 2026-11-29: ABC001_LR_180 → ABC001_TB_360 saved garbled).
const SystemInput := preload("res://scripts/system_text_input.gd")
var checks := 0
var failures: Array[String] = []

class Field:
	extends Object
	var text := ""
	var caret := 0
	var revision := 0
	var ready := true
	func system_keyboard_draft() -> String:
		return JSON.stringify({"ready": ready, "revision": revision, "text": text, "caret": caret})
	## One Android onTextChanged: replace `before` units at `start` with `inserted`.
	func edit(start: int, before: int, inserted: String) -> void:
		text = text.left(start) + inserted + text.substr(start + before)
		caret = start + inserted.length(); revision += 1

## Like the headset's JNISingleton: only has_java_method tells which Java methods exist.
class JavaField:
	extends Field
	var registered := true
	func has_java_method(method: String) -> bool: return registered and method == "system_keyboard_draft"

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func key(code: Key, unicode_value: int = 0) -> void:
	var event := InputEventKey.new()
	event.keycode = code; event.unicode = unicode_value; event.pressed = true
	root.push_input(event)
	event = event.duplicate(); event.pressed = false; root.push_input(event)

## What GodotTextInputWrapper sends for that edit: Backspaces and characters, no caret.
func android_edit(field: Field, start: int, before: int, inserted: String) -> void:
	field.edit(start, before, inserted)
	for index in before: key(KEY_BACKSPACE)
	for index in inserted.length(): key(KEY_NONE, inserted.unicode_at(index))
	await process_frame

## The same edits as main.gd passes them on: a key the session takes never reaches the editor.
var passed := 0
func headset_key(input: RefCounted, code: Key, unicode_value: int = 0, control: bool = false) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code; event.unicode = unicode_value; event.pressed = down; event.ctrl_pressed = control
		if input.editor.takes(event): continue
		passed += 1
		root.push_input(event)

## Every letter: the whole text is deleted and typed again.
func headset_replay(input: RefCounted, field: Field, text: String, wait: bool = true) -> void:
	var before := field.text.length()
	field.edit(0, before, text)
	for index in before: headset_key(input, KEY_BACKSPACE)
	for index in text.length(): headset_key(input, KEY_NONE, text.unicode_at(index))
	if wait: await process_frame

func whole_text_replays() -> void:
	var host := Control.new(); root.add_child(host)
	var input := SystemInput.new(host)
	var field := Field.new()
	input.draft_source = field
	var seen: Array[String] = []
	var sent: Array[String] = []
	input.begin("diagnostic", "", 200, func(value): seen.append(value), func(value): sent.append(value), Callable(), Callable(), true)
	await process_frame
	var note := "the picture flickers when 我打字"
	for length in range(1, note.length() + 1): await headset_replay(input, field, note.left(length))
	check(passed == 0 and input.editor.text == note, "No replayed key reaches the editor, and the text is whole: %d %s" % [passed, input.editor.text])
	check(seen.size() == note.length() and seen.back() == note, "The page is told once for each letter, not for each key: %d of %d" % [seen.size(), note.length()])
	seen.clear()
	await headset_replay(input, field, note + "1", false); await headset_replay(input, field, note + "12")
	check(seen == ([note + "12"] as Array[String]), "Two letters in one frame are one change: %s" % [seen])
	for index in 6: await process_frame
	check(seen.size() == 1 and input.draft_frames == 0, "and nothing goes on asking afterwards: %s %d" % [seen, input.draft_frames])
	# Keys that arrive a frame before the field says what it holds.
	headset_key(input, KEY_BACKSPACE)
	await process_frame
	check(seen.size() == 1, "A key ahead of the field changes nothing by itself: %s" % [seen])
	field.edit(0, field.text.length(), "short")
	await process_frame
	await process_frame
	check(input.editor.text == "short" and seen.back() == "short", "the field's text follows within a few frames: %s" % input.editor.text)
	# A shortcut and an arrow are the viewer's own keys.
	passed = 0
	headset_key(input, KEY_LEFT); headset_key(input, KEY_A, 0, true)
	check(passed == 4, "Arrows and shortcuts still reach the editor: %d" % passed)
	# Enter in the same frame as the last letter.
	await headset_replay(input, field, "short!", false)
	headset_key(input, KEY_ENTER)
	await process_frame
	check(sent == (["short!"] as Array[String]) and seen.back() == "short!", "Enter sends what the keyboard showed: %s %s" % [sent, seen])
	check(not input.active(), "and ends the session")
	# A field that never showed a text of its own: the engine's keys are all there is.
	field.ready = false; passed = 0
	input.begin("diagnostic", "", 200, func(value): seen.append(value), func(value): sent.append(value), Callable(), Callable(), true)
	await process_frame
	headset_key(input, KEY_NONE, "q".unicode_at(0))
	await process_frame
	check(passed == 2 and input.editor.text == "q", "Without the field's text the keys are typed as before: %d %s" % [passed, input.editor.text])
	input.cancel()
	host.queue_free(); field.free()

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var host := Control.new(); root.add_child(host)
	var input := SystemInput.new(host)
	var field := Field.new()
	input.draft_source = field
	var state := {"draft": "", "submitted": ""}
	field.text = "old session"; field.revision = 4
	input.begin("file_rename", "ABC001_LR_180", 160, func(value): state.draft = value,
		func(value): state.submitted = value, Callable(), Callable(), true)
	await process_frame
	# showKeyboard copies the session text into the Android field.
	field.text = "ABC001_LR_180"; field.caret = field.text.length(); field.revision += 1
	await android_edit(field, 7, 0, "T")
	await android_edit(field, 8, 0, "B")
	await android_edit(field, 9, 2, "")
	check(state.draft == "ABC001_TB_180", "Edits at a caret moved in the system field land there: %s" % state.draft)
	await android_edit(field, 10, 0, "36")
	await android_edit(field, 12, 2, "")
	check(state.draft == "ABC001_TB_360" and input.editor.text == "ABC001_TB_360", "The 3D draft matches the system field: %s" % state.draft)
	check(input.editor.caret_column == 12, "Godot's caret follows the system field's caret")
	# Paste/clear replaces the draft; the stale system field must not undo it.
	input.set_text("file_rename", "Pasted")
	check(state.draft == "Pasted" and input.editor.text == "Pasted", "Paste/clear survives a system field holding older text: %s" % state.draft)
	await process_frame
	# The keyboard reopens with the pasted text, then the user keeps editing there.
	field.edit(0, field.text.length(), "Pasted")
	await android_edit(field, 0, 0, "1")
	check(state.draft == "1Pasted", "Editing after paste follows the reopened field: %s" % state.draft)
	field.edit(0, field.text.length(), "ABC001_TB_360")
	key(KEY_NONE, "!".unicode_at(0))
	await process_frame
	key(KEY_ENTER)
	await process_frame
	check(state.submitted == "ABC001_TB_360", "Submit saves what the system keyboard showed: %s" % state.submitted)

	# A stale field from an earlier session is never adopted before this session's text arrives.
	field.text = "stale"; field.revision = 20
	input.begin("file_rename", "Name", 160, func(value): state.draft = value,
		func(value): state.submitted = value, Callable(), Callable(), true)
	await process_frame
	key(KEY_NONE, "X".unicode_at(0))
	await process_frame
	check(state.draft == "NameX", "Without a newer system field edit Godot's own keys stand: %s" % state.draft)
	check(input.finish("file_rename", "") == "NameX", "Finish keeps Godot's draft when the field never changed")

	# The watcher attaches on first use; its first capture is the opening field.
	field.ready = false
	input.begin("file_rename", "Clip", 160, func(value): state.draft = value,
		func(value): state.submitted = value, Callable(), Callable(), true)
	await process_frame
	field.ready = true; field.text = "Clip"; field.caret = 4; field.revision = 1
	await android_edit(field, 0, 0, "A")
	check(state.draft == "AClip", "A just-attached watcher still corrects the first edit: %s" % state.draft)
	input.cancel()

	# The headset's plugin is asked through has_java_method, not Object.has_method.
	var java := JavaField.new()
	input.draft_source = java
	java.text = "Name"; java.caret = 4; java.revision = 1
	input.begin("file_rename", "Name", 160, func(value): state.draft = value,
		func(value): state.submitted = value, Callable(), Callable(), true)
	await process_frame
	await android_edit(java, 0, 0, "A")
	check(state.draft == "AName", "A registered Java method is used: %s" % state.draft)
	input.cancel()
	java.registered = false; java.text = "Name"; java.revision = 5
	input.begin("file_rename", "Name", 160, func(value): state.draft = value,
		func(value): state.submitted = value, Callable(), Callable(), true)
	await process_frame
	await android_edit(java, 0, 0, "A")
	check(state.draft == "NameA", "A plugin without the Java method keeps engine editing: %s" % state.draft)
	input.cancel()
	java.free()

	# No Android source (desktop): plain engine editing is unchanged.
	input.draft_source = null
	input.begin("file_rename", "Desk", 160, func(value): state.draft = value,
		func(value): state.submitted = value, Callable(), Callable(), true)
	await process_frame
	input.editor.caret_column = 0
	key(KEY_NONE, "Z".unicode_at(0))
	await process_frame
	check(state.draft == "ZDesk", "Desktop editing keeps the engine caret: %s" % state.draft)
	input.cancel()
	# A Chinese system keyboard commits a full-width colon into the address (PICO 4, 2026-12-08).
	input.draft_source = field
	field.ready = true; field.text = ""; field.caret = 0
	input.begin("web_home", "", 160, func(value): state.draft = value, func(value): state.submitted = value)
	await process_frame
	await android_edit(field, 0, 0, "192.168.31.185：")
	await android_edit(field, field.text.length(), 0, "8096")
	check(state.draft == "192.168.31.185:8096" and input.editor.text == state.draft, "A full-width colon in an address becomes a plain one: %s" % state.draft)
	check(input.finish("web_home", "") == "192.168.31.185:8096", "The opened address has the plain colon")
	input.draft_source = null
	input.begin("file_rename", "", 160, func(value): state.draft = value, func(value): state.submitted = value, Callable(), Callable(), true)
	await process_frame
	key(KEY_NONE, 0xFF1A)
	await process_frame
	check(state.draft == String.chr(0xFF1A), "Names keep full-width punctuation: %s" % state.draft)
	input.cancel()
	check(SystemInput.half_width("https://a.com/x：y") == "https://a.com/x：y", "A path keeps its own characters")
	field.free()

	await whole_text_replays()
	if failures.is_empty(): print("System keyboard draft checks passed: %d" % checks)
	else:
		for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
