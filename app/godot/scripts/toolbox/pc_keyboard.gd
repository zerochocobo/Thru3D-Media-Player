extends RefCounted
## A compact US keyboard. The stream uses the same virtual key codes as PcKeyboard.kt.
## Command is Meta, Option is Alt. Only the panel keeps modifiers between chords.
const UNIT := 0.110
const PANEL_WIDTH := 16 * UNIT + 0.08
const FUNCTION := 300
const COMMAND := 320
const PASTE := 340
const PINYIN := 341
const COMBINATIONS := 342
const WINDOWS := 343
const MAC := 344
const CAPS := 345
const RIGHT_SHIFT := 346
const SHIFT := 0xa0
const SPECIAL := [
	["Esc",0x1b],["Tab",0x09],["Ctrl",0xa2],["Alt",0xa4],["Win",0x5b],
	["←",0x25],["↑",0x26],["↓",0x28],["→",0x27],["Del",0x2e],
	["Home",0x24],["PgUp",0x21],["PgDn",0x22],["End",0x23],
	["Ctrl",0xa3],["Alt",0xa5],["Win",0x5c]]
const MAC_LABELS := {2:"Control", 3:"Option", 4:"Cmd", 15:"Option", 16:"Cmd"}
const MODIFIERS := [0xa2,0xa4,0x5b,0xa3,0xa5,0x5c]
const KEYS := "1234567890qwertyuiopasdfghjkl;zxcvbnm,./`-=[]\\'"
const SYMBOLS := "0123456789;=,-./`[\\]'"
const SHIFTED := ")!@#$%^&*(:+<_>?~{|}\""
const PUNCTUATION := [0xba,0xbb,0xbc,0xbd,0xbe,0xbf,0xc0,0xdb,0xdc,0xdd,0xde]
var selected := []
var combinations := false
var caps := false
var shift_key := SHIFT
var send: Callable
var pinyin: bool
var mac: bool

func _init(transmit: Callable, chinese: bool, mac_layout := false) -> void:
	send = transmit
	pinyin = chinese
	mac = mac_layout

# Coordinates in key widths, left to right. Keep the same pitch on both platforms.
func _key(menu: Node3D, target: int, label: String, x: float, row: int, width := 1.0, active := false) -> void:
	var y := .225 if row == 0 else .129 - (row - 1) * .095
	var centre := Vector2((x + width * .5 - 8) * UNIT, y)
	var size := Vector2(width * UNIT - .010, .070 if row == 0 else .083)
	if target == 4:
		menu._icon_key(target,"keyboard_backspace",centre,size)
	else:
		menu._button(target,label,centre,size,true,"",active)

func _special(menu: Node3D, index: int, x: float, row: int, width := 1.0) -> void:
	var item: Array = SPECIAL[index]
	var label: String = MAC_LABELS.get(index,item[0]) if mac else item[0]
	if label == "Cmd" and menu.ui_font().has_char(0x2318): label = "⌘ Cmd"
	_key(menu,COMMAND+index,label,x,row,width,selected.has(item[1]))

func _printable(menu: Node3D, row: int, x: float, keys: String) -> void:
	for key in keys:
		var symbol := SYMBOLS.find(key)
		var label := key.to_upper()
		if symbol >= 0: label = SHIFTED[symbol] if menu.shift else key + "  " + SHIFTED[symbol]
		var width := 1.5 if key == "\\" else 1.0
		_key(menu,menu.KEY+KEYS.find(key),label,x,row,width)
		x += width

