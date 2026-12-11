class_name IconButton
extends Button
## 圆形木底图标按钮；图标贴图缺失时用简单形状代替。

var _icon_name := ""
var _side := 56


func setup(icon_name: String, side: int = 56) -> void:
	_icon_name = icon_name
	_side = side
	theme_type_variation = &"IconButton"
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size = Vector2(side, side)
	queue_redraw()


func set_icon_name(icon_name: String) -> void:
	_icon_name = icon_name
	queue_redraw()


func reset_state() -> void:
	button_pressed = false
	queue_redraw()


func _draw() -> void:
	var side := minf(size.x, size.y)
	var inset := side * 0.2
	var rect := Rect2(inset, inset, side - inset * 2.0, side - inset * 2.0)
	if button_pressed:
		rect.position.y += 2.0  # 按下内容下移
	var a := 0.55 if disabled else 1.0
	var tex := UiIcons.get_icon(_icon_name)
	if tex:
		draw_texture_rect(tex, rect.grow(-1.0), false, Color(1, 1, 1, a))
	else:
		UiIcons.draw_fallback(self, _icon_name, rect, Color(1, 1, 1, a))
