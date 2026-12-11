class_name QuestionFactory
extends RefCounted

## 出题（TECH_SPEC_A §4.5）：步骤顺序、选项、正确值、陷阱技能。
## 随机全部走注入的 rng（可复现）；内部自建 ErrorClassifier 算 trap_skills。

var _bank: ItemBank
var _rng: RandomNumberGenerator
var _clf: ErrorClassifier


func _init(bank: ItemBank, rng: RandomNumberGenerator) -> void:
	_bank = bank
	_rng = rng
	_clf = ErrorClassifier.new(_bank.tables)


## 生成一道题。needs = {skill_id: 0.0..1.0}；listen = true 时为听音题（界面藏汉字）。
func build(item: Dictionary, needs: Dictionary, listen: bool = false) -> Dictionary:
	var p_cat := 0.15 + 0.55 * clampf(float(needs.get("category", 0.0)), 0.0, 1.0)
	var steps := _steps_for(item)
	var options := {}
	var correct := {}
	for step in steps:
		var cv: Variant = _correct_for(step, item)
		correct[step] = cv
		match step:
			"tone":
				options[step] = [1, 2, 3, 4]
			"mark":
				pass
			_:
				options[step] = _build_options(step, item, cv, p_cat)
	var trap_skills := {}
	for step in steps:
		var st := str(step)
		var skills: Array[String] = []
		if st == "tone" or st == "mark":
			# 契约固定：tone 恒为 tone、mark 恒为 mark
			skills.assign([st])
		else:
			# 按本题实际出现的错误选项算：学习模型只为真考到的技能记功
			var cv: Variant = correct[step]
			for v in (options.get(step, []) as Array):
				if _same(v, cv):
					continue
				var sk := _clf.classify(st, item, cv, v)
				if sk != "other" and not skills.has(sk):
					skills.append(sk)
		trap_skills[step] = skills
	return {
		"item": item,
		"listen": listen,
		"steps": steps,
		"options": options,
		"correct": correct,
		"trap_skills": trap_skills,
	}


## 某步骤所有可能出现的错误选项（build 实际能产出的超集）。
func possible_wrong_values(step: String, item: Dictionary) -> Array:
	var cv: Variant = _correct_for(step, item)
	var out: Array = []
	match step:
		"initial":
			for v in _bank.tables.get("initials", []):
				if not _same(v, cv):
					out.append(v)
			# 类别陷阱来源：把韵母当声母（仅有声母的题）
			if not _same(cv, ""):
				for v in _bank.tables.get("final_traps", []):
					if not out.has(v):
						out.append(v)
		"medial":
			for v in _bank.tables.get("medials", []):
				if not _same(v, cv):
					out.append(v)
		"final":
			for v in _bank.tables.get("finals", []):
				if not _same(v, cv):
					out.append(v)
			# 固有易混组可能含书面变体（如 ong→on）
			for v in _group_members("final", str(cv)):
				if not out.has(v):
					out.append(v)
			for v in _bank.tables.get("initial_traps", []):
				if not out.has(v):
					out.append(v)
		"whole":
			for v in _group_members("whole", str(cv)):
				if not out.has(v):
					out.append(v)
			for v in _bank.tables.get("whole_syllables", []):
				if not _same(v, cv) and not out.has(v):
					out.append(v)
			for v in _bank.tables.get("initial_traps", []):
				if not out.has(v):
					out.append(v)
		"tone":
			for t in [1, 2, 3, 4]:
				if t != int(cv):
					out.append(t)
		"mark":
			var base := str(item.get("base", ""))
			for idx in range(base.length()):
				if idx != int(cv):
					out.append(idx)
	return out


# ----- 私有辅助 -----

## 步骤顺序：三拼/普通/整体认读/零声母。
func _steps_for(item: Dictionary) -> Array[String]:
	var steps: Array[String] = []
	if str(item.get("type", "normal")) == "whole":
		steps.assign(["whole", "tone", "mark"])
	elif str(item.get("medial", "")) != "":
		steps.assign(["initial", "medial", "final", "tone", "mark"])
	else:
		steps.assign(["initial", "final", "tone", "mark"])
	return steps


func _correct_for(step: String, item: Dictionary) -> Variant:
	match step:
		"initial":
			if str(item.get("type", "normal")) == "zero":
				return ""
			return str(item.get("initial", ""))
		"medial":
			return str(item.get("medial", ""))
		"final":
			return str(item.get("final", ""))
		"whole":
			return str(item.get("whole", ""))
		"tone":
			return int(item.get("tone", 0))
		"mark":
			return int(item.get("mark_index", -1))
	return null


func _build_options(step: String, item: Dictionary, cv: Variant, p_cat: float) -> Array:
	match step:
		"initial":
			return _initial_options(item, cv, p_cat)
		"medial":
			var arr: Array = []
			for v in _bank.tables.get("medials", []):
				arr.append(v)
			_shuffle(arr)
			return arr
		"final":
			return _final_options(item, cv, p_cat)
		"whole":
			return _whole_options(item, cv, p_cat)
	return []


