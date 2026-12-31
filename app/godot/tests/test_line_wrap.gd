extends SceneTree
## Lines of the media library's texts: whole words, no closing mark at the start of a line and no
## opening one at its end, nothing wider than the space, and no character lost.
const Wrap := preload("res://scripts/line_wrap.gd")
const Menu := preload("res://scripts/library_menu.gd")
const STARTS := "，。、．；：？！）》」』】〕〉”’…—·ー々っゃ,.;:!?)]}%/"
const ENDS := "（《「『【〔〈“‘([{"
var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
## One for a letter, two for a Chinese character, as on a terminal.
func cells(character: String) -> float: return 2.0 if character.unicode_at(0) >= 0x2E80 and not (character >= "가" and character <= "힣") else 1.0
func broken(text: String, width: float) -> Array[String]: return Wrap.lines(text, width, cells)
func same(text: String, width: float, expected: Array) -> void:
	var got := broken(text, width)
	check(got == Array(expected, TYPE_STRING, "", null), "%s @%d: %s" % [text.left(24), int(width), got])

func _initialize() -> void:
	# Words.
	same("Die Reise beginnt zwischen den Bergen", 16, ["Die Reise", "beginnt zwischen", "den Bergen"])
	same("one two", 3, ["one", "two"])
	same("one two   three", 7, ["one two", "three"])
	same("a well-known film", 8, ["a well-", "known", "film"])
	same("at -5 or 2026-12-31 now", 8, ["at -5 or", "2026-12-", "31 now"])
	same("dijo —Hola", 6, ["dijo", "—Hola"])
	same("산과 호수를 지나는 여행", 5, ["산과", "호수를", "지나는", "여행"])
	same("Она вышла из дома", 9, ["Она вышла", "из дома"])
	# A word no line can hold goes on where it stands.
	same("VR abcdefghijklmnop end", 8, ["VR abcde", "fghijklm", "nop end"])
	same("film_180_sbs_final.mp4", 10, ["film_180_", "sbs_", "final.mp4"])
	# Chinese and Japanese marks.
	same("山川湖泊，风雪和清晨。", 8, ["山川湖", "泊，风雪", "和清晨。"])
	same("他说：“你好”，走了", 8, ["他说：", "“你好”，", "走了"])
	same("看《山川》记", 6, ["看《山", "川》记"])
	same("看《山川》记", 5, ["看", "《山", "川》", "记"])
	same("等一等……再走", 8, ["等一等……", "再走"])
	same("スーパーマーケットへ", 6, ["スー", "パー", "マー", "ケット", "へ"])
	same("第3集8K视频", 6, ["第3集", "8K视频"])
	# Paragraphs and empty text stay.
	same("a\n\nb\r\n", 5, ["a", "", "b", ""])
	same("", 5, [""])
	same("　　旅途从群山", 8, ["　　旅途", "从群山"])
	# Whatever the text and the width: the rules hold, nothing is lost and nothing sticks out.
	var texts := ["旅途从群山之间开始，穿过宁静的湖泊与古老的森林。镜头跟着一支小队（共5人）走过四季，记录他们在“高原”上的营地、风雪和清晨……《山川》——第3集，8K视频！真的？！",
		"山々を越え、静かな湖と古い森を抜ける旅。「カメラ」は小さなチームを追って、四季を記録した。ちょっと待って…スーパーで？",
		"The journey begins between the mountains (all of them), past quiet lakes and old forests; a well-known crew's own cut, 50% longer: \"wait...\" he said.",
		"Die Reise beginnt zwischen den Bergen, führt an stillen Seen und alten Wäldern vorbei – „wirklich“ schön und begleitet eine kleine Gruppe.",
		"El viaje empieza entre montañas: ¿quién lo diría? ¡Nadie! —dijo ella— y sigue por lagos tranquilos.",
		"산과 호수를 지나는 여행, 작은 팀이 사계절을 기록합니다. (전체 5부작)"]
	for text in texts:
		for width in range(12, 60, 3):
			var lines := broken(text, width); var name: String = text.left(8) + " @%d" % width
			check("".join(lines).replace(" ", "") == text.replace(" ", ""), name + ": every character is there")
			var at := 0
			for i in lines.size():
				var line: String = lines[i]; var length := 0.0
				for character in line: length += cells(character)
				check(length <= width, name + ": fits: " + line)
				check(not line.is_empty() and not line.begins_with(" ") and not line.ends_with(" "), name + ": no spaces at the edges")
				if line.is_empty(): continue
				at = text.find(line, at)
				var ahead: String = text[at - 1] if at > 0 else " "
				check(i == 0 or not line[0] in STARTS or (line[0] == "—" and ahead == " "), name + ": starts with a mark: " + line)
				var joined: bool = ahead.to_lower() != ahead.to_upper() and line[0].to_lower() != line[0].to_upper()
				check(not joined, name + ": cut inside a word: " + line)
				at += line.length()
				# German closes with the mark that opens in Chinese; a space follows it there.
				check(at >= text.length() or text[at] == " " or not line[-1] in ENDS, name + ": ends with an opening mark: " + line)
	# Asked for the lines it shows, a page gets the same ones and one more when the text goes on.
	for text in texts + ["a\nb\nc\nd", "one", ""]:
		var all := broken(text, 14)
		for most in [1, 2, 7, 40]: check(Wrap.lines(text, 14, cells, most) == all.slice(0, most + 1), "%s: first %d lines" % [text.left(8), most])
	# Every other text wraps by the engine, which knows these rules only from data the package brings.
	check(ProjectSettings.get_setting("internationalization/locale/include_text_server_data", false), "packages carry the line-breaking data")
	# Nothing but marks still ends.
	check(broken("。".repeat(9), 4).size() == 5 and broken("(".repeat(9), 4).size() == 3, "a run of marks is cut at the edge")
	# The menu's own font, and what a long synopsis costs.
	var menu := Menu.new(); root.add_child(menu)
	var long: String = "\n".join(texts).repeat(5).left(2000); var began := Time.get_ticks_usec()
	var shown: Array[String] = menu.server_browser.wrapped_lines(long, 0.9, 20)
	var spent := Time.get_ticks_usec() - began
	check(shown.size() > 10 and shown.all(func(line): return Menu.text_width(line, 20) <= 0.9 + 0.02), "lines fit in the menu's font")
	began = Time.get_ticks_usec(); menu.server_browser.wrapped_lines(long, 0.9, 20, 7)
	print("2000 characters: %.1f ms, the first seven lines %.1f ms" % [spent / 1000.0, (Time.get_ticks_usec() - began) / 1000.0])
	menu.free()
	print("line wrap: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures.slice(0, 40): print("FAIL ", failure)
	quit(1 if not failures.is_empty() else 0)
