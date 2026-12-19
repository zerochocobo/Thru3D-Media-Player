extends RefCounted
## PC virtual keys use the same US layout as PcKeyboard.kt. Modifiers are
## selected locally. A whole chord is sent on the next key, never across frames.
const KEYS := preload("res://scripts/library_menu.gd").KEYS
const SYMBOLS := preload("res://scripts/library_menu.gd").SYMBOLS
const SPECIAL := [["Esc",0x1b],["Tab",0x09],["Ctrl",0xa2],["Alt",0xa4],["Win",0x5b],
	["←",0x25],["↑",0x26],["↓",0x28],["→",0x27],["Del",0x2e]]
const MODIFIERS := [0xa2,0xa4,0x5b]
const SHIFT := 0xa0
const FUNCTION := 300
const COMMAND := 320
const PASTE := 340
const PINYIN := 341
const COMBINATIONS := 342
const PUNCTUATION := [0xba,0xbb,0xbc,0xbd,0xbe,0xbf,0xc0,0xdb,0xdc,0xdd,0xde]
const PLAIN := ";=,-./`[\\]'"
const SHIFTED := ":+<_>?~{|}\""
var selected := []
var combinations := false
var send: Callable
var pinyin: bool

func _init(transmit: Callable, chinese: bool) -> void:
	send = transmit
	pinyin = chinese

func draw(menu: Node3D) -> void:
	for i in 12:
		menu._button(FUNCTION+i,"F%d" % (i+1),Vector2((i-5.5)*.101,.236),Vector2(.093,.066))
	for i in SPECIAL.size():
		var item: Array = SPECIAL[i]
		menu._button(COMMAND+i,item[0],Vector2((i-4.5)*.121,.158),Vector2(.111,.072),true,"",selected.has(item[1]))
	var rows: Array = SYMBOLS if menu.symbols else KEYS
	for row in 4:
		for col in 10:
			var key: String = rows[row][col]
			menu._button(menu.KEY+row*10+col,key.to_upper() if menu.shift else key,
				Vector2((col-4.5)*.121,.075-row*.083),Vector2(.111,.074))
	menu._icon_key(2,"keyboard_shift",Vector2(-.536,-.276),Vector2(.128,.085),true,menu.shift)
	menu._button(3,"ABC" if menu.symbols else "#+=",Vector2(-.378,-.276),Vector2(.16,.085))
	menu._button(5,"␣",Vector2(-.12,-.276),Vector2(.325,.085))
	menu._icon_key(4,"keyboard_backspace",Vector2(.132,-.276),Vector2(.15,.085))
	menu._icon_key(6,"keyboard_enter",Vector2(.304,-.276),Vector2(.165,.085),true,true)
	menu._button(PASTE,menu.I18n.t("Paste"),Vector2(.50,-.276),Vector2(.20,.085))
	var x := (.35 if pinyin else .305) if menu.allow_system else 0.0
	var size := Vector2(.50 if pinyin else .59,.085)
	menu._button(COMBINATIONS,menu.I18n.t("Combinations"),Vector2(-x,-.414),size,true,"",combinations)
	if menu.allow_system:
		if pinyin: menu._button(PINYIN,"中",Vector2(0,-.414),Vector2(.16,.085))
		menu._button(menu.SYSTEM_KEYBOARD,menu.I18n.t("System input method"),Vector2(x,-.414),size)

func clear_modifiers(menu: Node3D, redraw := false) -> void:
	if not redraw and selected.is_empty() and not menu.shift: return
	selected.clear()
	menu.shift = false
	menu.refresh()

func activate(menu: Node3D, target: int) -> void:
	if target == COMBINATIONS:
		combinations = not combinations
		if combinations: menu.refresh()
		else: clear_modifiers(menu,true)
		return
	if target == PINYIN and pinyin:
		menu._send("pinyin")
		return
	if target == PASTE:
		if not combinations: clear_modifiers(menu)
		menu._send("paste")
		return
	if target == 2:
		menu.shift = not menu.shift
		menu.refresh()
		return
	if target == 3:
		menu.symbols = not menu.symbols
		menu.refresh()
		return
	var code := 0
	var shift: bool = menu.shift
	if target >= COMMAND and target < COMMAND + SPECIAL.size():
		code = SPECIAL[target-COMMAND][1]
		if code in MODIFIERS:
			if not selected.has(code):
				selected.append(code)
				menu.refresh()
				return
			selected.erase(code)
			if combinations:
				menu.refresh()
				return
			# In one-shot mode tap twice to send the modifier itself, e.g. Win.
	elif target >= FUNCTION and target < FUNCTION + 12: code = 0x70 + target - FUNCTION
	elif target >= menu.KEY and target < menu.KEY + 40:
		var index: int = target - menu.KEY
		var letter: String = (SYMBOLS if menu.symbols else KEYS)[index/10][index%10]
		if selected.is_empty() and not (combinations and shift):
			menu._send("text",letter.to_upper() if shift else letter)
			if shift: menu.shift = false; menu.refresh()
			return
		var digit := ")!@#$%^&*(".find(letter)
		if digit >= 0: code = 0x30 + digit; shift = true
		elif SHIFTED.contains(letter): code = PUNCTUATION[SHIFTED.find(letter)]; shift = true
		elif PLAIN.contains(letter): code = PUNCTUATION[PLAIN.find(letter)]
		else: code = letter.to_upper().unicode_at(0)
	else: code = {4:0x08,5:0x20,6:0x0d,12:0x25,13:0x27}.get(target,0)
	if not code: return
	# Keep only the UI selection between chords. Each key releases every modifier on the PC.
	var chord := selected.duplicate()
	if shift: chord.push_front(SHIFT)
	for modifier in chord: send.call(3,modifier,1)
	send.call(3,code,1)
	send.call(3,code,0)
	chord.reverse()
	for modifier in chord: send.call(3,modifier,0)
	if not combinations: clear_modifiers(menu, code in MODIFIERS)
