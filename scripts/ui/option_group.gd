class_name OptionGroup
extends VBoxContainer
## 一列「标题 + 2×2 选项」。当前步骤高亮（橙框 + 序号圆圈），非当前步骤整体变灰。
## tone_mode 时选项为 1..4，上部画大调号粗线、下部写"一声/二声/三声/四声"。

signal option_pressed(value: Variant)

const TILE_MIN := Vector2(142, 70)

var _title := ""
var _options: Array = []
var _tone_mode := false
var _step_number := 0
var _active := true
var _interactive := true
var _reduced := false
var _title_row: TitleRow
var _grid: GridContainer
var _tiles: Array = []  # OptionTile 或 null（空格）


func setup(title: String, options: Array = [], tone_mode: bool = false) -> void:
	_title = title
	_tone_mode = tone_mode
	add_theme_constant_override("separation", 6)

	_title_row = TitleRow.new()
	_title_row.custom_minimum_size = Vector2(0, 30)
	add_child(_title_row)

	_grid = GridContainer.new()
	_grid.columns = 2
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 6)
	add_child(_grid)

	set_title(title)
	set_options(options)


func set_title(title: String) -> void:
	_title = title
	if _title_row:
		_title_row.text = title
		_title_row.active = _active
		_title_row.queue_redraw()


func set_options(options: Array) -> void:
	_options = options.duplicate()
	_rebuild()


func set_step_number(n: int) -> void:
	_step_number = n
	if _title_row:
		_title_row.number = n
		_title_row.queue_redraw()


func set_active(active: bool) -> void:
	_active = active
	modulate = Color(1, 1, 1, 1.0) if active else Color(1, 1, 1, 0.70)
	if _title_row:
		_title_row.active = active
		_title_row.queue_redraw()
	queue_redraw()


func set_interactive(on: bool) -> void:
	_interactive = on
	_apply_enabled()


func set_reduced_motion(reduced: bool) -> void:
	_reduced = reduced


func mark_wrong(value: Variant) -> void:
	var tile := _find_tile(value)
	if tile:
		tile.set_mark(1)


func mark_correct(value: Variant) -> void:
	var tile := _find_tile(value)
	if tile:
		tile.set_mark(2)


func pulse_correct(value: Variant) -> void:
	var tile := _find_tile(value)
	if tile == null:
		return
	if _reduced or not is_inside_tree():
		tile.set_gold_ring(true)  # 减少动态：只加一圈金边
		return
	tile.pivot_offset = tile.size * 0.5
	var tw := tile.create_tween()
	for i in 3:
		tw.tween_property(tile, "scale", Vector2(1.08, 1.08), 0.13)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tw.tween_property(tile, "scale", Vector2.ONE, 0.13)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)


func reset_state() -> void:
	for t in _tiles:
		if t is OptionTile:
			t.reset_tile()
	_apply_enabled()


func _apply_enabled() -> void:
	for t in _tiles:
		if t is OptionTile:
			t.disabled = (not _interactive) or t.mark_state != 0


func _find_tile(value: Variant) -> OptionTile:
	for t in _tiles:
		if t is OptionTile and t.value == value:
			return t
	return null


func _rebuild() -> void:
	for c in _grid.get_children():
		c.queue_free()
	_tiles.clear()
	for i in 4:
		if i < _options.size():
			var tile := OptionTile.new()
			tile.value = _options[i]
			if _tone_mode and _options[i] is int:
				tile.tone_number = _options[i]
				tile.label_text = _tone_label(_options[i])
				tile.label_size = 22
			else:
				var s := String(_options[i])
				var n := s.length()
				if s == "":
					tile.label_text = "无声母"
					tile.label_size = 30
				elif n == 1:
					tile.label_text = s
					tile.label_size = 64
				elif n == 2:
					tile.label_text = s
					tile.label_size = 56
				elif n == 3:
					tile.label_text = s
					tile.label_size = 46
				else:
					tile.label_text = s
					tile.label_size = 40
			tile.pressed.connect(_on_tile_pressed.bind(tile.value))
			_grid.add_child(tile)
			_tiles.append(tile)
		else:
			var gap := Control.new()
			gap.custom_minimum_size = TILE_MIN
			_grid.add_child(gap)
			_tiles.append(null)
	_apply_enabled()


func _tone_label(tone: int) -> String:
	match tone:
		1:
			return "一声"
		2:
			return "二声"
		3:
			return "三声"
		4:
			return "四声"
	return ""


func _on_tile_pressed(value: Variant) -> void:
	option_pressed.emit(value)


func _draw() -> void:
	if not _active:
		return
	# 当前步骤：橙色高亮外框
	var sb := StyleBoxFlat.new()
	sb.bg_color = AppTheme.fade(AppTheme.color("gold"), 0.13)
	sb.border_color = AppTheme.color("orange")
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(12)
	sb.anti_aliasing = false
	draw_style_box(sb, Rect2(Vector2(-7, -3), size + Vector2(14, 6)))


