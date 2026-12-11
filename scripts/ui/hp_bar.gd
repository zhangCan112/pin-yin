class_name HpBar
extends Control
## 像素风血条：左侧标签 + 深色底 + 3px 边框 + 20% 分段刻度 + 右侧 "80/100" 小字。
## 数值变化带补间；>50% 绿，>25% 黄，否则红。

var _label := ""
var _value := 100
var _max_value := 100
var _display := 100.0
var _reduced := false
var _tween: Tween


func setup(label: String = "") -> void:
	_label = label
	custom_minimum_size = Vector2(220, 28)
	focus_mode = Control.FOCUS_NONE
	queue_redraw()


func set_value(value: int, max_value: int) -> void:
	_max_value = maxi(max_value, 1)
	_value = clampi(value, 0, _max_value)
	var target := float(_value)
	if _reduced or not is_inside_tree():
		_display = target
		if _tween and _tween.is_valid():
			_tween.kill()
		queue_redraw()
		return
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_method(_set_display, _display, target, 0.35)\
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func set_label(label: String) -> void:
	_label = label
	queue_redraw()


func set_reduced_motion(reduced: bool) -> void:
	_reduced = reduced


func reset_state() -> void:
	_value = _max_value
	_display = float(_value)
	queue_redraw()


func _set_display(v: float) -> void:
	_display = v
	queue_redraw()


func _draw() -> void:
	var f := AppTheme.font_ui()
	var bar_x := 0.0
	if _label != "":
		# 左侧标签（白字 + 深描边）
		var lw := f.get_string_size(_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
		var lp := Vector2(0, size.y * 0.5 + 7.0)
		draw_string_outline(f, lp, _label, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, 4, AppTheme.color("ink"))
		draw_string(f, lp, _label, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, AppTheme.color("white"))
		bar_x = lw + 8.0
	var bar := Rect2(bar_x, 0.0, size.x - bar_x, size.y)
	if bar.size.x <= 0.0:
		return
	# 深色底 + 边框
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.15, 0.09, 0.05, 0.88)
	bg.border_color = AppTheme.color("brown")
	bg.set_border_width_all(3)
	bg.set_corner_radius_all(6)
	bg.anti_aliasing = false
	draw_style_box(bg, bar)
	# 填充（颜色随比例）
	var ratio := clampf(_display / float(_max_value), 0.0, 1.0)
	var fill_col := AppTheme.color("blue_hp")
	if ratio <= 0.25:
		fill_col = AppTheme.color("red_hp")
	elif ratio <= 0.5:
		fill_col = AppTheme.color("yellow_hp")
	var inner := bar.grow(-4.0)
	if ratio > 0.005:
		var fill := Rect2(inner.position, Vector2(inner.size.x * ratio, inner.size.y))
		var fsb := StyleBoxFlat.new()
		fsb.bg_color = fill_col
		fsb.set_corner_radius_all(3)
		fsb.anti_aliasing = false
		draw_style_box(fsb, fill)
		# 底部压暗，出一点厚度
		draw_rect(Rect2(fill.position + Vector2(0, fill.size.y - 2.0), Vector2(fill.size.x, 2.0)),
				AppTheme.fade(AppTheme.color("ink"), 0.35))
	# 分段刻度（每 20%）
	for i in range(1, 5):
		var tx := inner.position.x + inner.size.x * 0.2 * i
		draw_line(Vector2(tx, inner.position.y + 1.0), Vector2(tx, inner.end.y - 1.0),
				Color(0, 0, 0, 0.35), 2.0)
	# 右侧数字（白字 + 深描边）
	var txt := "%d/%d" % [_value, _max_value]
	var box_w := bar.size.x - 12.0
	var tp := Vector2(bar.position.x + 6.0, bar.size.y * 0.5 + 6.5)
	draw_string_outline(f, tp, txt, HORIZONTAL_ALIGNMENT_RIGHT, box_w, 18, 4, AppTheme.color("ink"))
	draw_string(f, tp, txt, HORIZONTAL_ALIGNMENT_RIGHT, box_w, 18, AppTheme.color("white"))
