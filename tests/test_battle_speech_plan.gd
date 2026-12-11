extends McpTestSuite
## battle_screen 朗读计划测试（TECH_SPEC_B §5.2 朗读时序规则）。
## 只 load 脚本调静态 speech_plan，不实例化画面；
## 另扫描 battle_screen.gd 源码，回归"不得用 create_timer 排队朗读"。

var _bs = null

const ITEM := {"char": "见", "base": "jian", "tone": 4, "pinyin": "jiàn"}
const HINT := {"key": "err|tone|tone|1|3|1", "text": "你选的是一声，声音平直。这个字不是一声，再听一听。",
		"speech": "你选的是一声，声音平直。这个字不是一声，再听一听。"}


func suite_name() -> String:
	return "battle_speech_plan"


func setup() -> void:
	_bs = load("res://scripts/screens/battle_screen.gd")
	assert_ne(_bs, null, "battle_screen.gd 应能直接 load（导出安全）")


func _plan(kind: String, item: Dictionary, listen := false,
		step_key := "", hint := {}) -> Array:
	return _bs.speech_plan(kind, item, listen, step_key, hint)


func _line(entry: Dictionary) -> Dictionary:
	return {"type": str(entry.get("type", "")), "key": str(entry.get("key", "")),
			"text": str(entry.get("text", ""))}


## 普通题开场：只有字音一条（读两遍、间隔 0.7s）
func test_opening_normal_is_item_only() -> void:
	var plan: Array = _plan("opening", ITEM)
	assert_eq(plan.size(), 1, "普通题开场只有一条")
	var e: Dictionary = plan[0]
	assert_eq(str(e.get("type", "")), "item")
	assert_eq(int(e.get("repeat", 0)), 2, "字音默认读两遍")
	assert_true(is_equal_approx(float(e.get("gap", 0.0)), 0.7), "两遍间隔 0.7s")
	var it: Dictionary = e.get("item", {}) as Dictionary
	assert_eq(str(it.get("char", "")), "见", "字音条目携带 item")


## 听音题开场：提示句在前，字音在后
func test_opening_listen_puts_prompt_before_item() -> void:
	var plan: Array = _plan("opening", ITEM, true)
	assert_eq(plan.size(), 2, "听音题开场两条")
	var first: Dictionary = _line(plan[0])
	assert_eq(first["type"], "line")
	assert_eq(first["key"], "ui|listen_prompt")
	assert_eq(first["text"], "仔细听，这个字读什么", "ui| 键的 text 取自 UI_LINES")
	var second: Dictionary = plan[1]
	assert_eq(str(second.get("type", "")), "item")
	assert_eq(int(second.get("repeat", 0)), 2)


## 首次引导 + 普通题：字音在前，第一步提示在后
func test_opening_tutorial_appends_step_line() -> void:
	var plan: Array = _plan("opening", ITEM, false, "ui|step_initial")
	assert_eq(plan.size(), 2, "引导第一题开场两条")
	assert_eq(str((plan[0] as Dictionary).get("type", "")), "item", "字音在前")
	var last: Dictionary = _line(plan[1])
	assert_eq(last["key"], "ui|step_initial")
	assert_eq(last["text"], "先选声母")


## 首次引导 + 听音题：提示句、字音、步骤提示 三条
func test_opening_tutorial_listen_is_three_entries() -> void:
	var plan: Array = _plan("opening", ITEM, true, "ui|step_initial")
	assert_eq(plan.size(), 3, "引导 + 听音 = 提示、字音、步骤提示")
	assert_eq(_line(plan[0])["key"], "ui|listen_prompt")
	assert_eq(str((plan[1] as Dictionary).get("type", "")), "item")
	assert_eq(_line(plan[2])["key"], "ui|step_initial")


## 声调答错：提示句在前、字音两遍在后
func test_tone_wrong_is_hint_then_item() -> void:
	var plan: Array = _plan("tone_wrong", ITEM, false, "", HINT)
	assert_eq(plan.size(), 2, "声调答错两条")
	var first: Dictionary = _line(plan[0])
	assert_eq(first["type"], "line")
	assert_eq(first["key"], HINT["key"], "提示句 key 来自 hint")
	assert_eq(first["text"], HINT["text"], "提示句 text 来自 hint")
	assert_eq(str((plan[1] as Dictionary).get("type", "")), "item", "字音在后")


## 非声调答错：只有提示句单句
func test_hint_is_single_line() -> void:
	var plan: Array = _plan("hint", {}, false, "", HINT)
	assert_eq(plan.size(), 1, "非声调答错只有提示句一条")
	var e: Dictionary = _line(plan[0])
	assert_eq(e["type"], "line")
	assert_eq(e["key"], HINT["key"])
	assert_eq(e["text"], HINT["text"])


## 首次引导的后续步骤：单句 ui|step_*
func test_step_is_single_line() -> void:
	var plan: Array = _plan("step", {}, false, "ui|step_mark")
	assert_eq(plan.size(), 1, "后续步骤引导只有一条")
	assert_eq(_line(plan[0])["key"], "ui|step_mark")
	assert_eq(_line(plan[0])["text"], "把声调符号，点在字母上")


## 计划不被入参原地修改（静态纯函数）
func test_plan_does_not_mutate_hint() -> void:
	var hint := {"key": "k", "text": "t", "speech": "s"}
	_plan("hint", {}, false, "", hint)
	assert_eq(int(hint.size()), 3, "hint 字典不被追加字段")


## 提示句的兜底朗读文本优先用 speech（已做读音改写），没有 speech 才用 text
func test_hint_line_prefers_speech_text() -> void:
	var with_speech: Array = _plan("hint", {}, false, "",
			{"key": "err|tone|tone|1|2|1", "text": "显示文本", "speech": "朗读文本"})
	assert_eq(_line(with_speech[0])["text"], "朗读文本", "有 speech 用 speech")
	var without_speech: Array = _plan("tone_wrong", ITEM, false, "",
			{"key": "err|tone|tone|1|2|1", "text": "显示文本"})
	assert_eq(_line(without_speech[0])["text"], "显示文本", "没有 speech 用 text")
	assert_eq(without_speech.size(), 2, "声调答错仍是 提示句 + 字音")


## 回归：battle_screen.gd 不得用 create_timer 排队朗读（朗读时序规则）
func test_battle_screen_has_no_speech_timers() -> void:
	var text := _read_text("res://scripts/screens/battle_screen.gd")
	assert_true(text.length() > 100, "源码应能读到")
	assert_true(not text.contains("create_timer("),
			"battle_screen 禁止用 create_timer 延迟或排队朗读（用 Speech.speak_sequence）")


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var text := f.get_as_text()
	f = null
	return text
