extends McpTestSuite

## QuestionFlow 测试（TECH_SPEC_B §7.1）：全对 clean、错 1 次 level 1、错 2 次 level 1/2、
## 无效输入 ignored 不计错不推进、snapshot/result 结构、
## 标调点声母 = category、点错元音 = mark、done 与 ready_to_fire 同步。

var bank: ItemBank = null
var hints: HintBuilder = null
var clf: ErrorClassifier = null
var factory: QuestionFactory = null
var rng: RandomNumberGenerator = null


func suite_name() -> String:
	return "question_flow"


func suite_setup(_ctx: Dictionary) -> void:
	bank = ItemBank.new()
	hints = HintBuilder.new(bank.tables)
	clf = ErrorClassifier.new(bank.tables)
	rng = RandomNumberGenerator.new()
	rng.seed = 20261210
	factory = QuestionFactory.new(bank, rng)


## 全对路径：clean、finished、result() 结构完整。
func test_clean_path() -> void:
	var flow := _make_flow("马", 101)
	var q: Dictionary = flow.question
	assert_eq(flow.current_step(), "initial", "初始步骤")
	assert_eq(flow.steps().size(), 4, "马 共 4 步")
	assert_false(flow.done, "未完成")
	assert_false(flow.ready_to_fire, "未就绪")
	for step in ["initial", "final", "tone"]:
		var r: Dictionary = flow.choose(q.correct[str(step)])
		assert_false(bool(r.get("ignored", true)), "应生效 " + str(step))
		assert_true(bool(r.get("ok", false)), "应答对 " + str(step))
		assert_true(bool(r.get("advanced", false)), "应推进 " + str(step))
		assert_eq(int(r.get("level", -1)), 0, "答对 level=0 " + str(step))
		assert_eq(str(r.get("skill", "x")), "", "答对无技能 " + str(step))
		assert_eq(r.get("hint", {}), {}, "答对无提示 " + str(step))
	var rm: Dictionary = flow.place_mark(int(q.correct["mark"]))
	assert_true(bool(rm.get("ok", false)), "标调答对")
	assert_true(bool(rm.get("finished", false)), "本题完成")
	assert_true(flow.done and flow.ready_to_fire, "done 与 ready_to_fire 同步")
	assert_eq(flow.current_step(), "", "完成后步骤为空")
	var res: Dictionary = flow.result()
	assert_true(not res.is_empty(), "result 非空")
	for key in ["char", "item", "listen", "revealed", "clean", "errors", "steps", "skills_ok", "error_log"]:
		assert_has_key(res, str(key), "result 含 " + str(key))
	assert_eq(str(res.get("char", "")), "马", "result.char")
	assert_true(bool(res.get("clean", false)), "clean 为真")
	assert_eq(int(res.get("errors", -1)), 0, "零错误")
	assert_eq(flow.total_errors, 0, "total_errors=0")
	var rows: Array = res.get("steps", [])
	assert_eq(rows.size(), 4, "4 行步骤记录")
	var all_ok := true
	for row in rows:
		assert_has_key(row, "skills", "步骤记录含 skills")
		if not bool(row.get("ok", false)):
			all_ok = false
	assert_true(all_ok, "每步一次答对")
	var log: Array = res.get("error_log", [])
	assert_eq(log.size(), 0, "无错误记录")
	var ok_skills: Array = res.get("skills_ok", [])
	for sk in ["tone", "mark"]:
		assert_contains(ok_skills, str(sk), "skills_ok 含 " + str(sk))
	# skills_ok 应等于各 ok 步骤 trap_skills 的并集（trap_skills 按本题实际选项计算）
	var union := {}
	for row in rows:
		if bool(row.get("ok", false)):
			for sk in (row.get("skills", []) as Array):
				union[str(sk)] = true
	var matches := ok_skills.size() == union.size()
	if matches:
		for sk in ok_skills:
			if not union.has(str(sk)):
				matches = false
	assert_true(matches, "skills_ok 与步骤技能并集一致")


