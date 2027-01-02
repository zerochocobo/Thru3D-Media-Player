extends RefCounted
const ChineseInput := preload("res://scripts/chinese_input.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const CUSTOM_CONTEXTS := ["danmaku_query", "pc", "cloud_search", "media_server_search", "web_library_search", "web_library_title", "subtitle_filter", "subtitle_search",
	"voice-name", "background_name", "concert_hex", "scene_tag", "file_rename", "copy_folder", "playlist_name", "pose_name", "capture_name_text", "smb_name", "smb_user", "account_name", "account_username", "account_client", "archive_password"]
const OPENXR_CUSTOM_CONTEXTS := ["danmaku_query", "concert_hex", "smb_user", "file_rename", "copy_folder", "playlist_name", "scene_tag", "pose_name", "capture_name_text", "subtitle_search"]
const LATIN_CONTEXTS := ["concert_hex", "smb_user", "account_username", "account_client", "archive_password"]
## Addresses start in Latin wherever the in-app keyboard edits them.
const ADDRESS_CONTEXTS := ["danmaku_form_address", "web_browser", "web_home", "web_video", "web_library_url", "smb_host", "dlna_host", "dlna_port", "account_base", "account_host", "account_port",
	"proxy_browser_host", "proxy_browser_port", "proxy_playback_host", "proxy_playback_port", "proxy_bypass_hosts"]
## A standard engine editor supplies Unicode, selection and IME composition.
## Android's engine bridge opens the installed system keyboard; OpenXR has no
## portable keyboard API. The 3D menu displays the draft, not another key layout.
var host: Node
var editor: LineEdit
var context := ""
var generation := 0
var changed: Callable
var submitted: Callable
var cancelled: Callable
var custom := false
var current: Callable
## Android's system keyboard field holds the real draft; see SystemKeyboardDraft.kt.
var draft_source: Object
var draft_base := -1
var draft_adopted := false
## Frames left in which the field is asked for its text, after a replayed key was dropped.
var draft_frames := 0
const DRAFT_FRAMES := 4
## The hidden field the system keyboard types into; main.gd finds the session of a focused one through it.
class Field extends LineEdit:
	var session: WeakRef
	func takes(event: InputEventKey) -> bool:
		var input = session.get_ref() if session else null
		return input != null and input.replayed(event)
var mirror := preload("res://scripts/input_mirror.gd").new()
static var _origin: RegEx

## QIYU shows no system IME in VR (user, 2026-11-19: web sign-in fields took no input): every
## field uses the in-app keyboard there, without its switch to the invisible system keyboard.
static func system_keyboard_hidden() -> bool: return ChineseInput.system_ime_hidden()

static func uses_custom(tag: String) -> bool:
	if system_keyboard_hidden(): return true
	if not ChineseInput.enabled(): return false
	return tag in (OPENXR_CUSTOM_CONTEXTS if ChineseInput.is_generic_openxr() else CUSTOM_CONTEXTS)

func keyboard_id() -> String: return "text:" + str(get_instance_id())

func _init(owner: Node) -> void: host = owner

func active(tag: String = "") -> bool:
	return not context.is_empty() and (tag.is_empty() or context == tag)

static func clean(value: String, limit: int) -> String:
	return value.replace("\r", " ").replace("\n", " ").strip_escapes().left(limit)

## System keyboards commit full-width punctuation in addresses (PICO's iFlytek, 2026-12-08:
## 192.168.31.185：8096). Same length, so the caret stays; only scheme, host and port change,
## a path keeps its own characters (WebBrowserAddress.halfWidth).
static func half_width(value: String) -> String:
	if not _origin: _origin = RegEx.create_from_string("^(?:[A-Za-z][A-Za-z0-9+.-]*[:：][/／]{2})?[^/／?？#＃]*[/／?？#＃]?")
	var origin := _origin.search(value)
	if not origin: return value
	var result := ""
	for index in origin.get_end():
		var code := value.unicode_at(index)
		if code >= 0xFF01 and code <= 0xFF5E: code -= 0xFEE0
		elif code in [0x3002, 0xFF61]: code = 0x2E
		result += String.chr(code)
	return result + value.substr(origin.get_end())

func _clean(value: String) -> String:
	var text := clean(value, editor.max_length)
	return half_width(text) if context in ADDRESS_CONTEXTS else text

