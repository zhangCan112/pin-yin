extends McpTestSuite
## SessionScheduler 单元测试（TECH_SPEC_B §7.1）。
## bank / factory 用手写测试替身（鸭子类型），题目与结果字典手工构造。

const DAY := "2026-12-10"


func suite_name() -> String:
	return "session_scheduler"


# ---------- 测试替身 ----------

class StubBank extends RefCounted:
	var items: Array = []

	func get_item(c: String) -> Dictionary:
		for it in items:
			if str(it.get("char", "")) == c:
				return it
		return {}

	func find_by_tag(skill: String) -> Array:
		var out: Array = []
		for it in items:
			if (it.get("tags", []) as Array).has(skill):
				out.append(it)
		return out


class StubFactory extends RefCounted:
	var calls: Array = []

	func build(item: Dictionary, needs: Dictionary, listen: bool = false) -> Dictionary:
		calls.append({"item": item, "needs": needs.duplicate(), "listen": listen})
		return {"item": item, "listen": listen, "steps": ["initial", "final", "tone", "mark"],
				"options": {}, "correct": {}, "trap_skills": {}}


# ---------- 构造工具 ----------

func _bank() -> StubBank:
	var b := StubBank.new()
	var tag_sets := [
		["category", "tone", "mark"],
		["retroflex", "tone", "mark"],
		["mirror", "tone", "mark"],
		["rule", "tone", "mark"],
		["category", "retroflex", "tone", "mark"],
		["category", "mirror", "tone", "mark"],
		["rule", "retroflex", "tone", "mark"],
		["mirror", "retroflex", "tone", "mark"],
		["category", "rule", "tone", "mark"],
		["mirror", "rule", "tone", "mark"],
	]
	for i in 10:
		b.items.append({"char": "字%d" % i, "pinyin": "py%d" % i, "word": "词%d" % i,
				"base": "b%d" % i, "tone": 1, "tags": tag_sets[i]})
	return b


func _bank_single() -> StubBank:
	# 单字替身但带全部可考查 tag，避免出题技能池饿死
	var b := StubBank.new()
	b.items.append({"char": "甲", "pinyin": "jiǎ", "word": "甲虫", "base": "jia", "tone": 3,
			"tags": ["category", "mirror", "retroflex", "rule", "tone", "mark"]})
	return b


func _mk_sched(bank: StubBank, learner: LearnerModel, rng: RandomNumberGenerator,
		factory: StubFactory, overrides: Dictionary = {}) -> SessionScheduler:
	# 生产中 App.start_session 先 learner.set_today(今天) 再建调度器；测试同样把
	# 模型的"今天"对齐到数据日期 DAY，使 need() 的到期判定与调度器 day 一致、
	# 且与真实系统日期无关（need 的加成只在显式设置的今天晚于 due_day 时生效）
	learner.set_today(DAY)
	var cfg := {
		"retry_delay": 3, "max_reasks_per_session": 2, "max_retry_share": 0.3,
		"listen_wave": 2, "listen_chance": 0.5, "daily_session_target": 2,
	}
	for k in overrides.keys():
		cfg[k] = overrides[k]
	return SessionScheduler.new(bank, learner, rng, DAY, cfg, factory)


## 手工构造的 QuestionFlow.result() 字典（item 可选：默认用通用替身，summary 测试传真实题 item）
func _mk_result(c: String, clean: bool, errors: int = 0, err_skills: Array = [], item: Dictionary = {}) -> Dictionary:
	var steps: Array = [
		{"step": "initial", "ok": clean, "errors": errors,
				"skills": ["category", "tone", "mark"], "correct": "b", "first_wrong": null},
		{"step": "final", "ok": true, "errors": 0,
				"skills": ["tone", "mark"], "correct": "a", "first_wrong": null},
		{"step": "tone", "ok": true, "errors": 0, "skills": ["tone"], "correct": 1, "first_wrong": null},
		{"step": "mark", "ok": true, "errors": 0, "skills": ["mark"], "correct": 1, "first_wrong": null},
	]
	var error_log: Array = []
	for s in err_skills:
		error_log.append({"step": "initial", "correct": "b", "chosen": "p", "skill": str(s)})
	var real_item := item
	if real_item.is_empty():
		real_item = {"char": c, "pinyin": "py", "word": "w", "base": "b", "tone": 1,
				"tags": ["category", "tone", "mark"]}
	return {
		"char": c,
		"item": real_item,
		"listen": false, "revealed": false,
		"clean": clean, "errors": errors,
		"steps": steps, "skills_ok": [], "error_log": error_log,
	}


