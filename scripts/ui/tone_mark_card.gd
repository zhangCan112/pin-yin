class_name ToneMarkCard
extends Control
## 标调卡片（296×148）：四线格 + 逐字母触控 + 浮动调号。
## 点选优先：点到字母直接发 letter_tapped；也可按住调号拖到字母上松手。
## 调号用粗线绘制；show_placed 才用字体字形显示带调拼音。

signal letter_tapped(letter_index: int)

const CARD_SIZE := Vector2(296, 148)
const FONT_SIZE := 84
const GRID_TOP := 48.0
const GRID_MID := 82.0
const GRID_BASE := 116.0
const PLACEHOLDER_W := 42.0
const LETTER_GAP := 3.0

## 带调字母 → [基础字母, 调号]；字体缺字形时降级为"基础字母 + 画出来的调号"
const TONE_CHARS := {
	"ā": ["a", 1], "á": ["a", 2], "ǎ": ["a", 3], "à": ["a", 4],
	"ē": ["e", 1], "é": ["e", 2], "ě": ["e", 3], "è": ["e", 4],
	"ī": ["i", 1], "í": ["i", 2], "ǐ": ["i", 3], "ì": ["i", 4],
	"ō": ["o", 1], "ó": ["o", 2], "ǒ": ["o", 3], "ò": ["o", 4],
	"ū": ["u", 1], "ú": ["u", 2], "ǔ": ["u", 3], "ù": ["u", 4],
	"ǖ": ["ü", 1], "ǘ": ["ü", 2], "ǚ": ["ü", 3], "ǜ": ["ü", 4],
}

var _letters: Array[String] = []
var _placeholders := 0
var _tone := 0
var _placed_text := ""
var _active := true
var _interactive := true
var _reduced := false

var _dragging := false
var _drag_pos := Vector2.ZERO
var _bob_t := 0.0
var _pop_scale := 1.0
var _shake_x := 0.0

var _slot_x: Array = []
var _slot_w: Array = []
var _slot_char: Array[String] = []

var _card_sb := StyleBoxFlat.new()
var _card_active_sb := StyleBoxFlat.new()
var _chip_sb := StyleBoxFlat.new()


func setup() -> void:
	custom_minimum_size = CARD_SIZE
	focus_mode = Control.FOCUS_NONE
	mouse_filter = Control.MOUSE_FILTER_STOP
	_card_sb = _make_card_sb(AppTheme.color("brown"), 3)
	_card_active_sb = _make_card_sb(AppTheme.color("orange_dark"), 4)
	_chip_sb.bg_color = AppTheme.color("cream")
	_chip_sb.border_color = AppTheme.color("brown")
	_chip_sb.set_border_width_all(2)
	_chip_sb.set_corner_radius_all(9)
	_chip_sb.anti_aliasing = false
	resized.connect(_on_resized)
	_relayout()


func set_letters(letters: Array[String], placeholders: int) -> void:
	_letters = letters.duplicate()
	_placeholders = placeholders
	_placed_text = ""
	_relayout()
	queue_redraw()


func set_tone(tone: int) -> void:
	_tone = tone
	_dragging = false
	queue_redraw()


