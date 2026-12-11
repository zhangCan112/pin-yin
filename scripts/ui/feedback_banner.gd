class_name FeedbackBanner
extends PanelContainer
## 一句话反馈条：左侧图标 + 一行文字（最多两行）+ 右侧重听喇叭。
## kind: "info" | "hint" | "wrong" | "correct" | "praise"

signal replay_pressed

const HEIGHT := 50.0

var _icon: BannerIcon
var _label: Label
var _replay_btn: IconButton


func setup() -> void:
	custom_minimum_size = Vector2(0, HEIGHT)

	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	add_child(box)

	_icon = BannerIcon.new()
	_icon.custom_minimum_size = Vector2(30, 30)
	_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(_icon)

	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 26)
	_label.add_theme_color_override("font_color", AppTheme.color("white"))
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.max_lines_visible = 2
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(_label)

	_replay_btn = IconButton.new()
	_replay_btn.setup("speaker_on", 44)
	_replay_btn.pressed.connect(func() -> void: replay_pressed.emit())
	box.add_child(_replay_btn)

	show_message("", "info")


func show_message(text: String, kind: String) -> void:
	add_theme_stylebox_override("panel", _kind_sb(kind))
	_icon.icon_name = _kind_icon(kind)
	_icon.queue_redraw()
	_label.text = text


func set_replay_visible(visible: bool) -> void:
	_replay_btn.visible = visible


func reset_state() -> void:
	show_message("", "info")
	set_replay_visible(true)


func _kind_sb(kind: String) -> StyleBoxFlat:
	var bg := AppTheme.color("panel_dark")
	match kind:
		"hint":
			bg = Color(0.16, 0.19, 0.29, 0.9)   # 深棕偏蓝
		"wrong":
			bg = Color(0.44, 0.13, 0.11, 0.92)  # 暗红
		"correct", "praise":
			bg = Color(0.12, 0.31, 0.13, 0.92)  # 暗绿
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = AppTheme.fade(AppTheme.color("brown"), 0.9)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(12)
	sb.content_margin_left = 12
	sb.content_margin_right = 8
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	sb.anti_aliasing = false
	return sb


func _kind_icon(kind: String) -> String:
	match kind:
		"wrong":
			return "cross"
		"correct":
			return "check"
		"praise":
			return "star_on"
	return "bulb"  # info / hint


## ---- 内部类：反馈图标（贴图或降级形状） ----
class BannerIcon:
	extends Control
	var icon_name := "bulb"

	func _draw() -> void:
		var tex := UiIcons.get_icon(icon_name)
		var r := Rect2(Vector2.ZERO, size).grow(-2.0)
		if tex:
			draw_texture_rect(tex, r, false)
		else:
			UiIcons.draw_fallback(self, icon_name, r, AppTheme.color("white"))
