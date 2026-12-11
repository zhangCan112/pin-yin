class_name AnswerPanel
extends Control
## 下半屏答题面板（TECH_SPEC_B §5.2）：泥土底 + 反馈条 + 四列 + 攻击按钮。
## 四列随题型变化；apply_snapshot 按 QuestionFlow.snapshot() 刷新全部状态。

signal option_pressed(step: String, value: Variant)
signal letter_tapped(letter_index: int)
signal attack_pressed
signal replay_pressed

const PANEL_HEIGHT := 330
const COL_MIN_W := 296.0
const COL_GAP := 16.0
const COL_TOP := 66.0
const COL_BOTTOM_MARGIN := 80
const ATTACK_SIZE := Vector2(280, 60)

const STEP_HINTS := {
	"initial": "选出声母",
	"medial": "选出介母",
	"final": "选出韵母",
	"whole": "选出整体认读音节",
	"tone": "选出声调",
	"mark": "把调号点到字母上",
}
const READY_TEXT := "拼对啦！点「攻击」开炮"

var _banner: FeedbackBanner
var _attack_btn: Button = null
var _cols_box: HBoxContainer = null

var _col1: OptionGroup = null
var _col2: OptionGroup = null          # 整体认读题时为 null（换静态卡）
var _col2_static: Control = null
var _col3: OptionGroup = null
var _tone_title: Control = null        # 列 4 标题行（与其它列同样式）
var _tone_card: ToneMarkCard = null

var _question: Dictionary = {}
var _col1_step := "initial"            # "initial" | "whole"
var _col2_step := "final"              # 三拼进行中为 "medial"，选对后切 "final"
var _has_medial := false
var _busy := false
var _reduced := false
var _attack_pulse: Tween = null
var _last_step := ""                 # 最近一次 apply_snapshot 的当前步骤
var _last_ready := false             # 最近一次的 ready_to_fire


func setup() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_top = -float(PANEL_HEIGHT)

	# 泥土底（平铺；缺失时降级纯色）
	var dirt := TextureRect.new()
	var tex: Texture2D = null
	if ResourceLoader.exists("res://assets/textures/dirt.png"):
		tex = load("res://assets/textures/dirt.png") as Texture2D
	if tex != null:
		dirt.texture = tex
		dirt.stretch_mode = TextureRect.STRETCH_TILE
		dirt.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		dirt.modulate = Color(0.9, 0.9, 0.9)
	else:
		dirt.self_modulate = AppTheme.color("dirt")
	dirt.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dirt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dirt)

	# 顶部 4px 亮棕线
	var line := ColorRect.new()
	line.color = Color("a8774a")
	line.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	line.offset_bottom = 4.0
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(line)

	# 反馈条 (24, 8, 宽-48, 50)
	_banner = FeedbackBanner.new()
	_banner.setup()
	_banner.anchor_left = 0.0
	_banner.anchor_right = 1.0
	_banner.offset_left = 24.0
	_banner.offset_right = -24.0
	_banner.offset_top = 8.0
	_banner.offset_bottom = 58.0
	_banner.replay_pressed.connect(func() -> void: replay_pressed.emit())
	add_child(_banner)

	# 四列容器
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", int(COL_TOP))
	margin.add_theme_constant_override("margin_bottom", COL_BOTTOM_MARGIN)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)

	_cols_box = HBoxContainer.new()
	_cols_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_cols_box.add_theme_constant_override("separation", 16)
	margin.add_child(_cols_box)

	# 攻击按钮：底部居中 280×60，底边距 14
	_attack_btn = Button.new()
	_attack_btn.name = "AttackButton"
	_attack_btn.theme_type_variation = &"AttackButton"
	_attack_btn.text = "攻击"
	_attack_btn.focus_mode = Control.FOCUS_NONE
	_attack_btn.disabled = true
	_attack_btn.anchor_left = 0.5
	_attack_btn.anchor_right = 0.5
	_attack_btn.anchor_top = 1.0
	_attack_btn.anchor_bottom = 1.0
	_attack_btn.offset_left = -ATTACK_SIZE.x * 0.5
	_attack_btn.offset_right = ATTACK_SIZE.x * 0.5
	_attack_btn.offset_top = -14.0 - ATTACK_SIZE.y
	_attack_btn.offset_bottom = -14.0
	_attack_btn.pressed.connect(func() -> void: attack_pressed.emit())
	add_child(_attack_btn)


