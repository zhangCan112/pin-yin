extends McpTestSuite
## LearnerModel 单元测试（TECH_SPEC_B §7.1）。
## 用手工构造的 QuestionFlow.result() 字典（格式见 TECH_SPEC_A §4.6）驱动。

const DAY := "2026-12-10"


func suite_name() -> String:
	return "learner_model"


# ---------- 结果字典构造 ----------

## ok_steps: Array of Array[String]（每个一次答对步骤的技能列表）
## err_entries: Array of Dictionary {"step","skills","skill","chosen","correct"}（每条=该步骤一次错误，步骤最终点对）
func _mk_result(c: String, ok_steps: Array, err_entries: Array) -> Dictionary:
	var by_step := {}
	for e in err_entries:
		var sname := str(e.get("step", ""))
		if not by_step.has(sname):
			by_step[sname] = {"skills": e.get("skills", []), "errors": 0,
					"first_wrong": e.get("chosen", ""), "list": []}
		by_step[sname].errors += 1
		by_step[sname].list.append(e)
	var steps: Array = []
	var error_log: Array = []
	var errors := 0
	for sname in by_step.keys():
		var info: Dictionary = by_step[sname]
		steps.append({"step": sname, "ok": false, "errors": int(info.errors),
				"skills": info.skills, "correct": info.list[0].get("correct", ""),
				"first_wrong": info.first_wrong})
		for e2 in info.list:
			error_log.append({"step": sname, "correct": e2.get("correct", ""),
					"chosen": e2.get("chosen", ""), "skill": e2.get("skill", "")})
		errors += int(info.errors)
	for os in ok_steps:
		steps.append({"step": "ok%d" % steps.size(), "ok": true, "errors": 0,
				"skills": os, "correct": "", "first_wrong": null})
	return {
		"char": c,
		"item": {"char": c, "pinyin": c + "ī", "word": c + "语", "tags": ["tone", "category"],
				"base": "ma", "tone": 3},
		"listen": false,
		"revealed": false,
		"clean": errors == 0,
		"errors": errors,
		"steps": steps,
		"skills_ok": [],
		"error_log": error_log,
	}


# ---------- 用例 ----------

func test_fresh_state_defaults() -> void:
	var m := LearnerModel.new()
	var d := m.to_dict()
	assert_has_key(d, "items")
	assert_has_key(d, "skills")
	assert_has_key(d, "days")
	assert_eq(int(d.get("streak_days", -1)), 0)
	assert_eq(m.need("tone"), 0.4, "作答不足 3 次 → need 0.4")
	assert_eq(m.scaffold("tone"), 0)
	assert_eq(m.total_questions(), 0)
	assert_eq(m.due_chars(DAY).size(), 0)
	assert_eq(int(m.item_state("马").get("seen", -1)), 0, "未见过字缺省全 0")
	assert_eq(str(m.item_state("马").get("due_day", "x")), "")
	var rep := m.skill_report()
	assert_eq(rep.size(), 7, "七个技能按固定顺序")
	assert_eq(str(rep[0].get("id", "")), "category")
	assert_eq(float(rep[0].get("accuracy", 0.0)), -1.0, "无数据 accuracy = -1")
	assert_false(bool(rep[0].get("mastered", true)))
	assert_true(str(rep[0].get("tip", "")).length() > 0, "每个技能都有家长建议")


