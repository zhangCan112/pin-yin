class_name ParentScreen
extends BaseScreen
## 家长报告画面（TECH_SPEC_B §5.5）：深色遮罩 + 全屏 ScrollContainer，
## 七个区块：顶栏 / 三行总结 / 六项能力 / 最近 7 天 / 最近错字 / 明日复习清单 / 设置。
## 数据全部来自 App.learner.parent_summary(App.today())；键都可能缺失，一律 .get() 带默认值。

const MARGIN := 24

## 家长页面板的更实底色（0.94 深棕），避免天空/树影透过面板干扰阅读
const PANEL_BG := Color(0.2314, 0.1412, 0.0706, 0.94)

var _back := "title"
var _content: VBoxContainer
var _confirm_layer: Control = null


func open(payload: Dictionary) -> void:
	_back = str(payload.get("back", "title"))
	# BaseScreen._ready 的 set_anchors_preset 不会重置 offsets（保持原矩形 0×0），
	# 这里显式把画面与其背景拉满，遮罩与滚动区才能正确布局。
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if background != null and is_instance_valid(background):
		background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# 深色半透明遮罩盖在背景上（加深，减少背景透出对阅读的干扰）
	var overlay := ColorRect.new()
	overlay.color = Color(0.10, 0.06, 0.02, 0.60)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(overlay)

	var margin := MarginContainer.new()
	margin.name = "Margin"
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", MARGIN)
	margin.add_theme_constant_override("margin_right", MARGIN)
	margin.add_theme_constant_override("margin_top", MARGIN)
	margin.add_theme_constant_override("margin_bottom", MARGIN)
	add_child(margin)

	var scroll := ScrollContainer.new()
	scroll.name = "ParentScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	margin.add_child(scroll)

	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 16)
	scroll.add_child(_content)

	_rebuild()


# ---------- 内容组装 ----------

func _rebuild() -> void:
	if _content == null:
		return
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	var s := _load_summary()
	_build_header()
	_build_summary_lines(s)
	_build_skills(s)
	_build_week(s)
	_build_mistakes(s)
	_build_review(s)
	_build_settings()


func _load_summary() -> Dictionary:
	var app := _app()
	if app == null or not app.has_method("today"):
		return {}
	var day := str(app.call("today"))
	if day.is_empty():
		return {}
	var learner: Variant = app.get("learner")
	if learner == null or not learner.has_method("parent_summary"):
		return {}
	var out: Variant = learner.call("parent_summary", day)
	return out as Dictionary


func _build_header() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	_content.add_child(row)
	var t := Label.new()
	t.theme_type_variation = &"TitleLabel"
	t.text = "家长报告"
	t.add_theme_font_size_override("font_size", 56)
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(t)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	row.add_child(_make_button("返回", Vector2(160, 60), _on_back, false))


## 三行总结：今天练了什么 / 最弱在哪 / 明天练什么
func _build_summary_lines(s: Dictionary) -> void:
	var v := _panel("")
	var lines_v: Variant = s.get("lines", {})
	var lines: Dictionary = lines_v if lines_v is Dictionary else {}
	var groups: Array = [["今天练了什么", "today"], ["最弱在哪", "weakest"], ["明天练什么", "tomorrow"]]
	for i in groups.size():
		if i > 0:
			var gap := Control.new()
			gap.custom_minimum_size = Vector2(0, 8)
			v.add_child(gap)
		v.add_child(_label(str(groups[i][0]), 24, AppTheme.color("gold")))
		v.add_child(_label(str(lines.get(str(groups[i][1]), "")), 26, Color(1, 1, 1, 1), true))


## 六项能力：中文名 | 一次答对率条 | Z% · N 次 | 状态
func _build_skills(s: Dictionary) -> void:
	var v := _panel("六项能力 · 一次答对率")
	var skills: Array = s.get("skills", [])
	var shown := 0
	for sk_v in skills:
		if not (sk_v is Dictionary):
			continue
		var sk: Dictionary = sk_v
		if str(sk.get("id", "")) == "other":
			continue  # 只展示六个主要技能（"其他"是零散小错）
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		v.add_child(row)
		var name_l := _label(str(sk.get("name", "")), 26, Color(1, 1, 1, 1))
		name_l.custom_minimum_size = Vector2(120, 0)
		name_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(name_l)
		var bar := SkillBar.new()
		bar.setup(float(sk.get("accuracy", -1.0)))
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(bar)
		var acc := float(sk.get("accuracy", -1.0))
		var stat_text := "-- · 0 次"
		if acc >= 0.0:
			stat_text = "%d%% · %d 次" % [int(round(acc * 100.0)), maxi(0, int(sk.get("attempts", 0)))]
		var stat := _label(stat_text, 22, Color(1, 1, 1, 1))
		stat.custom_minimum_size = Vector2(140, 0)
		stat.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(stat)
		var status := _skill_status(sk)
		var status_l := _label(str(status[0]), 24, status[1])
		status_l.custom_minimum_size = Vector2(96, 0)
		status_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(status_l)
		shown += 1
	if shown == 0:
		v.add_child(_label("还没有足够的记录，先练一局看看。", 24, Color(1, 1, 1, 1)))


