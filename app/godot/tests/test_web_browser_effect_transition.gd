extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const Surface := preload("res://scripts/web_browser_surface.gd")
class Preparation extends RefCounted:
	var ready := false
	var cleared := 0
	func prepare(_id: int,_depth: bool,_matte: bool) -> String: return JSON.stringify({"state":"ready" if ready else "preparing"})
	func clearPreparation(_id: int) -> void: cleared += 1
class Bridge extends RefCounted:
	var acknowledged := 0
	var requests := 0
	var legacy_calls := 0
	func windowReleaseState(_window: int,generation: int) -> int: return 1 if acknowledged == generation else 0
	func requestWindowRelease(_window: int,_generation: int) -> bool: requests += 1;return true
	func releaseWindowForResize(_window: int,_generation: int) -> bool: legacy_calls += 1;return false
	var detaches := 0
	func detachWindowBeforeSessionStop(_window: int,_generation: int) -> bool: detaches += 1;return true
class FakeLayer extends RefCounted:
	var stereo := false
	var pixels := Vector2i.ZERO
	var alpha := false
	var source_crop := Rect2(0,0,1,1)
	var sort_order := 0
	var effect_state := "ready"
	var shown := 0
	var destroy_calls := 0
	var asynchronous := false
	var stop_ready := false
	var quality := false
	func present(_pose: Transform3D,_size: Vector2,_crop: Rect2,_shape: Dictionary = {}) -> bool: shown += 1;return true
	func hide() -> void: pass
	func input_surface() -> JavaObject: return null
	func configure_effect(_strength: float,_position: float,_identity: String,_fill: bool,_depth: bool,_foreground: float = 0.0) -> String: return ""
	func configure_picture(_values: PackedFloat32Array) -> void: pass
	func destroy(nonblocking: bool=false) -> bool: destroy_calls += 1;asynchronous=nonblocking;return stop_ready
class Producer extends Surface:
	var created := 0
	func _create_layer() -> void:
		created += 1;layer=FakeLayer.new();layer.stereo=true
		var menu: Node = target.get_ref()
		layer.alpha = menu.depth.matte
		_layer_edge_limit = effect_edge_limit(menu.browser.low_end, menu.depth.enabled, _package_kind)
		layer.pixels = preload("res://scripts/web_browser_layer.gd").pair_pixels(pixels, menu.focus_crop(), _layer_edge_limit)