## 错 1 次再对：level 1、skill 正确、hint 非空。
func test_one_error_then_correct() -> void:
	var flow := _make_flow("马", 201)
	var w0: Variant = _wrong_of(flow, "initial", 0)
	var r: Dictionary = flow.choose(w0)
	assert_false(bool(r.get("ignored", true)), "错误输入应生效")
	assert_false(bool(r.get("ok", true)), "应判错")
	assert_eq(int(r.get("level", 0)), 1, "第一次错 level=1")
	var expect_skill := clf.classify("initial", flow.question.item, flow.question.correct["initial"], w0)
	assert_eq(str(r.get("skill", "")), expect_skill, "skill 与分类器一致")
	var hint: Dictionary = r.get("hint", {})
	assert_true(not hint.is_empty(), "有提示")
	assert_true(str(hint.get("text", "")) != "" and str(hint.get("key", "")) != "", "提示完整")
	assert_eq(flow.total_errors, 1, "计错 1")
	assert_eq(flow.current_step(), "initial", "不推进")
	assert_eq(int(flow.snapshot().get("step_index", -1)), 0, "仍在第 0 步")
	var r2: Dictionary = flow.choose(flow.question.correct["initial"])
	assert_true(bool(r2.get("advanced", false)), "再点对推进")
	assert_eq(flow.current_step(), "final", "进入韵母步")
	assert_eq(flow.result(), {}, "未完成 result 为空")
	# 完成整题，检查记录结构
	flow.choose(flow.question.correct["final"])
	flow.choose(flow.question.correct["tone"])
	flow.place_mark(int(flow.question.correct["mark"]))
	var res: Dictionary = flow.result()
	assert_false(bool(res.get("clean", true)), "不 clean")
	assert_eq(int(res.get("errors", 0)), 1, "共 1 错")
	var rows: Array = res.get("steps", [])
	var row0: Dictionary = rows[0]
	assert_false(bool(row0.get("ok", true)), "第 0 步不 ok")
	assert_eq(int(row0.get("errors", 0)), 1, "第 0 步 1 错")
	assert_eq(_show(row0.get("first_wrong", null)), _show(w0), "first_wrong")
	var log: Array = res.get("error_log", [])
	assert_eq(log.size(), 1, "error_log 1 条")
	var e0: Dictionary = log[0]
	assert_eq(str(e0.get("step", "")), "initial", "错误步骤")
	assert_eq(str(e0.get("skill", "")), expect_skill, "错误技能")


## 连错 2 次：level 1、2，第二次提示报答案。
func test_two_errors_levels() -> void:
	var flow := _make_flow("马", 202)
	var w0: Variant = _wrong_of(flow, "initial", 0)
	var w1: Variant = _wrong_of(flow, "initial", 1)
	var r1: Dictionary = flow.choose(w0)
	assert_eq(int(r1.get("level", 0)), 1, "第一次 level=1")
	var r2: Dictionary = flow.choose(w1)
	assert_eq(int(r2.get("level", 0)), 2, "第二次 level=2")
	var hint2: Dictionary = r2.get("hint", {})
	assert_contains(str(hint2.get("text", "")), str(flow.question.correct["initial"]), "level2 报出答案")
	assert_eq(flow.total_errors, 2, "计错 2")


## 无效输入 ignored：已点错过的选项（当前步骤）、mark 步的 choose、done 之后再提交。
func test_ignored_inputs() -> void:
	var flow := _make_flow("马", 301)
	var q: Dictionary = flow.question
	var r1: Dictionary = flow.choose(q.correct["initial"])
	assert_false(bool(r1.get("ignored", true)), "首次应生效")
	# 已点错过的选项再提交 → ignored（当前步骤内）
	var w0: Variant = _wrong_of(flow, "final", 0)
	var r3: Dictionary = flow.choose(w0)
	assert_eq(int(r3.get("level", 0)), 1, "final 首错生效")
	var r4: Dictionary = flow.choose(w0)
	assert_true(bool(r4.get("ignored", false)), "已点错选项再提交应忽略")
	assert_eq(flow.total_errors, 1, "重复点错不计错")
	flow.choose(q.correct["final"])
	# mark 步骤不能用 choose → ignored
	flow.choose(q.correct["tone"])
	var r6: Dictionary = flow.choose(0)
	assert_true(bool(r6.get("ignored", false)), "mark 步骤 choose 应忽略")
	var rc: Dictionary = flow.place_mark(int(q.correct["mark"]))
	assert_true(bool(rc.get("finished", false)), "完成")
	# done 之后再提交 → ignored
	var r7: Dictionary = flow.place_mark(0)
	assert_true(bool(r7.get("ignored", false)), "done 后 place_mark 应忽略")
	var r8: Dictionary = flow.choose(q.correct["tone"])
	assert_true(bool(r8.get("ignored", false)), "done 后 choose 应忽略")
	assert_eq(flow.total_errors, 1, "全部 ignored 不计错")


