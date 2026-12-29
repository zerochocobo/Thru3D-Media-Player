extends RefCounted
## The settings page for choosing ears. It opens in silence with one sentence, a picture and one button: the player
## finds the right ears by asking 28 times whether a knock is in front or behind (sound_ears_test.gd), tells the outcome
## and how to undo it. Whoever likes to choose presses a card below: those ears are used and heard at once, in front, on
## the right, behind and on the left. During the questions nothing shows whose ears are heard or where the sound is, and
## an answer counts only after a knock. Right after them presses do nothing for a moment: whoever pressed Stop or Can't
## tell once too often would hit a card and change the ears unawares.
## Drawn into the library's settings in both layouts. Nothing else is heard while the page is open.
const SoundEars := preload("res://scripts/sound_ears.gd")
const EarsTest := preload("res://scripts/sound_ears_test.gd")
const Art := preload("res://scripts/sound_ears_art.gd")
const SoundField := preload("res://scripts/sound_field.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const I18n := preload("res://scripts/i18n.gd")
const PAGE := "ears"
const KEY := "sound_ears_page"          # Buttons of the page, and for the app: open or closed.
const FIND := "find"
const AFRESH := "afresh"
const AGAIN := "again"
const REPLAY := "replay"
const SURROUND := "surround"
const MORE := "more"
const STOP := "stop"
const DONE := "done"
const UNDO := "undo"

const HOME := "home"
const LISTEN := "listen"
const ASK := "ask"
const RESULT := "result"

const STEPS := 24                       # Knocks round the head (native/mpv/room_sound.h, ears_round).
const KNOCK_BYTES := 8192 * 4
const ROUND := [0, 6, 12, 18]           # In front, on the right, behind, on the left.
const ROUNDS := 2
const PLACE_SECONDS := 1.0
const KNOCKS := 3
const KNOCK_SECONDS := 0.22
const AGAIN_SECONDS := 1.7
const REPEATS := 6
const PRESSED_SECONDS := 0.3
const PAUSE_SECONDS := 0.35
const WAVE_SECONDS := 0.16
const SETTLE_SECONDS := 0.6
const ROVING_DB := 3.0                  # So that loudness does not give the place away.

const RING := Vector2(0.20, 0.13)
const RING_Y := 0.09

var menu: Node3D
var test := EarsTest.new()
var mode := HOME
var playing := false                    # Listening: while it knocks.
var _open := false
var _before := SoundEars.STANDARD       # In use when the questions began.
var _by_test := ""                      # Taken because of a test, not chosen by hand.
var _instead := SoundEars.STANDARD      # What that replaced.
var _untold := false                    # The last answer was given and the page left before the outcome was seen.
var _taken_back := false                # The last test took them back.
var _settle := 0.0
var _heard := false                     # The place asked about, at least once.
var _stale := false
var _clock := 0.0
var _knock := 0
var _said := ""
var _silent := false                    # Asked often enough: the next one only on request.
var _since := 9.0                       # Seconds since the last knock.
var _sounds := {}
var _player: AudioStreamPlayer
var _dot: Node3D
var _waves: MeshInstance3D
var _dice := RandomNumberGenerator.new()

func _init(library: Node3D) -> void: menu = library

func shown() -> bool:
	return menu.visible and menu.section == menu.Section.SETTINGS and menu.settings_page == PAGE and not menu.archives.browsing

static func name_of(ears: String) -> String:
	return I18n.t("Standard") if ears == SoundEars.STANDARD else I18n.t("Ears %d") % SoundEars.EARS.find(ears)

static func link(settings: Dictionary) -> Dictionary:
	return {"title": I18n.t(SoundEars.TITLE), "detail": name_of(str(settings[SoundEars.KEY])), "icon": "next", "settings_page": PAGE, "under": SoundEars.HINT}

func _ready() -> bool: return _sounds.size() == SoundEars.EARS.size()

func _chosen() -> String:
	return SoundEars.normalize(menu.settings_provider.call().get(SoundEars.KEY)) if menu.settings_provider.is_valid() else SoundEars.STANDARD

func _use(ears: String) -> void:
	if ears != _chosen(): menu.setting_changed.emit(SoundEars.KEY, ears)

## True for the page's own buttons.
func choose(key: String, value: Variant) -> bool:
	if key != KEY: return false
	if not _open or (_settle > 0.0 and mode != ASK): return true
	match value:
		FIND:
			if not test.running() or test.asked == 0: test.clear()
			_ask()
		AFRESH: test.clear(); _ask()
		MORE: _ask()
		EarsTest.FRONT, EarsTest.BEHIND, EarsTest.UNSURE: _answer(value)
		AGAIN: if mode == ASK and _said.is_empty() and _heard: _knock = 0; _clock = 0.0; _silent = false
		STOP: back()
		DONE: _go(HOME); menu.close_settings_page()
		UNDO: _use(_before if _chosen() != _before else SoundEars.STANDARD); _by_test = ""; _go(HOME)
		REPLAY: _go(LISTEN); playing = true
		SURROUND: menu.setting_changed.emit(SoundField.KEY, SoundField.SURROUND)
		_:
			if value in SoundEars.EARS and mode != ASK:
				if value != _chosen(): _by_test = ""
				_use(value); _go(LISTEN); playing = true
	return true

## Back from the questions is back to the page they were started from. What was answered is kept.
func back() -> bool:
	if not _open or mode != ASK: return false
	if not _said.is_empty(): test.answer(_said); _said = ""
	if test.running(): _go(HOME)
	else: _finish()
	_settle = SETTLE_SECONDS
	menu.refresh()
	return true

func _go(to: String) -> void:
	mode = to; playing = false; _said = ""; _silent = false; _heard = false; _knock = 0; _clock = -PAUSE_SECONDS; _since = 9.0
	if is_instance_valid(_player): _player.stop(); _player.volume_db = -ROVING_DB * 0.5

func _ask() -> void:
	_before = _chosen(); test.favoured = _before
	if not test.running(): test.start()
	_go(ASK); _rove()

func _finish() -> void:
	_go(RESULT); _taken_back = false; _settle = SETTLE_SECONDS
	if test.best != SoundEars.STANDARD:
		if _chosen() != test.best:
			if _by_test.is_empty(): _instead = _chosen()
			_by_test = test.best; _use(test.best)
	elif not test.lost and _chosen() == _by_test and test.compared(_by_test) and _instead != _by_test:
		_taken_back = true; _by_test = ""; _use(_instead)

## Not while Restart or Close app waits for its second press: drawing anew would take it back.
func _show() -> void:
	_stale = menu.app_actions.in_use()
	if not _stale: menu.refresh()

func _rove() -> void:
	if is_instance_valid(_player): _player.volume_db = _dice.randf_range(-ROVING_DB, 0.0)

func _answer(said: String) -> void:
	if mode != ASK or not _said.is_empty() or not _heard: return
	_said = said; _clock = 0.0
	if is_instance_valid(_player): _player.stop()

## Between frames of the library, whatever it shows.
func tick(delta: float) -> void:
	if shown() != _open:
		if _open: _leave()
		else: _enter()
	if not _open: return
	_settle -= delta
	if _stale: _show()
	var waiting := not _ready()
	for each in SoundEars.EARS.size() if waiting else 0:
		if _sounds.has(SoundEars.EARS[each]): continue
		var made: PackedByteArray = SoundEars.take(menu.platform, each)
		if made.size() == STEPS * KNOCK_BYTES: _sounds[SoundEars.EARS[each]] = _streams(made)
	if not _ready(): return
	if waiting and mode != HOME: _show()
	delta = minf(delta, 0.1); _clock += delta; _since += delta
	if mode == LISTEN and playing: _tick_listen()
	elif mode == ASK: _tick_ask()
	if is_instance_valid(_waves): _waves.visible = _since < WAVE_SECONDS

func _tick_listen() -> void:
	if _knock == ROUNDS * ROUND.size() * KNOCKS:
		if _clock >= ROUNDS * ROUND.size() * PLACE_SECONDS: playing = false; _show()
	elif _clock >= _knock / KNOCKS * PLACE_SECONDS + _knock % KNOCKS * KNOCK_SECONDS:
		_say(_chosen(), ROUND[_knock / KNOCKS % ROUND.size()]); _knock += 1; _place_dot()

func _tick_ask() -> void:
	if not _said.is_empty():
		if _clock < PRESSED_SECONDS: return
		test.answer(_said)
		if test.running(): _go(ASK); _rove()
		else: _said = ""; _finish()
		menu.refresh()
	elif _knock < KNOCKS * REPEATS:
		if _clock >= _knock / KNOCKS * AGAIN_SECONDS + _knock % KNOCKS * KNOCK_SECONDS: _say(test.question.ears, test.question.step); _knock += 1; _heard = true
	elif not _silent and _clock >= REPEATS * AGAIN_SECONDS: _silent = true; menu.refresh()

func _enter() -> void:
	# A second press on the row that opened it would hit a card.
	_open = true; _go(HOME); _settle = SETTLE_SECONDS
	if _untold: _untold = false; _finish(); menu.refresh()
	menu.setting_changed.emit(KEY, true)
	for each in SoundEars.EARS.size(): SoundEars.prepare(menu.platform, each)
	if not is_instance_valid(_player): _player = AudioStreamPlayer.new(); menu.add_child(_player)

func _leave() -> void:
	if mode == ASK and not _said.is_empty(): test.answer(_said); _untold = not test.running()
	_open = false; _stale = false; _go(HOME); _sounds.clear()
	menu.setting_changed.emit(KEY, false)

func _streams(made: PackedByteArray) -> Array:
	return range(STEPS).map(func(step: int) -> AudioStreamWAV:
		var knock := AudioStreamWAV.new()
		knock.format = AudioStreamWAV.FORMAT_16_BITS; knock.stereo = true; knock.mix_rate = 48000
		knock.data = made.slice(step * KNOCK_BYTES, (step + 1) * KNOCK_BYTES)
		return knock)

func _say(ears: String, step: int) -> void:
	if not is_instance_valid(_player) or not _sounds.has(ears): return
	_player.stream = _sounds[ears][step]; _player.play(); _since = 0.0

# What is drawn. Metres, from the middle of the panel.

func draw() -> void:
	menu.choices.begin(PAGE)
	_dot = null; _waves = null
	if mode == ASK: _draw_question(); return
	var left: float = menu._row_x() - menu._row_width() * 0.5; var right: float = left + menu._row_width()
	var wide: bool = menu._row_width() > 1.4
	var board := 0.76 if wide else 0.56; var words := left + board + (0.05 if wide else 0.04)
	_plate(Rect2(left, -0.09, board, 0.45), _well(), 11, 0.022)
	if mode == RESULT and not test.lost: _draw_score(left + 0.04, board - 0.08)
	else: _draw_listener(left + board * 0.5, board)
	var chosen := _chosen(); var main := ""; var body := ""; var label := I18n.t("Done"); var action := DONE; var others: Array = []
	var small: Array = []; var begun: bool = test.running() and test.asked > 0
	match mode:
		HOME:
			action = FIND; label = I18n.t("Continue (%d left)") % test.left() if begun else I18n.t("Find the right ears for me")
			if _stereo():
				# Nothing to find before that is changed, so that comes first.
				action = SURROUND; label = I18n.t("Use “Virtual surround”")
				main = I18n.t("“Stereo only” is on now")
				body = I18n.t("Sound then comes only from the left and the right, and other ears change nothing. With “Virtual surround”, 5.1 and 7.1 films sound from in front and behind too.")
			elif begun:
				main = I18n.t("You are not through yet")
				body = I18n.t("Your answers so far are kept. If someone else is wearing the headset now, start from the beginning.")
				others = [[AFRESH, I18n.t("Start from the beginning")]]
			else:
				main = I18n.t("Everyone's ears are different")
				body = I18n.t("With other ears, the same sound seems to come from another place. With ears that suit you better, you mix up front and behind a little less.")
				body += "\n" + I18n.t("It matters for films with 5.1 or 7.1 sound, and for every film with “Match the scene”.")
				small = [I18n.t("About 2 minutes: 28 knocks, and each time you only say whether it is in front or behind."), I18n.t("Rather not? Standard is fine. The difference is usually small.")]
		LISTEN:
			main = I18n.t("Now using: %s") % name_of(chosen); label = I18n.t("Done, use %s") % name_of(chosen)
			body = I18n.t("Preparing…") if not _ready() else I18n.t("It knocks in front, on the right, behind and on the left. Listen to front and behind: the clearer they differ, the better these ears suit you.") if playing \
				else I18n.t("Could you tell front from behind? Then keep them. If not, try another one, or let the player find one for you.")
			others = [[REPLAY, I18n.t("Listen once more")], [FIND, I18n.t("Continue (%d left)") % test.left() if begun else I18n.t("Find some for me")]]
		RESULT:
			others = [[MORE, I18n.t("Test again")]]
			if test.lost:
				main = I18n.t("Can't tell front from behind? That's common")
				body = I18n.t("Many people can't with a sound like this. Other ears would change little, so Standard is fine. If you heard no knocks at all, turn up the volume and test again.")
			elif test.best != SoundEars.STANDARD:
				main = I18n.t("This time you heard better with %s") % name_of(test.best)
				body = I18n.t("You are using them already, so nothing had to change.") if _before == test.best else I18n.t("They are in use now. Some of it can be chance; testing again makes it surer.")
				if _before != test.best: others.push_front([UNDO, I18n.t("Back to %s") % name_of(_before)])
			elif _taken_back:
				main = I18n.t("Changed back to %s") % name_of(chosen)
				body = (I18n.t("Over all tests together, %s were not clearly better after all.") if test.rounds > 1 else I18n.t("This time %s were not clearly better.")) % name_of(_before)
				if test.rival != _before and test.ahead(): body += "\n" + I18n.t("%s did better, but not by enough to be sure. It can be chance.") % name_of(test.rival)
				others.push_front([UNDO, I18n.t("Back to %s") % name_of(_before)])
			else:
				main = I18n.t("Stay with Standard") if chosen == SoundEars.STANDARD else I18n.t("None is clearly better than Standard")
				body = I18n.t("%s did better, but not by enough to be sure. It can be chance.") % name_of(test.rival) if test.ahead() else I18n.t("With %s you did not hear better.") % name_of(test.rival)
			if test.best == SoundEars.STANDARD and chosen != SoundEars.STANDARD and not _taken_back:
				body += "\n" + I18n.t("You are using %s and can keep them.") % name_of(chosen)
				label = I18n.t("Done, use %s") % name_of(chosen)
				others.push_front([UNDO, I18n.t("Switch to Standard")])
	if _stereo() and mode != HOME: body += "\n" + I18n.t("“Stereo only” is on now, so films do not change yet.")
	var y := 0.032
	for each in small: y = _words(each, words, y, right - words, 17, y + 0.092, menu.MUTED) - 0.004
	var under := _words(main, words, 0.357, right - words, 24, 0.075, UiTheme.color("text"), true)
	_words(body, words, under - 0.016, right - words, 20, under - 0.016 - 0.136, UiTheme.color("text"))
	_press(action, label, Rect2(words, 0.0425, right - words, 0.085), 18, "primary")
	var each: float = (right - words - 0.02 * (others.size() - 1)) / maxi(1, others.size())
	for index in others.size(): _press(others[index][0], others[index][1], Rect2(words + index * (each + 0.02), -0.0525, each, 0.075), 18)
	_draw_cards(left, right - left, chosen)

## Both ears hear the same then, whatever ears are chosen.
func _stereo() -> bool:
	return menu.settings_provider.is_valid() and menu.settings_provider.call().get(SoundField.KEY) == SoundField.STEREO

func _draw_cards(left: float, width: float, chosen: String) -> void:
	var count: int = SoundEars.EARS.size(); var gap := 0.016 if width > 1.4 else 0.012
	var each := (width - gap * (count - 1)) / count
	_words(I18n.t("Or choose for yourself: press one to use it and hear it. The pictures are only symbols."), left, -0.108, width, 18, 0.036, UiTheme.color("text"), true)
	_words(I18n.t("Default, for everyone"), left, -0.170, each, 16, 0.030, menu.MUTED, false, true)
	var rest := left + each + gap; var title := I18n.t("Ears of four real people")
	var room := minf(menu.text_width(title, 16) + 0.05, width - each - gap)
	_words(title, rest, -0.170, width - each - gap, 16, 0.030, menu.MUTED, false, true)
	for end in [rest, left + width - (width - each - gap - room) * 0.5]:
		_plate(Rect2(end, -0.184, (width - each - gap - room) * 0.5, 0.003), Color(menu.MUTED, 0.5), 11, 0.0)
	for index in count:
		var ears: String = SoundEars.EARS[index]; var used := ears == chosen
		var button := _press(ears, "", Rect2(left + index * (each + gap), -0.42, each, 0.21), 18, "selected" if used else "")
		button.node.material_override.set_shader_parameter("corner_radius", 0.022)
		_picture(Art.ear(ears), Vector2(0, 0.045), Vector2.ONE * 0.105, 15, Color.WHITE, button.node)
		var ink: Color = button.foreground
		var picked: bool = ears == test.best and ears != SoundEars.STANDARD and not test.running()
		var words: Label3D = menu._label(I18n.t("%s · test pick") % name_of(ears) if picked else name_of(ears), Vector3(0, -0.030, 0.004), 18, button.node)
		words.render_priority = 15; words.modulate = ink
		if used: words.font = menu.ui_bold_font()
		menu._fit_label(words, each - 0.02)
		var state: Label3D = menu._label(I18n.t("In use") if used else I18n.t("Use and listen"), Vector3(0.014, -0.074, 0.004), 16, button.node)
		state.render_priority = 15; state.modulate = ink if used else menu.MUTED
		menu._fit_label(state, each - 0.06)
		var long: float = state.font.get_string_size(state.text, HORIZONTAL_ALIGNMENT_LEFT, -1, state.font_size).x * state.pixel_size
		_sign("check" if used else "play", Vector3(0.014 - long * 0.5 - 0.018, -0.074, 0.004), 0.022 if used else 0.018, state.modulate, button.node)

## Seen from behind, in front of a screen: as the user sits.
func _draw_listener(x: float, board: float) -> void:
	var quiet: Color = _well().lerp(UiTheme.color("text"), 0.42)
	var size := Vector2(0.42, 0.28)
	_picture(Art.ring(false), Vector2(x, RING_Y), size, 12, quiet)
	_screen(Vector2(x, 0.302), Vector2(0.17, 0.086))
	_picture(Art.listener(), Vector2(x, 0.202 - 0.115), Vector2(0.276, 0.23), 13)
	_picture(Art.ring(true), Vector2(x, RING_Y), size, 14, quiet)
	var side := board * 0.5 - 0.060
	if mode == HOME:
		_picture(Art.astray(), Vector2(x, RING_Y), size, 15, menu.ACCENT)
		_glow(Vector2(x, RING_Y + RING.y), menu)
		_plate(Rect2(x - 0.025, RING_Y - RING.y - 0.025, 0.05, 0.05), _well(), 15, 0.025)
		_picture(Art.dashes(), Vector2(x, RING_Y - RING.y), Vector2.ONE * 0.054, 16, menu.ACCENT)
		_words("?", x - 0.03, RING_Y - RING.y + 0.0165, 0.06, 18, 0.04, menu.ACCENT, true, true)
		_words(I18n.t("The sound is in front"), x + 0.048, 0.250, side, 16, 0.036, UiTheme.color("text"), true)
		_words(I18n.t("but seems to be behind"), x + 0.048, -0.046, side, 16, 0.036, UiTheme.color("text"), true)
		return
	for at in 4: _plate(Rect2(_on_ring(ROUND[at]) - Vector2.ONE * 0.013, Vector2.ONE * 0.026), quiet, 16, 0.013)
	_words(I18n.t("In front"), x + 0.048, 0.250, side, 16, 0.036, UiTheme.color("text"))
	_words(I18n.t("Behind"), x + 0.048, -0.046, side, 16, 0.036, UiTheme.color("text"))
	for spec in [[-RING.x, "Left"], [RING.x, "Right"]]:
		_plate(Rect2(x + spec[0] - 0.040, 0.026, 0.080, 0.036), _well(), 15, 0.004)
		_words(I18n.t(spec[1]), x + spec[0] - 0.079, 0.060, 0.158, 16, 0.034, UiTheme.color("text"), false, true)
	if mode != LISTEN: return
	_dot = Node3D.new(); _dot.name = "SoundDot"
	# It moves with every place, which must not repaint the menu's layers.
	_dot.set_meta("menu_eye_buffer", true)
	menu.add_child(_dot); menu._decorations.append(_dot)
	_glow(Vector2.ZERO, _dot)
	_place_dot()

func _on_ring(step: int) -> Vector2:
	var board := 0.76 if menu._row_width() > 1.4 else 0.56
	return Vector2(menu._row_x() - menu._row_width() * 0.5 + board * 0.5, RING_Y) + Vector2(sin(TAU * step / STEPS), cos(TAU * step / STEPS)) * RING

func _place_dot() -> void:
	if not is_instance_valid(_dot): return
	_dot.visible = playing
	var at := _on_ring(ROUND[maxi(0, _knock - 1) / KNOCKS % ROUND.size()])
	_dot.position = Vector3(at.x, at.y, 0.012)

func _draw_score(left: float, width: float) -> void:
	_words(I18n.t("With which ears you heard better"), left, 0.335, width, 18, 0.05, UiTheme.color("text"), true)
	var sets := [SoundEars.STANDARD, test.rival]
	if _before not in sets and test.compared(_before): sets.append(_before)
	var y := 0.235 if sets.size() == 2 else 0.255
	for ears in sets:
		var right := test.right(ears); var asked := test.answers(ears)
		var told: Label3D = menu._label(I18n.t("%d of %d right") % [right, asked], Vector3(left + width, y, 0.004), 18)
		told.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var known: Label3D = menu._label(name_of(ears), Vector3(left, y, 0.004), 18)
		known.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		for each in [told, known]: each.modulate = UiTheme.color("text"); menu._fit_label(each, width * 0.48)
		_plate(Rect2(left, y - 0.048, width, 0.018), menu._card_fill(), 12, 0.009)
		if right > 0: _plate(Rect2(left, y - 0.048, width * right / asked, 0.018), menu.ACCENT, 13, 0.009).name = "Hits"
		y -= 0.120 if sets.size() == 2 else 0.084
	_words(I18n.t("The others were compared first and were no better."), left, 0.012, width, 17, 0.085, menu.MUTED)

func _draw_question() -> void:
	var x: float = menu._row_x(); var width := 1.10; var left := x - width * 0.5
	_words(I18n.t("Is the knock in front of you or behind you?"), x - menu._row_width() * 0.5, 0.376, menu._row_width(), 26, 0.045, UiTheme.color("text"), true, true)
	_words(I18n.t("Preparing…") if not _ready() else I18n.t("Not sure yet? Let it knock again. If there is no sound, turn up the volume.") if _silent else I18n.t("Never mind left or right, and go by feel. You can close your eyes while you listen."), x - menu._row_width() * 0.5, 0.320, menu._row_width(), 18, 0.036, menu.MUTED, false, true)
	for spec in [[EarsTest.FRONT, "In front of me", 0.225], [EarsTest.BEHIND, "Behind me", -0.140]]:
		_press(spec[0], I18n.t(spec[1]), Rect2(left, spec[2] - 0.0525, width, 0.105), 24, "pressed" if _said == spec[0] else "")
	_picture(Art.listener(), Vector2(x, 0.0425), Vector2(0.282, 0.235), 13)
	# Shows that it knocks, the same on either side.
	_waves = _picture(Art.waves(), Vector2(x, 0.062), Vector2(0.42, 0.168), 14, menu.ACCENT)
	_waves.set_meta("menu_eye_buffer", true); _waves.visible = _since < WAVE_SECONDS
	_press(AGAIN, I18n.t("Knock again"), Rect2(left, -0.2995, 0.42, 0.075), 18, "", "sound")
	_press(EarsTest.UNSURE, I18n.t("Can't tell"), Rect2(left + 0.48, -0.2995, width - 0.48, 0.075), 18, "pressed" if _said == EarsTest.UNSURE else "")
	_plate(Rect2(left, -0.335, width, 0.010), menu._card_fill(), 12, 0.005)
	if test.asked > 0: _plate(Rect2(left, -0.335, width * test.asked / EarsTest.total(), 0.010), menu.ACCENT, 13, 0.005)
	_words(I18n.t("%d of %d. Nothing changes until the end. If you stop, your answers are kept.") % [test.asked + 1, EarsTest.total()], left, -0.372, width - 0.34, 17, 0.064, menu.MUTED)
	_press(STOP, I18n.t("Stop for now"), Rect2(left + width - 0.32, -0.424, 0.32, 0.068), 18)

# Parts.

static func _well() -> Color:
	return UiTheme.color("panel").lerp(Color.WHITE, 0.55) if UiTheme.light() else Color(UiTheme.color("panel").lerp(Color.WHITE, 0.045), 1.0)

func _plate(span: Rect2, colour: Color, priority: int, corner: float) -> MeshInstance3D:
	var centre := span.get_center()
	var node: MeshInstance3D = menu._quad(span.size, Vector3(centre.x, centre.y, 0.001 + (priority - 11) * 0.0005), colour, priority)
	node.material_override.set_shader_parameter("corner_radius", corner)
	node.material_override.set_shader_parameter("rim", 0.0)
	menu.add_child(node); menu._decorations.append(node)
	return node

func _glow(at: Vector2, parent: Node3D) -> void:
	for spec in [[0.062, Color(menu.ACCENT, 0.3), 17], [0.036, Color(menu.ACCENT, 1.0), 18]]:
		var disc: MeshInstance3D = menu._quad(Vector2.ONE * spec[0], Vector3(at.x, at.y, 0.004), spec[1], spec[2])
		disc.material_override.set_shader_parameter("corner_radius", spec[0] * 0.5)
		disc.material_override.set_shader_parameter("rim", 0.0)
		parent.add_child(disc)
		if parent == menu: menu._decorations.append(disc)
		else: disc.set_meta("menu_eye_buffer", true)

func _picture(texture: Texture2D, centre: Vector2, size: Vector2, priority: int, colour := Color.WHITE, parent: Node3D = null) -> MeshInstance3D:
	var node: MeshInstance3D = menu._icon("check", Vector3(centre.x, centre.y, 0.003 + (priority - 11) * 0.0005), 1.0, colour, parent if parent else menu)
	node.set_meta("own_ink", true)
	(node.mesh as QuadMesh).size = size
	node.material_override.albedo_texture = texture
	node.material_override.render_priority = priority
	return node

func _screen(centre: Vector2, size: Vector2) -> void:
	_plate(Rect2(centre - size * 0.5, size), _well().lerp(UiTheme.color("text"), 0.62), 12, 0.010)
	_plate(Rect2(centre - size * 0.5 + Vector2.ONE * 0.004, size - Vector2.ONE * 0.008), _well().lerp(UiTheme.color("text"), 0.20), 13, 0.007)
	var node: MeshInstance3D = menu._icon("play", Vector3(centre.x, centre.y, 0.005), 0.040, UiTheme.color("text"))
	node.material_override.render_priority = 14

## Above the button it stands on.
func _sign(icon: String, at: Vector3, size: float, colour: Color, button: Node3D) -> void:
	menu._icon(icon, at, size, colour, button).material_override.render_priority = 15

## Text that runs on in as many lines as it needs, smaller when it would be higher than [height]. Returns its lower edge.
func _words(text: String, left: float, top: float, width: float, size: int, height: float, colour: Color, bold := false, centred := false) -> float:
	var label: Label3D = menu._label(text, Vector3(left + width * 0.5 if centred else left, top, 0.011), size)
	if bold: label.font = menu.ui_bold_font()
	label.modulate = colour; label.render_priority = 19
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if centred else HORIZONTAL_ALIGNMENT_LEFT
	var tall := 0.0
	while true:
		menu.set_label_size(label, size)
		label.width = width / label.pixel_size
		tall = label.font.get_multiline_string_size(text, label.horizontal_alignment, label.width, label.font_size, -1, TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).y * label.pixel_size
		if tall <= height or size <= 12: break
		size -= 1
	label.set_meta("room", height); label.set_meta("tall", tall)
	return top - tall

func _press(value: String, text: String, span: Rect2, size: int, look := "", icon := "") -> Dictionary:
	menu.choices._button({"kind": "choose", "key": KEY, "value": value}, "", span.get_center(), span.size, null, look == "selected")
	var button: Dictionary = menu._buttons.back()
	button["caption_grown"] = true
	if look == "primary": button.base_color = menu.ACCENT; button.foreground = UiTheme.color("primary_ink")
	elif look.is_empty(): button.base_color = menu._card_fill()
	elif look == "pressed": button.base_color = Color(UiTheme.color("text"), 1.0); button.foreground = Color(UiTheme.color("panel"), 1.0) # Not green, which would look like a right answer.
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)
	button.node.material_override.set_shader_parameter("corner_radius", span.size.y * 0.5)
	if text.is_empty(): return button
	var words: Label3D = button.node.get_child(0)
	words.text = text; menu.set_label_size(words, size); words.modulate = button.foreground
	if look == "primary" or size > 18: words.font = menu.ui_bold_font()
	var room := span.size.x - 0.04 - (0.05 if not icon.is_empty() else 0.0)
	menu._fit_label(words, room)
	if not icon.is_empty():
		var long: float = words.font.get_string_size(words.text, HORIZONTAL_ALIGNMENT_LEFT, -1, words.font_size).x * words.pixel_size
		words.position.x = 0.022
		_sign(icon, Vector3(0.022 - long * 0.5 - 0.026, 0, 0.004), 0.032, button.foreground, button.node)
	return button