func _skill_status(sk: Dictionary) -> Array:
	# 返回 [状态文字, 颜色]
	var acc := float(sk.get("accuracy", -1.0))
	if acc < 0.0:
		return ["还没练", Color(1, 1, 1, 0.55)]
	if bool(sk.get("mastered", false)):
		return ["已掌握", AppTheme.color("green")]
	if acc < 0.6:
		return ["要加强", AppTheme.color("red")]
	return ["练习中", AppTheme.color("yellow_hp")]


## 最近 7 天：7 根竖条（题数，最大值归一）
func _build_week(s: Dictionary) -> void:
	var v := _panel("最近 7 天")
	var week_v: Variant = s.get("week", [])
	var chart := WeekChart.new()
	chart.setup(week_v if week_v is Array else [])
	chart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(chart)


## 最近错字（今天 + 昨天）：字 + 拼音 + 说明 + 喇叭
func _build_mistakes(s: Dictionary) -> void:
	var v := _panel("最近错字（今天 + 昨天）")
	var mistakes: Array = s.get("mistakes", [])
	if mistakes.is_empty():
		v.add_child(_label("最近两天没有错字，太棒了！", 24, Color(1, 1, 1, 1)))
		return
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 8)
	v.add_child(list)
	var n := 0
	for m_v in mistakes:
		if not (m_v is Dictionary) or n >= 30:
			continue
		var m: Dictionary = m_v
		n += 1
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 14)
		list.add_child(row)
		var hz := Label.new()
		hz.theme_type_variation = &"HanziLabel"
		hz.text = str(m.get("char", ""))
		hz.add_theme_font_size_override("font_size", 44)
		hz.add_theme_color_override("font_color", Color(1, 1, 1, 1))  # 深色面板上用白字
		hz.custom_minimum_size = Vector2(64, 0)
		hz.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hz.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(hz)
		var py := Label.new()
		py.theme_type_variation = &"PinyinLabel"
		py.text = str(m.get("pinyin", ""))
		py.add_theme_font_size_override("font_size", 24)
		py.add_theme_color_override("font_color", Color(1, 1, 1, 1))
		py.custom_minimum_size = Vector2(90, 0)
		py.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(py)
		var step_name := str(m.get("step_name", ""))
		if step_name.is_empty():
			step_name = str(m.get("step", ""))
		var skill_name := str(m.get("skill_name", ""))
		if skill_name.is_empty():
			skill_name = str(m.get("skill", ""))
		var desc_text := "%s：选了 %s，应为 %s · %s ×%d" % [step_name,
				str(m.get("chosen", "")), str(m.get("correct", "")), skill_name,
				maxi(1, int(m.get("count", 1)))]
		var desc := _label(desc_text, 22, Color(1, 1, 1, 1), true)
		desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		desc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(desc)
		var spk := IconButton.new()
		spk.setup("speaker_on", 44)
		spk.pressed.connect(_speak_char.bind(str(m.get("char", ""))))
		row.add_child(spk)


## 明天的复习清单：字卡横排
func _build_review(s: Dictionary) -> void:
	var v := _panel("明天的复习清单")
	var chars: Array = s.get("review_chars", [])
	if chars.is_empty():
		v.add_child(_label("暂无待复习的字", 24, Color(1, 1, 1, 1)))
		return
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	v.add_child(row)
	for c_v in chars:
		var c := str(c_v)
		if c.is_empty():
			continue
		var card := PanelContainer.new()
		var sb := AppTheme.flat_stylebox(AppTheme.color("cream"), AppTheme.color("brown"), 10, 3)
		card.add_theme_stylebox_override("panel", sb)
		card.custom_minimum_size = Vector2(76, 88)
		var cv := VBoxContainer.new()
		cv.alignment = BoxContainer.ALIGNMENT_CENTER
		card.add_child(cv)
		var hz := _label(c, 34, AppTheme.color("ink"))
		hz.theme_type_variation = &"HanziLabel"
		hz.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cv.add_child(hz)
		var py := _label(_pinyin_of(c), 18, AppTheme.color("ink"))
		py.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cv.add_child(py)
		row.add_child(card)


