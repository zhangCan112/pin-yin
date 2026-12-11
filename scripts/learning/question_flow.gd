class_name QuestionFlow
extends RefCounted

## 一道题的状态机（TECH_SPEC_A §4.6）。
## choose/place_mark 返回结果字典；ignored 的输入不计错、不推进。

var question: Dictionary = {}
var step_index: int = 0
var step_errors: int = 0          # 当前步骤已错次数
var total_errors: int = 0
var done: bool = false            # 标调完成
var ready_to_fire: bool = false   # 与 done 同步
var revealed: bool = false        # 听音题是否点过"看字"（由界面设置）

var _hints: HintBuilder
var _clf: ErrorClassifier
var _picked := {}                 # step -> 已选对的值（mark 步骤为 true）
var _wrong := {}                  # step -> Array[已点错的值]
var _records: Array[Dictionary] = []   # 每步完成时的记录
var _error_log: Array[Dictionary] = []


func _init(hints: HintBuilder, classifier: ErrorClassifier) -> void:
	_hints = hints
	_clf = classifier


func start(q: Dictionary) -> void:
	question = q
	step_index = 0
	step_errors = 0
	total_errors = 0
	done = false
	ready_to_fire = false
	revealed = false
	_picked = {}
	_wrong = {}
	_records = []
	_error_log = []


func steps() -> Array:
	return question.get("steps", [])


## 当前步骤 id；done 后返回 ""。
func current_step() -> String:
	var all := steps()
	if done or step_index < 0 or step_index >= all.size():
		return ""
	return str(all[step_index])


## 选声母/介母/韵母/整体认读/声调。只针对当前步骤判定。
func choose(value: Variant) -> Dictionary:
	var step := current_step()
	if done or step == "" or step == "mark":
		return _ignored_result(step, value)
	# 本步骤已答对（防御，正常流程答对即推进）或已点错过的选项再提交
	if _picked.has(step):
		return _ignored_result(step, value)
	var wrongs: Array = _wrong.get(step, [])
	if wrongs.has(value):
		return _ignored_result(step, value)
	return _submit(step, value)


## 标调：点在音节字母上；越界/占位符下标不算错误。
func place_mark(letter_index: int) -> Dictionary:
	var step := current_step()
	if done or step != "mark":
		return _ignored_result(step, letter_index)
	var base := str(question.get("item", {}).get("base", ""))
	if letter_index < 0 or letter_index >= base.length():
		return _ignored_result(step, letter_index)
	var wrongs: Array = _wrong.get("mark", [])
	if wrongs.has(letter_index):
		return _ignored_result(step, letter_index)
	return _submit("mark", letter_index)


## 界面渲染快照。
func snapshot() -> Dictionary:
	var picked := {}
	for k in _picked:
		picked[k] = _picked[k]
	var wrong := {}
	for k in _wrong:
		wrong[k] = (_wrong[k] as Array).duplicate()
	return {
		"step": current_step(),
		"step_index": step_index,
		"total_steps": steps().size(),
		"picked": picked,
		"wrong": wrong,
		"tone": int(_picked.get("tone", 0)),
		"placed": bool(_picked.get("mark", false)),
		"done": done,
		"ready_to_fire": ready_to_fire,
	}


## 本题结果；done 前返回 {}。
func result() -> Dictionary:
	if not done:
		return {}
	var item: Dictionary = question.get("item", {})
	var traps: Dictionary = question.get("trap_skills", {})
	var rows: Array[Dictionary] = []
	var skills_ok: Array[String] = []
	for rec in _records:
		var st := str(rec.get("step", ""))
		var ok := bool(rec.get("ok", false))
		var wr: Array = _wrong.get(st, [])
		var first_wrong: Variant = wr[0] if wr.size() > 0 else null
		var skills: Array = (traps.get(st, []) as Array).duplicate()
		rows.append({
			"step": st,
			"ok": ok,
			"errors": int(rec.get("errors", 0)),
			"skills": skills,
			"correct": question.get("correct", {}).get(st),
			"first_wrong": first_wrong,
		})
		if ok:
			for sk in skills:
				var s := str(sk)
				if not skills_ok.has(s):
					skills_ok.append(s)
	return {
		"char": str(item.get("char", "")),
		"item": item,
		"listen": bool(question.get("listen", false)),
		"revealed": revealed,
		"clean": total_errors == 0,
		"errors": total_errors,
		"steps": rows,
		"skills_ok": skills_ok,
		"error_log": _error_log.duplicate(),
	}


# ----- 私有辅助 -----

## 判定当前输入并更新状态。
func _submit(step: String, value: Variant) -> Dictionary:
	var correct: Variant = question.get("correct", {}).get(step)
	var item: Dictionary = question.get("item", {})
	if _same(value, correct):
		_picked[step] = true if step == "mark" else value
		_records.append({"step": step, "ok": step_errors == 0, "errors": step_errors})
		step_index += 1
		step_errors = 0
		var finished := false
		if step_index >= steps().size():
			done = true
			ready_to_fire = true
			finished = true
		return {
			"ok": true, "ignored": false, "step": step, "correct": correct,
			"chosen": value, "level": 0, "skill": "", "hint": {},
			"advanced": true, "finished": finished,
		}
	step_errors += 1
	total_errors += 1
	if not _wrong.has(step):
		_wrong[step] = []
	_wrong[step].append(value)
	var level := 2 if step_errors >= 2 else 1
	var skill := _clf.classify(step, item, correct, value)
	var hint := _hints.error_hint(step, item, correct, value, level, skill)
	_error_log.append({"step": step, "correct": correct, "chosen": value, "skill": skill})
	return {
		"ok": false, "ignored": false, "step": step, "correct": correct,
		"chosen": value, "level": level, "skill": skill, "hint": hint,
		"advanced": false, "finished": false,
	}


## 无效输入：不计错、不推进。
func _ignored_result(step: String, value: Variant) -> Dictionary:
	var correct: Variant = null
	if step != "":
		correct = question.get("correct", {}).get(step)
	return {
		"ok": false, "ignored": true, "step": step, "correct": correct,
		"chosen": value, "level": 0, "skill": "", "hint": {},
		"advanced": false, "finished": false,
	}


## 数值按 int 比较，其余按字符串比较。
func _same(a: Variant, b: Variant) -> bool:
	var a_num: bool = a is int or a is float
	var b_num: bool = b is int or b is float
	if a_num and b_num:
		return int(a) == int(b)
	return str(a) == str(b)
