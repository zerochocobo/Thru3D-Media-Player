extends RefCounted
## Where a line of text may end (2026-12-31): words stay whole, and no line starts with a mark that
## closes or ends with one that opens. Written out here because exported builds carry none of the
## text server's line-breaking data: its automatic wrapping follows these rules on the desktop only.
enum {WORD = 0, SPACE = 1, CLOSES = 2, OPENS = 4, WIDE = 8, QUOTE = 16, JOINS = 32, LETTER = 64}

const CLOSING := ",.;:!?%)]}/~-‐–—…‥·•°’”›，。、．；：？！％）］｝」』】〕〉》〗〙｠｣､｡／～・〜–—゛゜ー々〻ゝゞヽヾぁぃぅぇぉっゃゅょゎゕゖァィゥェォッャュョヮヵヶｰﾞﾟ℃"
const OPENING := "([{‘“„‚¿¡（［｛「『【〔〈《〖〘｟｢"
const JOINING := "-‐–—…_"
static var _kinds := {}

static func _kind(character: String) -> int:
	if _kinds.has(character): return _kinds[character]
	var code := character.unicode_at(0); var kind := WORD
	if character in " \t\u3000\u200B": kind = SPACE
	elif character in "\"'": kind = QUOTE
	else:
		if character in CLOSING: kind |= CLOSES
		if character in OPENING: kind |= OPENS
		if character in JOINING: kind |= JOINS
		# Chinese, Japanese and full-width forms part anywhere; Korean parts at its spaces.
		if (code >= 0x2E80 and code <= 0xA4CF) or (code >= 0xF900 and code <= 0xFAFF) or (code >= 0xFE30 and code <= 0xFE4F) \
				or (code >= 0xFF00 and code <= 0xFFEF) or (code >= 0x20000 and code <= 0x3FFFF): kind |= WIDE
		elif character.to_lower() != character.to_upper(): kind |= LETTER
	_kinds[character] = kind
	return kind

## A dash or minus sign that opens a word (—Hola, -5) belongs to that word and may start a line.
static func _kind_at(text: String, i: int, last: int) -> int:
	var kind := _kind(text[i])
	if kind & JOINS and last == SPACE and i + 1 < text.length() and not _kind(text[i + 1]) & (SPACE | CLOSES | WIDE): return WORD
	return kind

## Whether a line may end between two characters.
static func _parts(last: int, next: int) -> bool:
	if next & (SPACE | CLOSES): return false
	if last == SPACE: return true
	if last & (OPENS | QUOTE) or next & QUOTE: return false
	if (last | next) & WIDE: return true
	return bool(last & JOINS) and bool(next & LETTER)

## Lines no wider than [width] as [measure] gives the width of one character. A word that no line can
## hold goes on where it stands and is cut at the edge. Where only [most] lines are shown, one more
## says that the text goes on, and the rest is not worked out.
static func lines(value: String, width: float, measure: Callable, most := 0) -> Array[String]:
	var result: Array[String] = []; var widths := {}
	for text in value.replace("\r", "").split("\n"):
		var start := 0; var cut := 0; var length := 0.0; var kept := 0.0
		var last := SPACE
		if most > 0 and result.size() > most: break
		for i in text.length():
			var character := text[i]; var kind := _kind_at(text, i, last)
			if not widths.has(character): widths[character] = measure.call(character)
			var advance: float = widths[character]
			if i > start and _parts(last, kind): cut = i; kept = length
			# Spaces at the end hang over the edge.
			while kind != SPACE and i > start and length + advance > width:
				var end := cut
				if cut <= start or _too_long(text, cut, width, widths, measure): end = _forced(text, start, i)
				result.append(text.substr(start, end - start).strip_edges(false, true))
				if most > 0 and result.size() > most: return result
				length = length - kept if end == cut else _span(text, end, i, widths)
				start = end; cut = end; kept = 0.0
			length += advance; last = kind
		result.append(text.substr(start))
	return result

static func _span(text: String, from: int, to: int, widths: Dictionary) -> float:
	var total := 0.0
	for i in range(from, to): total += widths[text[i]]
	return total

static func _too_long(text: String, from: int, width: float, widths: Dictionary, measure: Callable) -> bool:
	var total := 0.0; var last := SPACE
	for i in range(from, text.length()):
		var character := text[i]; var kind := _kind_at(text, i, last)
		if kind == SPACE or (i > from and _parts(last, kind)): return false
		if not widths.has(character): widths[character] = measure.call(character)
		total += widths[character]
		if total > width: return true
		last = kind
	return false

## Inside a word: still not right before a closing mark or right after an opening one.
static func _forced(text: String, start: int, at: int) -> int:
	for end in range(at, start, -1):
		if not (_kind(text[end]) & (CLOSES | SPACE) or _kind(text[end - 1]) & OPENS): return end
	return at
