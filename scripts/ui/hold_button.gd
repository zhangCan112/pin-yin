class_name HoldButton
extends Button
## 长按才生效的按钮（家长入口）。按满 hold_seconds 发 hold_completed，
## 按住期间在按钮底部画进度条；提前松开取消。普通点击不用于业务（不要连接 pressed）。

signal hold_completed

var hold_seconds: float = 1.5

var _holding := false
var _progress := 0.0
var _reduced := false
var _icon_name := ""


func setup(text: String, icon_name: String = "") -> void:
	theme_type_variation = &"SecondaryButton"
	focus_mode = Control.FOCUS_NONE
	_icon_name = icon_name
	self.text = text
	custom_minimum_size = Vector2(210, 60)
	queue_redraw()


func set_reduced_motion(reduced: bool) -> void:
	_reduced = reduced


func reset_state() -> void:
	_holding = false
	_progress = 0.0
	queue_redraw()


func _ready() -> void:
	button_down.connect(_on_down)
	button_up.connect(_on_up)


func _on_down() -> void:
	_holding = true
	_progress = 0.0


func _on_up() -> void:
	_holding = false
	_progress = 0.0
	queue_redraw()


func _process(delta: float) -> void:
	if not _holding:
		return
	_progress += delta / maxf(hold_seconds, 0.05)
	queue_redraw()
	if _progress >= 1.0:
		_holding = false
		_progress = 0.0
		queue_redraw()
		hold_completed.emit()
		if not _reduced:
			# 完成后轻微闪一下
			var tw := create_tween()
			tw.tween_property(self, "self_modulate", Color("fff3b0"), 0.08)
			tw.tween_property(self, "self_modulate", Color.WHITE, 0.18)


func _draw() -> void:
	if _progress <= 0.0:
		return
	var bar_h := 8.0
	var full_w := size.x - 4.0
	var w := full_w * clampf(_progress, 0.0, 1.0)
	var r := Rect2(2.0, size.y - bar_h - 2.0, w, bar_h)
	draw_rect(Rect2(r.position + Vector2(0, 1.5), Vector2(w, bar_h)), AppTheme.fade(AppTheme.color("ink"), 0.5))
	draw_rect(r, AppTheme.color("gold"))
	draw_rect(Rect2(r.position, Vector2(w, 2.0)), AppTheme.fade(Color("fff3b0"), 0.8))