var checks := 0
var failures: Array[String] = []
func check(ok: bool,message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: run.call_deferred()
func run() -> void:
	var platform := Fixture.Platform.new()
	var menu := Menu.new();root.add_child(menu);menu.attach_platform(platform);menu.toggle();menu._activate(Menu.NAV_BASE+Menu.Section.WEB)
	var browser: RefCounted=menu.web_browser;browser.open("https://example.com/video");browser.next_poll=0;browser.tick()
	var host: Node3D=browser.windows[1]
	var producer:=Producer.new();producer.configure(host,platform,1);root.add_child(producer)
	var old:=FakeLayer.new();var preparation:=Preparation.new();var transfer:=Bridge.new()
	producer.layer=old;producer.bridge=transfer;producer.preparation_api=preparation
	producer.attached=true;producer.generation=42;producer.shown=true
	producer.state={"generation":42,"attached":true,"tab_id":1};producer.state_poll=9223372036854775807
	producer.hole=MeshInstance3D.new();producer.hole.mesh=QuadMesh.new();producer.add_child(producer.hole)
	host.depth.enabled=true
	for frame in 100: producer._process(0)
	check(old.shown==100 and old.destroy_calls==0 and producer.created==0,"Cold preparation keeps presenting the existing 2D page on every application frame")
	check(transfer.requests==0 and transfer.legacy_calls==0,"Cold model work does not detach Gecko or call the blocking release API")
	host.depth.enabled=false;producer._process(0)
	check(preparation.cleared>0 and producer.layer==old,"Turning the effect off during preparation preserves the original surface")
	host.depth.enabled=true;preparation.ready=true
	for frame in 20: producer._process(0)
	check(transfer.requests>0 and old.destroy_calls==0 and producer.layer==old,"Pending UI acknowledgement cannot destroy the old surface")
	transfer.acknowledged=41;producer._process(0)
	check(old.destroy_calls==0,"An old surface generation cannot authorize the switch")
	transfer.acknowledged=42;producer._process(0)
	check(old.asynchronous and producer.layer==old,"Effect cleanup is queued rather than waited on by the XR frame loop")
	old.stop_ready=true;producer._process(0)
	check(producer.created==1 and producer.layer!=old and transfer.legacy_calls==0,"Only the matching release and completed cleanup install the new producer")
	# Leaving the browser while picture quality's thread is slow to stop (Quest 2, 2026-11-23: the view froze).
	var idle:=FakeLayer.new();idle.quality=true;producer.layer=idle;producer.attached=true;producer.retry_at=0;host.visible=false
	for frame in 30: producer._process(0)
	check(transfer.detaches==1 and idle.destroy_calls==30 and idle.asynchronous and producer.layer==idle,"A hidden window polls its slow cleanup each frame without detaching or waiting again")
	host.visible=true;var created:=producer.created
	for frame in 5: producer._process(0)
	check(producer.layer==idle and idle.shown==0 and not producer.attached and not producer.hole.visible and producer.created==created,
		"Reopening during the stop neither presents nor reuses the half-stopped layer")
	idle.stop_ready=true;producer.retry_at=0;producer._process(0)
	check(producer.layer!=idle and producer.created==created+1 and producer._stopping.is_empty(),"The reopened window gets a new layer once cleanup completes")
	# The depth model moved to the CPU while the page converts (depth_backend.gd): the effect restarts on a new layer.
	var converting:=FakeLayer.new();converting.stereo=true;converting.stop_ready=true
	producer.layer=converting;producer.attached=true;producer._layer_backend=browser.depth_backend;producer._layer_model=browser.depth_model;created=producer.created
	for frame in 3: producer.retry_at=0;producer._process(0)
	check(producer.layer==converting and converting.destroy_calls==0 and producer.created==created,"An unchanged depth model setting keeps the converting layer")
	browser.set_depth_backend("cpu")
	for frame in 5:
		if producer.created>created: break
		transfer.acknowledged=producer.generation;producer.retry_at=0;producer._process(0)
	check(converting.destroy_calls>0 and producer.layer!=converting and producer.created==created+1 and producer._layer_backend=="cpu",
		"A changed depth model setting restarts the page's effect on a new layer")
	converting=FakeLayer.new();converting.stereo=true;converting.stop_ready=true
	producer.layer=converting;producer.attached=true;created=producer.created
	browser.set_depth_model("zipdepth")
	for frame in 5:
		if producer.created>created: break
		transfer.acknowledged=producer.generation;producer.retry_at=0;producer._process(0)
	check(producer.layer!=converting and producer.created==created+1 and producer._layer_model=="zipdepth","So does another depth model")
	producer._package_kind = "pico"
	browser.low_end = true
	host.depth.matte = true
	for depth_on in [false, true, false]:
		host.depth.enabled = depth_on
		producer.layer.stop_ready = true
		producer.attached = true
		transfer.acknowledged = producer.generation
		created = producer.created
		for frame in 3:
			producer.retry_at = 0
			producer._process(0)
		check(producer.created == created + 1 and producer.layer.alpha and producer._layer_edge_limit == (1536 if depth_on else 1024),
			"Keeping matte on while toggling web 3D switches the surface budget exactly once")
	# A small page fits both limits. Toggling depth should leave Gecko attached to the original producer.
	producer.pixels = Vector2i(960, 600)
	producer.resize_at = 9223372036854775807
	producer.layer.pixels = Vector2i(1920, 600)
	producer.layer.stop_ready = true
	producer.attached = true
	created = producer.created
	host.depth.enabled = true
	producer._process(0)
	check(producer.attached and producer.created == created and producer.layer.destroy_calls == 0,
		"Small source keeps the same surface when there is no resolution change")
	host.depth.matte = false
	var hidden:=FakeLayer.new();hidden.stop_ready=true;producer.layer=hidden;producer.attached=true;producer.retry_at=0;host.visible=false
	producer._process(0)
	check(producer.layer==null and not producer.attached and producer._stopping.is_empty(),"A hidden window drops its surface once cleanup completes")
	host.visible=true
	producer.layer=null;producer.bridge=null;producer.generation=0;producer.queue_free()
	menu.free();platform.free();await process_frame
	print("Browser effect transition: %d checks, %d failures" % [checks,failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
