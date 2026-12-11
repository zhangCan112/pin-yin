class_name SkyBackground
extends Control
## 通用背景：分层色带天空 + 远城剪影 + 慢漂云 + 草地/泥土条 + 方块树与草丛花。
## 贴图缺失时用纯色/简单形状降级。减少动态时云静止。

const TEX_DIR := "res://assets/textures/"

var _ground_h := 120
var _with_city := true
var _with_trees := true
var _reduced := false
var _t := 0.0
var _tex_cache := {}
var _cloud_white := StyleBoxFlat.new()
var _cloud_shade := StyleBoxFlat.new()

# 云：[种类, 基准 y, 速度, 相位]
var _clouds := [[0, 40.0, 11.0, 0.0], [1, 105.0, 15.0, 420.0],
		[0, 175.0, 8.0, 840.0], [1, 240.0, 12.0, 1150.0]]


func setup(ground_height: int, with_city: bool = true, with_trees: bool = true) -> void:
	_ground_h = ground_height
	_with_city = with_city
	_with_trees = with_trees
	queue_redraw()


func set_reduced_motion(reduced: bool) -> void:
	_reduced = reduced
	queue_redraw()


func ground_top_y() -> float:
	return size.y - float(_ground_h)


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	_cloud_white.bg_color = Color(1, 1, 1, 0.96)
	_cloud_white.set_corner_radius_all(8)
	_cloud_white.anti_aliasing = false
	_cloud_shade.bg_color = Color(0.78, 0.89, 1.0, 0.9)
	_cloud_shade.set_corner_radius_all(8)
	_cloud_shade.anti_aliasing = false
	resized.connect(queue_redraw)


func _process(delta: float) -> void:
	if _reduced:
		return
	_t += delta
	queue_redraw()


func _tex(file_name: String) -> Texture2D:
	if not _tex_cache.has(file_name):
		var t: Texture2D = null
		var p := TEX_DIR + file_name
		if ResourceLoader.exists(p):
			t = load(p) as Texture2D
		_tex_cache[file_name] = t
	return _tex_cache[file_name]


func _draw() -> void:
	var w := size.x
	var g_top := ground_top_y()
	# 1. 天空：24px 分层色带（像素感）
	var y := 0.0
	while y < g_top:
		var k := clampf((y + 12.0) / maxf(g_top, 1.0), 0.0, 1.0)
		var col := AppTheme.color("sky_top").lerp(AppTheme.color("sky_bottom"), k)
		draw_rect(Rect2(0, y, w, minf(24.0, g_top - y)), col)
		y += 24.0
	# 2. 远城剪影（贴在草地上沿）
	_draw_city(w, g_top)
	# 3. 云
	_draw_clouds(w)
	# 4. 草地/泥土条
	_draw_ground(w, g_top)
	# 5. 方块树与草丛花
	if _with_trees:
		_draw_trees(g_top)
	_draw_flora(g_top)


func _draw_city(w: float, g_top: float) -> void:
	if not _with_city:
		return
	var tex := _tex("city.png")
	if tex:
		var y := g_top - tex.get_height()
		var x := 0.0
		while x < w:
			draw_texture_rect(tex, Rect2(x, y, tex.get_width(), tex.get_height()), false)
			x += tex.get_width()
		return
	# 降级：程序画一排蓝灰方块楼
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260101
	var x := -12.0
	while x < w:
		var bw := rng.randf_range(28.0, 56.0)
		var bh := rng.randf_range(26.0, 74.0)
		var col := Color("6f9fd8").darkened(rng.randf_range(0.0, 0.22))
		draw_rect(Rect2(x, g_top - bh, bw - 7.0, bh), AppTheme.fade(col, 0.85))
		if rng.randf() < 0.4:
			draw_rect(Rect2(x + bw * 0.3, g_top - bh - 9.0, 9.0, 9.0), AppTheme.fade(col, 0.85))
		x += bw


func _draw_clouds(w: float) -> void:
	for cl in _clouds:
		var kind: int = cl[0]
		var base_y: float = cl[1]
		var speed: float = cl[2]
		var phase: float = cl[3]
		var x := fposmod(_t * speed + phase, w + 300.0) - 300.0
		var tex := _tex("cloud_1.png" if kind == 0 else "cloud_2.png")
		if tex:
			draw_texture_rect(tex, Rect2(x, base_y, tex.get_width(), tex.get_height()), false)
		else:
			# 降级：三个圆角块拼一朵云（先阴影层再白层）
			var blobs := [Rect2(x, base_y + 8.0, 42.0, 20.0),
					Rect2(x + 30.0, base_y, 52.0, 26.0),
					Rect2(x + 72.0, base_y + 10.0, 38.0, 18.0)]
			for r in blobs:
				draw_style_box(_cloud_shade, Rect2(r.position + Vector2(0, 3), r.size))
			for r in blobs:
				draw_style_box(_cloud_white, r)


