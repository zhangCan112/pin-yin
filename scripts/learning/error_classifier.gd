class_name ErrorClassifier
extends RefCounted

## 错因分类：把一次错误归到 7 个技能 id 之一（TECH_SPEC_A §4.3）。
## 判定顺序按表格从上到下，命中即返回。纯逻辑，只依赖 pinyin_tables。

const VOWELS := "aoeiuü"

var _initials: Array = []
var _finals: Array = []
var _wholes: Array = []
var _initial_mirror: Array = []
var _initial_retroflex: Array = []
var _final_rule: Array = []
var _final_mirror: Array = []
var _whole_retroflex: Array = []
var _whole_mirror: Array = []
var _whole_rule: Array = []


func _init(tables: Dictionary) -> void:
	_initials = tables.get("initials", [])
	_finals = tables.get("finals", [])
	_wholes = tables.get("whole_syllables", [])
	var ig: Dictionary = tables.get("initial_groups", {})
	_initial_mirror = ig.get("mirror", [])
	_initial_retroflex = ig.get("retroflex", [])
	var fg: Dictionary = tables.get("final_groups", {})
	_final_rule = fg.get("rule", [])
	_final_mirror = fg.get("mirror", [])
	var wg: Dictionary = tables.get("whole_groups", {})
	_whole_retroflex = wg.get("retroflex", [])
	_whole_mirror = wg.get("mirror", [])
	_whole_rule = wg.get("rule", [])


func is_initial(v: String) -> bool:
	return _initials.has(v)


func is_final(v: String) -> bool:
	return _finals.has(v)


func is_whole(v: String) -> bool:
	return _wholes.has(v)


func classify(step: String, item: Dictionary, correct: Variant, chosen: Variant) -> String:
	match step:
		"initial":
			return _classify_initial(str(correct), str(chosen))
		"medial":
			return "rule"
		"final":
			return _classify_final(str(correct), str(chosen))
		"whole":
			return _classify_whole(str(correct), str(chosen))
		"tone":
			return "tone"
		"mark":
			return _classify_mark(item, int(chosen))
		_:
			return "other"


# ----- 私有辅助 -----

## 声母：选"无声母"或韵母 → category；零声母选了声母 → rule；组内 → mirror/retroflex；否则 other。
func _classify_initial(correct: String, chosen: String) -> String:
	if chosen == "":
		return "category"
	if is_final(chosen):
		return "category"
	if correct == "":
		return "rule"
	if _same_group(_initial_mirror, correct, chosen):
		return "mirror"
	if _same_group(_initial_retroflex, correct, chosen):
		return "retroflex"
	return "other"


## 韵母：选了声母 → category；组内 → rule/mirror；否则 other。
func _classify_final(correct: String, chosen: String) -> String:
	if is_initial(chosen):
		return "category"
	if _same_group(_final_rule, correct, chosen):
		return "rule"
	if _same_group(_final_mirror, correct, chosen):
		return "mirror"
	return "other"


## 整体认读：选了声母 → category；组内 → retroflex/mirror；
## y/w 开头是否一致 → rule；规则组 → rule；否则 other。
func _classify_whole(correct: String, chosen: String) -> String:
	if is_initial(chosen):
		return "category"
	if _same_group(_whole_retroflex, correct, chosen):
		return "retroflex"
	if _same_group(_whole_mirror, correct, chosen):
		return "mirror"
	if _starts_yw(correct) != _starts_yw(chosen):
		return "rule"
	if _same_group(_whole_rule, correct, chosen):
		return "rule"
	return "other"


## 标调：chosen 是字母下标，指向非元音字母 → category；否则 mark。
func _classify_mark(item: Dictionary, index: int) -> String:
	var base := str(item.get("base", ""))
	if index < 0 or index >= base.length():
		return "category"
	if not VOWELS.contains(base.substr(index, 1)):
		return "category"
	return "mark"


## a、b 是否同属某个分组（分组是数组的数组）。
func _same_group(groups: Array, a: String, b: String) -> bool:
	for group in groups:
		if group is Array and group.has(a) and group.has(b):
			return true
	return false


func _starts_yw(s: String) -> bool:
	return s.begins_with("y") or s.begins_with("w")