## 用题目里真实 item 构造结果（结算聚合用到 item 的 pinyin/word）
func _mk_result_for(q: Dictionary, clean: bool, errors: int = 0, err_skills: Array = []) -> Dictionary:
	return _mk_result(_char_of(q), clean, errors, err_skills, q.get("item", {}))


## 给 LearnerModel 用的含错记录（whole 步骤错误 + tone/mark 全对）
func _learner_result(c: String, err_entries: Array) -> Dictionary:
	var steps: Array = []
	var error_log: Array = []
	var errors := 0
	if err_entries.size() > 0:
		var e0: Dictionary = err_entries[0]
		steps.append({"step": "whole", "ok": false, "errors": err_entries.size(),
				"skills": e0.get("skills", []), "correct": e0.get("correct", ""),
				"first_wrong": e0.get("chosen", "")})
		for e in err_entries:
			error_log.append({"step": "whole", "correct": e.get("correct", ""),
					"chosen": e.get("chosen", ""), "skill": e.get("skill", "")})
		errors = err_entries.size()
	steps.append({"step": "tone", "ok": true, "errors": 0, "skills": ["tone"], "correct": 1, "first_wrong": null})
	steps.append({"step": "mark", "ok": true, "errors": 0, "skills": ["mark"], "correct": 1, "first_wrong": null})
	return {
		"char": c,
		"item": {"char": c, "pinyin": "shī", "word": "诗人", "base": "shi", "tone": 1,
				"tags": ["retroflex", "tone", "mark"]},
		"listen": false, "revealed": false,
		"clean": errors == 0, "errors": errors,
		"steps": steps, "skills_ok": [], "error_log": error_log,
	}


func _char_of(q: Dictionary) -> String:
	return str((q.get("item", {}) as Dictionary).get("char", ""))


# ---------- 用例 ----------

func test_next_question_structure_and_needs() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var f := StubFactory.new()
	var s := _mk_sched(_bank(), LearnerModel.new(), rng, f)
	var q := s.next_question()
	assert_has_key(q, "item")
	assert_has_key(q, "target_skill")
	assert_has_key(q, "is_retry")
	assert_false(bool(q.get("is_retry", true)), "首题不是重问")
	assert_ne(str(q.get("target_skill", "")), "other", "无 tag 技能不会被选中")
	assert_eq(f.calls.size(), 1)
	var needs: Dictionary = f.calls[0].get("needs", {})
	assert_eq(needs.size(), 7, "needs 覆盖 7 个技能")
	for k in needs.keys():
		assert_true(float(needs[k]) >= 0.0 and float(needs[k]) <= 1.0, "need 值在 0..1")
	assert_eq(s.question_count(), 0, "未提交前不计题")
	s.submit_result(q, _mk_result(_char_of(q), true))
	assert_eq(s.question_count(), 1)
	assert_eq((s.asked as Array).size(), 1)


func test_retry_queue_flow() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var bank := _bank()
	var f := StubFactory.new()
	var s := _mk_sched(bank, LearnerModel.new(), rng, f)
	var q1 := s.next_question()
	var c1 := _char_of(q1)
	# 固定的"别的字"，保证重问候选检查时上一字不可能是 c1
	var other := ""
	for it in bank.items:
		if str(it.get("char", "")) != c1:
			other = str(it.get("char", ""))
			break
	assert_false(other.is_empty())
	s.submit_result(q1, _mk_result(c1, false, 1, ["mirror"]))
	# not_before = 4：asked.size()=1..3 时都不重问
	for i in 3:
		var qx := s.next_question()
		assert_false(bool(qx.get("is_retry", true)), "未到期不重问（第 %d 题）" % (i + 2))
		s.submit_result(qx, _mk_result(other, true))
	var qr := s.next_question()
	assert_true(bool(qr.get("is_retry", false)), "到期后优先重问")
	assert_eq(_char_of(qr), c1, "重问的正是错过的字")
	# 再错一次 → 1 < 2 → 再入队
	s.submit_result(qr, _mk_result(c1, false, 1, ["mirror"]))
	for i in 3:
		var qy := s.next_question()
		s.submit_result(qy, _mk_result(other, true))
	var qr2 := s.next_question()
	assert_true(bool(qr2.get("is_retry", false)), "第二次重问")
	assert_eq(_char_of(qr2), c1)
	# 第 3 次错：每字重问次数达上限（2）→ 不再入队
	s.submit_result(qr2, _mk_result(c1, false, 1, ["mirror"]))
	for i in 6:
		var qz := s.next_question()
		assert_false(bool(qz.get("is_retry", true)), "达上限后不再重问")
		s.submit_result(qz, _mk_result(other, true))


