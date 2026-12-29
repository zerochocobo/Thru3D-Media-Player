extends RefCounted
## Which ears suit someone, found by asking whether a sound is in front or behind: that is where the sets differ most.
## Every set of ears is asked about straight ahead, straight behind and one slanting place on either half, in an order
## that does not give away whose turn it is; then the same again for the ordinary ones and the best of the others.
## Another set takes over only when it is clearly better: with eight answers each, three more right. Going through it
## again counts on, so the outcome gets surer, and is about all the sets that got that far.
const SoundEars := preload("res://scripts/sound_ears.gd")
const FRONT := "front"
const BEHIND := "behind"
const UNSURE := "unsure"
const EACH := 4
const LEAD := 0.15                      # Of a point for each wrong answer.
const CALM := 8.0                       # Few answers count as if this many average ones had been given too.
const GIVE_UP := [12, 9]                # So many answers, and so many of them "can't tell": there is nothing to find.
var asked := 0
var question := {}                      # {"ears", "step"}: the step is one of 24 round the head, from the front to the right.
var best := ""                          # The outcome, once every question has been answered.
var rival := ""                         # The best of the others, which the ordinary ones were compared with.
var lost := false                       # Given up because the listener cannot tell.
var rounds := 0                         # Finished tests that count.
var favoured := ""                      # In use: goes on when several did equally well.
var _queue: Array = []
var _wrong := {}
var _count := {}
var _run: Array = []
var _unsure := 0
var _dice := RandomNumberGenerator.new()

static func total() -> int: return (SoundEars.EARS.size() + 2) * EACH
static func half(step: int) -> String: return FRONT if cos(TAU * step / 24.0) > 0 else BEHIND

func start(seed_value: int = -1) -> void:
	if seed_value >= 0: _dice.seed = seed_value
	else: _dice.randomize()
	asked = 0; _unsure = 0; best = ""; rival = ""; lost = false; _run.clear(); _queue.clear()
	_ask(SoundEars.EARS); question = _queue.pop_back()

## Forgets the answers of finished tests as well: someone else, or a new beginning.
func clear() -> void:
	_wrong.clear(); _count.clear(); rounds = 0; asked = 0; question = {}; best = ""; rival = ""; lost = false

func running() -> bool: return not question.is_empty()
func left() -> int: return total() - asked if running() else 0

func answer(said: String) -> void:
	if not running(): return
	_run.append([question.ears, 0.0 if said == half(question.step) else 1.0])
	asked += 1; _unsure += int(said == UNSURE)
	if asked == GIVE_UP[0] and _unsure >= GIVE_UP[1]:
		lost = true; best = SoundEars.STANDARD; question = {}; _queue.clear(); _run.clear(); return
	if _queue.is_empty() and rival.is_empty():
		rival = _lowest(SoundEars.EARS.slice(1)); _ask([SoundEars.STANDARD, rival])
	if not _queue.is_empty(): question = _queue.pop_back(); return
	question = {}
	for each in _run: _wrong[each[0]] = _wrong.get(each[0], 0.0) + each[1]; _count[each[0]] = _count.get(each[0], 0) + 1
	_run.clear(); rounds += 1
	rival = _lowest(SoundEars.EARS.slice(1).filter(compared))
	best = rival if _shown(SoundEars.STANDARD) - _shown(rival) > LEAD else SoundEars.STANDARD

## Of the finished tests.
func answers(ears: String) -> int: return _count.get(ears, 0)
## Asked about often enough to be judged.
func compared(ears: String) -> bool: return answers(ears) >= 2 * EACH
func right(ears: String) -> int: return answers(ears) - roundi(_wrong.get(ears, 0.0))
## Whether the rival did better at all.
func ahead() -> bool: return answers(rival) > 0 and right(rival) * answers(SoundEars.STANDARD) > right(SoundEars.STANDARD) * answers(rival)

func _lowest(sets: Array) -> String:
	var least: float = sets.map(func(each): return _shown(each)).min()
	var level: Array = sets.filter(func(each): return is_equal_approx(_shown(each), least))
	if favoured in level: return favoured
	return level[_dice.randi_range(0, level.size() - 1)]

func _shown(ears: String) -> float:
	var sum: float = _wrong.get(ears, 0.0); var count := float(_count.get(ears, 0))
	var all: float = _wrong.values().reduce(func(a, b): return a + b, 0.0); var given: float = _count.values().reduce(func(a, b): return a + b, 0.0)
	for each in _run:
		all += each[1]; given += 1
		if each[0] == ears: sum += each[1]; count += 1
	return (sum + CALM * all / maxf(given, 1)) / (count + CALM)

func _ask(sets: Array) -> void:
	for each in sets:
		for step in [0, 12, [2, 22][_dice.randi_range(0, 1)], [10, 14][_dice.randi_range(0, 1)]]: _queue.append({"ears": each, "step": step})
	for at in range(_queue.size() - 1, 0, -1):
		var other := _dice.randi_range(0, at); var kept: Dictionary = _queue[at]; _queue[at] = _queue[other]; _queue[other] = kept