## 设置：音量 / 音乐音量 / 静音 / 减少动态效果 / 清除学习记录
func _build_settings() -> void:
	var v := _panel("设置")
	v.add_child(_slider_row("音量", "master_volume", 0.9))
	# 音乐默认 0.12 不在 0.05 的刻度上，步进用 0.01，滑块位置才和实际值一致
	v.add_child(_slider_row("音乐音量", "music_volume", 0.12, 0.01))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	v.add_child(row)
	row.add_child(_toggle("静音", "muted"))
	row.add_child(_toggle("减少动态效果", "reduced_motion"))
	var clear := _make_button("清除学习记录", Vector2(260, 56), _show_confirm, false)
	for cn in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		clear.add_theme_color_override(cn, AppTheme.color("red"))
	var clear_center := HBoxContainer.new()
	clear_center.add_child(clear)
	v.add_child(clear_center)


func _slider_row(caption: String, key: String, fallback: float, step := 0.05) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	var cap := _label(caption, 24, Color(1, 1, 1, 1))
	cap.custom_minimum_size = Vector2(130, 0)
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(cap)
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = step
	slider.value = clampf(float(_get_setting(key, fallback)), 0.0, 1.0)
	slider.custom_minimum_size = Vector2(0, 44)  # 触控区 ≥44px；轨道样式见 AppTheme
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.focus_mode = Control.FOCUS_NONE
	slider.value_changed.connect(func(v: float) -> void: _set_setting(key, v))
	row.add_child(slider)
	return row


func _toggle(caption: String, key: String) -> Button:
	var b := Button.new()
	b.theme_type_variation = &"SecondaryButton"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(240, 56)
	b.button_pressed = bool(_get_setting(key, false))
	b.text = "%s：%s" % [caption, "开" if b.button_pressed else "关"]
	b.toggled.connect(func(on: bool) -> void:
		b.text = "%s：%s" % [caption, "开" if on else "关"]
		_set_setting(key, on))
	return b


func _make_button(text: String, min_size: Vector2, handler: Callable, red: bool) -> Button:
	var b := Button.new()
	b.theme_type_variation = &"SecondaryButton"
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = min_size
	if red:
		for cn in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(cn, AppTheme.color("red"))
	b.pressed.connect(handler)
	return b


## 自定义二次确认层：全屏遮罩 + DarkPanel + 取消 / 确定清除
func _show_confirm() -> void:
	if _confirm_layer != null:
		return
	var layer := Control.new()
	layer.name = "ConfirmReset"
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(center)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"DarkPanel"
	# 更实的底色（与家长页其他面板一致）
	var sb := AppTheme.flat_stylebox(PANEL_BG, AppTheme.color("brown"), 14, 2)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	panel.add_theme_stylebox_override("panel", sb)
	center.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 20)
	panel.add_child(v)
	var msg := _label("确定清除全部学习记录吗？", 28, Color(1, 1, 1, 1), true)
	msg.custom_minimum_size = Vector2(480, 0)
	v.add_child(msg)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 24)
	v.add_child(row)
	row.add_child(_make_button("取消", Vector2(180, 64), _close_confirm, false))
	row.add_child(_make_button("确定清除", Vector2(200, 64), _do_reset, true))
	add_child(layer)
	_confirm_layer = layer


func _close_confirm() -> void:
	if _confirm_layer != null and is_instance_valid(_confirm_layer):
		remove_child(_confirm_layer)
		_confirm_layer.queue_free()
	_confirm_layer = null


func _do_reset() -> void:
	var app := _app()
	if app != null and app.has_method("reset_progress"):
		app.call("reset_progress")
	_close_confirm()
	_rebuild()  # 清空后刷新本页


func _on_back() -> void:
	var app := _app()
	if app == null or not app.has_method("request_screen"):
		return
	if _back == "results":
		app.call("request_screen", "results", app.get("last_summary"))
	else:
		app.call("request_screen", "title", {})


## 点喇叭读该字：item 为空（题库缺失/没有这个字）就不播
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


# ---------- 小工具 ----------

## 取字的拼音（优先题库，题库缺失返回空串）
func _pinyin_of(c: String) -> String:
	var app := _app()
	if app == null:
		return ""
	var bank: Variant = app.get("bank")
	if bank == null or not bank.has_method("get_item"):
		return ""
	var it: Dictionary = bank.call("get_item", c)
	if it.is_empty():
		return ""
	return str(it.get("pinyin", ""))