func test_no_consecutive_same_char_200() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261210
	var s := _mk_sched(_bank(), LearnerModel.new(), rng, StubFactory.new())
	var prev := ""
	for i in 200:
		var q := s.next_question()
		assert_ne(q, {}, "第 %d 题应为字典" % (i + 1))
		var c := _char_of(q)
		if c == prev:
			assert_ne(c, prev, "第 %d 题与上一题重复" % (i + 1))
			break
		prev = c
		s.submit_result(q, _mk_result(c, true))
	assert_eq(s.question_count(), 200)


func test_weak_skill_gets_more_questions() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var learner := LearnerModel.new()
	learner.set_today(DAY)  # 显式"今天"：到期判定不随真实系统日期漂移
	# 5 条记录让 retroflex 的 need 升到 0.667，其余技能维持 0.4 或 0
	var err := [
		{"step": "whole", "skills": ["retroflex"], "skill": "retroflex", "chosen": "si", "correct": "shi"},
		{"step": "whole", "skills": ["retroflex"], "skill": "retroflex", "chosen": "zi", "correct": "shi"},
	]
	for i in 5:
		learner.record_question(_learner_result("错%d" % i, err), DAY)
	assert_true(is_equal_approx(learner.need("retroflex"), 0.6666667), "弱技能 need 升高")
	var s := _mk_sched(_bank(), learner, rng, StubFactory.new())
	var counts := {}
	for i in 120:
		var q := s.next_question()
		var ts := str(q.get("target_skill", ""))
		counts[ts] = int(counts.get(ts, 0)) + 1
		s.submit_result(q, _mk_result(_char_of(q), true))
	var rf := int(counts.get("retroflex", 0))
	for other in ["category", "mirror", "rule"]:
		assert_gt(rf, int(counts.get(other, 0)), "retroflex 出题多于 %s" % other)
	assert_gt(rf, 24, "retroflex 至少占 1/5")


func test_listen_question_rules() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var f := StubFactory.new()
	var s := _mk_sched(_bank(), LearnerModel.new(), rng, f, {"listen_chance": 1.0})
	s.wave = 2
	# 先把 10 个字都练到 mastery ≥ 1
	for i in 12:
		var q := s.next_question()
		s.submit_result(q, _mk_result(_char_of(q), true))
	var ql := s.next_question()
	assert_true(bool(ql.get("listen", false)), "wave 达标 + 掌握过的字 → 听音题")
	assert_true(bool(f.calls[f.calls.size() - 1].get("listen", false)))
	# wave 不足 → 永不听音
	var s2 := _mk_sched(_bank(), LearnerModel.new(), rng, StubFactory.new(), {"listen_chance": 1.0})
	s2.wave = 1
	for i in 12:
		var q2 := s2.next_question()
		assert_false(bool(q2.get("listen", true)), "wave < listen_wave 不出听音题")
		s2.submit_result(q2, _mk_result(_char_of(q2), true))


func test_retry_is_never_listen() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 6
	var learner := LearnerModel.new()
	# 预先把每个字练到 mastery 2
	var bank := _bank()
	for it in bank.items:
		for k in 2:
			learner.record_question(_mk_result(str(it.get("char", "")), true), DAY)
	var f := StubFactory.new()
	var s := _mk_sched(bank, learner, rng, f, {"listen_chance": 1.0})
	s.wave = 2
	var q1 := s.next_question()
	assert_true(bool(q1.get("listen", false)), "掌握过的字出听音题")
	var c1 := _char_of(q1)
	s.submit_result(q1, _mk_result(c1, false, 1, ["mirror"]))   # mastery 2 → 1，仍 ≥1
	for i in 3:
		var qf := s.next_question()
		s.submit_result(qf, _mk_result(_char_of(qf), true))
	var qr := s.next_question()
	assert_true(bool(qr.get("is_retry", false)))
	assert_false(bool(qr.get("listen", true)), "重问题不出听音题")


