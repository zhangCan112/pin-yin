extends McpTestSuite

## ErrorClassifier 测试（TECH_SPEC_B §7.1）：§A-4.3 表格中每条规则至少 1 个正例，
## 断言返回值正是对应技能 id。

var bank: ItemBank = null
var clf: ErrorClassifier = null


func suite_name() -> String:
	return "error_classifier"


func suite_setup(_ctx: Dictionary) -> void:
	bank = ItemBank.new()
	clf = ErrorClassifier.new(bank.tables)


func test_membership_helpers() -> void:
	assert_true(clf.is_initial("zh"), "zh 是声母")
	assert_true(clf.is_initial("y"), "y 算声母")
	assert_false(clf.is_initial("an"), "an 不是声母")
	assert_true(clf.is_final("ü"), "ü 是韵母")
	assert_false(clf.is_final("sh"), "sh 不是韵母")
	assert_true(clf.is_whole("shi"), "shi 是整体认读")
	assert_false(clf.is_whole("ma"), "ma 不是整体认读")


func test_initial_rules() -> void:
	var ma := bank.get_item("马")
	# 有声母却选了"无声母" → category
	assert_eq(clf.classify("initial", ma, "m", ""), "category", "选无声母 → category")
	# 选了韵母 → category
	assert_eq(clf.classify("initial", ma, "m", "an"), "category", "选了韵母 → category")
	# 零声母字选了声母 → rule（用普通字测 mirror 等其余规则）
	assert_eq(clf.classify("initial", bank.get_item("耳"), "", "m"), "rule", "零声母选了声母 → rule")
	# 同属 initial_groups.mirror → mirror（m/n 同组）
	assert_eq(clf.classify("initial", ma, "m", "n"), "mirror", "m/n 同形近组 → mirror")
	# 同属 initial_groups.retroflex → retroflex（s/sh 同组）
	assert_eq(clf.classify("initial", bank.get_item("山"), "sh", "s"), "retroflex", "s/sh 同平翘组 → retroflex")
	# 无组命中 → other
	assert_eq(clf.classify("initial", ma, "m", "b"), "other", "无组命中 → other")


func test_medial_rule() -> void:
	# 介母一律 rule
	assert_eq(clf.classify("medial", bank.get_item("家"), "i", "u"), "rule", "介母错一律 rule")


func test_final_rules() -> void:
	var shan := bank.get_item("山")
	var nv := bank.get_item("女")
	# 选了声母 → category
	assert_eq(clf.classify("final", nv, "ü", "m"), "category", "选了声母 → category")
	# 同属 final_groups.rule → rule（ü/u）
	assert_eq(clf.classify("final", nv, "ü", "u"), "rule", "ü/u 同规则组 → rule")
	# 同属 final_groups.mirror → mirror（an/ang）
	assert_eq(clf.classify("final", shan, "an", "ang"), "mirror", "an/ang 同形近组 → mirror")
	# 无组命中 → other（an 与 ai 不同组）
	assert_eq(clf.classify("final", shan, "an", "ai"), "other", "无组命中 → other")


func test_whole_rules() -> void:
	var shi := bank.get_item("诗")
	var yin := bank.get_item("音")
	var yi := bank.get_item("衣")
	var yuan := bank.get_item("远")
	# 选了声母 → category
	assert_eq(clf.classify("whole", shi, "shi", "sh"), "category", "选了声母 → category")
	# 同属 whole_groups.retroflex → retroflex
	assert_eq(clf.classify("whole", shi, "shi", "si"), "retroflex", "shi/si 同平翘组 → retroflex")
	# 同属 whole_groups.mirror → mirror（yin/ying）
	assert_eq(clf.classify("whole", yin, "yin", "ying"), "mirror", "yin/ying 同形近组 → mirror")
	# y/w 开头不一致 → rule（yin vs in）
	assert_eq(clf.classify("whole", yin, "yin", "in"), "rule", "y/w 开头不一致 → rule")
	# yi vs i 同上（y 开头 vs 不带 y）
	assert_eq(clf.classify("whole", yi, "yi", "i"), "rule", "yi/i → rule")
	# y/w 一致但同属规则组 → rule（yuan/yan 都以 y 开头）
	assert_eq(clf.classify("whole", yuan, "yuan", "yan"), "rule", "同规则组 → rule")
	# 无组命中 → other（yi 与 ye 不同组且 y/w 一致）
	assert_eq(clf.classify("whole", yi, "yi", "ye"), "other", "无组命中 → other")


func test_tone_rule() -> void:
	# 声调一律 tone
	assert_eq(clf.classify("tone", bank.get_item("马"), 3, 2), "tone", "声调错一律 tone")
	assert_eq(clf.classify("tone", bank.get_item("诗"), 1, 4), "tone", "声调错一律 tone")


func test_mark_rules() -> void:
	var ma := bank.get_item("马")
	var jia := bank.get_item("家")
	# 点在声母字母上（非元音）→ category
	assert_eq(clf.classify("mark", ma, 1, 0), "category", "点在声母上 → category")
	# 点在元音字母上 → mark
	assert_eq(clf.classify("mark", ma, 1, 1), "mark", "点在元音上 → mark")
	# 点在介母 i 上（也是元音）→ mark
	assert_eq(clf.classify("mark", jia, 2, 1), "mark", "点在介母上 → mark")