# ---------- 建题 ----------

func setup_question(question: Dictionary) -> void:
	_question = question
	var item: Dictionary = question.get("item", {})
	var is_whole: bool = str(item.get("type", "normal")) == "whole"
	_has_medial = (question.get("steps", []) as Array).has("medial")
	_col1_step = "whole" if is_whole else "initial"
	_col2_step = "medial" if _has_medial else "final"
	_stop_attack_pulse()
	_clear_columns()
	set_busy(false)

	# 列 1：选声母 / 整体认读
	var opts: Dictionary = question.get("options", {})
	_col1 = OptionGroup.new()
	_col1.setup("整体认读" if is_whole else "选声母",
			opts.get(_col1_step, []) as Array)
	_col1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_col1.custom_minimum_size = Vector2(COL_MIN_W, 0)
	_col1.option_pressed.connect(_on_option.bind(_col1_step))
	_cols_box.add_child(_col1)

	# 列 2：选韵母 / 选介母→选韵母 / 整体认读说明卡
	if is_whole:
		var box := VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.custom_minimum_size = Vector2(COL_MIN_W, 0)
		var spacer := Control.new()
		spacer.custom_minimum_size = Vector2(0, 30)
		box.add_child(spacer)
		_col2_static = StaticCard.new()
		_col2_static.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(_col2_static)
		_cols_box.add_child(box)
	else:
		_col2 = OptionGroup.new()
		_col2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_col2.custom_minimum_size = Vector2(COL_MIN_W, 0)
		if _has_medial:
			_col2.setup("选介母", ["i", "u", "ü"])
		else:
			_col2.setup("选韵母", opts.get("final", []) as Array)
		_col2.option_pressed.connect(_on_option.bind(_col2_step))
		_cols_box.add_child(_col2)

	# 列 3：选声调
	_col3 = OptionGroup.new()
	_col3.setup("选声调", opts.get("tone", [1, 2, 3, 4]) as Array, true)
	_col3.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_col3.custom_minimum_size = Vector2(COL_MIN_W, 0)
	_col3.option_pressed.connect(_on_option.bind("tone"))
	_cols_box.add_child(_col3)

	# 列 4：标调卡（上方标题行与其它列同样式）
	var box4 := VBoxContainer.new()
	box4.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box4.custom_minimum_size = Vector2(COL_MIN_W, 0)
	box4.add_theme_constant_override("separation", 6)
	_tone_title = OptionGroup.TitleRow.new()
	_tone_title.text = "标调"
	_tone_title.custom_minimum_size = Vector2(0, 30)
	box4.add_child(_tone_title)
	_tone_card = ToneMarkCard.new()
	_tone_card.setup()
	_tone_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tone_card.letter_tapped.connect(func(i: int) -> void: letter_tapped.emit(i))
	box4.add_child(_tone_card)
	_cols_box.add_child(box4)

	if _banner != null:
		_banner.show_message("", "info")


## 清掉旧四列
func _clear_columns() -> void:
	if _cols_box == null:
		return
	for c in _cols_box.get_children():
		_cols_box.remove_child(c)
		c.queue_free()
	_col1 = null
	_col2 = null
	_col2_static = null
	_col3 = null
	_tone_card = null
	_tone_title = null


## 三拼题：介母选对后同列切换为选韵母（重建瓦片，清掉旧状态）
func _switch_col2_to_final() -> void:
	_col2_step = "final"
	_col2.set_title("选韵母")
	_col2.set_options(_question.get("options", {}).get("final", []) as Array)


# ---------- 状态刷新 ----------