func test_clean_record_effects() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	m.record_question(_mk_result("诗", [["tone"], ["mark"]], []), DAY)
	var st := m.item_state("诗")
	assert_eq(int(st.get("seen", 0)), 1)
	assert_eq(int(st.get("clean", 0)), 1)
	assert_eq(int(st.get("streak", 0)), 1)
	assert_eq(int(st.get("mastery", 0)), 1)
	assert_eq(int(st.get("interval", 0)), 1, "错后第 1 次答对 → 间隔 1 天")
	assert_eq(str(st.get("due_day", "")), "2026-12-11")
	assert_eq(str(st.get("last_day", "")), DAY)
	var tone: Dictionary = m.data.get("skills", {}).get("tone", {})
	assert_eq(int(tone.get("attempts", 0)), 1)
	assert_eq(int(tone.get("ok", 0)), 1)
	assert_eq(int((tone.get("recent", []) as Array)[0]), 1)
	assert_eq(m.scaffold("tone"), 0, "答对撤脚手架（已为 0）")
	var ds := m.daily_stats(DAY)
	assert_eq(int(ds.get("questions", 0)), 1)
	assert_eq(int(ds.get("judgments", 0)), 2, "judgments = steps + errors")
	assert_eq(int(ds.get("clean", 0)), 1)
	assert_eq(float(ds.get("first_try_rate", 0.0)), 1.0)
	assert_eq(m.total_questions(), 1)
	assert_true(m.due_chars("2026-12-11").has("诗"), "到期日当天算待复习")
	assert_false(m.due_chars(DAY).has("诗"))


func test_error_record_effects() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	m.record_question(_mk_result("诗", [], [
		{"step": "whole", "skills": ["retroflex", "mirror", "tone", "mark"],
				"skill": "retroflex", "chosen": "si", "correct": "shi"},
		{"step": "whole", "skills": ["retroflex", "mirror", "tone", "mark"],
				"skill": "mirror", "chosen": "zi", "correct": "shi"},
	]), DAY)
	var rf: Dictionary = m.data.get("skills", {}).get("retroflex", {})
	assert_eq(int(rf.get("attempts", 0)), 2, "1 次错误 + 1 次最终点对")
	assert_eq(int(rf.get("ok", 0)), 1, "错误不吞掉最终成功")
	var recent: Array = rf.get("recent", [])
	assert_eq(recent.size(), 2)
	assert_eq(int(recent[0]), 0)
	assert_eq(int(recent[1]), 1, "recent 顺序：错误在前，成功在后")
	assert_eq(m.scaffold("retroflex"), 1, "一次错误 → 脚手架 +1")
	assert_eq(m.scaffold("mirror"), 1, "另一次错误在 mirror 上")
	assert_eq(m.scaffold("tone"), 0)
	var ds := m.daily_stats(DAY)
	assert_eq(int(ds.get("judgments", 0)), 3, "steps 1 + errors 2")
	assert_eq(int(ds.get("errors", 0)), 2)
	assert_true(is_equal_approx(float(ds.get("first_try_rate", 0.0)), 1.0 / 3.0))
	var dd: Dictionary = m.data.get("days", {}).get(DAY, {})
	assert_eq(int((dd.get("asked", {}) as Dictionary).get("诗", 0)), 1)
	assert_eq(int((dd.get("error_chars", {}) as Dictionary).get("诗", 0)), 2)
	var mk: Dictionary = dd.get("mistakes", {})
	assert_eq(int(mk.get("诗|whole|si", 0)), 1)
	assert_eq(int(mk.get("诗|whole|zi", 0)), 1)
	var st := m.item_state("诗")
	assert_eq(int(st.get("streak", -1)), 0)
	assert_eq(int(st.get("mastery", -1)), 0)
	assert_eq(int(st.get("interval", -1)), 1)
	assert_eq(str(st.get("due_day", "")), "2026-12-11", "答错明天到期")


