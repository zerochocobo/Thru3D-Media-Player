extends SceneTree

# Staged PC test only. The worker is the real executable with small synthetic
# RGBA inputs. The display, headset, decoder and network are not required.
const Inference := preload("res://pcvr/inference.gd")
const Matte := preload("res://scripts/matte_model.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error("PCVR_MATTE "+label)

func run() -> void:
	if not "Thru3D-PCVR-Test" in OS.get_user_data_dir() or not Inference.available():
		quit(2)
		return
	var worker := Inference.new()
	# Exercise the same cold-driver allowance as Vision while it serves
	# the first mask from its temporary CPU worker.
	worker.patient = true
	var config := ConfigFile.new()
	check(Matte.load_value(config)==Matte.LITE,"default")
	check(Matte.normalize("t768")==Matte.LITE,"single frame model unavailable for video")
	check(Matte.normalize("fast")==Matte.STANDARD,"standard retained")
	var choices: Array = Matte.choice("p640").choices
	check(choices.map(func(c): return c.value)==["fast","lite","p512","p640","p768"],"order")
	check(Inference.VIDEO_SIZES=={"p512":512,"p640":640,"p768":768},"supported graph sizes")
	for model: String in ["matte","p512","p640","p768"]:
		var key := model
		for file: String in (["a256","p320"] if model=="matte" else [model]):
			var path := Inference.program().get_base_dir().path_join("pcvr-"+file+".onnx")
			key += "-"+FileAccess.get_sha256(path).left(12)
		check(Inference.ready_name(model)==key,"updated warm-up key "+model)
	check(Inference.ready_name("rvm")=="rvm","keep the standard model cache")
	for side: int in [512,640,768]:
		var name := "p%d" % side
		config.set_value("alpha",Matte.KEY,name)
		check(Matte.load_value(config)==name,"persist "+name)
		check(Matte.choice(name).value==name,"selected "+name)
		var width := side*9/16
		var rgb := PackedByteArray()
		rgb.resize(side*width*4)
		rgb.fill(147)
		check(not worker.send(name,rgb,257,1),"shape mismatch "+name)
		check(not worker.send(name,rgb,259 | (side<<16),1),"two eyes cannot be compact "+name)
		for stereo: bool in [false,true]:
			if stereo: rgb.resize(side*side*8)
			var flags := 259 if stereo else 257 | (side<<16)
			var accepted := worker.send(name,rgb,flags,side)
			check(accepted,"submitted "+name)
			if not accepted: continue
			var answer := {}
			var began := Time.get_ticks_msec()
			var deadline := began+160000
			while answer.is_empty() and Time.get_ticks_msec()<deadline:
				answer = worker.poll()
				if answer.is_empty(): await create_timer(.01).timeout
			print("PCVR_MATTE ",name," stereo=",stereo," backend=",worker.backend," reply=",answer.keys()," ms=",Time.get_ticks_msec()-began)
			check(answer.has("data") and answer.data.size()==side*2*(side if stereo else width),"reply dimensions "+name)
			check(int(answer.get("pts",-1))==side,"reply belongs to the submitted frame "+name)
			check(worker.mode==name and worker.backend in ["CPU","DirectML"],"worker "+name)
	worker.stop()
	print("PCVR_MATTE checks=",checks," failures=",failures)
	quit(int(failures>0))