## ---- 内部类：标题行（居中标题 + 可选序号圆圈） ----
class TitleRow:
	extends Control
	var text := ""
	var number := 0
	var active := true

	func _draw() -> void:
		var f := AppTheme.font_ui()
		if active:
			draw_string_outline(f, Vector2(0, 23), text, HORIZONTAL_ALIGNMENT_CENTER,
					size.x, 24, 5, AppTheme.color("ink"))
			draw_string(f, Vector2(0, 23), text, HORIZONTAL_ALIGNMENT_CENTER,
					size.x, 24, AppTheme.color("gold"))
		else:
			draw_string(f, Vector2(0, 23), text, HORIZONTAL_ALIGNMENT_CENTER,
					size.x, 24, AppTheme.fade(AppTheme.color("ink"), 0.85))
		if number > 0:
			# 标题左侧带数字的圆圈
			var tw := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x
			var total := 26.0 + 8.0 + tw
			var start := (size.x - total) * 0.5
			var cc := Vector2(start + 13.0, 15.0)
			draw_circle(cc, 13.0, AppTheme.color("orange"))
			draw_arc(cc, 13.0, 0, TAU, 20, AppTheme.color("brown"), 2.0, true)
			draw_string_outline(f, Vector2(start, 21), str(number), HORIZONTAL_ALIGNMENT_CENTER,
					26.0, 16, 4, AppTheme.color("ink"))
			draw_string(f, Vector2(start, 21), str(number), HORIZONTAL_ALIGNMENT_CENTER,
					26.0, 16, AppTheme.color("white"))


## ---- 内部类：单个选项瓦片 ----
class OptionTile:
	extends Button
	var value: Variant = null
	var tone_number := 0  # >0：声调瓦片，上部画调号图形
	var label_text := ""
	var label_size := 40
	var mark_state := 0   # 0 无 / 1 错 / 2 对
	var gold_ring := false

	func _ready() -> void:
		theme_type_variation = &"OptionTile"
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = OptionGroup.TILE_MIN
		text = ""  # 文字全部自绘，避免字体行高把瓦片撑高（锁定 142×70）

	func set_mark(state: int) -> void:
		mark_state = state
		if state != 0:
			var bg := AppTheme.color("cream").lerp(
					AppTheme.color("red") if state == 1 else AppTheme.color("green"), 0.38)
			var sb := AppTheme.flat_stylebox(bg, AppTheme.color("brown"), 10)
			for k in ["normal", "hover", "pressed", "disabled"]:
				add_theme_stylebox_override(k, sb)
		else:
			for k in ["normal", "hover", "pressed", "disabled"]:
				remove_theme_stylebox_override(k)
		disabled = state != 0
		queue_redraw()

	func set_gold_ring(on: bool) -> void:
		gold_ring = on
		queue_redraw()

	func reset_tile() -> void:
		mark_state = 0
		gold_ring = false
		scale = Vector2.ONE
		for k in ["normal", "hover", "pressed", "disabled"]:
			remove_theme_stylebox_override(k)
		queue_redraw()

	func _draw() -> void:
		if gold_ring:
			var ring := StyleBoxFlat.new()
			ring.bg_color = Color(0, 0, 0, 0)
			ring.border_color = AppTheme.color("gold")
			ring.set_border_width_all(4)
			ring.set_corner_radius_all(14)
			ring.anti_aliasing = false
			draw_style_box(ring, Rect2(Vector2(-5, -5), size + Vector2(10, 10)))
		if mark_state != 0:
			var r := Rect2(Vector2(size.x - 26.0, 4.0), Vector2(22, 22))
			var tex := UiIcons.get_icon("cross" if mark_state == 1 else "check")
			if tex:
				draw_texture_rect(tex, r, false)  # 契约：用 cross/check 图标
			else:
				# 降级：白衬底 + 彩色粗线
				var col := AppTheme.color("red") if mark_state == 1 else AppTheme.color("green")
				var cc := r.get_center()
				if mark_state == 1:
					draw_line(cc + Vector2(-6, -6), cc + Vector2(6, 6), AppTheme.color("white"), 7.0, true)
					draw_line(cc + Vector2(-6, 6), cc + Vector2(6, -6), AppTheme.color("white"), 7.0, true)
					draw_line(cc + Vector2(-6, -6), cc + Vector2(6, 6), col, 4.0, true)
					draw_line(cc + Vector2(-6, 6), cc + Vector2(6, -6), col, 4.0, true)
				else:
					var pts := PackedVector2Array([cc + Vector2(-6, 0), cc + Vector2(-1.5, 4.5),
							cc + Vector2(6.5, -5)])
					draw_polyline(pts, AppTheme.color("white"), 7.0, true)
					draw_polyline(pts, col, 4.0, true)
		if tone_number > 0:
			# 上部大调号（粗线图形），下部名称
			var dim := 0.55 if disabled else 1.0
			UiIcons.draw_tone_mark(self, tone_number, Vector2(size.x * 0.5, 22.0),
					Vector2(44, 16), AppTheme.fade(AppTheme.color("ink"), dim), 7.0)
			draw_string(AppTheme.font_ui(), Vector2(0, 61.0 + (4.0 if button_pressed else 0.0)),
					label_text, HORIZONTAL_ALIGNMENT_CENTER, size.x, 22,
					AppTheme.fade(AppTheme.color("ink"), dim))
		elif label_text != "":
			# 字母/韵母：光学居中（基线略低于几何中心）
			var dim := 0.55 if disabled else 1.0
			var baseline := size.y * 0.5 + label_size * 0.36
			draw_string(AppTheme.font_ui(), Vector2(0, baseline + (4.0 if button_pressed else 0.0)),
					label_text, HORIZONTAL_ALIGNMENT_CENTER, size.x, label_size,
					AppTheme.fade(AppTheme.color("ink"), dim))