func show_placed(marked_text: String) -> void:
	_placed_text = marked_text
	_tone = 0
	_dragging = false
	_relayout()
	if _reduced or not is_inside_tree():
		_pop_scale = 1.0
		queue_redraw()
		return
	var tw := create_tween()
	tw.tween_method(_set_pop, 1.0, 1.16, 0.12).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_method(_set_pop, 1.16, 1.0, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func reject_placement() -> void:
	_dragging = false
	if _reduced or not is_inside_tree():
		_shake_x = 0.0
		queue_redraw()
		return
	var tw := create_tween()
	tw.tween_method(_set_shake, 0.0, -9.0, 0.06)
	tw.tween_method(_set_shake, -9.0, 9.0, 0.09)
	tw.tween_method(_set_shake, 9.0, -6.0, 0.08)
	tw.tween_method(_set_shake, -6.0, 6.0, 0.08)
	tw.tween_method(_set_shake, 6.0, 0.0, 0.07)


func set_active(active: bool) -> void:
	_active = active
	queue_redraw()


func set_interactive(on: bool) -> void:
	_interactive = on


func set_reduced_motion(reduced: bool) -> void:
	_reduced = reduced


func reset_state() -> void:
	_letters = []
	_placeholders = 0
	_tone = 0
	_placed_text = ""
	_dragging = false
	_bob_t = 0.0
	_pop_scale = 1.0
	_shake_x = 0.0
	_relayout()
	queue_redraw()


func _set_pop(v: float) -> void:
	_pop_scale = v
	queue_redraw()


func _set_shake(v: float) -> void:
	_shake_x = v
	queue_redraw()


func _on_resized() -> void:
	_relayout()
	queue_redraw()


func _process(delta: float) -> void:
	if _tone > 0 and _placed_text == "" and not _reduced and not _dragging:
		_bob_t += delta
		queue_redraw()


func _make_card_sb(border: Color, bw: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = AppTheme.color("cream")
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(12)
	sb.anti_aliasing = false
	return sb


func _relayout() -> void:
	_slot_x = []
	_slot_w = []
	_slot_char = []
	var chars: Array[String] = []
	if _placed_text != "":
		for ch in _placed_text:
			chars.append(ch)
	else:
		chars = _letters.duplicate()
		for i in _placeholders:
			chars.append("")
	var f := AppTheme.font_ui()
	var total := 0.0
	for ch in chars:
		var cw := PLACEHOLDER_W if ch == "" else f.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
		_slot_w.append(cw)
		total += cw
	total += LETTER_GAP * maxf(chars.size() - 1, 0)
	var x := (size.x - total) * 0.5
	for cw in _slot_w:
		_slot_x.append(x)
		x += cw + LETTER_GAP
	_slot_char = chars


func _mark_center() -> Vector2:
	var bob := sin(_bob_t * 2.4) * 4.0
	return Vector2(size.x * 0.5 + _shake_x, 33.0 + bob)


func _mark_hit(p: Vector2) -> bool:
	if _tone <= 0 or _placed_text != "":
		return false
	if _dragging:
		return true
	var c := _mark_center()
	return Rect2(c - Vector2(36, 20), Vector2(72, 40)).has_point(p)


func _slot_at(p: Vector2) -> int:
	for i in _slot_x.size():
		if p.x >= _slot_x[i] and p.x < _slot_x[i] + _slot_w[i]:
			return i
	return -1


func _gui_input(event: InputEvent) -> void:
	if not _interactive or _placed_text != "":
		return
	_relayout()  # 保证命中区域与当前布局一致
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			var p: Vector2 = event.position
			if _mark_hit(p):
				_dragging = true
				_drag_pos = p
				accept_event()
				queue_redraw()
			else:
				var idx := _slot_at(p)
				if idx >= 0:
					accept_event()
					letter_tapped.emit(idx)  # 点选优先
		else:
			if _dragging:
				_dragging = false
				var idx := _slot_at(event.position)
				if idx >= 0:
					letter_tapped.emit(idx)  # 松手落在字母上
				queue_redraw()
	elif event is InputEventMouseMotion and _dragging:
		_drag_pos = event.position
		accept_event()
		queue_redraw()


func _draw() -> void:
	# 每帧重算槽位（极便宜），杜绝 size 变化导致的陈旧布局
	_relayout()
	if absf(_pop_scale - 1.0) > 0.001:
		# 以卡片中心为基准的弹出缩放
		draw_set_transform(size * 0.5 * (1.0 - _pop_scale), 0.0, Vector2(_pop_scale, _pop_scale))
	_draw_content()
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_content() -> void:
	var f := AppTheme.font_ui()
	draw_style_box(_card_active_sb if _active else _card_sb, Rect2(Vector2.ZERO, size))
	# 拖拽时高亮悬停字母
	if _dragging:
		var hov := _slot_at(_drag_pos)
		if hov >= 0:
			draw_rect(Rect2(_slot_x[hov], GRID_TOP, _slot_w[hov], GRID_BASE - GRID_TOP),
					AppTheme.fade(AppTheme.color("gold"), 0.3))
	# 四线格：三条虚线
	var line_col := AppTheme.fade(AppTheme.color("brown"), 0.4)
	var lx := 14.0
	var rx := size.x - 14.0
	draw_dashed_line(Vector2(lx, GRID_TOP), Vector2(rx, GRID_TOP), line_col, 2.0, 6.0)
	draw_dashed_line(Vector2(lx, GRID_MID), Vector2(rx, GRID_MID), line_col, 2.0, 6.0)
	draw_dashed_line(Vector2(lx, GRID_BASE), Vector2(rx, GRID_BASE), line_col, 2.0, 6.0)
	# 逐字母绘制
	for i in _slot_char.size():
		var ch: String = _slot_char[i]
		var x: float = _slot_x[i]
		if ch == "":
			draw_line(Vector2(x + 4.0, GRID_BASE - 2.0), Vector2(x + _slot_w[i] - 4.0, GRID_BASE - 2.0),
					AppTheme.fade(AppTheme.color("ink"), 0.45), 4.0, true)
		elif _placed_text != "" and TONE_CHARS.has(ch) and not f.has_char(ch.unicode_at(0)):
			# 字体缺带调字形：画基础字母 + 画出来的调号
			var info: Array = TONE_CHARS[ch]
			draw_string(f, Vector2(x, GRID_BASE), info[0], HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE,
					AppTheme.color("ink"))
			UiIcons.draw_tone_mark(self, info[1], Vector2(x + _slot_w[i] * 0.5, GRID_TOP + 8.0),
					Vector2(30, 12), AppTheme.color("ink"), 6.0)
		else:
			draw_string(f, Vector2(x, GRID_BASE), ch, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE,
					AppTheme.color("ink"))
	# 浮动调号（可抓取的小圆片）
	if _tone > 0 and _placed_text == "":
		var c := _drag_pos if _dragging else _mark_center()
		var sc := 1.15 if _dragging else 1.0
		var ms := Vector2(56, 26) * sc
		var chip := Rect2(c - ms * 0.5 - Vector2(10, 7), ms + Vector2(20, 14))
		draw_style_box(_chip_sb, chip)
		UiIcons.draw_tone_mark(self, _tone, c, ms, AppTheme.color("ink"), 9.0)