func test_interval_ladder_and_date_math() -> void:
	var m := LearnerModel.new()
	# 闰年二月链：错一次 due=明天；第二天答对 due=后天；再答对 due=+2；再答对 due=+4；以后 +7
	var err := [{"step": "whole", "skills": ["retroflex"], "skill": "retroflex",
			"chosen": "si", "correct": "shi"}]
	m.record_question(_mk_result("诗", [], err), "2028-02-26")
	assert_eq(str(m.item_state("诗").get("due_day", "")), "2028-02-27", "答错明天到期")
	assert_eq(int(m.item_state("诗").get("interval", 0)), 1)
	var chain := ["2028-02-27", "2028-02-28", "2028-03-01", "2028-03-05", "2028-03-12", "2028-03-19"]
	var expect := ["2028-02-28", "2028-03-01", "2028-03-05", "2028-03-12", "2028-03-19", "2028-03-26"]
	var intervals := [1, 2, 4, 7, 7, 7]
	for i in 6:
		m.record_question(_mk_result("诗", [["tone"], ["mark"]], []), chain[i])
		assert_eq(str(m.item_state("诗").get("due_day", "")), expect[i], "第 %d 次连对的到期日" % (i + 1))
		assert_eq(int(m.item_state("诗").get("interval", 0)), intervals[i], "第 %d 次连对的间隔" % (i + 1))
	assert_eq(int(m.item_state("诗").get("streak", 0)), 6)
	# 再连对间隔封顶 7
	m.record_question(_mk_result("诗", [["tone"], ["mark"]], []), "2028-03-26")
	assert_eq(str(m.item_state("诗").get("due_day", "")), "2028-04-02")
	assert_eq(int(m.item_state("诗").get("interval", 0)), 7, "间隔封顶 7")
	assert_eq(int(m.item_state("诗").get("streak", 0)), 7, "streak 可以超过 5")
	# 跨年
	m.record_question(_mk_result("四", [], [
		{"step": "tone", "skills": ["tone"], "skill": "tone", "chosen": 2, "correct": 1},
	]), "2026-12-31")
	assert_eq(str(m.item_state("四").get("due_day", "")), "2027-01-01")


func test_set_today_streak_days() -> void:
	var m := LearnerModel.new()
	m.set_today("2026-12-10")
	assert_eq(int(m.to_dict().get("streak_days", 0)), 1, "第一天 → 1")
	m.set_today("2026-12-10")
	assert_eq(int(m.to_dict().get("streak_days", 0)), 1, "同一天重复调用不变")
	m.set_today("2026-12-11")
	assert_eq(int(m.to_dict().get("streak_days", 0)), 2, "连续第二天 → +1")
	m.set_today("2026-12-13")
	assert_eq(int(m.to_dict().get("streak_days", 0)), 1, "断了 → 重新计 1")
	var m2 := LearnerModel.new()
	m2.load_from_dict({"last_day": "2026-12-09", "streak_days": 5})
	m2.set_today("2026-12-10")
	assert_eq(int(m2.to_dict().get("streak_days", 0)), 6)


func test_need_due_boost_and_scaffold() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	assert_eq(m.need("retroflex"), 0.4)
	var err := [{"step": "whole", "skills": ["retroflex"], "skill": "retroflex",
			"chosen": "si", "correct": "shi"}]
	for i in 3:
		m.record_question(_mk_result("诗", [["tone"], ["mark"]], err), DAY)
	# 每条记录：retroflex recent = [0, 1]
	assert_true(is_equal_approx(m.need("retroflex"), 0.5), "recent 错误率 3/6 = 0.5")
	assert_eq(m.scaffold("retroflex"), 2, "三次错误脚手架封顶 2")
	# 第二天该字到期（due_day=12-11）且 mastery<3 → +0.3
	m.set_today("2026-12-11")
	assert_true(is_equal_approx(m.need("retroflex"), 0.8), "到期加成 +0.3")
	assert_true(is_equal_approx(m.need("tone"), 0.3), "全对的技能 also 吃到期加成")
	m.record_question(_mk_result("四", [["retroflex"]], []), "2026-12-11")
	assert_eq(m.scaffold("retroflex"), 1, "一次答对撤一级脚手架")


