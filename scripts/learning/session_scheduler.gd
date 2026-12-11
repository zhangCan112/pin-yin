class_name SessionScheduler extends RefCounted
## 一局的出题调度（TECH_SPEC_A §4.8）：当天重问、目标技能加权、候选项打分、听音题、结算。
## bank / factory 走鸭子类型，便于用测试替身单测。

const MAIN_SKILLS := ["retroflex", "mirror", "rule", "mark"]

var asked: Array[String] = []
var history: Array[Dictionary] = []
var wave: int = 0
var day: String

var _bank = null                  # ItemBank 鸭子类型
var _learner: LearnerModel
var _rng: RandomNumberGenerator
var _config: Dictionary
var _factory = null               # QuestionFactory 鸭子类型
var _factory_tried := false
var _factory_warned := false
var _retry_queue: Array[Dictionary] = []   # {"char": String, "not_before": int}
var _reask_counts := {}           # 本局每字已重问次数
var _retry_served := 0            # 本局已问过的重问题数
var _fallback_warned := false     # 保底技能警告只报一次（遥测里确认触发过即可）


func _init(bank: RefCounted, learner: LearnerModel, rng: RandomNumberGenerator, day: String, config: Dictionary, factory: RefCounted = null) -> void:
	_bank = bank
	_learner = learner
	_rng = rng
	self.day = day
	_config = config
	_factory = factory


func question_count() -> int:
	return history.size()


## 出一题（§4.8 六步）
func next_question() -> Dictionary:
	if _bank == null or _learner == null or _rng == null:
		return {}
	# 1. needs
	var needs := {}
	for s in LearnerModel.SKILLS:
		needs[str(s)] = _learner.need(str(s))
	var last_char := ""
	if not asked.is_empty():
		last_char = asked[asked.size() - 1]
	# 2. 当天重问优先
	var retry_char := _pick_retry(last_char)
	if not retry_char.is_empty():
		var ritem: Dictionary = _bank.get_item(retry_char)
		if not ritem.is_empty():
			return _build(ritem, needs, false, "", true)
	# 3. 目标技能
	var skill := _pick_skill(needs)
	if skill.is_empty():
		push_warning("SessionScheduler: 没有可考查的技能（题库无对应 tag）")
		return {}
	# 4. 候选项打分
	var item := _pick_item(skill, last_char)
	if item.is_empty():
		push_warning("SessionScheduler: 题库为空，无法出题")
		return {}
	# 5. 听音题
	var mastery := int(_learner.item_state(str(item.get("char", ""))).get("mastery", 0))
	var listen := false
	if wave >= int(_config.get("listen_wave", 2)) and mastery >= 1 \
			and _rng.randf() < float(_config.get("listen_chance", 0.5)):
		listen = true
	# 6. 生成题目
	return _build(item, needs, listen, skill, false)


func submit_result(question: Dictionary, result: Dictionary) -> void:
	_learner.record_question(result, day)
	history.append({"question": question, "result": result})
	var c := str(result.get("char", ""))
	asked.append(c)
	# 不 clean 且未达每字重问上限 → 入重问队列
	if not bool(result.get("clean", false)):
		if int(_reask_counts.get(c, 0)) < int(_config.get("max_reasks_per_session", 2)):
			_retry_queue.append({"char": c, "not_before": asked.size() + int(_config.get("retry_delay", 3))})


