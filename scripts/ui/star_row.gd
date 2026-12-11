class_name StarRow
extends Control
## 三颗星：draw_polygon 五角星，单颗 56px；亮 = 金色 + 深描边，暗 = 灰棕。
## 点亮的星依次弹出；减少动态时直接显示。

const STAR := 56.0
const GAP := 12.0

var _count := 3
var _filled := 0
var _scales: Array = []
var _lit: Array = []
var _tweens := {}
var _reduced := false


func setup(count: int = 3) -> void:
	_count = maxi(count, 1)
	custom_minimum_size = Vector2(_count * STAR + (_count - 1) * GAP, STAR)
	_scales = []
	_lit = []
	for i in _count:
		_scales.append(1.0)
		_lit.append(false)
	queue_redraw()


func set_filled(n: int) -> void:
	_filled = clampi(n, 0, _count)
	for i in _count:
		var want := i < _filled
		if want and not _lit[i]:
			_lit[i] = true
			_pop(i)
		elif not want and _lit[i]:
			_lit[i] = false
			_scales[i] = 1.0
	queue_redraw()


func set_reduced_motion(reduced: bool) -> void:
	_reduced = reduced
	if reduced:
		_kill_tweens()
		for i in _count:
			_scales[i] = 1.0
	queue_redraw()


func reset_state() -> void:
	set_filled(0)


func _pop(i: int) -> void:
	if _tweens.has(i) and _tweens[i] is Tween and (_tweens[i] as Tween).is_valid():
		(_tweens[i] as Tween).kill()
		_tweens.erase(i)
	if _reduced or not is_inside_tree():
		_scales[i] = 1.0
		return
	_scales[i] = 0.0
	var tw := create_tween()
	tw.tween_method(_set_scale.bind(i), 0.0, 1.0, 0.28)\
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT).set_delay(i * 0.14)
	_tweens[i] = tw


func _kill_tweens() -> void:
	for k in _tweens.keys():
		var tw: Tween = _tweens[k]
		if tw and tw.is_valid():
			tw.kill()
	_tweens.clear()


func _set_scale(v: float, i: int) -> void:
	_scales[i] = v
	queue_redraw()


static func _star_pts(center: Vector2, outer: float, inner: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 10:
		var ang := -PI * 0.5 + TAU * float(i) / 10.0
		var r := outer if i % 2 == 0 else inner
		pts.append(center + Vector2(cos(ang), sin(ang)) * r)
	return pts


func _draw() -> void:
	for i in _count:
		var sc: float = _scales[i]
		if sc < 0.01:
			continue
		var c := Vector2(STAR * 0.5 + i * (STAR + GAP), STAR * 0.5)
		draw_set_transform(c, 0.0, Vector2(sc, sc))
		var pts := _star_pts(Vector2.ZERO, 26.0, 11.5)
		var outline := pts.duplicate()
		outline.append(pts[0])
		if _lit[i]:
			draw_polygon(pts, PackedColorArray([AppTheme.color("gold")]))
			draw_polyline(outline, AppTheme.color("ink"), 3.0, true)
		else:
			draw_polygon(pts, PackedColorArray([Color(0.66, 0.58, 0.47)]))
			draw_polyline(outline, Color(0.45, 0.38, 0.3), 3.0, true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
