extends McpTestSuite

## HintBuilder 测试（TECH_SPEC_B §7.1）：全字 × 全步骤 × 全错误选项 × level 1/2 的
## text/key/speech 非空、level 2 报出答案、speech 无残留拼音拉丁字母、
## key→text 一一对应；主动提示表、UI 语音表、称赞语齐全；to_speech 样例。

var bank: ItemBank = null
var hints: HintBuilder = null
var clf: ErrorClassifier = null
var factory: QuestionFactory = null
var rng: RandomNumberGenerator = null

const UI_KEYS := [
	"step_initial", "step_medial", "step_final", "step_whole", "step_tone",
	"step_mark", "ready_to_fire", "listen_prompt", "repaired", "daily_done",
]

## 主动提示表：skill → 有提示的步骤
const TIP_EXPECT := {
	"category": ["initial", "medial", "final", "whole", "tone", "mark"],
	"retroflex": ["initial", "medial", "final", "whole", "tone", "mark"],
	"mirror": ["initial", "whole", "final"],
	"rule": ["initial", "medial", "final", "whole"],
	"tone": ["tone"],
	"mark": ["mark"],
	"other": [],
}

const ALL_STEPS := ["initial", "medial", "final", "whole", "tone", "mark"]


func suite_name() -> String:
	return "hint_builder"


func suite_setup(_ctx: Dictionary) -> void:
	bank = ItemBank.new()
	hints = HintBuilder.new(bank.tables)
	clf = ErrorClassifier.new(bank.tables)
	rng = RandomNumberGenerator.new()
	rng.seed = 20261210
	factory = QuestionFactory.new(bank, rng)


## 全字 × 全步骤 × 全错误选项 × level 1/2：非空、报答案、无拉丁字母、key 一一对应。
func test_error_hints_full_coverage() -> void:
	var key_text := {}
	for item in bank.items:
		var q := factory.build(item, {})
		var cname := str(item.get("char", ""))
		var py := str(item.get("pinyin", ""))
		for step in q.steps:
			var st := str(step)
			var correct: Variant = q.correct[st]
			for wrong in factory.possible_wrong_values(st, item):
				var skill := clf.classify(st, item, correct, wrong)
				for level in [1, 2]:
					var h := hints.error_hint(st, item, correct, wrong, level, skill)
					var ctx := "%s(%s) step=%s wrong=%s level=%d skill=%s" % [cname, py, st, _show(wrong), level, skill]
					assert_true(str(h.get("text", "")) != "", "text 非空: " + ctx)
					assert_true(str(h.get("key", "")) != "", "key 非空: " + ctx)
					assert_true(str(h.get("speech", "")) != "", "speech 非空: " + ctx)
					var speech := str(h.get("speech", ""))
					assert_false(_has_ascii_letter(speech), "speech 无拉丁字母: %s → %s" % [ctx, speech])
					var text := str(h.get("text", ""))
					if level == 2:
						assert_contains(text, _expect_answer(st, item, correct), "level2 报答案: " + ctx)
					var key := str(h.get("key", ""))
					if key_text.has(key):
						assert_eq(key_text[key], text, "同 key 必同 text: %s (%s)" % [key, ctx])
					else:
						key_text[key] = text


## 声调首次错文案：不出现数字，直接说调名。
func test_tone_level1_text() -> void:
	var ma := bank.get_item("马")
	var h := hints.error_hint("tone", ma, 3, 2, 1, "tone")
	assert_eq(str(h.get("text", "")), "你选的是二声，往上扬。这个字不是二声，再听一听。", "声调首次错文案")
	assert_eq(str(h.get("key", "")), "err|tone|tone|2|3|1", "声调提示 key")
	assert_false(_has_ascii_letter(str(h.get("speech", ""))), "speech 无拉丁字母: " + str(h.get("speech", "")))
	# 同一所选、不同正确声调 → 同一段语音文本
	var h2 := hints.error_hint("tone", ma, 4, 2, 1, "tone")
	assert_eq(str(h2.get("text", "")), str(h.get("text", "")), "文案只取决于所选声调")


## 同音字（木/目 同读 mù）的 level 2 key 以汉字结尾，互不相同，speech 各说各的字。
func test_homophone_keys_differ() -> void:
	var mu := bank.get_item("木")
	var mu2 := bank.get_item("目")
	assert_eq(str(mu.get("pinyin", "")), "mù", "木 拼音")
	assert_eq(str(mu2.get("pinyin", "")), "mù", "目 拼音")
	var h1 := hints.error_hint("mark", mu, 1, 0, 2, "category")
	var h2 := hints.error_hint("mark", mu2, 1, 0, 2, "category")
	assert_true(str(h1.get("key", "")).begins_with("err|mark|category|m|u|2|"), "key 前缀一致")
	assert_ne(str(h1.get("key", "")), str(h2.get("key", "")), "同音字的 level2 key 应不同")
	# 同音字拼音相同 → 展示文本相同；speech 用汉字本身 → 各说各的字
	assert_eq(str(h1.get("text", "")), "调号标在 u 上：mù。", "text 用带调拼音")
	assert_eq(str(h2.get("text", "")), str(h1.get("text", "")), "同音字的 text 相同")
	assert_ne(str(h1.get("speech", "")), str(h2.get("speech", "")), "speech 各说各的字")
	assert_contains(str(h1.get("speech", "")), "木", "木 的 speech 读 木")
	assert_contains(str(h2.get("speech", "")), "目", "目 的 speech 读 目")


