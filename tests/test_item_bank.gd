extends McpTestSuite

## ItemBank 测试（TECH_SPEC_B §7.1）：题库规模与合法性、指定 10 字的派生字段、
## tags 推导各规则、validate_all 对坏条目报错。

var bank: ItemBank = null

# 指定 10 字的期望值：[字, base, mark_index, pinyin]
const EXPECTED := [
	["马", "ma", 1, "mǎ"],
	["家", "jia", 2, "jiā"],
	["去", "qu", 1, "qù"],
	["全", "quan", 2, "quán"],
	["诗", "shi", 2, "shī"],
	["月", "yue", 2, "yuè"],
	["耳", "er", 0, "ěr"],
	["水", "shui", 3, "shuǐ"],
	["牛", "niu", 2, "niú"],
	["绿", "lü", 1, "lǜ"],
]


func suite_name() -> String:
	return "item_bank"


func suite_setup(_ctx: Dictionary) -> void:
	bank = ItemBank.new()


func test_size_and_validate() -> void:
	assert_eq(bank.size(), 235, "题库应恰好 235 项")
	var report := bank.validate_all()
	var errors: Array = report.get("errors", [])
	for i in range(mini(errors.size(), 10)):
		print("  validate 错误: %s" % str(errors[i]))
	assert_true(bool(report.get("ok", false)), "validate_all 应通过（共 %d 条错误）" % errors.size())


func test_sorted_and_lookup() -> void:
	var sorted_ok := true
	for i in range(bank.items.size() - 1):
		if str(bank.items[i].get("char", "")) >= str(bank.items[i + 1].get("char", "")):
			sorted_ok = false
			break
	assert_true(sorted_ok, "items 应按 char 升序")
	var ma := bank.get_item("马")
	assert_has_key(ma, "char", "马 应在题库中")
	assert_eq(bank.get_item("不"), {}, "查不到的字符应返回 {}")


func test_ten_chars() -> void:
	for row in EXPECTED:
		var item := bank.get_item(str(row[0]))
		assert_has_key(item, "char", "%s 应在题库中" % str(row[0]))
		assert_eq(item.get("base", ""), str(row[1]), "%s: base" % str(row[0]))
		assert_eq(item.get("mark_index", -1), int(row[2]), "%s: mark_index" % str(row[0]))
		assert_eq(item.get("pinyin", ""), str(row[3]), "%s: pinyin" % str(row[0]))
	# 派生字段一致性：audio_key 与 vowel_count 抽查
	assert_eq(ItemBank.audio_key(bank.get_item("马")), "ma3", "马 audio_key")
	assert_eq(ItemBank.audio_key(bank.get_item("月")), "yue4", "月 audio_key")
	assert_eq(int(bank.get_item("水").get("vowel_count", 0)), 2, "水 vowel_count=2")
	assert_eq(int(bank.get_item("马").get("vowel_count", 0)), 1, "马 vowel_count=1")


func test_tags_rules() -> void:
	# 恒有 tone、category
	var ma_tags: Array = bank.get_item("马").get("tags", [])
	assert_contains(ma_tags, "tone", "马 应含 tone")
	assert_contains(ma_tags, "category", "马 应含 category")
	# 形近声母组 → mirror
	assert_contains(bank.get_item("爸").get("tags", []), "mirror", "爸(b) 应含 mirror")
	# 平翘舌声母组 → retroflex
	assert_contains(bank.get_item("水").get("tags", []), "retroflex", "水(sh) 应含 retroflex")
	# 形近韵母组 → mirror
	assert_contains(bank.get_item("半").get("tags", []), "mirror", "半(an) 应含 mirror")
	# 韵母含 ü → rule
	assert_contains(bank.get_item("绿").get("tags", []), "rule", "绿(ü) 应含 rule")
	# 有介母（三拼）→ rule
	assert_contains(bank.get_item("花").get("tags", []), "rule", "花(三拼) 应含 rule")
	# 整体认读 → rule
	assert_contains(bank.get_item("诗").get("tags", []), "rule", "诗(whole) 应含 rule")
	# 零声母 → rule
	assert_contains(bank.get_item("耳").get("tags", []), "rule", "耳(zero) 应含 rule")
	# 整体认读平翘组 → retroflex
	assert_contains(bank.get_item("诗").get("tags", []), "retroflex", "诗(shi) 应含 retroflex")
	# 元音数 ≥ 2 → mark
	assert_contains(bank.get_item("水").get("tags", []), "mark", "水(shui) 应含 mark")
	assert_contains(bank.get_item("花").get("tags", []), "mark", "花(hua) 应含 mark")
	# 单元音不打 mark
	assert_false(ma_tags.has("mark"), "马(1 个元音) 不应含 mark")
	# tags 内不重复
	var uniq_ok := true
	for it in bank.items:
		var tags: Array = it.get("tags", [])
		var seen := {}
		for t in tags:
			seen[t] = true
		if seen.size() != tags.size():
			uniq_ok = false
			print("  tags 重复: %s %s" % [str(it.get("char", "")), str(tags)])
			break
	assert_true(uniq_ok, "所有 tags 应无重复")


