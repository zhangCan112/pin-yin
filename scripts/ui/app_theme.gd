class_name AppTheme
extends RefCounted
## 主题与字体（静态）。厚底圆角"方块感"风格，见 TECH_SPEC_B §2。
## 字体缺失时回退 ThemeDB.fallback_font，绝不报错中断。

## ---- 色板（键名固定） ----
const C := {
	"sky_top": Color("4aa3f0"),
	"sky_bottom": Color("9ad4fb"),
	"grass": Color("6fbf44"),
	"grass_dark": Color("4f9a2e"),
	"dirt": Color("8a5a2b"),
	"dirt_dark": Color("5f3d1c"),
	"cream": Color("f7e9c8"),
	"cream_pressed": Color("e9d6ac"),
	"brown": Color("6b4423"),
	"ink": Color("4a2e14"),
	"orange": Color("f5a623"),
	"orange_dark": Color("c97f0c"),
	"red": Color("d9453b"),
	"green": Color("4caf50"),
	"gold": Color("ffc107"),
	"white": Color("fffaf0"),
	"panel_dark": Color(0.2314, 0.1412, 0.0706, 0.82),
	"blue_hp": Color("5ec13a"),
	"yellow_hp": Color("f5c518"),
	"red_hp": Color("e53935"),
}

const FONT_UI_PATH := "res://assets/fonts/ui_bold.ttf"
const FONT_KAI_PATH := "res://assets/fonts/kai.ttf"
const FONT_TITLE_PATH := "res://assets/fonts/title.ttf"

static var _font_cache := {}


static func color(name: String) -> Color:
	return C.get(name, Color.MAGENTA)


## 返回带新透明度的颜色
static func fade(c: Color, a: float) -> Color:
	var out := c
	out.a = a
	return out


static func font_ui() -> Font:
	return _load_font("ui", FONT_UI_PATH)


## 楷体：用 FontVariation 加一点字重（笔画太细，孩子看着费劲），结果缓存
static func font_kai() -> Font:
	if _font_cache.has("kai"):
		return _font_cache["kai"]
	var base: Font = null
	if ResourceLoader.exists(FONT_KAI_PATH):
		base = load(FONT_KAI_PATH) as Font
	var f: Font
	if base != null:
		var fv := FontVariation.new()
		fv.base_font = base
		fv.variation_embolden = 0.4
		f = fv
	else:
		f = ThemeDB.fallback_font  # 字体缺失仍回退默认字体
	_font_cache["kai"] = f
	return f


static func font_title() -> Font:
	return _load_font("title", FONT_TITLE_PATH)


static func _load_font(key: String, path: String) -> Font:
	if _font_cache.has(key):
		return _font_cache[key]
	var f: Font = null
	if ResourceLoader.exists(path):
		f = load(path) as Font
	if f == null:
		f = ThemeDB.fallback_font
	_font_cache[key] = f
	return f


## 通用扁平圆角样式（像素感：关抗锯齿）
static func flat_stylebox(bg: Color, border: Color, radius := 10, border_w := 3) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = false
	return sb


