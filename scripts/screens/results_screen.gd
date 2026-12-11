class_name ResultsScreen
extends BaseScreen
## 结算画面（TECH_SPEC_B §5.4）。
## open(payload) 的 payload 即 SessionScheduler.summary()（TECH_SPEC_A §4.8）；
## 任何键都可能缺失，一律 .get() 带默认值。

const MARGIN_H := 48
const MARGIN_V := 24
const GRID_COLS := 10

var _summary: Dictionary = {}


func open(payload: Dictionary) -> void:
	_summary = payload
	# BaseScreen._ready 的 set_anchors_preset 不会重置 offsets（保持原矩形 0×0），
	# 这里显式把画面与其背景拉满，内容才能正确布局。
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if background != null and is_instance_valid(background):
		background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()


# ---------- 建树 ----------

func _build() -> void:
	var margin := MarginContainer.new()
	margin.name = "Content"
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", MARGIN_H)
	margin.add_theme_constant_override("margin_right", MARGIN_H)
	margin.add_theme_constant_override("margin_top", MARGIN_V)
	margin.add_theme_constant_override("margin_bottom", MARGIN_V)
	add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)

	# 1. 标题：胜利！/ 本局结束
	var title := Label.new()
	title.theme_type_variation = &"TitleLabel"
	title.text = "胜利！" if bool(_summary.get("won", false)) else "本局结束"
	title.add_theme_font_size_override("font_size", 84)
	title.add_theme_color_override("font_color", AppTheme.color("gold"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	# 2. 星级
	var stars := StarRow.new()
	stars.setup(3)
	stars.set_filled(clampi(int(_summary.get("stars", 0)), 0, 3))
	stars.set_reduced_motion(reduced_motion())
	stars.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vbox.add_child(stars)

	# 3. 统计四格
	vbox.add_child(_make_stats())

	# 4. "今天的字" 小标题 + 提示
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 18)
	head.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vbox.add_child(head)
	head.add_child(_outline_label("今天的字", 30))
	head.add_child(_outline_label("点一点，再读一读", 22))

	# 5. 字卡网格（10 列，占满剩余高度，可滚动）
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)
	var grid := GridContainer.new()
	grid.name = "CharGrid"
	grid.columns = GRID_COLS
	grid.add_theme_constant_override("h_separation", 20)
	grid.add_theme_constant_override("v_separation", 12)
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	scroll.add_child(grid)
	for entry_v in _summary.get("chars", []):
		if entry_v is Dictionary:
			grid.add_child(_make_card(entry_v as Dictionary))

	# 6. 今日目标完成 缎带
	if bool(_summary.get("daily_done", false)):
		var ribbon := _outline_label("今日目标完成！", 30)
		ribbon.add_theme_color_override("font_color", AppTheme.color("gold"))
		ribbon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vbox.add_child(ribbon)

	# 7. 按钮行
	var center := CenterContainer.new()
	vbox.add_child(center)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	center.add_child(row)
	row.add_child(_make_button(&"PrimaryButton", "再来一局", Vector2(280, 72), _on_again))
	row.add_child(_make_button(&"SecondaryButton", "回家", Vector2(280, 72), _on_home))
	row.add_child(_make_button(&"SecondaryButton", "家长报告", Vector2(220, 72), _on_parent))


func _make_stats() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"DarkPanel"
	panel.custom_minimum_size = Vector2(900, 96)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	panel.add_child(row)

	var rate := float(_summary.get("first_try_rate", -1.0))
	var rate_text := "--"
	if rate >= 0.0:
		rate_text = "%d%%" % int(round(rate * 100.0))
	var secs := maxi(0, int(_summary.get("seconds", 0)))
	var time_text := "%d:%02d" % [floori(secs / 60.0), secs % 60]
	var cells: Array = [
		[str(maxi(0, int(_summary.get("questions", 0)))), "拼读字数"],
		[rate_text, "一次答对率"],
		[str(maxi(0, int(_summary.get("best_streak", 0)))), "最高连击"],
		[time_text, "用时"],
	]
	for c in cells:
		var cell := VBoxContainer.new()
		cell.alignment = BoxContainer.ALIGNMENT_CENTER
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(cell)
		var num := Label.new()
		num.theme_type_variation = &"TitleLabel"
		num.text = str(c[0])
		num.add_theme_font_size_override("font_size", 40)
		num.add_theme_color_override("font_color", AppTheme.color("gold"))
		num.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cell.add_child(num)
		var cap := Label.new()
		cap.text = str(c[1])
		cap.add_theme_font_size_override("font_size", 22)
		cap.add_theme_color_override("font_color", AppTheme.color("white"))
		cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cell.add_child(cap)
	return panel


func _make_card(entry: Dictionary) -> Control:
	var card := CharCard.new()
	card.setup(str(entry.get("char", "")), str(entry.get("pinyin", "")),
			maxi(0, int(entry.get("errors", 0))))
	card.pressed.connect(_speak_char.bind(str(entry.get("char", ""))))
	return card