func begin(tag: String, value: String, limit: int, on_change: Callable, on_submit: Callable, on_cancel: Callable = Callable(), is_current: Callable = Callable(), force_system: bool = false, secret: bool = false) -> void:
	cancel()
	if not is_instance_valid(editor):
		editor = Field.new()
		editor.session = weakref(self)
		editor.name = "SystemSearchEditor"
		# Keep the native input connection visible/focusable without drawing a 2D
		# field over the XR view. The ray menu mirrors committed draft changes.
		editor.modulate.a = 0.0
		editor.mouse_filter = Control.MOUSE_FILTER_IGNORE
		editor.virtual_keyboard_show_on_focus = true
		editor.text_changed.connect(_changed)
		editor.text_submitted.connect(_submitted)
		editor.gui_input.connect(_gui_input)
		host.add_child(editor)
	context = tag; changed = on_change; submitted = on_submit; cancelled = on_cancel
	current = is_current
	custom = uses_custom(tag) and not force_system
	editor.secret = secret
	editor.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_PASSWORD if secret else LineEdit.KEYBOARD_TYPE_DEFAULT
	editor.focus_mode = Control.FOCUS_ALL
	editor.virtual_keyboard_enabled = not custom
	editor.virtual_keyboard_show_on_focus = not custom
	editor.show()
	editor.max_length = clampi(limit, 1, 4096)
	editor.text = _clean(value)
	editor.caret_column = editor.text.length()
	draft_base = -1; draft_adopted = false; draft_frames = 0
	if not custom:
		draft_base = _draft_base()
	editor.size = Vector2(640, 56)
	editor.position = (host.get_viewport().get_visible_rect().size - editor.size) * 0.5
	generation += 1
	_focus.call_deferred(generation)

func _focus(id: int) -> void:
	if id != generation or not active() or not is_instance_valid(editor) or not host.is_inside_tree(): return
	if current.is_valid() and not current.call(): cancel(); return
	if custom:
		# The ray popup owns keys; retain the standard editor's caret/selection model.
		if not _custom_alive(id): return
		var start_latin := (context in LATIN_CONTEXTS and not (context == "smb_user" and ChineseInput.is_generic_openxr())) 			or context in ADDRESS_CONTEXTS or editor.secret
		ChineseInput.open(host, keyboard_id(),
			func(operation, value): return _custom_action(operation, value) if _custom_alive(id) else false,
			func(): return _custom_alive(id),
			func(): return mirror.preview(ChineseInput.popup, editor), start_latin,
			not system_keyboard_hidden())
		return
	editor.grab_focus()
	editor.edit()

func use_system_keyboard() -> bool:
	if not active() or not is_instance_valid(editor): return false
	if current.is_valid() and not current.call(): cancel(); return false
	ChineseInput.close(keyboard_id())
	custom = false
	draft_base = _draft_base()
	editor.apply_ime()
	editor.release_focus()
	editor.virtual_keyboard_enabled = true
	editor.virtual_keyboard_show_on_focus = true
	generation += 1
	_focus.call_deferred(generation)
	return true

func _custom_alive(id: int) -> bool:
	if id != generation or not active() or not custom: return false
	if not is_instance_valid(host) or not host.is_inside_tree() or not uses_custom(context) or (current.is_valid() and not current.call()):
		cancel(); return false
	return true

func set_text(tag: String, value: String) -> void:
	if not active(tag): return
	editor.cancel_ime()
	editor.text = _clean(value)
	editor.caret_column = editor.text.length()
	# The system field still holds the old text until the keyboard reopens with this one.
	if not custom: draft_base = _draft_base(); draft_adopted = false; draft_frames = 0
	_changed(editor.text)
	if custom:
		if ChineseInput.active() and ChineseInput.popup.owner_id == keyboard_id(): ChineseInput.popup.ime.clear(); ChineseInput.popup.refresh()
		return
	# Explicit paste/clear must also replace the Android input connection's text.
	# Reopening on every edit would break the IME's composing/candidate state.
	editor.release_focus()
	generation += 1
	_focus.call_deferred(generation)

func finish(tag: String, fallback: String) -> String:
	if not active(tag): return fallback
	editor.apply_ime()
	if draft_adopted: _adopt_android_draft()
	var value := _clean(editor.text)
	_end()
	return value

func cancel(tag: String = "", notify: bool = false) -> void:
	if not active(tag): return
	var callback := cancelled
	var value := ""
	if notify and is_instance_valid(editor):
		editor.cancel_ime()
		value = clean(editor.text, editor.max_length)
	_end()
	if notify and callback.is_valid(): callback.call(value)

func _end() -> void:
	mirror.clear()
	ChineseInput.close(keyboard_id())
	context = ""; generation += 1
	custom = false
	draft_base = -1; draft_adopted = false; draft_frames = 0
	changed = Callable(); submitted = Callable(); cancelled = Callable()
	current = Callable()
	if is_instance_valid(editor):
		if editor.is_inside_tree():
			editor.cancel_ime()
			editor.release_focus()
		# Alpha alone leaves this editor in focus navigation after the session ends.
		editor.virtual_keyboard_enabled = false
		editor.focus_mode = Control.FOCUS_NONE
		editor.hide()
		editor.text = ""
	if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD): DisplayServer.virtual_keyboard_hide()

func _changed(value: String) -> void:
	if not active(): return
	# Engine keys arrive at Godot's caret; take the system field's text whenever it moved on.
	if _adopt_android_draft(): value = editor.text
	if value == editor.text and changed.is_valid(): changed.call(_clean(value))