## 跨步骤同值不算已答：家（介母 i）在韵母步提交干扰项 i 是真实错误。
func test_cross_step_same_value_is_real_error() -> void:
	var flow := _make_flow("家", 601)
	var q: Dictionary = flow.question
	flow.choose(q.correct["initial"])
	flow.choose(q.correct["medial"])
	# 保证韵母选项里有干扰项 i（与介母同值；不在就替换一个非正确项）
	var opts: Array = q.options["final"]
	if not opts.has("i"):
		for k in range(opts.size()):
			if not _same(opts[k], q.correct["final"]):
				opts[k] = "i"
				break
	var r: Dictionary = flow.choose("i")
	assert_false(bool(r.get("ignored", true)), "韵母步提交 i 应生效")
	assert_false(bool(r.get("ok", true)), "i 对韵母 a 是错误")
	assert_eq(int(r.get("level", 0)), 1, "level 1")
	assert_eq(str(r.get("skill", "")), "other", "i 与 a 非同组 → other")
	assert_eq(flow.total_errors, 1, "计错 1")
	assert_eq(flow.current_step(), "final", "不推进")
	assert_eq(int(flow.step_errors), 1, "本步骤计错 1")


## 标调点到占位符/越界下标：ignored，不计错、不推进。
func test_place_mark_out_of_range_ignored() -> void:
	var flow := _make_flow("马", 602)
	var q: Dictionary = flow.question
	flow.choose(q.correct["initial"])
	flow.choose(q.correct["final"])
	flow.choose(q.correct["tone"])
	assert_eq(str(str(q.item.get("base", ""))), "ma", "马 的书面音节")
	var r1: Dictionary = flow.place_mark(-1)
	assert_true(bool(r1.get("ignored", false)), "负下标应忽略")
	var r2: Dictionary = flow.place_mark(int(q.correct["mark"]) + 1)
	assert_true(bool(r2.get("ignored", false)), "越界下标应忽略")
	var r3: Dictionary = flow.place_mark(99)
	assert_true(bool(r3.get("ignored", false)), "远越界下标应忽略")
	assert_eq(flow.total_errors, 0, "越界不计错")
	assert_eq(flow.current_step(), "mark", "仍在标调步")
	var rc: Dictionary = flow.place_mark(int(q.correct["mark"]))
	assert_true(bool(rc.get("ok", false)) and bool(rc.get("finished", false)), "点对完成")


## snapshot：picked/wrong/tone/placed 正确。
func test_snapshot_progress() -> void:
	var flow := _make_flow("马", 401)
	var q: Dictionary = flow.question
	var s0: Dictionary = flow.snapshot()
	assert_eq(str(s0.get("step", "")), "initial", "初始 step")
	assert_eq(int(s0.get("total_steps", 0)), 4, "total_steps")
	assert_eq(int(s0.get("tone", -1)), 0, "tone 未选为 0")
	assert_false(bool(s0.get("placed", true)), "未放调号")
	assert_false(bool(s0.get("done", true)), "未完成")
	var w0: Variant = _wrong_of(flow, "initial", 0)
	flow.choose(w0)
	flow.choose(q.correct["initial"])
	var s1: Dictionary = flow.snapshot()
	assert_eq(str(s1.get("step", "")), "final", "进入 final")
	assert_eq(int(s1.get("step_index", -1)), 1, "step_index=1")
	var picked: Dictionary = s1.get("picked", {})
	assert_eq(str(picked.get("initial", "x")), str(q.correct["initial"]), "picked.initial")
	var wrong: Dictionary = s1.get("wrong", {})
	var wrong_list: Array = wrong.get("initial", [])
	assert_eq(wrong_list.size(), 1, "wrong.initial 1 项")
	assert_eq(_show(wrong_list[0]), _show(w0), "wrong.initial 值")
	assert_eq(int(s1.get("tone", -1)), 0, "tone 仍未选")
	flow.choose(q.correct["final"])
	flow.choose(q.correct["tone"])
	var s2: Dictionary = flow.snapshot()
	assert_eq(int(s2.get("tone", 0)), int(q.correct["tone"]), "tone 已选")
	assert_eq(str(s2.get("step", "")), "mark", "到 mark 步")
	assert_false(bool(s2.get("placed", true)), "未放")
	flow.place_mark(int(q.correct["mark"]))
	var s3: Dictionary = flow.snapshot()
	assert_true(bool(s3.get("placed", false)), "已放")
	assert_true(bool(s3.get("done", false)), "done")
	assert_true(bool(s3.get("ready_to_fire", false)), "ready_to_fire")
	assert_eq(str(s3.get("step", "x")), "", "步骤为空")