func draw(menu: Node3D) -> void:
	_special(menu,0,0,0,1.25)
	for i in 12:
		_key(menu,FUNCTION+i,"F%d" % (i+1),2 + i + floori(i / 4.0) * .5,0)
	for row in 5: _special(menu,9+row,15,row)

	_printable(menu,1,0,"`1234567890-=")
	_key(menu,4,"",13,1,2)
	_special(menu,1,0,2,1.5)
	_printable(menu,2,1.5,"qwertyuiop[]\\")
	_key(menu,CAPS,"Caps Lock",0,3,1.75,caps)
	_printable(menu,3,1.75,"asdfghjkl;'")
	_key(menu,6,"Return" if mac else "Enter",12.75,3,2.25,true)
	_key(menu,2,"Shift",0,4,2.25,menu.shift and shift_key == SHIFT)
	_printable(menu,4,2.25,"zxcvbnm,./")
	_key(menu,RIGHT_SHIFT,"Shift",12.25,4,1.75,menu.shift and shift_key != SHIFT)
	_special(menu,6,14,4)
	var modifiers := [2,3,4,16,15] if mac else [2,4,3,15,14]
	for i in 3: _special(menu,modifiers[i],1.5*i,5,1.5)
	_key(menu,5,"Space",4.5,5,5.5)
	for i in 2: _special(menu,modifiers[3+i],10+1.5*i,5,1.5)
	for i in 3: _special(menu,[5,7,8][i],13+i,5)

	var y := -.407
	menu._button(WINDOWS,"Windows",Vector2(-.737,y),Vector2(.276,.085),true,"",not mac)
	menu._button(MAC,"Mac",Vector2(-.482,y),Vector2(.214,.085),true,"",mac)
	menu._button(PASTE,menu.I18n.t("Paste"),Vector2(-.214,y),Vector2(.226,.085))
	menu._button(COMBINATIONS,menu.I18n.t("Combinations"),Vector2(.086,y),Vector2(.346,.085),true,"",combinations)
	if menu.allow_system:
		if pinyin: menu._button(PINYIN,"中",Vector2(.367,y),Vector2(.124,.085))
		menu._button(menu.SYSTEM_KEYBOARD,menu.I18n.t("System input method"),Vector2(.66 if pinyin else .59,y),Vector2(.43 if pinyin else .57,.085))

func clear_modifiers(menu: Node3D, redraw := false) -> void:
	if not redraw and selected.is_empty() and not menu.shift: return
	selected.clear()
	menu.shift = false
	menu.refresh()

func activate(menu: Node3D, target: int) -> void:
	if target in [WINDOWS,MAC]:
		if mac == (target == MAC): return
		mac = target == MAC
		menu._send("layout","mac" if mac else "windows")
		clear_modifiers(menu,true)
		return
	if target == CAPS:
		# Text is sent as Unicode. Keep Caps local so closing the panel can't leave it on remotely.
		caps = not caps
		menu.refresh()
		return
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
	if target in [2,RIGHT_SHIFT]:
		var next := SHIFT if target == 2 else 0xa1
		menu.shift = not menu.shift or shift_key != next
		shift_key = next
		menu.refresh()
		return
	var code := 0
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
	elif target >= menu.KEY and target < menu.KEY + KEYS.length():
		var key := KEYS[target-menu.KEY]
		var symbol := SYMBOLS.find(key)
		if selected.is_empty() and not (combinations and menu.shift):
			var text := key.to_upper() if menu.shift != caps else key
			if symbol >= 0 and menu.shift: text = SHIFTED[symbol]
			menu._send("text",text)
			if menu.shift: menu.shift = false; menu.refresh()
			return
		code = PUNCTUATION[symbol-10] if symbol >= 10 else key.to_upper().unicode_at(0)
	else: code = {4:0x08,5:0x20,6:0x0d,12:0x25,13:0x27}.get(target,0)
	if not code: return
	var chord := selected.duplicate()
	if menu.shift: chord.push_front(shift_key)
	for modifier in chord: send.call(3,modifier,1)
	send.call(3,code,1)
	send.call(3,code,0)
	chord.reverse()
	for modifier in chord: send.call(3,modifier,0)
	if not combinations: clear_modifiers(menu, code in MODIFIERS)
