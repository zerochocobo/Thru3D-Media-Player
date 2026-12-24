extends RefCounted
## All Gaussian decorations in one place share one frame-time controller.
## The library keeps the stored placements even while nothing is in sight.
const Budget := preload("res://scripts/model_viewer/gaussian_frame_budget.gd")
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")
var controller := Budget.new()
var _views: Array[Raster] = []
var _demand := PackedInt32Array()
var _allocated := 0
var _next := 0

func setup(maximum: int) -> void:
	controller.setup(maximum / 2 if OS.get_name() == "Android" else maximum, maximum)
	if controller.adaptive: controller.radius = 2.05

func attach(view: Raster) -> void:
	if not view._visibility: return
	view._managed = true
	controller.forget_view()
	_views.append(view)
	_demand.append(0)
	_allocated = 0

func detach(view: Raster) -> void:
	var index := _views.find(view)
	if index < 0: return
	controller.forget_view()
	_views.remove_at(index)
	_demand.remove_at(index)
	_allocated = 0
	if _views.is_empty(): controller.stop()

func clear() -> void:
	controller.stop()
	controller.forget_view()
	_views.clear()
	_demand.clear()
	_allocated = 0

func _requested(view: Raster, probe: int) -> int:
	if not view.is_visible_in_tree(): return 1
	if view._visibility.updates == 0: return view._budget.maximum
	return mini(view._budget.maximum, maxi(probe, view._visibility.eligible))

func tick(viewport: Viewport) -> void:
	if _views.is_empty(): return
	var drawn := 0
	var visible := 0
	var area := 0.0
	for view in _views:
		if view.is_visible_in_tree():
			drawn += view._visibility.selected
			area += view._visibility.projected_area
			visible += mini(view._visibility.eligible, view._budget.maximum)
	controller.tick(viewport, drawn, visible, area)
	for view in _views: view._budget.radius = controller.radius
	var now := Time.get_ticks_msec()
	var dirty := _allocated != controller.limit
	if not dirty and now < _next: return
	_next = now + 125
	# A newly arriving copy gets a fair first pass. Once culled, only a
	# small probe is needed to notice when the head has turned back.
	var probe := clampi(controller.limit / (16 * _views.size()), 1, 4096)
	var total := 0
	for i in _views.size():
		var view := _views[i]
		var demand := _requested(view, probe)
		if abs(demand - _demand[i]) > maxi(32, _demand[i] / 12) or demand <= probe and demand != _demand[i]:
			dirty = true
		total += demand
	if not dirty: return
	# Apportion the total by visible screen demand. The per-object cap is
	# already included, so surplus goes directly to larger, nearer props.
	var left := mini(controller.limit, total)
	for i in _views.size():
		var view := _views[i]
		var demand := _requested(view, probe)
		_demand[i] = demand
		var keep := _views.size() - i - 1
		var quota := clampi(roundi(float(left) * demand / total), 1, maxi(1, left - keep))
		view._budget.limit = mini(quota, demand)
		left -= view._budget.limit
		total -= demand
	_allocated = controller.limit
