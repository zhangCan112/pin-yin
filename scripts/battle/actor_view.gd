class_name ActorView
extends Node2D
## 底边中点锚定的精灵演员（坦克/英雄/敌人）。贴图缺失时降级为带名字的色块。
## 归一化锚点（muzzle/hand/body）优先取 assets/sprites/sprites.json，缺失用调用方给的默认值。

const SPRITE_DIR := "res://assets/sprites/"
const JSON_PATH := SPRITE_DIR + "sprites.json"

static var _json_cache := {}
static var _tex_cache := {}
static var _color_cache := {}


## 从贴图取主色（粒子碎块调色板用）：不透明像素量化到 4 位/通道后计数，
## 取最多的 n 个且彼此色相差得开；跳过灰阶（描边/钢铁），不够时再放宽。
## 读不到贴图返回 []。
static func dominant_colors(tex_name: String, n: int = 3) -> Array:
	if _color_cache.has(tex_name):
		return _color_cache[tex_name]
	var out: Array = []
	var tex := load_tex(tex_name)
	if tex != null:
		var img: Image = tex.get_image()
		if img != null:
			if img.is_compressed():
				img.decompress()
			var w := img.get_width()
			var h := img.get_height()
			var step := maxi(1, int(ceil(sqrt(float(w * h) / 4000.0))))
			var counts := {}
			var colors := {}
			for y in range(0, h, step):
				for x in range(0, w, step):
					var c := img.get_pixel(x, y)
					if c.a < 0.9:
						continue
					var key := "%x%x%x" % [int(c.r * 15.0), int(c.g * 15.0), int(c.b * 15.0)]
					counts[key] = int(counts.get(key, 0)) + 1
					colors[key] = c
			var keys: Array = counts.keys()
			keys.sort_custom(func(a, b) -> bool: return int(counts[a]) > int(counts[b]))
			for no_grey in [true, false]:
				if out.size() >= n:
					break
				for k: String in keys:
					var c: Color = colors[k]
					if maxf(c.r, maxf(c.g, c.b)) < 0.38:
						continue  # 描边 / 暗部：碎块发黑不好看
					if no_grey and maxf(c.r, maxf(c.g, c.b)) - minf(c.r, minf(c.g, c.b)) < 0.12:
						continue
					var close := false
					for o: Color in out:
						if Vector3(c.r - o.r, c.g - o.g, c.b - o.b).length() < 0.22:
							close = true
							break
					if not close:
						out.append(c)
						if out.size() >= n:
							break
			# 不足 n 个（近灰的单色怪）：用已有主色的明暗变体补齐
			var base: Color = out[0]
			while out.size() < n:
				out.append(base.darkened(0.25) if out.size() % 2 == 1 else base.lightened(0.3))
	_color_cache[tex_name] = out
	return out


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
	_color_cache.clear()


var _sprite: Sprite2D = null
var _tex_name := ""
var _disp := Vector2(200, 200)      # 显示尺寸（贴图缺失时的色块尺寸）
var _fit := "width"                 # "width"：按显示宽定缩放；"height"：按显示高
var _fb_color := Color(0.4, 0.7, 0.3)
var _label := ""
var _centered := false              # 原点在贴图中心（飞行物用）；默认在底边中点
var _nearest := false               # 最近邻过滤（像素风小精灵放大/旋转时保持硬边）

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


## 换贴图（状态切换）；保持当前显示基准（宽或高）与锚点（底边中点 / 中心）不变。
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
			_sprite.texture_filter = (CanvasItem.TEXTURE_FILTER_NEAREST if _nearest
					else CanvasItem.TEXTURE_FILTER_PARENT_NODE)
			add_child(_sprite)
			queue_redraw()  # 色块退场
		_sprite.texture = tex
		var s := _disp.x / tex.get_width() if _fit == "width" else _disp.y / tex.get_height()
		_sprite.scale = Vector2(s, s)
		_sprite.offset = _tex_offset(tex.get_width(), tex.get_height())
		_sprite.visible = true
	queue_redraw()


## 让原点落在贴图中心（默认是底边中点）。飞行物用：position 就是弹体中心，
## 弹道起点 / 命中点 / 气泡避让都按中心算。
func set_center_anchored(on: bool) -> void:
	if _centered == on:
		return
	_centered = on
	if _sprite != null:
		var tex := _sprite.texture
		if tex != null:
			_sprite.offset = _tex_offset(tex.get_width(), tex.get_height())
	queue_redraw()


## 像素风小精灵用最近邻过滤（默认跟随父节点的线性过滤）
func set_nearest_filter(on := true) -> void:
	_nearest = on
	if _sprite != null:
		_sprite.texture_filter = (CanvasItem.TEXTURE_FILTER_NEAREST if on
				else CanvasItem.TEXTURE_FILTER_PARENT_NODE)


## 贴图左上角相对原点的偏移：centered=false 时原点在底边中点，true 时在中心
func _tex_offset(tex_w: int, tex_h: int) -> Vector2:
	return (Vector2(-tex_w * 0.5, -tex_h * 0.5) if _centered
			else Vector2(-tex_w * 0.5, -tex_h))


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


## 显示包围盒的几何中心（局部坐标）。与 anchor_point 不同：不看 sprites.json 的
## hand / muzzle 锚点——那些是"手 / 炮口"，可能偏在身体一侧。
func center_point() -> Vector2:
	return Vector2(0.0, (0.5 - _origin_y()) * display_size().y)


## 归一化锚点 → 局部坐标（原点 = 底边中点；set_center_anchored(true) 后 = 中心）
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
			if _centered:
				pt.y += tex.get_height() * s * 0.5
			return pt
	pt = Vector2((nx - 0.5) * _disp.x, (ny - _origin_y()) * _disp.y)
	return pt


## 原点在显示高度的哪个比例处：底边中点 = 1.0，中心 = 0.5
func _origin_y() -> float:
	return 0.5 if _centered else 1.0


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
	# 降级：带名字的色块（锚定在底边中点 / 中心）
	var rect := Rect2(Vector2(-_disp.x * 0.5, -_disp.y * _origin_y()), _disp)
	draw_rect(rect, _fb_color)
	draw_rect(rect, AppTheme.fade(Color(0, 0, 0), 0.25), false, 3.0)
	var f := AppTheme.font_ui()
	var fs := clampi(int(_disp.y * 0.16), 14, 34)
	var c := Vector2(0, -_disp.y * 0.5 + fs * 0.36)
	draw_string_outline(f, c, _label, HORIZONTAL_ALIGNMENT_CENTER, _disp.x, fs, 4, AppTheme.color("ink"))
	draw_string(f, c, _label, HORIZONTAL_ALIGNMENT_CENTER, _disp.x, fs, AppTheme.color("white"))