## 防回归：need() 的期望值只依赖显式 set_today 的"今天"，不随真实系统日期漂移
## （2026-12-11 曾因系统日期越过数据日期触发到期加成导致用例失败）
func test_need_is_date_independent_with_explicit_today() -> void:
	var m := LearnerModel.new()
	var err := [{"step": "whole", "skills": ["retroflex"], "skill": "retroflex",
			"chosen": "si", "correct": "shi"}]
	for i in 3:
		m.record_question(_mk_result("诗", [["tone"], ["mark"]], err), DAY)
	# 数据日期记在 DAY；诗 due_day = DAY+1 = 2026-12-11，mastery 0 < 3
	# "今天"远早于数据日期 → 无到期加成
	m.set_today("2020-01-01")
	assert_true(is_equal_approx(m.need("retroflex"), 0.5), "早于数据日期：need = 错误率 0.5")
	assert_eq(m.need("tone"), 0.0, "全对技能无错误率也无加成")
	# "今天"= 数据日期 → due 明天未到，仍无加成
	m.set_today(DAY)
	assert_true(is_equal_approx(m.need("retroflex"), 0.5))
	# "今天"远晚于数据日期 → 到期加成生效（确定性 +0.3）
	m.set_today("2030-01-01")
	assert_true(is_equal_approx(m.need("retroflex"), 0.8), "晚于数据日期：+0.3")
	assert_true(is_equal_approx(m.need("tone"), 0.3))


func test_mastery_gate_due_chars() -> void:
	var m := LearnerModel.new()
	var day := "2026-12-01"
	for i in 5:
		m.record_question(_mk_result("诗", [["tone"], ["mark"]], []), day)
	var st := m.item_state("诗")
	assert_eq(int(st.get("mastery", 0)), 5, "mastery 封顶 5")
	assert_eq(str(st.get("due_day", "")), "2026-12-08")
	assert_eq(m.due_chars("2026-12-08").size(), 0, "mastery ≥ 4 不再进复习清单")


func test_mastered_requires_two_good_days() -> void:
	var m := LearnerModel.new()
	m.record_question(_mk_result("诗", [["tone"], ["tone"], ["tone"]], []), "2026-12-01")
	var tone_row := {}
	for row in m.skill_report():
		if str(row.get("id", "")) == "tone":
			tone_row = row
	assert_false(bool(tone_row.get("mastered", true)), "只有一个好日子不算掌握")
	m.record_question(_mk_result("四", [["tone"], ["tone"], ["tone"]], []), "2026-12-02")
	for row2 in m.skill_report():
		if str(row2.get("id", "")) == "tone":
			assert_true(bool(row2.get("mastered", false)), "连续两天 ≥0.8 → 掌握")
			assert_eq(int(row2.get("attempts", 0)), 6)
			assert_eq(int(row2.get("errors", 0)), 0)
			assert_true(is_equal_approx(float(row2.get("accuracy", 0.0)), 1.0))
	# 两天里有一天 < 0.8
	var m2 := LearnerModel.new()
	m2.record_question(_mk_result("诗", [["tone"], ["tone"], ["tone"]], []), "2026-12-01")
	m2.record_question(_mk_result("诗", [["tone"], ["tone"]], [
		{"step": "whole", "skills": ["tone"], "skill": "tone", "chosen": 2, "correct": 1},
	]), "2026-12-02")
	for row3 in m2.skill_report():
		if str(row3.get("id", "")) == "tone":
			assert_false(bool(row3.get("mastered", true)), "第二天 0.75 < 0.8")


func test_recent_cap_20_and_skill_days() -> void:
	var m := LearnerModel.new()
	var err := [{"step": "whole", "skills": ["retroflex"], "skill": "retroflex",
			"chosen": "si", "correct": "shi"}]
	for i in 12:
		m.record_question(_mk_result("字%d" % i, [["tone"], ["mark"]], err), DAY)
	var rf: Dictionary = m.data.get("skills", {}).get("retroflex", {})
	assert_eq((rf.get("recent", []) as Array).size(), 20, "recent 最多保留 20 个")


func test_session_end_daily_progress() -> void:
	var m := LearnerModel.new()
	m.record_question(_mk_result("诗", [["tone"]], []), DAY)
	m.record_session_end(DAY, 90)
	m.record_session_end(DAY, 30)
	var ds := m.daily_stats(DAY)
	assert_eq(int(ds.get("sessions", 0)), 2)
	assert_eq(int(ds.get("seconds", 0)), 120)
	var dp := m.daily_progress(DAY, 2)
	assert_eq(int(dp.get("sessions", 0)), 2)
	assert_eq(int(dp.get("target", 0)), 2)
	assert_true(bool(dp.get("done", false)))
	assert_eq(int(dp.get("minutes", -1)), 2)
	assert_false(bool(m.daily_progress(DAY, 3).get("done", true)))