## 结算（§4.8）
func summary(extra: Dictionary = {}) -> Dictionary:
	var questions := history.size()
	var clean := 0
	var errors := 0
	var judgments := 0
	var skill_errors := {}
	for entry in history:
		var r: Dictionary = entry.get("result", {})
		var e := int(r.get("errors", 0))
		errors += e
		if bool(r.get("clean", false)):
			clean += 1
		judgments += (r.get("steps", []) as Array).size() + e
		for el in r.get("error_log", []):
			var s := str((el as Dictionary).get("skill", ""))
			if not s.is_empty():
				skill_errors[s] = int(skill_errors.get(s, 0)) + 1
	var rate := -1.0
	if questions > 0 and judgments > 0:
		rate = 1.0 - float(errors) / float(judgments)
	var stars := 1
	if rate >= 0.9:
		stars = 3
	elif rate >= 0.6:
		stars = 2
	# 本局各字按首次出现顺序聚合
	var char_order: Array[String] = []
	var char_info := {}
	for entry in history:
		var r2: Dictionary = entry.get("result", {})
		var it: Dictionary = r2.get("item", (entry.get("question", {}) as Dictionary).get("item", {}))
		var c := str(r2.get("char", it.get("char", "")))
		if c.is_empty():
			continue
		if not char_info.has(c):
			char_order.append(c)
			char_info[c] = {"char": c, "pinyin": str(it.get("pinyin", "")),
					"word": str(it.get("word", "")), "errors": 0, "clean": false}
		char_info[c].errors += int(r2.get("errors", 0))
		if bool(r2.get("clean", false)):
			char_info[c].clean = true
	var chars: Array[Dictionary] = []
	for c in char_order:
		chars.append(char_info[c])
	# 本局出过错的技能，按错误数降序最多 3
	var weak_skills: Array[String] = []
	var skill_keys := skill_errors.keys()
	skill_keys.sort_custom(func(a, b) -> bool:
		if int(skill_errors[a]) != int(skill_errors[b]):
			return int(skill_errors[a]) > int(skill_errors[b])
		return LearnerModel.SKILLS.find(str(a)) < LearnerModel.SKILLS.find(str(b)))
	for i in mini(3, skill_keys.size()):
		weak_skills.append(str(skill_keys[i]))
	# 弃局（counts_as_session=false）不计入今日局数
	var sessions_today := int(_learner.daily_stats(day).get("sessions", 0)) \
			+ (1 if bool(extra.get("counts_as_session", true)) else 0)
	var daily_target := int(_config.get("daily_session_target", 2))
	return {
		"won": bool(extra.get("won", false)),
		"reason": str(extra.get("reason", "")),
		"questions": questions,
		"clean": clean,
		"errors": errors,
		"judgments": judgments,
		"first_try_rate": rate,
		"stars": stars,
		"best_streak": int(extra.get("best_streak", 0)),
		"shots": int(extra.get("shots", 0)),
		"defeats": int(extra.get("defeats", 0)),
		"seconds": int(extra.get("seconds", 0)),
		"chars": chars,
		"weak_skills": weak_skills,
		"day": day,
		"sessions_today": sessions_today,
		"daily_target": daily_target,
		"daily_done": sessions_today >= daily_target,
	}


# ---------- 内部 ----------

## 从重问队列取一个字（不在队列时返回 ""）
func _pick_retry(last_char: String) -> String:
	if _retry_queue.is_empty():
		return ""
	# 重问题数 < max_retry_share * max(asked.size()+1, 12) 才允许
	var share_cap := float(_config.get("max_retry_share", 0.3)) * float(maxi(asked.size() + 1, 12))
	if float(_retry_served) >= share_cap:
		return ""
	var max_reasks := int(_config.get("max_reasks_per_session", 2))
	var i := 0
	while i < _retry_queue.size():
		var e := _retry_queue[i]
		var c := str(e.get("char", ""))
		var drop := false
		if int(e.get("not_before", 0)) > asked.size() or c == last_char:
			i += 1
			continue
		if int(_reask_counts.get(c, 0)) >= max_reasks or _bank.get_item(c).is_empty():
			drop = true
		if drop:
			_retry_queue.remove_at(i)
			continue
		# 取最早到期的候选
		_retry_queue.remove_at(i)
		_reask_counts[c] = int(_reask_counts.get(c, 0)) + 1
		_retry_served += 1
		return c
	return ""