## JGD275KN, 5Q8SF5CF: for every letter typed the engine replays the whole text, a Backspace and a key for each
## character of it. Passing all of them on took the headset from 72 frames a second to under 20 with a note of
## 78 characters. Once the field has shown its own text, those keys say nothing new: they are dropped, and the
## text is taken whole, once a frame. Enter, arrows and shortcuts are never part of a replay.
func replayed(event: InputEventKey) -> bool:
	if not active() or custom or draft_base < 0 or not is_instance_valid(editor) or not editor.has_focus() or not _replay_key(event): return false
	if not draft_adopted:
		var draft := _android_draft()
		if not draft.get("ready", false) or int(draft.revision) <= draft_base: return false
		draft_adopted = true
	# The first keys of an edit can arrive before the field reports it, so it is asked for a few frames.
	draft_frames = DRAFT_FRAMES
	_next_frame()
	return true

static func _replay_key(event: InputEventKey) -> bool:
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed: return false
	if event.keycode == KEY_BACKSPACE: return true
	if event.unicode >= 32: return true
	for code in [event.keycode, event.physical_keycode]:
		if code >= KEY_SPACE and code < KEY_SPECIAL: return true
	return event.keycode == KEY_NONE and event.physical_keycode == KEY_NONE

## process_frame comes after the frame's keys and before anything is drawn.
func _next_frame() -> void:
	var frame: Signal = host.get_tree().process_frame
	if not frame.is_connected(_draft_frame): frame.connect(_draft_frame, CONNECT_ONE_SHOT)

func _draft_frame() -> void:
	if draft_frames <= 0 or not active(): return
	draft_frames -= 1
	_take_draft()
	if draft_frames > 0 and active() and is_instance_valid(host) and host.is_inside_tree(): _next_frame()

func _take_draft() -> void:
	if _adopt_android_draft() and changed.is_valid(): changed.call(_clean(editor.text))

func _android_draft() -> Dictionary:
	if draft_source == null:
		if not OS.has_feature("android") or not Engine.has_singleton("QuestPlayer"): return {}
		draft_source = Engine.get_singleton("QuestPlayer")
	# Object.has_method cannot see a JNISingleton's Java methods on the headset.
	if not PlatformMethods.supports(draft_source, "system_keyboard_draft"): return {}
	var draft = JSON.parse_string(str(draft_source.call("system_keyboard_draft")))
	return draft if draft is Dictionary else {}

## Only edits after this session showed its text count. Until the watcher is attached its first
## capture is the field as the keyboard opens, so any revision is current.
func _draft_base() -> int:
	var draft := _android_draft()
	if draft.is_empty(): return -1
	return int(draft.revision) if draft.get("ready", false) else 0

func _adopt_android_draft() -> bool:
	if custom or draft_base < 0 or not is_instance_valid(editor): return false
	var draft := _android_draft()
	if not draft.get("ready", false) or int(draft.revision) <= draft_base: return false
	draft_adopted = true
	var text := _clean(str(draft.text))
	var replaced := text != editor.text
	if replaced: editor.text = text
	_sync_selection(draft)
	return replaced

func _sync_selection(draft: Dictionary) -> void:
	var caret := clampi(int(draft.caret), 0, editor.text.length())
	var anchor := clampi(int(draft.get("anchor", caret)), 0, editor.text.length())
	editor.caret_column = caret
	if anchor != caret: editor.select(mini(anchor, caret), maxi(anchor, caret))
	else: editor.deselect()

func tick(delta: float) -> void:
	if not mirror.present(): return
	if active() and not custom and draft_base >= 0 and mirror.poll_due(delta):
		var draft := _android_draft()
		# A selection-only update must never bring back text from another field.
		if draft.get("ready", false) and int(draft.revision) > draft_base and _clean(str(draft.text)) == editor.text:
			_sync_selection(draft)
	mirror.tick(delta, editor if active() else null)

func _submitted(_value: String) -> void:
	if not active(): return
	if draft_adopted: _take_draft() # Enter can arrive in the same frame as the last letters
	if not active(): return
	var callback := submitted
	var value := finish(context, editor.text)
	if callback.is_valid(): callback.call(value)

func _gui_input(event: InputEvent) -> void:
	if not active() or not event.is_action_pressed("ui_cancel"): return
	if editor.has_ime_text(): return # The first Escape belongs to composition.
	editor.accept_event()
	cancel("", true)

func _custom_action(operation: String, value: String) -> bool:
	if not active() or not custom: return false
	match operation:
		"close": cancel("", true); return true
		"system_keyboard": return use_system_keyboard()
		"enter": _submitted(editor.text); return true
		"text", "backspace":
			var start := editor.get_selection_from_column() if editor.has_selection() else editor.caret_column
			var end := editor.get_selection_to_column() if editor.has_selection() else editor.caret_column
			if operation == "text" and editor.text.length() - (end - start) + value.length() > editor.max_length: return false
			if operation == "backspace" and start == end: start = maxi(0, start - 1)
			var replacement := clean(value, editor.max_length) if operation == "text" else ""
			editor.text = editor.text.left(start) + replacement + editor.text.substr(end)
			editor.deselect(); editor.caret_column = start + replacement.length()
			_changed(editor.text)
		"left", "right":
			editor.caret_column = clampi(editor.caret_column + (-1 if operation == "left" else 1), 0, editor.text.length())
			editor.deselect()
	return true
