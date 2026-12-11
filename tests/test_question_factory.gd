extends McpTestSuite

## QuestionFactory 测试（TECH_SPEC_B §7.1）：每个字 ≥30 个种子 build，
## 断言步骤顺序、选项数、恰一个正确项、无重复、correct 正确、
## trap_skills 与分类器一致、possible_wrong_values 是实际错误选项的超集；
## 另抽查零声母/三拼/整体认读与类别陷阱频率。

var bank: ItemBank = null
var clf: ErrorClassifier = null
var factory: QuestionFactory = null
var rng: RandomNumberGenerator = null


func suite_name() -> String:
	return "question_factory"


func suite_setup(_ctx: Dictionary) -> void:
	bank = ItemBank.new()
	clf = ErrorClassifier.new(bank.tables)
	rng = RandomNumberGenerator.new()
	rng.seed = 20261210
	factory = QuestionFactory.new(bank, rng)


## 全字 × 30 种子：结构不变量 + 超集关系。
func test_build_invariants_all_items() -> void:
	for i in range(bank.items.size()):
		var item: Dictionary = bank.items[i]
		for s in range(30):
			rng.seed = 100000 + i * 97 + s * 13
			var q := factory.build(item, {"category": 0.4})
			_check(q, item, "seed=%d" % rng.seed)


## 零声母字（耳）：initial 选项恰有一个"无声母"。
func test_zero_initial_options() -> void:
	var ear := bank.get_item("耳")
	assert_has_key(ear, "char", "耳 应在题库中")
	for s in range(30):
		rng.seed = 500000 + s
		var q := factory.build(ear, {})
		var opts: Array = q.options.get("initial", [])
		var empty_count := 0
		for v in opts:
			if _same(v, ""):
				empty_count += 1
		assert_eq(empty_count, 1, "耳 第 %d 次应恰有一个无声母选项" % s)
		assert_eq(str(q.correct.get("initial", "x")), "", "耳 correct.initial 应为空")


## 普通字（马）：initial 选项里没有"无声母"。
func test_normal_initial_no_empty_option() -> void:
	var ma := bank.get_item("马")
	for s in range(30):
		rng.seed = 510000 + s
		var q := factory.build(ma, {})
		var opts: Array = q.options.get("initial", [])
		assert_false(opts.has(""), "马 不应出现无声母选项")


## 三拼字（家）：有 medial 步骤且选项是 i/u/ü。
func test_medial_question() -> void:
	var jia := bank.get_item("家")
	assert_eq(str(jia.get("medial", "")), "i", "家 应有介母 i")
	for s in range(30):
		rng.seed = 520000 + s
		var q := factory.build(jia, {})
		var steps: Array = q.get("steps", [])
		assert_contains(steps, "medial", "家 应有介母步骤")
		var opts: Array = q.options.get("medial", [])
		assert_eq(opts.size(), 3, "介母 3 个选项")
		for v in ["i", "u", "ü"]:
			assert_contains(opts, str(v), "介母选项应含 %s" % str(v))


## 整体认读字（诗）：步骤为 [whole, tone, mark]，选项含 shi。
func test_whole_question() -> void:
	var shi := bank.get_item("诗")
	assert_eq(str(shi.get("type", "")), "whole", "诗 是整体认读")
	for s in range(30):
		rng.seed = 530000 + s
		var q := factory.build(shi, {})
		var steps: Array = q.get("steps", [])
		assert_eq(steps.size(), 3, "整体认读 3 步")
		assert_eq(str(steps[0]), "whole", "第一步 whole")
		assert_eq(str(steps[1]), "tone", "第二步 tone")
		assert_eq(str(steps[2]), "mark", "第三步 mark")
		assert_contains(q.options.get("whole", []) as Array, "shi", "整体选项应含 shi")


## 类别陷阱频率：need(category)=1.0 时韵母陷阱明显多于 0.0。
func test_category_trap_frequency() -> void:
	var ma := bank.get_item("马")
	var finals: Array = bank.tables.get("finals", [])
	var high := 0
	var low := 0
	for i in range(200):
		rng.seed = 600000 + i
		var qh := factory.build(ma, {"category": 1.0})
		if _has_final_in_initial(qh, finals):
			high += 1
		rng.seed = 610000 + i
		var ql := factory.build(ma, {"category": 0.0})
		if _has_final_in_initial(ql, finals):
			low += 1
	assert_gt(high, low * 2, "强 need 时韵母陷阱应明显更多（high=%d low=%d）" % [high, low])


# ----- 私有辅助 -----