func apply_snapshot(snapshot: Dictionary, hint_text: String = "", hint_kind: String = "info") -> void:
	if _question.is_empty() or _cols_box == null:
		return
	var item: Dictionary = _question.get("item", {})
	var picked: Dictionary = snapshot.get("picked", {})
	var wrong: Dictionary = snapshot.get("wrong", {})
	var current := str(snapshot.get("step", ""))
	var step_index := int(snapshot.get("step_index", 0))
	var done := bool(snapshot.get("done", false))
	var ready := bool(snapshot.get("ready_to_fire", false))
	_last_step = current
	_last_ready = ready

	if _has_medial and picked.has("medial") and _col2_step == "medial" and _col2 != null:
		_switch_col2_to_final()

	var cols := _step_columns()
	# 每列：高亮/序号/可点
	for col_step in cols.keys():
		var group: OptionGroup = cols[col_step]
		var active: bool = col_step == current
		group.set_active(active)
		group.set_step_number(step_index + 1 if active else 0)
		group.set_interactive(active and not _busy)
	if _tone_title != null:
		(_tone_title as OptionGroup.TitleRow).active = current == "mark"
		_tone_title.queue_redraw()
	if _tone_card != null:
		_tone_card.set_active(current == "mark")
		_tone_card.set_interactive(current == "mark" and not _busy)

	# 错误标记（只作用于该列当前步骤，避免三拼切换后 ü 之类的值串列）
	for col_step in cols.keys():
		var group: OptionGroup = cols[col_step]
		if str(col_step) == current or picked.has(col_step):
			for w in (wrong.get(col_step, []) as Array):
				group.mark_wrong(w)
			if picked.has(col_step) and col_step != "mark":
				group.mark_correct(picked[col_step])

	# 标调卡：已确定字母 + 占位；调号浮标 / 已放好
	if _tone_card != null:
		var base := str(item.get("base", ""))
		var determined := 0
		for st in ["initial", "medial", "final", "whole"]:
			if picked.has(st):
				determined += str(picked[st]).length()
		var letters: Array[String] = []
		for ch in base.substr(0, determined):
			letters.append(ch)
		_tone_card.set_letters(letters, base.length() - determined)
		if bool(snapshot.get("placed", false)):
			_tone_card.show_placed(str(item.get("pinyin", "")))
		elif int(snapshot.get("tone", 0)) > 0:
			_tone_card.set_tone(int(snapshot.get("tone", 0)))

	# 反馈条：hint_text 优先，否则默认文案
	if not hint_text.is_empty():
		_banner.show_message(hint_text, hint_kind)
	elif ready or done:
		_banner.show_message(READY_TEXT, "praise")
	elif STEP_HINTS.has(current):
		_banner.show_message(str(STEP_HINTS[current]), "info")

	# 攻击按钮
	_update_attack(ready and not _busy)


func _step_columns() -> Dictionary:
	var cols := {}
	if _col1 != null and is_instance_valid(_col1):
		cols[_col1_step] = _col1
	if _col2 != null and is_instance_valid(_col2):
		cols[_col2_step] = _col2
	if _col3 != null and is_instance_valid(_col3):
		cols["tone"] = _col3
	return cols


func _update_attack(ready: bool) -> void:
	if _attack_btn == null:
		return
	_attack_btn.disabled = not ready
	if ready and not _reduced:
		_start_attack_pulse()
	else:
		_stop_attack_pulse()
	# 减少动态：就绪时静止 + 金边
	if ready and _reduced:
		var sb := AppTheme.flat_stylebox(AppTheme.color("orange"), AppTheme.color("gold"), 14, 4)
		for k in ["normal", "hover", "pressed", "disabled"]:
			_attack_btn.add_theme_stylebox_override(k, sb)
	else:
		for k in ["normal", "hover", "pressed", "disabled"]:
			_attack_btn.remove_theme_stylebox_override(k)


