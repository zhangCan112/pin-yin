class_name ActorView
extends Node2D
## 底边中点锚定的精灵演员（坦克/英雄/敌人）。贴图缺失时降级为带名字的色块。
## 归一化锚点（muzzle/hand/body）优先取 assets/sprites/sprites.json，缺失用调用方给的默认值。

const SPRITE_DIR := "res://assets/sprites/"
const JSON_PATH := SPRITE_DIR + "sprites.json"

static var _json_cache := {}
static var _tex_cache := {}


## 读取 sprites.json（缺失/损坏返回 {}，不报错）
static func sprite_meta() -> Dictionary:
	if _json_cache.has("data"):
		return _json_cache["data"]
	var data := {}
	var f := FileAccess.open(JSON_PATH, FileAccess.READ)  # 不做 file_exists 探测（导出后探测失效）
	if f != null:
		var parser := JSON.new()
		if parser.parse(f.get_as_text()) == OK and parser.data is Dictionary:
			data = parser.data
	_json_cache["data"] = data
	return data


static func load_tex(tex_name: String) -> Texture2D:
	if _tex_cache.has(tex_name):
		return _tex_cache[tex_name]
	var t: Texture2D = null
	var path := SPRITE_DIR + tex_name + ".png"
	if ResourceLoader.exists(path):
		t = load(path) as Texture2D
	_tex_cache[tex_name] = t
	return t


## 退出清理：静态字典会一直持有 Texture2D / JSON 数据
static func clear_cache() -> void:
	_tex_cache.clear()
	_json_cache.clear()


var _sprite: Sprite2D = null
var _tex_name := ""
var _disp := Vector2(200, 200)      # 显示尺寸（贴图缺失时的色块尺寸）
var _fit := "width"                 # "width"：按显示宽定缩放；"height"：按显示高
var _fb_color := Color(0.4, 0.7, 0.3)
var _label := ""

var _shadow_enabled := false        # 接地阴影（画在本体之下，跟随位移）
var _shadow_width_ratio := 0.72     # 阴影宽 = 显示宽 × 比例
var _shadow_height := 13.0          # 阴影椭圆高（px）
const SHADOW_PRESS := 4.0           # 椭圆中心在底边中点之下压 4px


## 建立演员。tex_name 缺失时画 _fb_color 色块并写 _label。
func setup(tex_name: String, disp_w: float, disp_h: float, fit: String,
		fb_color: Color, label_text: String) -> void:
	_disp = Vector2(disp_w, disp_h)
	_fit = fit
	_fb_color = fb_color
	_label = label_text
	set_tex(tex_name)


## 换贴图（状态切换）；保持当前显示基准（宽或高）与底边中点锚定。
func set_tex(tex_name: String) -> void:
	_tex_name = tex_name
	var tex := load_tex(tex_name)
	if tex == null and _sprite != null:
		_sprite.visible = false
		_sprite = null
		queue_redraw()
	if tex != null:
		if _sprite == null:
			_sprite = Sprite2D.new()
			_sprite.centered = false
			add_child(_sprite)
			queue_redraw()  # 色块退场
		_sprite.texture = tex
		var s := _disp.x / tex.get_width() if _fit == "width" else _disp.y / tex.get_height()
		_sprite.scale = Vector2(s, s)
		_sprite.offset = Vector2(-tex.get_width() * 0.5, -tex.get_height())
		_sprite.visible = true
	queue_redraw()


func has_tex() -> bool:
	return _sprite != null and _sprite.visible


## 开启接地阴影：柔和椭圆画在底边中点下方（本体之下，跟随位移）
func set_contact_shadow(enabled: bool, width_ratio := 0.72, height := 13.0) -> void:
	_shadow_enabled = enabled
	_shadow_width_ratio = width_ratio
	_shadow_height = height
	queue_redraw()


## 等比调整显示高度（height 适配模式下用于右缘校验）
func set_display_height(h: float) -> void:
	if _fit != "height":
		return
	_disp.y = h
	var tex := load_tex(_tex_name)
	if _sprite != null and tex != null:
		var s := _disp.y / tex.get_height()
		_sprite.scale = Vector2(s, s)


## 当前显示尺寸（贴图实际缩放后的包围盒；缺失时为 _disp）
func display_size() -> Vector2:
	var tex := load_tex(_tex_name)
	if tex != null:
		var s := _disp.x / tex.get_width() if _fit == "width" else _disp.y / tex.get_height()
		return Vector2(tex.get_width(), tex.get_height()) * s
	return _disp


## 归一化锚点 → 局部坐标（原点 = 底边中点）
func anchor_point(nx: float, ny: float) -> Vector2:
	var meta: Dictionary = sprite_meta().get(_tex_name, {})
	var anchors: Dictionary = meta.get("anchors", {})
	var pt := Vector2.ZERO
	if anchors.has("muzzle") or anchors.has("hand") or anchors.has("body"):
		var a: Array = anchors.get("muzzle", anchors.get("hand", anchors.get("body", [0.5, 0.5])))
		var tex := load_tex(_tex_name)
		if tex != null:
			var s := _disp.x / tex.get_width() if _fit == "width" else _disp.y / tex.get_height()
			pt = Vector2((float(a[0]) - 0.5) * tex.get_width(), (float(a[1]) - 1.0) * tex.get_height()) * s
			return pt
	pt = Vector2((nx - 0.5) * _disp.x, (ny - 1.0) * _disp.y)
	return pt


func _draw() -> void:
	if _shadow_enabled:
		_draw_contact_shadow()
	if not has_tex():
		_draw_fallback_block()


## 柔和椭圆接触阴影：4 层同心椭圆由外向内加深（像素风），中心在底边中点略下压
func _draw_contact_shadow() -> void:
	var w := display_size().x * _shadow_width_ratio
	var h := _shadow_height
	var steps := 4
	for i in steps:
		var t := float(i) / float(steps)                 # 0 → 0.75
		var shrink := 1.0 - 0.45 * t                     # 外层 1.0 → 内层 0.6625
		var rw := w * 0.5 * shrink
		var rh := maxf(h * 0.5 * shrink, 1.0)
		var a := 0.10 + 0.12 * t                         # 外层 0.10 → 内层 0.19
		draw_set_transform(Vector2(0, SHADOW_PRESS), 0.0, Vector2(1.0, rh / maxf(rw, 0.001)))
		draw_circle(Vector2.ZERO, rw, Color(0.10, 0.07, 0.03, a))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_fallback_block() -> void:
	# 降级：带名字的色块（底边中点锚定）
	var rect := Rect2(Vector2(-_disp.x * 0.5, -_disp.y), _disp)
	draw_rect(rect, _fb_color)
	draw_rect(rect, AppTheme.fade(Color(0, 0, 0), 0.25), false, 3.0)
	var f := AppTheme.font_ui()
	var fs := clampi(int(_disp.y * 0.16), 14, 34)
	var c := Vector2(0, -_disp.y * 0.5 + fs * 0.36)
	draw_string_outline(f, c, _label, HORIZONTAL_ALIGNMENT_CENTER, _disp.x, fs, 4, AppTheme.color("ink"))
	draw_string(f, c, _label, HORIZONTAL_ALIGNMENT_CENTER, _disp.x, fs, AppTheme.color("white"))