func _panel(title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"DarkPanel"
	# 用更实的底色覆盖 DarkPanel 的半透明面板（沿用同样的圆角/边框/内容边距）
	var sb := AppTheme.flat_stylebox(PANEL_BG, AppTheme.color("brown"), 14, 2)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	panel.add_theme_stylebox_override("panel", sb)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	panel.add_child(v)
	if not title.is_empty():
		v.add_child(_label(title, 24, AppTheme.color("gold")))
	_content.add_child(panel)
	return v


func _label(text: String, font_size: int, color: Color, autowrap := false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	if autowrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _app() -> Node:
	return get_node_or_null(^"/root/App")


func _speech() -> Node:
	return get_node_or_null(^"/root/Speech")


func _get_setting(key: String, fallback: Variant) -> Variant:
	var app := _app()
	if app != null and app.has_method("get_setting"):
		return app.call("get_setting", key)
	return fallback


func _set_setting(key: String, value: Variant) -> void:
	var app := _app()
	if app != null and app.has_method("set_setting"):
		app.call("set_setting", key, value)


# ---------- 一次答对率条 ----------

## 宽条 + 底槽；≥80% 绿 / ≥60% 黄 / 其余红；accuracy < 0 画空槽。
class SkillBar extends Control:
	var _accuracy := -1.0

	func setup(accuracy: float) -> void:
		_accuracy = accuracy
		custom_minimum_size = Vector2(320, 26)  # 宽 ≥ 屏宽 25%

	func _draw() -> void:
		var bar_h := 14.0
		var y := (size.y - bar_h) * 0.5
		var slot := Rect2(0, y, size.x, bar_h)
		draw_rect(slot, Color(0, 0, 0, 0.4))
		draw_rect(slot, AppTheme.color("brown"), false, 2.0)
		if _accuracy < 0.0:
			return
		var col := AppTheme.color("red")
		if _accuracy >= 0.8:
			col = AppTheme.color("green")
		elif _accuracy >= 0.6:
			col = AppTheme.color("yellow_hp")
		var w := (size.x - 4.0) * clampf(_accuracy, 0.0, 1.0)
		if w > 0.0:
			draw_rect(Rect2(2, y + 2, w, bar_h - 4), col)
		for i in range(1, 5):  # 每 20% 一道刻度
			draw_rect(Rect2(size.x * float(i) * 0.2 - 1.0, y, 2.0, bar_h), Color(0, 0, 0, 0.22))


# ---------- 最近 7 天柱状图 ----------

## 7 根竖条（题数，按最大值归一）；条上写数字，下方 MM-DD。
class WeekChart extends Control:
	var _week: Array = []

	func setup(week: Array) -> void:
		_week = week
		custom_minimum_size = Vector2(0, 210)

	func _draw() -> void:
		var n := mini(7, _week.size())
		if n == 0:
			return
		var start := _week.size() - n
		var top_pad := 34.0
		var bottom_pad := 30.0
		var base_y := size.y - bottom_pad
		var chart_h := base_y - top_pad
		var max_q := 1
		for i in range(start, _week.size()):
			max_q = maxi(max_q, maxi(0, int((_week[i] as Dictionary).get("questions", 0))))
		var slot := size.x / float(n)
		var bar_w := minf(72.0, slot - 16.0)
		draw_rect(Rect2(0, base_y, size.x, 3.0), AppTheme.color("brown"))
		var f := AppTheme.font_ui()
		for i in n:
			var d: Dictionary = _week[start + i]
			var q := maxi(0, int(d.get("questions", 0)))
			var cx := slot * (float(i) + 0.5)
			var bh := 6.0 if q <= 0 else maxf(6.0, chart_h * float(q) / float(max_q))
			var rect := Rect2(cx - bar_w * 0.5, base_y - bh, bar_w, bh)
			if q <= 0:
				draw_rect(rect, Color(1, 1, 1, 0.25))
			else:
				draw_rect(rect, AppTheme.color("orange"))
				draw_rect(rect, AppTheme.color("orange_dark"), false, 2.0)
			var num_col := Color(1, 1, 1, 0.6) if q <= 0 else Color(1, 1, 1, 1)
			draw_string(f, Vector2(cx - slot * 0.5, base_y - bh - 10.0), str(q),
					HORIZONTAL_ALIGNMENT_CENTER, slot, 22, num_col)
			draw_string(f, Vector2(cx - slot * 0.5, size.y - 8.0), str(d.get("day", "")),
					HORIZONTAL_ALIGNMENT_CENTER, slot, 20, Color(1, 1, 1, 0.8))