## 标调：点在声母上 → category；点错元音 → mark；点对后 done 同步。
func test_mark_error_skills() -> void:
	# 马：mark_index=1（a），下标 0 是声母 m
	var flow := _make_flow("马", 501)
	var q: Dictionary = flow.question
	flow.choose(q.correct["initial"])
	flow.choose(q.correct["final"])
	flow.choose(q.correct["tone"])
	var rm: Dictionary = flow.place_mark(0)
	assert_false(bool(rm.get("ok", true)), "点声母应判错")
	assert_eq(str(rm.get("skill", "")), "category", "点声母 → category")
	assert_eq(int(rm.get("level", 0)), 1, "level 1")
	var again: Dictionary = flow.place_mark(0)
	assert_true(bool(again.get("ignored", false)), "重复点错位应忽略")
	var rc: Dictionary = flow.place_mark(int(q.correct["mark"]))
	assert_true(bool(rc.get("ok", false)) and bool(rc.get("finished", false)), "点对完成")
	# 家：mark_index=2（a），下标 1 是介母 i（元音）
	var flow2 := _make_flow("家", 502)
	var q2: Dictionary = flow2.question
	flow2.choose(q2.correct["initial"])
	flow2.choose(q2.correct["medial"])
	flow2.choose(q2.correct["final"])
	flow2.choose(q2.correct["tone"])
	var rm2: Dictionary = flow2.place_mark(1)
	assert_false(bool(rm2.get("ok", true)), "点错元音应判错")
	assert_eq(str(rm2.get("skill", "")), "mark", "点错元音 → mark")
	flow2.place_mark(int(q2.correct["mark"]))
	assert_true(flow2.done and flow2.ready_to_fire, "点对后 done 与 ready_to_fire 同步")


## 听音题与"看字"标记进入 result。
func test_listen_and_reveal_flags() -> void:
	var item := bank.get_item("马")
	rng.seed = 777
	var q := factory.build(item, {}, true)
	assert_eq(bool(q.get("listen", false)), true, "listen 传入")
	var flow := QuestionFlow.new(hints, clf)
	flow.start(q)
	flow.choose(q.correct["initial"])
	flow.choose(q.correct["final"])
	flow.choose(q.correct["tone"])
	flow.revealed = true
	flow.place_mark(int(q.correct["mark"]))
	var res: Dictionary = flow.result()
	assert_true(bool(res.get("listen", false)), "result.listen")
	assert_true(bool(res.get("revealed", false)), "result.revealed")


# ----- 私有辅助 -----

## 建一个已 start 的流程。
func _make_flow(char_name: String, seed_val: int) -> QuestionFlow:
	var item := bank.get_item(char_name)
	rng.seed = seed_val
	var q := factory.build(item, {})
	var flow := QuestionFlow.new(hints, clf)
	flow.start(q)
	return flow


## 该步骤第 index 个可能的错误值。
func _wrong_of(flow: QuestionFlow, step: String, index: int = 0) -> Variant:
	var poss := factory.possible_wrong_values(step, flow.question.item)
	var cv: Variant = flow.question.correct[step]
	var wrongs: Array = []
	for v in poss:
		if not _same(v, cv):
			wrongs.append(v)
	return wrongs[clampi(index, 0, wrongs.size() - 1)]


## 数值按 int 比较，其余按字符串比较。
func _same(a: Variant, b: Variant) -> bool:
	var a_num: bool = a is int or a is float
	var b_num: bool = b is int or b is float
	if a_num and b_num:
		return int(a) == int(b)
	return str(a) == str(b)


func _show(v: Variant) -> String:
	return str(v)