func test_session_end_quit_not_counted() -> void:
	var m := LearnerModel.new()
	m.record_question(_mk_result("诗", [["tone"]], []), DAY)
	m.record_session_end(DAY, 45, false)
	var ds := m.daily_stats(DAY)
	assert_eq(int(ds.get("sessions", 0)), 0, "弃局不计局数")
	assert_eq(int(ds.get("seconds", 0)), 45, "弃局仍记时长")
	assert_false(bool(m.daily_progress(DAY, 1).get("done", true)), "弃局不完成每日目标")
	# 正常结束照常计局
	m.record_session_end(DAY, 30)
	assert_eq(int(m.daily_stats(DAY).get("sessions", 0)), 1)
	assert_eq(int(m.daily_stats(DAY).get("seconds", 0)), 75)


func test_mistake_meta_readable_values() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	# 声调步骤错：correct 3 → "三声"，chosen 2 → "二声"
	m.record_question(_mk_result("马", [["mark"]], [
		{"step": "tone", "skills": ["tone"], "skill": "tone", "chosen": 2, "correct": 3},
	]), DAY)
	# 标调步骤错（item.base = "ma"）：correct 下标 1 → "a"；chosen 下标 0 → "m"；下标越界退回 "9"
	m.record_question(_mk_result("马", [["tone"]], [
		{"step": "mark", "skills": ["mark"], "skill": "mark", "chosen": 0, "correct": 1},
		{"step": "mark", "skills": ["mark"], "skill": "mark", "chosen": 9, "correct": 1},
	]), DAY)
	var meta: Dictionary = m.data.get("days", {}).get(DAY, {}).get("mistake_meta", {})
	assert_eq(str((meta.get("马|tone|2", {}) as Dictionary).get("correct", "")), "三声")
	assert_eq(str((meta.get("马|tone|2", {}) as Dictionary).get("chosen", "")), "二声")
	assert_eq(str((meta.get("马|mark|0", {}) as Dictionary).get("correct", "")), "a")
	assert_eq(str((meta.get("马|mark|0", {}) as Dictionary).get("chosen", "")), "m")
	assert_eq(str((meta.get("马|mark|9", {}) as Dictionary).get("chosen", "")), "9", "下标越界退回 str()")
	# 家长报告的 mistakes 直接可读
	var ps := m.parent_summary(DAY)
	var mistakes: Array = ps.get("mistakes", [])
	assert_true(mistakes.size() >= 2)
	var found_tone := false
	var found_mark := false
	for row in mistakes:
		if str(row.get("step", "")) == "tone":
			assert_eq(str(row.get("correct", "")), "三声")
			assert_eq(str(row.get("chosen", "")), "二声")
			found_tone = true
		elif str(row.get("step", "")) == "mark":
			if str(row.get("chosen", "")) == "m":
				assert_eq(str(row.get("correct", "")), "a")
				found_mark = true
	assert_true(found_tone and found_mark)