func _make_button(variation: StringName, text: String, min_size: Vector2, handler: Callable) -> Button:
	var b := Button.new()
	b.theme_type_variation = variation
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = min_size
	b.pressed.connect(handler)
	return b


func _outline_label(text: String, font_size: int) -> Label:
	var l := Label.new()
	l.theme_type_variation = &"OutlineLabel"
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	return l


# ---------- 行为 ----------

func _on_again() -> void:
	var app := _app()
	if app != null and app.has_method("start_session"):
		app.call("start_session")


func _on_home() -> void:
	var app := _app()
	if app != null and app.has_method("request_screen"):
		app.call("request_screen", "title", {})


func _on_parent() -> void:
	var app := _app()
	if app != null and app.has_method("request_screen"):
		app.call("request_screen", "parent", {"back": "results"})


## 点字卡读字：item 为空（题库缺失/没有这个字）就不播
func _speak_char(c: String) -> void:
	if c.is_empty():
		return
	var speech := _speech()
	var app := _app()
	if speech == null or app == null:
		return
	var bank: Variant = app.get("bank")
	if bank == null or not bank.has_method("get_item"):
		return
	var item: Dictionary = bank.call("get_item", c)
	if item.is_empty():
		return
	speech.call("speak_item", item)


# ---------- 服务访问（防御式，--check-only 下也能编译） ----------

func _app() -> Node:
	return get_node_or_null(^"/root/App")


func _speech() -> Node:
	return get_node_or_null(^"/root/Speech")


# ---------- 字卡 ----------

## 96×96 奶油圆角字卡；有错的字橙色边框 + 右上角 ✗N 徽标。
class CharCard extends Button:
	var hanzi := ""
	var pinyin := ""
	var errors := 0
	var hanzi_size := 52
	var pinyin_size := 22

	func setup(h: String, py: String, err_count: int) -> void:
		hanzi = h
		pinyin = py
		errors = err_count
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(96, 96)
		# 字体未就绪时用更小的降级字号，避免卡内重叠
		var degraded := AppTheme.font_kai() == ThemeDB.fallback_font
		hanzi_size = 42 if degraded else 52
		pinyin_size = 19 if degraded else 22
		var border := AppTheme.color("brown")
		var border_w := 3
		if errors > 0:
			border = AppTheme.color("orange_dark")
			border_w = 4
		var normal := AppTheme.flat_stylebox(AppTheme.color("cream"), border, 10, border_w)
		normal.shadow_color = AppTheme.color("dirt_dark")
		normal.shadow_offset = Vector2(0, 3)
		add_theme_stylebox_override("normal", normal)
		add_theme_stylebox_override("hover", normal)
		var pressed := AppTheme.flat_stylebox(AppTheme.color("cream_pressed"), border, 10, border_w)
		add_theme_stylebox_override("pressed", pressed)
		add_theme_stylebox_override("focus", StyleBoxEmpty.new())

	func _draw() -> void:
		if hanzi != "":
			var fk := AppTheme.font_kai()
			draw_string(fk, Vector2(0, _baseline(32.0, fk, hanzi_size)), hanzi,
					HORIZONTAL_ALIGNMENT_CENTER, size.x, hanzi_size, AppTheme.color("ink"))
		if pinyin != "":
			var fu := AppTheme.font_ui()
			draw_string(fu, Vector2(0, _baseline(78.0, fu, pinyin_size)), pinyin,
					HORIZONTAL_ALIGNMENT_CENTER, size.x, pinyin_size, AppTheme.color("ink"))
		if errors > 0:
			_draw_badge()

	## 右上角 ✗N 徽标：白色小圆片 + 手绘叉 + 红色数字（不依赖字体里的 ✗ 字形）
	func _draw_badge() -> void:
		var red := AppTheme.color("red")
		var x1 := size.x - 40.0
		draw_rect(Rect2(x1, 5.0, 35.0, 19.0), Color(1, 1, 1, 0.92))
		draw_rect(Rect2(x1, 5.0, 35.0, 19.0), red, false, 1.5)
		var cx := x1 + 10.0
		var cy := 14.5
		var a := 4.5
		draw_line(Vector2(cx - a, cy - a), Vector2(cx + a, cy + a), red, 2.6, true)
		draw_line(Vector2(cx - a, cy + a), Vector2(cx + a, cy - a), red, 2.6, true)
		draw_string(AppTheme.font_ui(), Vector2(cx + 8.0, cy + 5.0), str(errors),
				HORIZONTAL_ALIGNMENT_LEFT, 16, 13, red)

	## 让文字在 center_y 处垂直居中的基线
	func _baseline(center_y: float, f: Font, fs: int) -> float:
		return center_y + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5