## 按需求度加权随机选目标技能；最近两次目标 ×0.15；无对应 tag 的技能权重 0
func _pick_skill(needs: Dictionary) -> String:
	var recent_targets: Array[String] = []
	for i in range(maxi(0, history.size() - 2), history.size()):
		var ts := str((history[i].get("question", {}) as Dictionary).get("target_skill", ""))
		if not ts.is_empty():
			recent_targets.append(ts)
	var pool: Array = []
	var total := 0.0
	for s in LearnerModel.SKILLS:
		var skill := str(s)
		var w := float(needs.get(skill, 0.0))
		if w <= 0.0:
			continue
		if (_bank.find_by_tag(skill) as Array).is_empty():
			continue
		if recent_targets.has(skill):
			w *= 0.15
		pool.append({"skill": skill, "w": w})
		total += w
	if pool.is_empty() or total <= 0.0:
		# 保底：全部技能需求度为 0（都练熟了、也没有到期待复习）时仍要能继续练，
		# 否则一开战就"没有可考查的技能"→ 立刻跳结算。优先挑最近两题没考过的技能。
		for s in LearnerModel.SKILLS:
			var fb := str(s)
			if recent_targets.has(fb):
				continue
			if not (_bank.find_by_tag(fb) as Array).is_empty():
				if not _fallback_warned:
					_fallback_warned = true
					push_warning("SessionScheduler: 所有技能需求度均为 0（都练熟了），用保底技能 %s 继续出题" % fb)
				return fb
		for s in LearnerModel.SKILLS:
			if not (_bank.find_by_tag(str(s)) as Array).is_empty():
				if not _fallback_warned:
					_fallback_warned = true
					push_warning("SessionScheduler: 所有技能需求度均为 0（都练熟了），用保底技能 %s 继续出题" % str(s))
				return str(s)
		return ""
	var roll := _rng.randf() * total
	for e in pool:
		roll -= float(e.w)
		if roll <= 0.0:
			return str(e.skill)
	return str(pool[pool.size() - 1].skill)


## 候选项打分取最高（§4.8 第 4 步）
func _pick_item(skill: String, last_char: String) -> Dictionary:
	var candidates: Array = _bank.find_by_tag(skill)
	if (candidates as Array).is_empty():
		candidates = _bank.items
	if (candidates as Array).is_empty():
		return {}
	# 最近两题主 tag
	var recent_tags: Array[String] = []
	for i in range(maxi(0, history.size() - 2), history.size()):
		recent_tags.append(_main_tag((history[i].get("question", {}) as Dictionary).get("item", {})))
	var last_two_same := recent_tags.size() == 2 and recent_tags[0] == recent_tags[1]
	var error_chars: Dictionary = _learner.data.get("days", {}).get(day, {}).get("error_chars", {})
	var max_reasks := int(_config.get("max_reasks_per_session", 2))
	var best_score := -INF
	var best_item := {}
	for it in candidates:
		var item: Dictionary = it
		var c := str(item.get("char", ""))
		var st := _learner.item_state(c)
		var score := 0.0
		var due := str(st.get("due_day", ""))
		if not due.is_empty() and due <= day and int(st.get("mastery", 0)) < 4:
			score += 3.0
		if int(error_chars.get(c, 0)) > 0 and int(_reask_counts.get(c, 0)) < max_reasks:
			score += 2.0
		var n_asked := asked.count(c)
		if n_asked == 0:
			score += 0.8
		else:
			score -= 1.2 * float(n_asked)
		if c == last_char:
			score -= 100.0
		var mt := _main_tag(item)
		if last_two_same and mt == recent_tags[0]:
			score -= 0.5
		score += _rng.randf() * 0.6
		if score > best_score:
			best_score = score
			best_item = item
	return best_item


## 主 tag：tags 中第一个属于 {retroflex, mirror, rule, mark} 的，否则 "plain"
func _main_tag(item: Dictionary) -> String:
	var tags: Array = item.get("tags", [])
	for m in MAIN_SKILLS:
		if tags.has(str(m)):
			return str(m)
	return "plain"


## 经 factory 生成题目并附上 target_skill / is_retry
func _build(item: Dictionary, needs: Dictionary, listen: bool, target_skill: String, is_retry: bool) -> Dictionary:
	# factory 缺失时动态加载；导出后脚本变成 .gdc，不能用 FileAccess 探测，直接 load
	if _factory == null and not _factory_tried:
		_factory_tried = true
		var script: Variant = load("res://scripts/learning/question_factory.gd")
		if script != null:
			_factory = script.new(_bank, _rng)
	if _factory == null:
		if not _factory_warned:
			_factory_warned = true
			push_warning("SessionScheduler: question_factory.gd 不存在，无法生成题目")
		return {}
	var q: Variant = _factory.build(item, needs, listen)
	if not (q is Dictionary):
		push_warning("SessionScheduler: factory.build 返回非字典")
		return {}
	var qd: Dictionary = q
	qd["target_skill"] = target_skill
	qd["is_retry"] = is_retry
	return qd