func _start_attack_pulse() -> void:
	if _attack_pulse != null and _attack_pulse.is_valid():
		return
	_attack_btn.pivot_offset = _attack_btn.size * 0.5
	_attack_pulse = create_tween().set_loops()
	_attack_pulse.tween_property(_attack_btn, "scale", Vector2(1.04, 1.04), 0.9)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_attack_pulse.tween_property(_attack_btn, "scale", Vector2.ONE, 0.9)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func _stop_attack_pulse() -> void:
	if _attack_pulse != null and _attack_pulse.is_valid():
		_attack_pulse.kill()
	_attack_pulse = null
	if _attack_btn != null:
		_attack_btn.scale = Vector2.ONE


# ---------- 对外小接口 ----------

func set_busy(busy: bool) -> void:
	_busy = busy
	for col_step in _step_columns().keys():
		var group: OptionGroup = _step_columns()[col_step]
		group.set_interactive(col_step == str(flow_step()) and not _busy)
	if _tone_card != null:
		_tone_card.set_interactive(flow_step() == "mark" and not _busy)
	if _attack_btn != null:
		_attack_btn.disabled = _busy or not flow_ready()


func show_feedback(text: String, kind: String) -> void:
	if _banner != null:
		_banner.show_message(text, kind)


func set_replay_visible(show: bool) -> void:
	if _banner != null:
		_banner.set_replay_visible(show)


func set_reduced_motion(reduced: bool) -> void:
	_reduced = reduced
	if _tone_card != null:
		_tone_card.set_reduced_motion(reduced)


## 二级提示：正确项轻跳 / 金边
func pulse_correct(step: String, value: Variant) -> void:
	var cols := _step_columns()
	if cols.has(step):
		(cols[step] as OptionGroup).pulse_correct(value)


## 冒烟辅助：某步骤某选项瓦片（mark 步骤为字母下标）的全局坐标中心；找不到返回 Vector2.INF
func debug_tap_point(step: String, value: Variant) -> Vector2:
	var cols := _step_columns()
	if step == "mark":
		if _tone_card == null:
			return Vector2.INF
		_tone_card._relayout()
		var slots: Array = _tone_card.get("_slot_x")
		var widths: Array = _tone_card.get("_slot_w")
		var idx := int(value)
		if slots == null or idx < 0 or idx >= slots.size():
			return Vector2.INF
		var origin := _tone_card.get_global_rect().position
		return origin + Vector2(float(slots[idx]) + float(widths[idx]) * 0.5,
				(ToneMarkCard.GRID_TOP + ToneMarkCard.GRID_BASE) * 0.5)
	if not cols.has(step):
		return Vector2.INF
	var group: OptionGroup = cols[step]
	for t in group.get("_tiles") as Array:
		if t is OptionGroup.OptionTile and (t as OptionGroup.OptionTile).value == value:
			return (t as Control).get_global_rect().get_center()
	return Vector2.INF


# ---------- 内部 ----------

func _on_option(value: Variant, step: String) -> void:
	option_pressed.emit(step, value)


## 当前流程步骤（防御式：面板不知道 flow，只记录最后一次 apply_snapshot 的 step）
func flow_step() -> String:
	return _last_step


func flow_ready() -> bool:
	return _last_ready


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and _attack_btn != null:
		_attack_btn.pivot_offset = _attack_btn.size * 0.5


## ---- 内部类：整体认读说明卡（奶油底，非交互） ----
class StaticCard:
	extends Control

	func _ready() -> void:
		custom_minimum_size = Vector2(AnswerPanel.COL_MIN_W, 148)
		focus_mode = Control.FOCUS_NONE
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var sb := AppTheme.flat_stylebox(AppTheme.color("cream"), AppTheme.color("brown"), 12, 3)
		sb.shadow_color = AppTheme.color("dirt_dark")
		sb.shadow_offset = Vector2(0, 4)
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var f := AppTheme.font_ui()
		var c := size * 0.5
		draw_string(f, Vector2(0, c.y - 18), "整体认读", HORIZONTAL_ALIGNMENT_CENTER,
				size.x, 40, AppTheme.color("ink"))
		draw_string(f, Vector2(0, c.y + 28), "不用拼，整体记", HORIZONTAL_ALIGNMENT_CENTER,
				size.x, 24, AppTheme.fade(AppTheme.color("ink"), 0.8))