## 声母选项：陷阱 1 固有易混；陷阱 2 以 p_cat 概率拿韵母当声母；陷阱 3 随机。
func _initial_options(item: Dictionary, cv: Variant, p_cat: float) -> Array:
	var initials: Array = _bank.tables.get("initials", [])
	if _same(cv, ""):
		# 零声母：正确项"无声母" + 3 个随机声母
		var opts0: Array = [""]
		var pool := initials.duplicate()
		_shuffle(pool)
		for v in pool:
			if opts0.size() >= 4:
				break
			opts0.append(v)
		_shuffle(opts0)
		return opts0
	var c := str(cv)
	var opts: Array = [c]
	var members := _group_members("initial", c)
	var trap1: Variant = _pick(members, [c])
	if trap1 == null:
		trap1 = _pick(initials, [c])
	var trap2: Variant = null
	if _rng.randf() < p_cat:
		trap2 = _pick(_bank.tables.get("final_traps", []), [c, trap1])
	if trap2 == null:
		trap2 = _pick(members, [c, trap1])
	if trap2 == null:
		trap2 = _pick(initials, [c, trap1])
	var trap3: Variant = _pick(initials, [c, trap1, trap2])
	for t in [trap1, trap2, trap3]:
		if t != null and not opts.has(t):
			opts.append(t)
	while opts.size() < 4:
		var v: Variant = _pick(initials, opts)
		if v == null:
			break
		opts.append(v)
	_shuffle(opts)
	return opts


## 韵母选项：陷阱 1 ü→u（规则）/形近组/随机；陷阱 2 以 p_cat 概率拿声母当韵母。
func _final_options(item: Dictionary, cv: Variant, p_cat: float) -> Array:
	var finals: Array = _bank.tables.get("finals", [])
	var c := str(cv)
	var opts: Array = [c]
	var trap1: Variant = null
	if c == "ü":
		# 只有单韵母 ü 才用规则陷阱 u；üe 走形近组（ie）
		trap1 = "u"
	else:
		trap1 = _pick(_group_members("final", c), [c])
		if trap1 == null:
			trap1 = _pick(finals, [c])
	var trap2: Variant = null
	if _rng.randf() < p_cat:
		trap2 = _pick(_bank.tables.get("initial_traps", []), [c, trap1])
	if trap2 == null:
		trap2 = _pick(_group_members("final", c), [c, trap1])
	if trap2 == null:
		trap2 = _pick(finals, [c, trap1])
	var trap3: Variant = _pick(finals, [c, trap1, trap2])
	for t in [trap1, trap2, trap3]:
		if t != null and not opts.has(t):
			opts.append(t)
	while opts.size() < 4:
		var v: Variant = _pick(finals, opts)
		if v == null:
			break
		opts.append(v)
	_shuffle(opts)
	return opts


## 整体认读选项：候选来自包含它的分组（先 retroflex 再 mirror 再 rule），
## 陷阱 2 以 p_cat 概率换成声母陷阱，不足时随机整体补齐。
func _whole_options(item: Dictionary, cv: Variant, p_cat: float) -> Array:
	var wholes: Array = _bank.tables.get("whole_syllables", [])
	var c := str(cv)
	var cands := _group_members("whole", c)
	_shuffle(cands)
	var opts: Array = [c]
	for v in cands:
		if opts.size() >= 4:
			break
		opts.append(v)
	while opts.size() < 4:
		var v: Variant = _pick(wholes, opts)
		if v == null:
			break
		opts.append(v)
	if opts.size() >= 3 and _rng.randf() < p_cat:
		var it: Variant = _pick(_bank.tables.get("initial_traps", []), opts)
		if it != null:
			opts[2] = it
	_shuffle(opts)
	return opts


## value 所在分组的其他成员（retroflex → mirror → rule 顺序收集，去重）。
func _group_members(step: String, value: String) -> Array:
	var groups: Dictionary = {}
	if step == "initial":
		groups = _bank.tables.get("initial_groups", {})
	elif step == "final":
		groups = _bank.tables.get("final_groups", {})
	elif step == "whole":
		groups = _bank.tables.get("whole_groups", {})
	var members: Array = []
	for kind in ["retroflex", "mirror", "rule"]:
		for g in groups.get(kind, []):
			if g is Array and g.has(value):
				for m in g:
					if m != value and not members.has(m):
						members.append(m)
	return members


## 从池子里随机取一个不在 exclude 里的值；没有则返回 null。
func _pick(pool: Array, exclude: Array) -> Variant:
	var cands: Array = []
	for v in pool:
		if not exclude.has(v):
			cands.append(v)
	if cands.is_empty():
		return null
	return cands[_rng.randi_range(0, cands.size() - 1)]


## 用注入的 rng 洗牌（不用全局随机，保证可复现）。
func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp: Variant = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


## 数值按 int 比较，其余按字符串比较。
func _same(a: Variant, b: Variant) -> bool:
	var a_num: bool = a is int or a is float
	var b_num: bool = b is int or b is float
	if a_num and b_num:
		return int(a) == int(b)
	return str(a) == str(b)