## 组装整套主题
static func build_theme() -> Theme:
	var t := Theme.new()
	var f_ui := font_ui()
	var f_kai := font_kai()
	var f_title := font_title()

	var cream := color("cream")
	var cream_p := color("cream_pressed")
	var brown := color("brown")
	var ink := color("ink")
	var dirt_dark := color("dirt_dark")
	var orange := color("orange")
	var orange_d := color("orange_dark")
	var white := color("white")

	# ---- Button 基类（默认）：奶油厚底 ----
	_button_styles(t, "Button", cream, cream_p, dirt_dark, 10)
	_button_text(t, "Button", f_ui, 28, ink)

	# ---- SecondaryButton ----
	t.set_type_variation("SecondaryButton", "Button")
	_button_styles(t, "SecondaryButton", cream, cream_p, dirt_dark, 10)
	_button_text(t, "SecondaryButton", f_ui, 30, ink)

	# ---- PrimaryButton（橙底） ----
	t.set_type_variation("PrimaryButton", "Button")
	_button_styles(t, "PrimaryButton", orange, orange_d, orange_d.darkened(0.3), 10)
	_button_text(t, "PrimaryButton", f_title, 40, white, ink, 6)

	# ---- AttackButton（更大圆角） ----
	t.set_type_variation("AttackButton", "Button")
	_button_styles(t, "AttackButton", orange, orange_d, orange_d.darkened(0.3), 14)
	_button_text(t, "AttackButton", f_title, 48, white, ink, 8)

	# ---- OptionTile（选项瓦片，字号由组件按内容覆盖） ----
	t.set_type_variation("OptionTile", "Button")
	_button_styles(t, "OptionTile", cream, cream_p, dirt_dark, 10, 8.0)
	_button_text(t, "OptionTile", f_ui, 28, ink)

	# ---- IconButton（圆形木底） ----
	t.set_type_variation("IconButton", "Button")
	_circle_styles(t, "IconButton", color("dirt"), color("dirt_dark"), color("ink"))

	# ---- Label 基类 ----
	t.set_font("font", "Label", f_ui)
	t.set_font_size("font_size", "Label", 26)
	t.set_color("font_color", "Label", ink)

	# ---- Label 变体 ----
	t.set_type_variation("OutlineLabel", "Label")
	t.set_font("font", "OutlineLabel", f_ui)
	t.set_font_size("font_size", "OutlineLabel", 26)
	t.set_color("font_color", "OutlineLabel", white)
	t.set_color("font_outline_color", "OutlineLabel", ink)
	t.set_constant("outline_size", "OutlineLabel", 6)

	t.set_type_variation("InkLabel", "Label")
	t.set_font("font", "InkLabel", f_ui)
	t.set_font_size("font_size", "InkLabel", 26)
	t.set_color("font_color", "InkLabel", ink)

	t.set_type_variation("MutedLabel", "Label")
	t.set_font("font", "MutedLabel", f_ui)
	t.set_font_size("font_size", "MutedLabel", 22)
	t.set_color("font_color", "MutedLabel", fade(ink, 0.7))

	t.set_type_variation("TitleLabel", "Label")
	t.set_font("font", "TitleLabel", f_title)
	t.set_font_size("font_size", "TitleLabel", 64)
	t.set_color("font_color", "TitleLabel", white)
	t.set_color("font_outline_color", "TitleLabel", ink)
	t.set_constant("outline_size", "TitleLabel", 8)

	t.set_type_variation("PinyinLabel", "Label")
	t.set_font("font", "PinyinLabel", f_ui)
	t.set_font_size("font_size", "PinyinLabel", 32)
	t.set_color("font_color", "PinyinLabel", ink)

	t.set_type_variation("HanziLabel", "Label")
	t.set_font("font", "HanziLabel", f_kai)
	t.set_font_size("font_size", "HanziLabel", 48)
	t.set_color("font_color", "HanziLabel", ink)

	# ---- DarkPanel ----
	t.set_type_variation("DarkPanel", "PanelContainer")
	var panel := flat_stylebox(color("panel_dark"), brown, 14, 2)
	panel.content_margin_left = 14
	panel.content_margin_right = 14
	panel.content_margin_top = 10
	panel.content_margin_bottom = 10
	t.set_stylebox("panel", "DarkPanel", panel)

	# ---- HSlider（家长页音量条：深棕轨道 + 橙色填充 + 代码生成的奶油圆钮） ----
	var slider_track := flat_stylebox(brown, ink, 5, 2)
	slider_track.content_margin_left = 0
	slider_track.content_margin_right = 0
	slider_track.content_margin_top = 5
	slider_track.content_margin_bottom = 5
	t.set_stylebox("slider", "HSlider", slider_track)

	var slider_fill := flat_stylebox(orange, orange_d, 5, 0)
	slider_fill.content_margin_left = 0
	slider_fill.content_margin_right = 0
	slider_fill.content_margin_top = 5
	slider_fill.content_margin_bottom = 5
	t.set_stylebox("grabber_area", "HSlider", slider_fill)
	var slider_fill_hl := flat_stylebox(orange.lightened(0.12), orange_d, 5, 0)
	slider_fill_hl.content_margin_left = 0
	slider_fill_hl.content_margin_right = 0
	slider_fill_hl.content_margin_top = 5
	slider_fill_hl.content_margin_bottom = 5
	t.set_stylebox("grabber_area_highlight", "HSlider", slider_fill_hl)

	# 滑钮贴图：26px 圆形，奶油填充 + 深棕描边（1px 抗锯齿边），不依赖外部图片
	var grabber_specs := [
		["grabber", cream, ink],
		["grabber_highlight", cream.lightened(0.1), ink],
		["grabber_disabled", Color(0.66, 0.6, 0.52, 0.85), ink.darkened(0.15)],
	]
	for gs in grabber_specs:
		var gimg := Image.create_empty(26, 26, false, Image.FORMAT_RGBA8)
		for yy in 26:
			for xx in 26:
				var gd := Vector2(xx + 0.5 - 13.0, yy + 0.5 - 13.0).length()
				var gaa := clampf(13.0 - gd, 0.0, 1.0)
				if gaa > 0.0:
					var gpx: Color = gs[1] if gd <= 10.5 else gs[2]
					gpx.a *= gaa
					gimg.set_pixel(xx, yy, gpx)
		t.set_icon(str(gs[0]), "HSlider", ImageTexture.create_from_image(gimg))

	return t


