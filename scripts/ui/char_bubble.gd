class_name CharBubble
extends Control
## 怪物「说」出的汉字气泡（168×168，尾巴指向右下的敌人）。
## 汉字用楷体 120px；左下角喇叭永远可见（听音题时更大更醒目）。

signal replay_pressed
signal reveal_pressed

const BUBBLE_SIZE := Vector2(168, 168)

var _char_label: Label
var _hidden_label: Label
var _pinyin_label: Label
var _ear: EarView
var _replay_btn: IconButton
var _reveal_btn: Button
var _hidden := false
var _bubble_sb := StyleBoxFlat.new()


func setup() -> void:
	custom_minimum_size = BUBBLE_SIZE
	focus_mode = Control.FOCUS_NONE
	_bubble_sb.bg_color = AppTheme.color("cream")
	_bubble_sb.border_color = AppTheme.color("brown")
	_bubble_sb.set_border_width_all(3)
	_bubble_sb.set_corner_radius_all(14)
	_bubble_sb.anti_aliasing = false

	_char_label = Label.new()
	_char_label.theme_type_variation = &"HanziLabel"
	_char_label.add_theme_font_size_override("font_size", 120)
	_char_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_char_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_char_label.position = Vector2(6, 0)
	_char_label.size = Vector2(156, 126)
	add_child(_char_label)

	_hidden_label = Label.new()
	_hidden_label.theme_type_variation = &"InkLabel"
	_hidden_label.add_theme_font_size_override("font_size", 84)
	_hidden_label.text = "？"
	_hidden_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hidden_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hidden_label.position = Vector2(6, 0)
	_hidden_label.size = Vector2(156, 126)
	_hidden_label.visible = false
	add_child(_hidden_label)

	_ear = EarView.new()
	_ear.position = Vector2(112, 18)
	_ear.size = Vector2(40, 34)
	_ear.visible = false
	add_child(_ear)

	_pinyin_label = Label.new()
	_pinyin_label.theme_type_variation = &"PinyinLabel"
	_pinyin_label.add_theme_font_size_override("font_size", 30)
	_pinyin_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pinyin_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_pinyin_label.position = Vector2(44, 104)
	_pinyin_label.size = Vector2(118, 30)
	_pinyin_label.visible = false
	add_child(_pinyin_label)

	_replay_btn = IconButton.new()
	_replay_btn.setup("speaker_on", 48)
	_replay_btn.position = Vector2(6, 108)
	_replay_btn.pressed.connect(func() -> void: replay_pressed.emit())
	add_child(_replay_btn)

	_reveal_btn = Button.new()
	_reveal_btn.theme_type_variation = &"SecondaryButton"
	_reveal_btn.text = "看字"
	_reveal_btn.add_theme_font_size_override("font_size", 20)
	_reveal_btn.focus_mode = Control.FOCUS_NONE
	_reveal_btn.custom_minimum_size = Vector2(64, 40)
	_reveal_btn.size = Vector2(64, 40)
	_reveal_btn.position = Vector2(96, 112)
	_reveal_btn.visible = false
	_reveal_btn.pressed.connect(func() -> void: reveal_pressed.emit())
	add_child(_reveal_btn)


func show_char(char: String) -> void:
	if _hidden:
		set_hidden_char(false)
	_char_label.text = char
	_char_label.visible = char != ""
	_pinyin_label.visible = false


func set_hidden_char(hidden: bool) -> void:
	_hidden = hidden
	var sz := 60 if hidden else 48
	_replay_btn.setup("speaker_on", sz)
	_replay_btn.position = Vector2(4, 100) if hidden else Vector2(6, 108)
	_char_label.visible = not hidden and _char_label.text != ""
	_hidden_label.visible = hidden
	_ear.visible = hidden
	_reveal_btn.visible = hidden
	if hidden:
		_pinyin_label.visible = false


func show_pinyin(pinyin: String) -> void:
	_pinyin_label.text = pinyin
	_pinyin_label.visible = pinyin != ""


func reset_state() -> void:
	_char_label.text = ""
	_char_label.visible = false
	set_hidden_char(false)
	show_pinyin("")


func _draw() -> void:
	var cream := AppTheme.color("cream")
	var brown := AppTheme.color("brown")
	# 尾巴（指向右下的敌人）：棕色描边 + 奶油内芯
	var outer := PackedVector2Array([Vector2(112, 138), Vector2(160, 168), Vector2(148, 128)])
	draw_colored_polygon(outer, brown)
	var cen := Vector2(140, 145)
	var inner := PackedVector2Array()
	for p in outer:
		inner.append(cen + (p - cen) * 0.62)
	draw_colored_polygon(inner, cream)
	# 气泡主体
	draw_style_box(_bubble_sb, Rect2(Vector2(2, 2), Vector2(164, 152)))


## ---- 内部类：耳朵图标（听音题提示） ----
class EarView:
	extends Control

	func _draw() -> void:
		var tex := UiIcons.get_icon("ear")
		var r := Rect2(Vector2.ZERO, size).grow(-2.0)
		if tex:
			draw_texture_rect(tex, r, false)
		else:
			UiIcons.draw_fallback(self, "ear", r, AppTheme.color("ink"))