func test_parent_summary_lines() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	# 今天：诗（whole 错 1 次 retroflex，tone/mark 一次对） + 四（全对 4 步）
	m.record_question(_mk_result("诗", [["tone"], ["mark"]], [
		{"step": "whole", "skills": ["retroflex"], "skill": "retroflex",
				"chosen": "si", "correct": "shi"},
	]), DAY)
	m.record_question(_mk_result("四", [["retroflex"], ["mirror"], ["tone"], ["mark"]], []), DAY)
	m.record_session_end(DAY, 300)
	# 昨天：诗 tone 错 2 次（chosen 2、3）
	m.record_question(_mk_result("诗", [["mark"]], [
		{"step": "tone", "skills": ["tone"], "skill": "tone", "chosen": 2, "correct": 1},
		{"step": "tone", "skills": ["tone"], "skill": "tone", "chosen": 3, "correct": 1},
	]), "2026-12-09")
	m.record_session_end("2026-12-09", 120)

	var ps := m.parent_summary(DAY)
	var lines: Dictionary = ps.get("lines", {})
	assert_eq(str(lines.get("today", "")), "今天：1 局，拼读 2 个字，共 8 次判断，一次答对率 88%。")
	assert_contains(str(lines.get("weakest", "")), "最弱：声调")
	assert_contains(str(lines.get("weakest", "")), "一次答对率 60%")
	assert_contains(str(lines.get("weakest", "")), "5 次里错 2 次")
	assert_contains(str(lines.get("weakest", "")), "常错：诗→二声。")
	assert_contains(str(lines.get("tomorrow", "")), "先复习 2 个字（诗、四）")
	assert_contains(str(lines.get("tomorrow", "")), "重点练 声调 和 平翘舌")
	# 明细
	var mistakes: Array = ps.get("mistakes", [])
	assert_eq(mistakes.size(), 3)
	assert_eq(str(mistakes[0].get("skill_name", "")), "声调")
	assert_eq(str(mistakes[0].get("step_name", "")), "声调")
	assert_eq(int(mistakes[0].get("count", 0)), 1)
	assert_false(str(mistakes[0].get("pinyin", "")).is_empty())
	var review: Array = ps.get("review_chars", [])
	assert_eq(review.size(), 2, "新间隔下诗、四 都明天到期")
	assert_eq(str(review[0]), "诗", "mastery 升序：诗(0) 在前")
	assert_eq(str(review[1]), "四")
	var week: Array = ps.get("week", [])
	assert_eq(week.size(), 7, "最近 7 天含今天")
	assert_eq(str(week[0].get("day", "")), "12-04")
	assert_eq(str(week[6].get("day", "")), "12-10")
	assert_eq(int(week[6].get("questions", 0)), 2)
	assert_eq(int(week[6].get("seconds", 0)), 300)
	assert_eq(int(week[5].get("questions", 0)), 1)
	assert_eq(int(week[5].get("seconds", 0)), 120)
	var skills: Array = ps.get("skills", [])
	assert_eq(skills.size(), 7)
	assert_eq(int((ps.get("today", {}) as Dictionary).get("questions", 0)), 2)
	assert_eq(int((ps.get("yesterday", {}) as Dictionary).get("questions", 0)), 1)


func test_parent_summary_empty_state() -> void:
	var m := LearnerModel.new()
	var ps := m.parent_summary(DAY)
	var lines: Dictionary = ps.get("lines", {})
	assert_eq(str(lines.get("today", "")), "今天还没有练习。")
	assert_eq(str(lines.get("weakest", "")), "还没有足够的记录，先练一局看看。")
	assert_contains(str(lines.get("tomorrow", "")), "暂无待复习的字")


## (a) 只有 other 有错：weakest 用"零散的小错"，tomorrow 不再点名重点
func test_summary_lines_other_only_errors() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	var err := [{"step": "initial", "skills": ["category", "tone", "mark"],
			"skill": "other", "chosen": "k", "correct": "m"}]
	m.record_question(_mk_result("马", [["tone"], ["mark"]], err), DAY)
	m.record_question(_mk_result("四", [["tone"], ["mark"]], err), DAY)
	var ps := m.parent_summary(DAY)
	var lines: Dictionary = ps.get("lines", {})
	assert_contains(str(lines.get("weakest", "")), "最弱：零散的小错")
	assert_contains(str(lines.get("weakest", "")), "0%（2 次里错 2 次）")
	assert_contains(str(lines.get("weakest", "")), "→k")
	assert_false(str(lines.get("tomorrow", "")).contains("重点练"), "other 不作为重点")
	assert_contains(str(lines.get("tomorrow", "")), "继续保持，暂时没有明显的弱项。")