## 一套按钮状态样式：厚底 + 底部 4px 阴影；按下去阴影 + 内容下移 4px
static func _button_styles(t: Theme, tn: String, bg: Color, bg_pressed: Color, shadow: Color,
		radius := 10, margin_h := 14.0) -> void:
	var brown := color("brown")

	var normal := flat_stylebox(bg, brown, radius)
	normal.shadow_color = shadow
	normal.shadow_size = 0
	normal.shadow_offset = Vector2(0, 4)
	normal.content_margin_left = margin_h
	normal.content_margin_right = margin_h
	normal.content_margin_top = 6
	normal.content_margin_bottom = 10

	var hover := flat_stylebox(bg.lightened(0.06), brown, radius)
	_copy_chrome(hover, normal)

	var pressed := flat_stylebox(bg_pressed, brown, radius)
	pressed.shadow_color = Color(0, 0, 0, 0)  # 按下无阴影
	pressed.content_margin_left = margin_h
	pressed.content_margin_right = margin_h
	pressed.content_margin_top = 10  # 内容下移 4px
	pressed.content_margin_bottom = 6

	var disabled := flat_stylebox(fade(bg, 0.55), fade(brown, 0.55), radius)
	disabled.shadow_color = fade(shadow, 0.55)
	disabled.shadow_size = 0
	disabled.shadow_offset = Vector2(0, 4)
	_copy_chrome(disabled, normal)

	t.set_stylebox("normal", tn, normal)
	t.set_stylebox("hover", tn, hover)
	t.set_stylebox("pressed", tn, pressed)
	t.set_stylebox("disabled", tn, disabled)
	t.set_stylebox("focus", tn, StyleBoxEmpty.new())


## 圆形按钮（IconButton）：corner 999 会被钳到半宽，任意尺寸都是正圆
static func _circle_styles(t: Theme, tn: String, bg: Color, bg_pressed: Color, edge: Color) -> void:
	var normal := flat_stylebox(bg, edge, 999, 3)
	normal.shadow_color = fade(bg_pressed, 0.9)
	normal.shadow_size = 0
	normal.shadow_offset = Vector2(0, 3)
	normal.content_margin_left = 6
	normal.content_margin_right = 6
	normal.content_margin_top = 6
	normal.content_margin_bottom = 8

	var hover := flat_stylebox(bg.lightened(0.06), edge, 999, 3)
	_copy_chrome(hover, normal)

	var pressed := flat_stylebox(bg_pressed, edge, 999, 3)
	pressed.shadow_color = Color(0, 0, 0, 0)
	_copy_chrome(pressed, normal)
	pressed.content_margin_top = 9
	pressed.content_margin_bottom = 5

	var disabled := flat_stylebox(fade(bg, 0.55), fade(edge, 0.55), 999, 3)
	disabled.shadow_color = fade(bg_pressed, 0.5)
	disabled.shadow_size = 0
	disabled.shadow_offset = Vector2(0, 3)
	_copy_chrome(disabled, normal)

	t.set_stylebox("normal", tn, normal)
	t.set_stylebox("hover", tn, hover)
	t.set_stylebox("pressed", tn, pressed)
	t.set_stylebox("disabled", tn, disabled)
	t.set_stylebox("focus", tn, StyleBoxEmpty.new())


static func _copy_chrome(sb: StyleBoxFlat, src: StyleBoxFlat) -> void:
	sb.content_margin_left = src.content_margin_left
	sb.content_margin_right = src.content_margin_right
	sb.content_margin_top = src.content_margin_top
	sb.content_margin_bottom = src.content_margin_bottom
	sb.shadow_color = src.shadow_color
	sb.shadow_size = src.shadow_size
	sb.shadow_offset = src.shadow_offset


static func _button_text(t: Theme, tn: String, f: Font, fs: int, col: Color,
		outline_col := Color(0, 0, 0, 0), outline := 0) -> void:
	t.set_font("font", tn, f)
	t.set_font_size("font_size", tn, fs)
	t.set_color("font_color", tn, col)
	t.set_color("font_hover_color", tn, col)
	t.set_color("font_pressed_color", tn, col)
	t.set_color("font_focus_color", tn, col)
	t.set_color("font_disabled_color", tn, fade(col, 0.55))
	if outline > 0:
		t.set_color("font_outline_color", tn, outline_col)
		t.set_constant("outline_size", tn, outline)