func test_due_and_error_chars_scoring() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 13
	# 所有替身字都带全部 tag：保证目标字在任何技能下都是候选
	var bank := StubBank.new()
	for i in 8:
		bank.items.append({"char": "测%d" % i, "pinyin": "cè%d" % i, "word": "词%d" % i,
				"base": "c%d" % i, "tone": 1,
				"tags": ["category", "mirror", "retroflex", "rule", "tone", "mark"]})
	var target: Dictionary = bank.items[3]
	var tc := str(target.get("char", ""))
	# 昨天答错 → 今天到期（+3.0）：每个新调度器的第一题都应选它（分差 > 随机上限 0.6）
	var learner := LearnerModel.new()
	learner.set_today(DAY)  # 显式"今天"，与调度器 day 一致
	learner.record_question(_mk_result(tc, false, 2, ["mirror", "retroflex", "rule"]), "2026-12-09")
	assert_true(learner.due_chars(DAY).has(tc), "该字今天到期")
	for i in 5:
		var s := _mk_sched(bank, learner, rng, StubFactory.new())
		assert_eq(_char_of(s.next_question()), tc, "到期的字第一题必中（第 %d 轮）" % (i + 1))
	# 今天错过（error_chars 记在今天）→ +2.0：第一题也应选它
	var learner2 := LearnerModel.new()
	learner2.set_today(DAY)  # 显式"今天"
	learner2.record_question(_mk_result(tc, false, 2, ["mirror", "retroflex", "rule"]), DAY)
	for i in 5:
		var s2 := _mk_sched(bank, learner2, rng, StubFactory.new())
		assert_eq(_char_of(s2.next_question()), tc, "今天错过的字第一题必中（第 %d 轮）" % (i + 1))


## 防回归：调度与 need 行为只依赖显式 set_today 的"今天"，与真实系统日期无关；
## 同时佐证一局锚定开局日（scheduler.day / summary().day 都是构造时传入的 DAY）
func test_dates_are_explicit_and_session_day_anchored() -> void:
	var learner := LearnerModel.new()
	learner.set_today(DAY)
	var err := [{"step": "whole", "skills": ["retroflex"], "skill": "retroflex",
			"chosen": "si", "correct": "shi"}]
	for i in 5:
		learner.record_question(_learner_result("错%d" % i, err), DAY)
	# "今天"远早于数据日期 → 无到期加成
	learner.set_today("2020-01-01")
	assert_true(is_equal_approx(learner.need("retroflex"), 0.5), "早于数据日期：无加成")
	learner.set_today(DAY)
	assert_true(is_equal_approx(learner.need("retroflex"), 0.5), "当天：due 明天未到，无加成")
	# "今天"远晚于数据日期 → 到期 +0.3（确定性，不受系统日期影响）
	learner.set_today("2030-01-01")
	assert_true(is_equal_approx(learner.need("retroflex"), 0.8), "晚于数据日期：+0.3")
	# 一局锚定开局日
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var s := _mk_sched(_bank(), learner, rng, StubFactory.new())
	assert_eq(str(s.day), DAY, "scheduler.day 是开局日")
	var q := s.next_question()
	s.submit_result(q, _mk_result(_char_of(q), true))
	var sum := s.summary({"won": true, "reason": "victory"})
	assert_eq(str(sum.get("day", "")), DAY, "summary.day 是开局日")
	# 远未来的"今天"下弱技能仍主导出题（60 次抽样，固定种子）
	var counts := {}
	for i in 60:
		var q2 := s.next_question()
		var ts := str(q2.get("target_skill", ""))
		counts[ts] = int(counts.get(ts, 0)) + 1
		s.submit_result(q2, _mk_result(_char_of(q2), true))
	var rf := int(counts.get("retroflex", 0))
	for other in ["category", "mirror", "rule"]:
		assert_gt(rf, int(counts.get(other, 0)), "retroflex 出题多于 %s" % other)