## (b) 平翘舌全对（作答不足只是 need 默认值）、声调真有错 → 重点只点名声调
func test_summary_lines_focus_requires_real_errors() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	m.record_question(_mk_result("马", [["retroflex"]], [
		{"step": "tone", "skills": ["tone"], "skill": "tone", "chosen": 2, "correct": 3},
	]), DAY)
	m.record_question(_mk_result("四", [["mark"]], [
		{"step": "tone", "skills": ["tone"], "skill": "tone", "chosen": 1, "correct": 3},
	]), DAY)
	var lines: Dictionary = (m.parent_summary(DAY).get("lines", {}) as Dictionary)
	var tomorrow := str(lines.get("tomorrow", ""))
	assert_contains(tomorrow, "重点练 声调")
	assert_false(tomorrow.contains("平翘舌"), "没有错的技能不作重点")


## (c) 两个技能都有错 → 按两天错误次数降序排列
func test_summary_lines_focus_sorted_by_errors() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	m.record_question(_mk_result("马", [["tone"], ["mark"]], [
		{"step": "final", "skills": ["mirror"], "skill": "mirror", "chosen": "an", "correct": "ang"},
		{"step": "final", "skills": ["mirror"], "skill": "mirror", "chosen": "en", "correct": "ang"},
		{"step": "whole", "skills": ["retroflex"], "skill": "retroflex", "chosen": "si", "correct": "shi"},
	]), DAY)
	var lines: Dictionary = (m.parent_summary(DAY).get("lines", {}) as Dictionary)
	var tomorrow := str(lines.get("tomorrow", ""))
	assert_contains(tomorrow, "重点练 形近混淆 和 平翘舌")
	assert_true(tomorrow.find("形近混淆") < tomorrow.find("平翘舌"), "错误多的技能在前")


func test_roundtrip_and_bad_data_tolerance() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	m.record_question(_mk_result("诗", [["tone"], ["mark"]], [
		{"step": "whole", "skills": ["retroflex"], "skill": "retroflex",
				"chosen": "si", "correct": "shi"},
	]), DAY)
	m.record_session_end(DAY, 60)
	var d := m.to_dict()
	var m2 := LearnerModel.new()
	m2.load_from_dict(d)
	assert_eq(m2.to_dict(), d, "存取往返一致")
	assert_eq(m2.item_state("诗"), m.item_state("诗"))
	assert_eq(m2.scaffold("retroflex"), m.scaffold("retroflex"))
	assert_eq(m2.total_questions(), m.total_questions())

	# 坏数据：类型不对、浮点数字、字符串数字
	var m3 := LearnerModel.new()
	m3.load_from_dict({
		"items": {"马": {"seen": "3", "mastery": 2.9, "tags": ["tone", 1.5, "ok"]}},
		"skills": {"tone": {"attempts": 2.7, "recent": [1, 0.0, "x"], "scaffold": 9}},
		"days": "oops",
		"streak_days": 2.9,
		"last_day": 5,
	})
	var st3 := m3.item_state("马")
	assert_eq(int(st3.get("seen", 0)), 3)
	assert_eq(int(st3.get("mastery", 0)), 2)
	var t3: Dictionary = m3.to_dict().get("skills", {}).get("tone", {})
	assert_eq(int(t3.get("attempts", 0)), 2)
	assert_eq(int(t3.get("scaffold", 0)), 2, "脚手架收敛到 0..2")
	assert_eq((t3.get("recent", []) as Array).size(), 3)
	assert_eq(int((t3.get("recent", []) as Array)[2]), 0)
	assert_eq((m3.to_dict().get("days", {}) as Dictionary).size(), 0, "非字典 days 被丢弃")
	assert_eq(int(m3.to_dict().get("streak_days", 0)), 2)
	assert_eq(str(m3.to_dict().get("last_day", "")), "5")


func test_reset_progress() -> void:
	var m := LearnerModel.new()
	m.set_today(DAY)
	m.record_question(_mk_result("诗", [["tone"]], []), DAY)
	m.record_session_end(DAY, 60)
	assert_eq(m.total_questions(), 1)
	m.reset_progress()
	assert_eq(m.total_questions(), 0)
	assert_eq((m.to_dict().get("items", {}) as Dictionary).size(), 0)
	assert_eq((m.to_dict().get("skills", {}) as Dictionary).size(), 0)
	assert_eq(int(m.to_dict().get("streak_days", -1)), 0)