## 主动提示表：表内组合齐全且非空，表外组合返回 {}。
func test_proactive_tips() -> void:
	var non_empty := 0
	for skill in TIP_EXPECT.keys():
		var want_steps: Array = TIP_EXPECT[skill]
		for step in ALL_STEPS:
			for level in [1, 2]:
				var tip := hints.proactive_tip(str(skill), step, level)
				var ctx := "%s/%s/%d" % [skill, step, level]
				if want_steps.has(step):
					non_empty += 1
					assert_true(not tip.is_empty(), "应有主动提示 " + ctx)
					assert_eq(str(tip.get("key", "")), "tip|%s|%s|%d" % [skill, step, level], "tip key " + ctx)
					assert_true(str(tip.get("text", "")) != "", "tip text 非空 " + ctx)
					var speech := str(tip.get("speech", ""))
					assert_true(speech != "", "tip speech 非空 " + ctx)
					assert_false(_has_ascii_letter(speech), "tip speech 无拉丁字母: %s → %s" % [ctx, speech])
				else:
					assert_eq(tip, {}, "不应有主动提示 " + ctx)
	assert_eq(non_empty, 42, "主动提示共 7 技能×步骤×2 级中的 42 条")


## UI 语音 10 个 key 齐全，text = speech；未知 key 返回 {}。
func test_ui_lines() -> void:
	for k in UI_KEYS:
		var line := hints.ui_line(str(k))
		var ctx := "ui_line " + str(k)
		assert_true(not line.is_empty(), ctx + " 应非空")
		assert_eq(str(line.get("key", "")), "ui|" + str(k), ctx + " key")
		assert_true(str(line.get("text", "")) != "", ctx + " text 非空")
		assert_eq(str(line.get("speech", "")), str(line.get("text", "")), ctx + " text=speech")
	assert_eq(hints.ui_line("missing_key"), {}, "未知 ui key 返回 {}")


## 称赞语 5 种；未知 kind 返回 {}。
func test_praise() -> void:
	var kinds := {
		"step_ok": "对了",
		"question_clean": "太棒了",
		"hit": "命中",
		"combo": "连击",
		"repair": "修好了",
	}
	for kind in kinds:
		var p := hints.praise(str(kind))
		assert_true(not p.is_empty(), "praise " + str(kind) + " 应非空")
		assert_eq(str(p.get("key", "")), "praise|" + str(kind), "praise key")
		assert_eq(str(p.get("text", "")), str(kinds[kind]), "praise 文案 " + str(kind))
	assert_eq(hints.praise("nope"), {}, "未知称赞返回 {}")


## to_speech 样例：拼音字母换成汉字读音、去调号与「」、TNT 原样。
func test_to_speech_samples() -> void:
	var s1 := hints.to_speech("声母是 d。左下半圆 d。")
	assert_false(_has_ascii_letter(s1), "无拉丁字母: " + s1)
	assert_contains(s1, "得", "d → 得")
	var s2 := hints.to_speech("z、c、s 舌尖放平；zh、ch、sh 舌尖翘起。")
	assert_false(_has_ascii_letter(s2), "无拉丁字母: " + s2)
	for han in ["资", "疵", "思", "知", "吃", "诗"]:
		assert_contains(s2, str(han), "平翘舌口诀应含 " + str(han))
	assert_contains(hints.to_speech("ün"), "晕", "ün → 晕")
	assert_contains(hints.to_speech("üe"), "约", "üe → 约")
	assert_eq(hints.to_speech("TNT"), "TNT", "非拼音词保持原样")
	assert_eq(hints.to_speech("TNT 傀儡"), "TNT 傀儡", "含大写的拉丁串原样保留")
	assert_eq(hints.to_speech("点「无声母」。"), "点无声母。", "去「」")
	assert_eq(hints.to_speech("aˉoˊeˇiˋu"), "啊喔鹅衣乌", "去调号字形")
	var s3 := hints.to_speech("ui 和 iu 顺序相反；ang 的尾巴比 an 长。")
	assert_false(_has_ascii_letter(s3), "无拉丁字母: " + s3)
	for han in ["威", "优", "昂", "安"]:
		assert_contains(s3, str(han), "韵母口诀应含 " + str(han))


# ----- 私有辅助 -----

## 文本是否含 ASCII 字母。
func _has_ascii_letter(s: String) -> bool:
	for i in range(s.length()):
		var code := s.unicode_at(i)
		if (code >= 65 and code <= 90) or (code >= 97 and code <= 122):
			return true
	return false


## level 2 文本里应包含的"正确答案"片段。
func _expect_answer(step: String, item: Dictionary, correct: Variant) -> String:
	if step == "initial" and str(correct) == "":
		return "无声母"
	if step == "tone":
		return _tone_name(int(correct))
	if step == "mark":
		return str(item.get("base", "")).substr(int(correct), 1)
	return str(correct)


func _tone_name(t: int) -> String:
	for row in bank.tables.get("tones", []):
		if int(row.get("tone", 0)) == t:
			return str(row.get("name", ""))
	return str(t)


func _show(v: Variant) -> String:
	return str(v)