func test_find_by_tag() -> void:
	assert_eq(bank.find_by_tag("tone").size(), 235, "tone 标签每项都有")
	assert_gt(bank.find_by_tag("mark").size(), 0, "mark 标签应有字")
	assert_eq(bank.find_by_tag("nope").size(), 0, "未知技能返回空")
	var has_shi := false
	for it in bank.find_by_tag("retroflex"):
		if str(it.get("char", "")) == "诗":
			has_shi = true
			break
	assert_true(has_shi, "诗 应能按 retroflex 检索到")


func test_static_helpers() -> void:
	assert_eq(ItemBank.compute_base({"type": "normal", "initial": "j", "medial": "", "final": "ü"}, bank.tables), "ju", "j/q/x + ü 应去点")
	assert_eq(ItemBank.compute_base({"type": "normal", "initial": "n", "medial": "", "final": "ü"}, bank.tables), "nü", "n/l + ü 保留 ü")
	assert_eq(ItemBank.compute_base({"type": "whole", "whole": "shi"}, bank.tables), "shi", "whole 直接取 whole")
	assert_eq(ItemBank.compute_base({"type": "zero", "final": "er"}, bank.tables), "er", "zero 直接取 final")
	assert_eq(ItemBank.compute_mark_index(bank.get_item("花"), bank.tables), 2, "花 标在 a（下标 2）")
	assert_eq(ItemBank.compute_mark_index(bank.get_item("水"), bank.tables), 3, "水 i、u 并列标后（下标 3）")
	assert_eq(ItemBank.make_pinyin("ma", 1, 3), "mǎ", "三声 ǎ")
	assert_eq(ItemBank.make_pinyin("shi", 2, 1), "shī", "一声 ī")
	assert_eq(ItemBank.make_pinyin("nü", 1, 3), "nǚ", "ü 三声 ǚ")
	assert_eq(ItemBank.make_pinyin("ma", 0, 2), "ma", "非元音处不标调")
	assert_eq(ItemBank.audio_key({"base": "shi", "tone": 1}), "shi1", "audio_key = base+tone")
	assert_eq(ItemBank.audio_key({"base": "yu", "tone": 3}), "yu3", "audio_key = base+tone")
	var names := ItemBank.step_names()
	assert_eq(names.size(), 6, "六个步骤")
	assert_eq(str(names.get("initial", "")), "声母", "步骤中文名")
	assert_eq(str(names.get("mark", "")), "标调", "步骤中文名")


func test_validate_reports_bad_items() -> void:
	var bad_bank := ItemBank.new()
	var plain: Dictionary = bad_bank.get_item("马").duplicate()
	# 坏条目 1：char 重复
	var dup: Dictionary = bad_bank.get_item("七").duplicate()
	dup["char"] = "马"
	bad_bank.items.append(dup)
	# 坏条目 2：tone 越界
	var bad_tone: Dictionary = plain.duplicate()
	bad_tone["char"] = "甲"
	bad_tone["tone"] = 5
	bad_bank.items.append(bad_tone)
	# 坏条目 3：mark_index 指向声母字母
	var bad_mark: Dictionary = plain.duplicate()
	bad_mark["char"] = "乙"
	bad_mark["mark_index"] = 0
	bad_bank.items.append(bad_mark)
	# 坏条目 4：介母+韵母组合非法（i 不能接 ong）
	var bad_combo: Dictionary = plain.duplicate()
	bad_combo["char"] = "丙"
	bad_combo["medial"] = "i"
	bad_combo["final"] = "ong"
	bad_bank.items.append(bad_combo)
	# 坏条目 5：pinyin 与 base 不符
	var bad_pinyin: Dictionary = plain.duplicate()
	bad_pinyin["char"] = "丁"
	bad_pinyin["pinyin"] = "mx"
	bad_bank.items.append(bad_pinyin)
	var report := bad_bank.validate_all()
	assert_false(bool(report.get("ok", true)), "坏条目应使 validate_all 失败")
	var errors: Array = report.get("errors", [])
	assert_gt(errors.size(), 4, "至少报出 5 条错误")
	var joined := " | ".join(PackedStringArray(errors))
	assert_contains(joined, "重复", "应报 char 重复")
	assert_contains(joined, "甲", "tone 错误信息应带汉字")
	assert_contains(joined, "乙", "mark_index 错误信息应带汉字")
	assert_contains(joined, "丙", "组合非法错误信息应带汉字")
	assert_contains(joined, "丁", "pinyin 错误信息应带汉字")