## 结构断言：步骤、correct、选项、trap_skills、超集。
func _check(q: Dictionary, item: Dictionary, ctx: String) -> void:
	var cname := str(item.get("char", ""))
	var full := "%s %s" % [cname, ctx]
	var type := str(item.get("type", "normal"))
	# 步骤顺序
	var expected := _expected_steps(item)
	var got_steps: Array = q.get("steps", [])
	assert_eq(got_steps.size(), expected.size(), "步骤数 " + full)
	for idx in range(mini(got_steps.size(), expected.size())):
		assert_eq(str(got_steps[idx]), str(expected[idx]), "步骤顺序 " + full)
	# correct
	var correct: Dictionary = q.get("correct", {})
	assert_has_key(correct, "mark", "correct 含 mark " + full)
	assert_eq(int(correct.get("mark", -1)), int(item.get("mark_index", -1)), "correct.mark " + full)
	assert_eq(int(correct.get("tone", -1)), int(item.get("tone", 0)), "correct.tone " + full)
	if type == "whole":
		assert_eq(str(correct.get("whole", "x")), str(item.get("whole", "")), "correct.whole " + full)
	else:
		var want_initial := "" if type == "zero" else str(item.get("initial", ""))
		assert_eq(str(correct.get("initial", "x")), want_initial, "correct.initial " + full)
		assert_eq(str(correct.get("final", "x")), str(item.get("final", "")), "correct.final " + full)
	if str(item.get("medial", "")) != "":
		assert_eq(str(correct.get("medial", "x")), str(item.get("medial", "")), "correct.medial " + full)
	# 选项
	var options: Dictionary = q.get("options", [])
	for step in got_steps:
		var st := str(step)
		if st == "mark":
			assert_false(options.has("mark"), "mark 无选项 " + full)
			continue
		assert_has_key(options, st, "选项缺失 " + full + " step=" + st)
		var opts: Array = options.get(st, [])
		var cv: Variant = correct.get(st)
		var want_size := 3 if st == "medial" else 4
		assert_eq(opts.size(), want_size, "选项数 " + full + " step=" + st)
		var seen := {}
		for v in opts:
			seen[_show(v)] = true
		assert_eq(seen.size(), opts.size(), "选项无重复 " + full + " step=" + st)
		var hits := 0
		for v in opts:
			if _same(v, cv):
				hits += 1
		assert_eq(hits, 1, "恰含一个正确项 " + full + " step=" + st)
		if st == "tone":
			assert_eq(opts, [1, 2, 3, 4], "声调选项固定 " + full)
		if st == "initial" and type != "zero":
			assert_false(opts.has(""), "普通字无无声母选项 " + full)
	# trap_skills（按本题实际出现的错误选项）
	var traps: Dictionary = q.get("trap_skills", {})
	for step in got_steps:
		var st2 := str(step)
		assert_has_key(traps, st2, "trap_skills 缺失 " + full + " step=" + st2)
		var got: Array = traps.get(st2, [])
		var want := _expected_traps(item, correct.get(st2), st2, options.get(st2, []) as Array)
		assert_eq(_sorted_str(got), _sorted_str(want), "trap_skills 一致 " + full + " step=" + st2)
	if traps.has("tone"):
		var tg: Array = traps.get("tone", [])
		assert_eq(tg.size(), 1, "tone 步骤恒为单一技能 " + full)
		assert_contains(tg, "tone", "tone 步骤恒为 tone " + full)
	if traps.has("mark"):
		var tm: Array = traps.get("mark", [])
		assert_eq(tm.size(), 1, "mark 步骤恒为单一技能 " + full)
		assert_contains(tm, "mark", "mark 步骤恒为 mark " + full)
	# possible_wrong_values 是实际错误选项的超集
	for step in got_steps:
		var st3 := str(step)
		var poss := factory.possible_wrong_values(st3, item)
		var cv3: Variant = correct.get(st3)
		var opts3: Array = options.get(st3, [])
		for v in opts3:
			if _same(v, cv3):
				continue
			assert_true(poss.has(v), "超集应含错误选项 %s %s %s" % [full, st3, _show(v)])


func _expected_steps(item: Dictionary) -> Array:
	var type := str(item.get("type", "normal"))
	if type == "whole":
		return ["whole", "tone", "mark"]
	if str(item.get("medial", "")) != "":
		return ["initial", "medial", "final", "tone", "mark"]
	return ["initial", "final", "tone", "mark"]


## 用分类器独立重算 trap_skills（按本题实际错误选项；tone/mark 按契约固定）。
func _expected_traps(item: Dictionary, cv: Variant, step: String, opts: Array) -> Array:
	if step == "tone":
		return ["tone"]
	if step == "mark":
		return ["mark"]
	var skills: Array = []
	for v in opts:
		if _same(v, cv):
			continue
		var sk := clf.classify(step, item, cv, v)
		if sk != "other" and not skills.has(sk):
			skills.append(sk)
	return skills


## üe 的陷阱 1 应为形近组 ie 而非 u；单韵母 ü 仍是规则陷阱 u。
func test_final_trap_for_ue_and_u() -> void:
	var target: Dictionary = {}
	for it in bank.items:
		if str(it.get("final", "")) == "üe" and str(it.get("type", "normal")) == "normal":
			target = it
			break
	assert_true(not target.is_empty(), "题库应有普通 üe 韵母字")
	if not target.is_empty():
		for s in range(10):
			rng.seed = 700000 + s
			var q := factory.build(target, {"category": 0.0})
			assert_contains(q.options.get("final", []) as Array, "ie", "üe 陷阱应为形近 ie（%s）" % str(target.get("char", "")))
	var lv := bank.get_item("绿")
	assert_eq(str(lv.get("final", "")), "ü", "绿 的韵母是 ü")
	for s in range(10):
		rng.seed = 710000 + s
		var q2 := factory.build(lv, {"category": 0.0})
		assert_contains(q2.options.get("final", []) as Array, "u", "ü 陷阱应为规则 u")


func _has_final_in_initial(q: Dictionary, finals: Array) -> bool:
	for v in (q.options.get("initial", []) as Array):
		if finals.has(v):
			return true
	return false


func _sorted_str(arr: Array) -> String:
	var parts: Array = []
	for v in arr:
		parts.append(str(v))
	parts.sort()
	return ",".join(parts)


## 数值按 int 比较，其余按字符串比较。
func _same(a: Variant, b: Variant) -> bool:
	var a_num: bool = a is int or a is float
	var b_num: bool = b is int or b is float
	if a_num and b_num:
		return int(a) == int(b)
	return str(a) == str(b)


func _show(v: Variant) -> String:
	return str(v)
