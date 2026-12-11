class_name UiIcons
extends RefCounted
## 像素图标加载 + 缺图时的简单形状替代 + 调号粗线绘制。
## 所有贴图都可能不存在（并行生成中），任何取用都要容忍 null。


const NAMES := ["speaker_on", "speaker_off", "home", "parent", "check", "cross", "star_on",
		"star_off", "ear", "eye", "cannon", "heart", "replay", "bulb", "arrow_back"]

const ICON_DIR := "res://assets/ui/icons/"

static var _cache := {}


static func get_icon(icon_name: String) -> Texture2D:
	if _cache.has(icon_name):
		return _cache[icon_name]
	var tex: Texture2D = null
	var path := ICON_DIR + icon_name + ".png"
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	_cache[icon_name] = tex
	return tex


## 退出清理：静态字典会一直持有 Texture2D（"resources still in use" 的来源之一）
static func clear_cache() -> void:
	_cache.clear()


## 调号粗线（圆头）：一声横线 / 二声升 / 三声 V / 四声降。
## mark_size 为标记整体宽高；不依赖字体里的调号字形。
static func draw_tone_mark(ci: CanvasItem, tone: int, center: Vector2, mark_size: Vector2,
		col: Color, line_w: float) -> void:
	if tone < 1 or tone > 4:
		return
	var hw := mark_size.x * 0.5
	var hh := mark_size.y * 0.5
	var pts := PackedVector2Array()
	match tone:
		1:
			pts.append(center + Vector2(-hw, 0))
			pts.append(center + Vector2(hw, 0))
		2:
			pts.append(center + Vector2(-hw, hh))
			pts.append(center + Vector2(hw, -hh))
		3:
			pts.append(center + Vector2(-hw, -hh))
			pts.append(center + Vector2(0, hh))
			pts.append(center + Vector2(hw, -hh))
		4:
			pts.append(center + Vector2(-hw, -hh))
			pts.append(center + Vector2(hw, hh))
	if pts.size() == 2:
		ci.draw_line(pts[0], pts[1], col, line_w, true)
	else:
		ci.draw_polyline(pts, col, line_w, true)
	for p in pts:  # 圆头端点
		ci.draw_circle(p, line_w * 0.5, col)