func _draw_ground(w: float, g_top: float) -> void:
	var grass := _tex("grass_side.png")
	var dirt := _tex("dirt.png")
	var gh := float(_ground_h)
	var top_h := 14.0
	if grass:
		top_h = minf(32.0, gh)
		draw_texture_rect(grass, Rect2(0, g_top, w, top_h), true)
	else:
		# 降级：绿色条 + 锯齿草边
		draw_rect(Rect2(0, g_top, w, top_h), AppTheme.color("grass"))
		var x := 0.0
		var k := 0
		while x < w:
			var th := 8.0 if k % 2 == 0 else 4.0
			draw_rect(Rect2(x, g_top - th, 8.0, th), AppTheme.color("grass"))
			x += 8.0
			k += 1
	var rest_y := g_top + top_h
	var rest_h := g_top + gh - rest_y
	if rest_h > 0.0:
		if dirt:
			draw_texture_rect(dirt, Rect2(0, rest_y, w, rest_h), true)
		else:
			draw_rect(Rect2(0, rest_y, w, rest_h), AppTheme.color("dirt"))
			var rng := RandomNumberGenerator.new()
			rng.seed = 777
			var n := int(w * rest_h / 2600.0)
			for i in n:
				var px := rng.randf_range(0.0, w)
				var py := rng.randf_range(rest_y + 4.0, g_top + gh - 6.0)
				var c := AppTheme.color("dirt_dark") if i % 2 == 0 else Color("9b6b3c")
				draw_rect(Rect2(px, py, 3.0, 3.0), AppTheme.fade(c, 0.5))
	# 底部压暗一条，增强层次
	draw_rect(Rect2(0, g_top + gh - 6.0, w, 6.0), AppTheme.fade(AppTheme.color("dirt_dark"), 0.5))


func _draw_trees(g_top: float) -> void:
	var leaf := _tex("leaf.png")
	var log := _tex("log.png")
	var spots := [[110.0, 1.3], [310.0, 0.9], [850.0, 1.05], [1180.0, 1.45]]
	for s in spots:
		var x: float = s[0]
		var sc: float = s[1]
		var trunk_w := 18.0 * sc
		var trunk_h := 42.0 * sc
		if log:
			draw_texture_rect(log, Rect2(x - trunk_w * 0.5, g_top - trunk_h, trunk_w, trunk_h), true)
		else:
			draw_rect(Rect2(x - trunk_w * 0.5, g_top - trunk_h, trunk_w, trunk_h), Color("7a4a26"))
		# 方块树冠：三层方块
		var layers := [[46.0, 30.0, -58.0], [60.0, 26.0, -84.0], [34.0, 22.0, -106.0]]
		for L in layers:
			var lw: float = L[0] * sc
			var lh: float = L[1] * sc
			var ly: float = g_top + L[2] * sc
			if leaf:
				draw_texture_rect(leaf, Rect2(x - lw * 0.5, ly, lw, lh), true)
			else:
				draw_rect(Rect2(x - lw * 0.5, ly, lw, lh), AppTheme.color("grass_dark"))


func _draw_flora(g_top: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var x := 26.0
	while x < size.x - 26.0:
		var kind := rng.randi() % 5
		var tex_name := ""
		if kind == 0 or kind == 1:
			tex_name = "tuft_1.png" if kind == 0 else "tuft_2.png"
		elif kind == 2:
			tex_name = "flower_red.png"
		elif kind == 3:
			tex_name = "flower_yellow.png"
		var t: Texture2D = null
		if tex_name != "":
			t = _tex(tex_name)
		if t:
			draw_texture_rect(t, Rect2(x, g_top - 14.0, 16.0, 16.0), false)
		else:
			_fallback_flora(Vector2(x + 8.0, g_top), kind)
		x += rng.randf_range(48.0, 112.0)


func _fallback_flora(base: Vector2, kind: int) -> void:
	if kind <= 1:
		# 草丛：三根小叶片
		for off in [-4.0, 0.0, 4.0]:
			var h := 10.0 if off == 0.0 else 7.0
			draw_rect(Rect2(base.x + off - 1.5, base.y - h, 3.0, h), AppTheme.color("grass_dark"))
	else:
		# 小花：四瓣 + 花芯
		var petal := AppTheme.color("red") if kind == 2 else AppTheme.color("gold")
		for off in [Vector2(-3, -3), Vector2(3, -3), Vector2(-3, 3), Vector2(3, 3)]:
			draw_circle(base + off + Vector2(0, -6), 2.2, petal)
		draw_circle(base + Vector2(0, -6), 2.0, Color("fff3b0"))
