extends SceneTree
## Helper programs that ended are let go of, and a number that is no longer ours is never ended.
const Children := preload("res://pcvr/children.gd")
var checks := 0
var failures := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_CHILDREN "+label)

func _initialize() -> void: run.call_deferred()

func gone(pid: int) -> bool:
	var end := Time.get_ticks_msec()+10000
	while OS.is_process_running(pid) and Time.get_ticks_msec()<end: await create_timer(0.05).timeout
	return not OS.is_process_running(pid)

func run() -> void:
	var program := OS.get_environment("SystemRoot").path_join("System32/findstr.exe") # reads until its input ends
	var ours := []
	for i in 6:
		var child := Children.start(program,["x"])
		check(child.has("pid"),"Starts")
		ours.append(child.pid)
		child.clear() # its input ends, and so does it
		check(await gone(ours[-1]),"Ends with its pipe")
	check(Children.count()==1,"Only the last one is still held %d"%Children.count())
	var other := OS.create_process(program,["x","con"])
	Children.end(other)
	check(OS.is_process_running(other),"A program that is not on the list is left alone")
	OS.kill(other)
	var held := Children.start(program,["x"])
	check(Children.count()==1 and OS.is_process_running(held.pid),"Runs")
	Children.end(held.pid)
	Children.end(held.pid)
	check(Children.count()==0 and not OS.is_process_running(held.pid),"Ended once")
	print("PCVR_TEST checks=",checks," failed=",failures>0)
	quit(1 if failures else 0)