## 图标缺失时的替代简单图形（画在 rect 内，单色）
static func draw_fallback(ci: CanvasItem, icon_name: String, rect: Rect2, col: Color) -> void:
	var c := rect.get_center()
	var u := minf(rect.size.x, rect.size.y) / 16.0
	var w := 2.2 * u
	match icon_name:
		"speaker_on", "speaker_off":
			ci.draw_rect(Rect2(c + Vector2(-5, -3) * u, Vector2(4, 6) * u), col)
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-1, -3) * u,
					c + Vector2(3, -7) * u, c + Vector2(3, 7) * u, c + Vector2(-1, 3) * u]), col)
			if icon_name == "speaker_on":
				ci.draw_arc(c + Vector2(3, 0) * u, 4.0 * u, -0.9, 0.9, 8, col, w, true)
				ci.draw_arc(c + Vector2(3, 0) * u, 6.5 * u, -0.9, 0.9, 8, col, w, true)
			else:
				ci.draw_line(c + Vector2(4, -4) * u, c + Vector2(8, 4) * u, col, w, true)
				ci.draw_line(c + Vector2(8, -4) * u, c + Vector2(4, 4) * u, col, w, true)
		"home":
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-7, -1) * u,
					c + Vector2(0, -7) * u, c + Vector2(7, -1) * u]), col)
			ci.draw_rect(Rect2(c + Vector2(-5, -1) * u, Vector2(10, 8) * u), col)
		"parent":
			ci.draw_circle(c + Vector2(0, -3) * u, 3.2 * u, col)
			ci.draw_rect(Rect2(c + Vector2(-6, 1) * u, Vector2(12, 6) * u), col)
		"check":
			var pts := PackedVector2Array([c + Vector2(-6, 0) * u, c + Vector2(-2, 4) * u,
					c + Vector2(6, -5) * u])
			ci.draw_polyline(pts, col, w, true)
			for p in pts:
				ci.draw_circle(p, w * 0.5, col)
		"cross":
			ci.draw_line(c + Vector2(-5, -5) * u, c + Vector2(5, 5) * u, col, w, true)
			ci.draw_line(c + Vector2(-5, 5) * u, c + Vector2(5, -5) * u, col, w, true)
			for p in [c + Vector2(-5, -5) * u, c + Vector2(5, 5) * u,
					c + Vector2(-5, 5) * u, c + Vector2(5, -5) * u]:
				ci.draw_circle(p, w * 0.5, col)
		"star_on", "star_off":
			ci.draw_colored_polygon(_star_pts(c, 7.0 * u, 3.0 * u), col)
		"ear":
			ci.draw_arc(c + Vector2(-1, 1) * u, 5.0 * u, -2.4, 0.7, 10, col, w, true)
			ci.draw_arc(c + Vector2(-0.5, 1) * u, 2.2 * u, -2.0, 1.3, 8, col, w * 0.8, true)
			ci.draw_circle(c + Vector2(-3, 6) * u, 1.2 * u, col)
		"eye":
			var pts := PackedVector2Array()
			for i in 17:
				var a := TAU * float(i) / 16.0
				pts.append(c + Vector2(cos(a) * 7.0, sin(a) * 4.2) * u)
			ci.draw_polyline(pts, col, w, true)
			ci.draw_circle(c, 2.4 * u, col)
		"cannon":
			ci.draw_rect(Rect2(c + Vector2(-6, -3) * u, Vector2(10, 5) * u), col)
			ci.draw_rect(Rect2(c + Vector2(4, -2) * u, Vector2(4, 3) * u), col)
			ci.draw_arc(c + Vector2(-1, 4) * u, 2.8 * u, 0, TAU, 14, col, w, true)
		"heart":
			ci.draw_circle(c + Vector2(-2.6, -2) * u, 3.0 * u, col)
			ci.draw_circle(c + Vector2(2.6, -2) * u, 3.0 * u, col)
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-5.4, -0.8) * u,
					c + Vector2(5.4, -0.8) * u, c + Vector2(0, 6) * u]), col)
		"replay":
			ci.draw_arc(c, 5.5 * u, -2.2, 2.4, 14, col, w, true)
			var e := c + Vector2(cos(2.4), sin(2.4)) * 5.5 * u
			ci.draw_colored_polygon(PackedVector2Array([e + Vector2(3, 0) * u,
					e + Vector2(-1.5, -2.5) * u, e + Vector2(-1.5, 2.5) * u]), col)
		"bulb":
			ci.draw_arc(c + Vector2(0, -2) * u, 4.6 * u, -2.6, 0.5, 14, col, w, true)
			ci.draw_arc(c + Vector2(0, -2) * u, 4.6 * u, 0.7, 2.9, 14, col, w, true)
			ci.draw_line(c + Vector2(-3.2, 2.2) * u, c + Vector2(3.2, 2.2) * u, col, w * 0.9, true)
			ci.draw_rect(Rect2(c + Vector2(-1.8, 3.2) * u, Vector2(3.6, 2.6) * u), col)
			ci.draw_line(c + Vector2(0, -4.5) * u, c + Vector2(0, -0.5) * u, col, w * 0.7, true)
		"arrow_back":
			ci.draw_line(c + Vector2(6, 0) * u, c + Vector2(-4, 0) * u, col, w, true)
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-7, 0) * u,
					c + Vector2(-2, -4) * u, c + Vector2(-2, 4) * u]), col)
		_:
			ci.draw_rect(Rect2(c - Vector2(5, 5) * u, Vector2(10, 10) * u), col)


static func _star_pts(center: Vector2, outer: float, inner: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 10:
		var ang := -PI * 0.5 + TAU * float(i) / 10.0
		var r := outer if i % 2 == 0 else inner
		pts.append(center + Vector2(cos(ang), sin(ang)) * r)
	return pts