func test_summary_structure() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var f := StubFactory.new()
	var s := _mk_sched(_bank_single(), LearnerModel.new(), rng, f)
	var q1 := s.next_question()
	s.submit_result(q1, _mk_result_for(q1, true))
	var q2 := s.next_question()
	s.submit_result(q2, _mk_result_for(q2, true))
	var q3 := s.next_question()
	s.submit_result(q3, _mk_result_for(q3, false, 2, ["mirror", "retroflex"]))
	var q4 := s.next_question()
	s.submit_result(q4, _mk_result_for(q4, true))
	var extra := {"won": true, "reason": "victory", "best_streak": 2, "shots": 4, "defeats": 0, "seconds": 210}
	var sum := s.summary(extra)
	assert_true(bool(sum.get("won", false)))
	assert_eq(str(sum.get("reason", "")), "victory")
	assert_eq(int(sum.get("questions", 0)), 4)
	assert_eq(int(sum.get("clean", 0)), 3)
	assert_eq(int(sum.get("errors", 0)), 2)
	assert_eq(int(sum.get("judgments", 0)), 18, "3×4 + (4+2)")
	assert_true(is_equal_approx(float(sum.get("first_try_rate", 0.0)), 1.0 - 2.0 / 18.0))
	assert_eq(int(sum.get("stars", 0)), 2, "0.889 → 两星")
	assert_eq(int(sum.get("best_streak", 0)), 2)
	assert_eq(int(sum.get("shots", 0)), 4)
	assert_eq(int(sum.get("defeats", 0)), 0)
	assert_eq(int(sum.get("seconds", 0)), 210)
	var chars: Array = sum.get("chars", [])
	assert_eq(chars.size(), 1, "同一个字聚合")
	var cinfo: Dictionary = chars[0]
	assert_eq(str(cinfo.get("char", "")), "甲")
	assert_eq(str(cinfo.get("pinyin", "")), "jiǎ")
	assert_eq(str(cinfo.get("word", "")), "甲虫")
	assert_eq(int(cinfo.get("errors", 0)), 2)
	assert_true(bool(cinfo.get("clean", false)), "该字至少一次全对")
	var weak: Array = sum.get("weak_skills", [])
	assert_eq(weak.size(), 2)
	assert_eq(str(weak[0]), "mirror", "并列时按 SKILLS 顺序")
	assert_eq(str(weak[1]), "retroflex")
	assert_eq(str(sum.get("day", "")), DAY)
	assert_eq(int(sum.get("sessions_today", 0)), 1, "summary 时本局已提交、尚未记 sessions")
	assert_eq(int(sum.get("daily_target", 0)), 2)
	assert_false(bool(sum.get("daily_done", true)))
	# 弃局：counts_as_session=false 时今日局数不 +1
	var sum_nc := s.summary({"won": false, "reason": "quit", "counts_as_session": false})
	assert_eq(int(sum_nc.get("sessions_today", -1)), 0, "弃局不计入今日局数")
	assert_false(bool(sum_nc.get("daily_done", true)))


func test_summary_stars_and_done() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	# 全对 → 三星
	var s := _mk_sched(_bank_single(), LearnerModel.new(), rng, StubFactory.new())
	for i in 10:
		var q := s.next_question()
		s.submit_result(q, _mk_result_for(q, true))
	var sum := s.summary({"reason": "victory", "won": true})
	assert_eq(int(sum.get("stars", 0)), 3)
	assert_true(is_equal_approx(float(sum.get("first_try_rate", 0.0)), 1.0))
	# 一局很糟 → 一星；此前已有 1 局 → 本局后 daily_done
	var learner := LearnerModel.new()
	learner.record_session_end(DAY, 60)
	var s2 := _mk_sched(_bank_single(), learner, rng, StubFactory.new())
	var q := s2.next_question()
	s2.submit_result(q, _mk_result(_char_of(q), false, 8, ["tone"]))
	var sum2 := s2.summary({})
	var rate := float(sum2.get("first_try_rate", 0.0))
	assert_true(rate < 0.6, "一次答对率 1/(4+8)=0.083")
	assert_eq(int(sum2.get("stars", 0)), 1, "差的一局仍有一星")
	assert_eq(int(sum2.get("sessions_today", 0)), 2)
	assert_true(bool(sum2.get("daily_done", false)))


func test_summary_empty_session() -> void:
	var s := _mk_sched(_bank(), LearnerModel.new(), RandomNumberGenerator.new(), StubFactory.new())
	var sum := s.summary({})
	assert_eq(int(sum.get("questions", -1)), 0)
	assert_eq(float(sum.get("first_try_rate", 0.0)), -1.0, "无题 → -1")
	assert_eq(int(sum.get("stars", 0)), 1)
	assert_false(bool(sum.get("won", true)))
	assert_eq(str(sum.get("reason", "")), "")
	assert_eq(int(sum.get("sessions_today", -1)), 1)
	assert_eq((sum.get("chars", []) as Array).size(), 0)
	assert_eq((sum.get("weak_skills", []) as Array).size(), 0)
	var sum_nc := s.summary({"counts_as_session": false})
	assert_eq(int(sum_nc.get("sessions_today", -1)), 0, "空局 + 弃局 → 今日 0 局")
