class_name LearnerModel extends RefCounted
## 学习模型（TECH_SPEC_A §4.7）：字条目 SRS、技能统计、每日聚合、家长报告。
## 日期一律用本地日期字符串 YYYY-MM-DD；跨天推算用公历日序号算法。

const SKILLS := ["category", "mirror", "retroflex", "rule", "tone", "mark", "other"]
const INTERVALS := [1, 2, 4, 7, 7, 7]
const RECENT_MAX := 20
const DAYS_MAX := 14

const SKILL_NAMES := {
	"category": "类别混淆",
	"mirror": "形近混淆",
	"retroflex": "平翘舌",
	"rule": "拼写规则",
	"tone": "声调",
	"mark": "标调",
	"other": "其他",
}

const STEP_NAMES := {
	"initial": "声母",
	"medial": "介母",
	"final": "韵母",
	"whole": "整体认读",
	"tone": "声调",
	"mark": "标调",
}

const TONE_NAMES := {1: "一声", 2: "二声", 3: "三声", 4: "四声"}

const SKILL_TIPS := {
	"category": "提醒孩子：音节开头是声母，后面是韵母。让他把字拆成\"声母 + 韵母\"说给你听。",
	"mirror": "用儿歌记方向：右下半圆 b b b，左下半圆 d d d，右上半圆 p p p，左上半圆 q q q。ui 和 iu 顺序相反。",
	"retroflex": "z、c、s 舌尖放平，zh、ch、sh 舌尖翘起。把孩子常错的字放在一起对比着读。",
	"rule": "ü 见 j、q、x 去两点；i、ü 单独成音节请 y 帮忙（yi、yu）；整体认读音节不用拼，整体记。",
	"tone": "一声平，二声扬，三声弯，四声降。用手势比划调形，让孩子跟读。",
	"mark": "口诀：有 a 不放过，没 a 找 o、e，i、u 并列标在后。",
	"other": "这些是零散的小错，多读几遍就好。",
}

var data: Dictionary
var _today: String = ""


func _init() -> void:
	data = _fresh_data()
	_today = _system_today()


# ---------- 生命周期 ----------

## 容错加载：缺键补默认，数字统一取整
func load_from_dict(d: Dictionary) -> void:
	data = _fresh_data()
	var items = d.get("items", {})
	if items is Dictionary:
		for c in items.keys():
			var v: Variant = items[c]
			if v is Dictionary:
				var it: Dictionary = v
				data["items"][str(c)] = {
					"seen": _to_int(it.get("seen", 0)),
					"clean": _to_int(it.get("clean", 0)),
					"errors": _to_int(it.get("errors", 0)),
					"streak": _to_int(it.get("streak", 0)),
					"mastery": _to_int(it.get("mastery", 0)),
					"interval": _to_int(it.get("interval", 0)),
					"last_day": str(it.get("last_day", "")),
					"due_day": str(it.get("due_day", "")),
					"tags": _to_str_array(it.get("tags", [])),
				}
	var skills = d.get("skills", {})
	if skills is Dictionary:
		for s in skills.keys():
			var v2: Variant = skills[s]
			if v2 is Dictionary:
				var sk: Dictionary = v2
				var clean_days := {}
				var days2: Variant = sk.get("days", {})
				if days2 is Dictionary:
					for dk in days2.keys():
						var dv: Variant = days2[dk]
						if dv is Dictionary:
							clean_days[str(dk)] = {
								"attempts": _to_int(dv.get("attempts", 0)),
								"ok": _to_int(dv.get("ok", 0)),
							}
				data["skills"][str(s)] = {
					"attempts": _to_int(sk.get("attempts", 0)),
					"ok": _to_int(sk.get("ok", 0)),
					"scaffold": clampi(_to_int(sk.get("scaffold", 0)), 0, 2),
					"recent": _to_int_array(sk.get("recent", [])),
					"days": clean_days,
				}
	var days = d.get("days", {})
	if days is Dictionary:
		for dk in days.keys():
			var dv2: Variant = days[dk]
			if dv2 is Dictionary:
				var dd: Dictionary = dv2
				data["days"][str(dk)] = {
					"sessions": _to_int(dd.get("sessions", 0)),
					"questions": _to_int(dd.get("questions", 0)),
					"judgments": _to_int(dd.get("judgments", 0)),
					"clean": _to_int(dd.get("clean", 0)),
					"errors": _to_int(dd.get("errors", 0)),
					"seconds": _to_int(dd.get("seconds", 0)),
					"asked": _to_counts(dd.get("asked", {})),
					"error_chars": _to_counts(dd.get("error_chars", {})),
					"mistakes": _to_counts(dd.get("mistakes", {})),
					"mistake_meta": _to_meta(dd.get("mistake_meta", {})),
				}
	data["last_day"] = str(d.get("last_day", ""))
	data["streak_days"] = maxi(0, _to_int(d.get("streak_days", 0)))


func to_dict() -> Dictionary:
	return data.duplicate(true)


func set_today(day: String) -> void:
	if day.is_empty():
		return
	_today = day
	var last := str(data.get("last_day", ""))
	if last == day:
		return
	# 昨天练过 → 连续天数 +1，否则重新计 1
	if not last.is_empty() and _add_days(last, 1) == day:
		data["streak_days"] = int(data.get("streak_days", 0)) + 1
	else:
		data["streak_days"] = 1
	data["last_day"] = day


func reset_progress() -> void:
	# 清学习记录（设置由 App 层单独保管）
	data = _fresh_data()


# ---------- 记录 ----------

## result 为 QuestionFlow.result() 的结构（§4.6）
func record_question(result: Dictionary, day: String) -> void:
	if day.is_empty():
		day = _today
	var c := str(result.get("char", ""))
	if c.is_empty():
		push_warning("LearnerModel: 结果缺少 char，忽略该条记录")
		return
	var steps: Array = result.get("steps", [])
	var errors := _to_int(result.get("errors", 0))
	var is_clean := bool(result.get("clean", false))

	# —— 当天聚合 ——
	var dd := _day(day)
	dd["questions"] = int(dd.get("questions", 0)) + 1
	dd["judgments"] = int(dd.get("judgments", 0)) + steps.size() + errors
	if is_clean:
		dd["clean"] = int(dd.get("clean", 0)) + 1
	dd["errors"] = int(dd.get("errors", 0)) + errors
	var asked: Dictionary = dd["asked"]
	asked[c] = int(asked.get(c, 0)) + 1
	var error_log: Array = result.get("error_log", [])
	if errors > 0:
		var error_chars: Dictionary = dd["error_chars"]
		error_chars[c] = int(error_chars.get(c, 0)) + errors
		var mistakes: Dictionary = dd["mistakes"]
		var meta: Dictionary = dd["mistake_meta"]
		var item: Dictionary = result.get("item", {})
		for e in error_log:
			var key := "%s|%s|%s" % [c, str(e.get("step", "")), str(e.get("chosen", ""))]
			mistakes[key] = int(mistakes.get(key, 0)) + 1
			if not meta.has(key):
				var step := str(e.get("step", ""))
				meta[key] = {
					"char": c,
					"pinyin": str(item.get("pinyin", "")),
					"step": step,
					"correct": _display_value(step, e.get("correct", ""), item),
					"chosen": _display_value(step, e.get("chosen", ""), item),
					"skill": str(e.get("skill", "")),
				}

	# —— 技能统计 ——
	for st in steps:
		var step_skills: Array = st.get("skills", [])
		if bool(st.get("ok", false)):
			# 一次答对：每技能 attempts+1 ok+1 recent+1，撤一级脚手架
			for s in step_skills:
				_bump_skill(str(s), day, true, true)
		else:
			# 每条错误单独计（不吞掉最终的成功）
			for e in error_log:
				if str(e.get("step", "")) == str(st.get("step", "")):
					_bump_skill(str(e.get("skill", "")), day, false, true)
			# 最后点对那一下
			for s in step_skills:
				_bump_skill(str(s), day, true, false)

	# —— 字条目（SRS）——
	var it := _item(c)
	it["seen"] = int(it.get("seen", 0)) + 1
	it["clean"] = int(it.get("clean", 0)) + (1 if is_clean else 0)
	it["errors"] = int(it.get("errors", 0)) + errors
	it["last_day"] = day
	# 累计该字考过的技能 tag（供 need() 做到期加成）
	var tags: Array = it["tags"]
	for st in steps:
		for s in st.get("skills", []):
			var ss := str(s)
			if not ss.is_empty() and not tags.has(ss):
				tags.append(ss)
	for e in error_log:
		var ss2 := str(e.get("skill", ""))
		if not ss2.is_empty() and not tags.has(ss2):
			tags.append(ss2)
	if is_clean:
		it["streak"] = int(it.get("streak", 0)) + 1
		it["mastery"] = mini(5, int(it.get("mastery", 0)) + 1)
		# 错后第 1 次答对隔 1 天，第 2 次 2 天，第 3 次 4 天，以后 7 天
		it["interval"] = INTERVALS[clampi(int(it.get("streak", 0)) - 1, 0, INTERVALS.size() - 1)]
		it["due_day"] = _add_days(day, int(it["interval"]))
	else:
		it["streak"] = 0
		it["mastery"] = maxi(0, int(it.get("mastery", 0)) - 1)
		it["interval"] = 1
		it["due_day"] = _add_days(day, 1)


## 弃局（counted=false，题数<3）只记时长不计局数
func record_session_end(day: String, seconds: int, counted: bool = true) -> void:
	var dd := _day(day)
	if counted:
		dd["sessions"] = int(dd.get("sessions", 0)) + 1
	dd["seconds"] = int(dd.get("seconds", 0)) + maxi(0, seconds)


# ---------- 查询 ----------

## 需求度 0..1：attempts<3 → 0.4；否则 recent 末 12 个的错误率，到期未掌握 +0.3
func need(skill: String) -> float:
	var sk := _skill(skill)
	var attempts := int(sk.get("attempts", 0))
	if attempts < 3:
		return 0.4
	var recent: Array = sk.get("recent", [])
	var last12: Array = recent.slice(maxi(0, recent.size() - 12))
	var zeros := 0
	for v in last12:
		if int(v) == 0:
			zeros += 1
	var rate := float(zeros) / float(last12.size())
	if skill != "other":
		for it in data.get("items", {}).values():
			var entry: Dictionary = it
			if not (entry.get("tags", []) as Array).has(skill):
				continue
			var due := str(entry.get("due_day", ""))
			if not due.is_empty() and due <= _today and int(entry.get("mastery", 0)) < 3:
				rate += 0.3
				break
	return clampf(rate, 0.0, 1.0)


func scaffold(skill: String) -> int:
	return clampi(int(_skill(skill).get("scaffold", 0)), 0, 2)


func item_state(char: String) -> Dictionary:
	if data.get("items", {}).has(char):
		return (data["items"][char] as Dictionary).duplicate(true)
	return {"seen": 0, "clean": 0, "errors": 0, "streak": 0, "mastery": 0,
			"interval": 0, "last_day": "", "due_day": "", "tags": []}


## 到期待复习的字：due_day <= day 且 mastery < 4
func due_chars(day: String) -> Array[String]:
	var out: Array[String] = []
	for c in data.get("items", {}).keys():
		var it: Dictionary = data["items"][c]
		var due := str(it.get("due_day", ""))
		if not due.is_empty() and due <= day and int(it.get("mastery", 0)) < 4:
			out.append(str(c))
	out.sort()
	return out


## 七项技能报告（顺序即 SKILLS）
func skill_report() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s in SKILLS:
		var skill := str(s)
		var sk := _skill(skill)
		var attempts := int(sk.get("attempts", 0))
		var ok := int(sk.get("ok", 0))
		var accuracy := -1.0
		if attempts > 0:
			accuracy = float(ok) / float(attempts)
		out.append({
			"id": skill,
			"name": str(SKILL_NAMES.get(skill, skill)),
			"attempts": attempts,
			"ok": ok,
			"errors": attempts - ok,
			"accuracy": accuracy,
			"scaffold": clampi(int(sk.get("scaffold", 0)), 0, 2),
			"mastered": _is_mastered(skill),
			"tip": str(SKILL_TIPS.get(skill, "")),
		})
	return out


func daily_stats(day: String) -> Dictionary:
	var dd: Dictionary = data.get("days", {}).get(day, {})
	var judgments := int(dd.get("judgments", 0))
	var errors := int(dd.get("errors", 0))
	var rate := -1.0
	if judgments > 0:
		rate = 1.0 - float(errors) / float(judgments)
	return {
		"sessions": int(dd.get("sessions", 0)),
		"questions": int(dd.get("questions", 0)),
		"judgments": judgments,
		"clean": int(dd.get("clean", 0)),
		"errors": errors,
		"first_try_rate": rate,
		"seconds": int(dd.get("seconds", 0)),
	}


func daily_progress(day: String, target: int) -> Dictionary:
	var ds := daily_stats(day)
	var sessions := int(ds.get("sessions", 0))
	return {
		"sessions": sessions,
		"target": target,
		"done": sessions >= target,
		"minutes": int(round(float(int(ds.get("seconds", 0))) / 60.0)),
	}


func parent_summary(day: String) -> Dictionary:
	var yesterday := _add_days(day, -1)
	var tomorrow := _add_days(day, 1)
	var today_stats := daily_stats(day)
	var lines := _summary_lines(day, yesterday, tomorrow, today_stats)
	return {
		"lines": lines,
		"skills": skill_report(),
		"today": today_stats,
		"yesterday": daily_stats(yesterday),
		"mistakes": _merged_mistakes(day, yesterday),
		"review_chars": _review_chars(tomorrow, 12),
		"week": _week(day),
	}


func total_questions() -> int:
	var n := 0
	for dd in data.get("days", {}).values():
		n += int((dd as Dictionary).get("questions", 0))
	return n


## 累计完成的局数（跨天求和）：用作关卡怪物的轮换局号，连着玩每局换一批怪
func total_sessions() -> int:
	var n := 0
	for dd in data.get("days", {}).values():
		n += int((dd as Dictionary).get("sessions", 0))
	return n


# ---------- 内部：日期 ----------

## 公历日序号（Howard Hinnant 的 days_from_civil），避免 unix 时间戳时区误差
static func _day_number(day: String) -> int:
	var p := day.split("-")
	if p.size() != 3:
		return -1
	var y := int(p[0])
	var m := int(p[1])
	var d := int(p[2])
	if m < 1 or m > 12 or d < 1 or d > 31:
		return -1
	if m <= 2:
		y -= 1
	var era := _fd(y, 400)
	var yoe := y - era * 400
	var mp := (m - 3) if m > 2 else (m + 9)
	var doy := _fd(153 * mp + 2, 5) + d - 1
	var doe := yoe * 365 + _fd(yoe, 4) - _fd(yoe, 100) + doy
	return era * 146097 + doe - 719468


static func _day_from_number(num: int) -> String:
	var z := num + 719468
	var era := _fd(z, 146097)
	var doe := z - era * 146097
	var yoe := _fd(doe - _fd(doe, 1460) + _fd(doe, 36524) - _fd(doe, 146096), 365)
	var y := yoe + era * 400
	var doy := doe - (365 * yoe + _fd(yoe, 4) - _fd(yoe, 100))
	var mp := _fd(5 * doy + 2, 153)
	var d := doy - _fd(153 * mp + 2, 5) + 1
	var m := (mp + 3) if mp < 10 else (mp - 9)
	if m <= 2:
		y += 1
	return "%04d-%02d-%02d" % [y, m, d]


static func _add_days(day: String, n: int) -> String:
	var num := _day_number(day)
	if num < 0:
		return ""
	return _day_from_number(num + n)


static func _fd(a: int, b: int) -> int:
	return int(floor(float(a) / float(b)))


static func _system_today() -> String:
	var d := Time.get_date_dict_from_system()
	return "%04d-%02d-%02d" % [int(d.get("year", 1970)), int(d.get("month", 1)), int(d.get("day", 1))]


# ---------- 内部：结构与统计 ----------

static func _fresh_data() -> Dictionary:
	return {"version": 1, "items": {}, "skills": {}, "days": {}, "last_day": "", "streak_days": 0}


func _item(c: String) -> Dictionary:
	var items: Dictionary = data["items"]
	if not items.has(c):
		items[c] = {"seen": 0, "clean": 0, "errors": 0, "streak": 0, "mastery": 0,
				"interval": 0, "last_day": "", "due_day": "", "tags": []}
	return items[c]


func _skill(skill: String) -> Dictionary:
	var skills: Dictionary = data["skills"]
	if not skills.has(skill):
		skills[skill] = {"attempts": 0, "ok": 0, "scaffold": 0, "recent": [], "days": {}}
	return skills[skill]


func _day(day: String) -> Dictionary:
	var days: Dictionary = data["days"]
	if not days.has(day):
		days[day] = {"sessions": 0, "questions": 0, "judgments": 0, "clean": 0,
				"errors": 0, "seconds": 0, "asked": {}, "error_chars": {},
				"mistakes": {}, "mistake_meta": {}}
	return days[day]


## ok=true 记一次答对；adjust_scaffold=false 用于错误后的最终点对（不撤脚手架）
func _bump_skill(skill: String, day: String, ok: bool, adjust_scaffold: bool) -> void:
	if skill.is_empty():
		return
	var sk := _skill(skill)
	sk["attempts"] = int(sk.get("attempts", 0)) + 1
	var sdays: Dictionary = sk["days"]
	if not sdays.has(day):
		sdays[day] = {"attempts": 0, "ok": 0}
	var dd: Dictionary = sdays[day]
	dd["attempts"] = int(dd.get("attempts", 0)) + 1
	var recent: Array = sk["recent"]
	recent.append(1 if ok else 0)
	if recent.size() > RECENT_MAX:
		sk["recent"] = recent.slice(recent.size() - RECENT_MAX)
	if ok:
		sk["ok"] = int(sk.get("ok", 0)) + 1
		dd["ok"] = int(dd.get("ok", 0)) + 1
		if adjust_scaffold:
			sk["scaffold"] = maxi(0, int(sk.get("scaffold", 0)) - 1)
	else:
		if adjust_scaffold:
			sk["scaffold"] = mini(2, int(sk.get("scaffold", 0)) + 1)
	_trim_skill_days(sk)


func _trim_skill_days(sk: Dictionary) -> void:
	var sdays: Dictionary = sk["days"]
	if sdays.size() <= DAYS_MAX:
		return
	var keys := sdays.keys()
	keys.sort()
	while sdays.size() > DAYS_MAX:
		sdays.erase(keys[0])
		keys.remove_at(0)


## 最近两个有 ≥3 次作答的不同日期，一次答对率都 ≥ 0.8
func _is_mastered(skill: String) -> bool:
	var sdays: Dictionary = _skill(skill).get("days", {})
	var qualified: Array[String] = []
	for dk in sdays.keys():
		var dd: Dictionary = sdays[dk]
		var attempts := int(dd.get("attempts", 0))
		if attempts >= 3:
			qualified.append("%s|%f" % [str(dk), float(int(dd.get("ok", 0))) / float(attempts)])
	if qualified.size() < 2:
		return false
	qualified.sort()
	qualified.reverse()
	# 取最近的两个日期，两个都要 ≥ 0.8
	for i in 2:
		var rate := float(qualified[i].get_slice("|", 1).to_float())
		if rate < 0.8:
			return false
	return true


## 今日 / 昨日合并的技能作答统计
func _skill_two_days(skill: String, day: String, yesterday: String) -> Dictionary:
	var sdays: Dictionary = _skill(skill).get("days", {})
	var attempts := 0
	var ok := 0
	for d in [day, yesterday]:
		var dd: Dictionary = sdays.get(d, {})
		attempts += int(dd.get("attempts", 0))
		ok += int(dd.get("ok", 0))
	return {"attempts": attempts, "ok": ok}


func _merged_mistakes(day: String, yesterday: String) -> Array[Dictionary]:
	var counts := {}
	var metas := {}
	for d in [day, yesterday]:
		var dd: Dictionary = data.get("days", {}).get(d, {})
		var m: Dictionary = dd.get("mistakes", {})
		var meta: Dictionary = dd.get("mistake_meta", {})
		for k in m.keys():
			var key := str(k)
			counts[key] = int(counts.get(key, 0)) + int(m[k])
			if not metas.has(key) and meta.has(k) and (meta[k] as Dictionary).size() > 0:
				metas[key] = meta[k]
	var keys := counts.keys()
	keys.sort_custom(func(a, b) -> bool:
		if int(counts[a]) != int(counts[b]):
			return int(counts[a]) > int(counts[b])
		return str(a) < str(b))
	var out: Array[Dictionary] = []
	for i in mini(30, keys.size()):
		var key := str(keys[i])
		var meta: Dictionary = metas.get(key, {})
		var step := str(meta.get("step", ""))
		var skill := str(meta.get("skill", ""))
		out.append({
			"char": str(meta.get("char", "")),
			"pinyin": str(meta.get("pinyin", "")),
			"step": step,
			"step_name": str(STEP_NAMES.get(step, step)),
			"correct": str(meta.get("correct", "")),
			"chosen": str(meta.get("chosen", "")),
			"skill": skill,
			"skill_name": str(SKILL_NAMES.get(skill, skill)),
			"count": int(counts[key]),
		})
	return out


## 到期（due_day <= limit_day 且 mastery < 4）的字，按 mastery 升序、错误数降序
func _review_pool(limit_day: String) -> Array:
	var arr: Array = []
	for c in data.get("items", {}).keys():
		var it: Dictionary = data["items"][c]
		var due := str(it.get("due_day", ""))
		if not due.is_empty() and due <= limit_day and int(it.get("mastery", 0)) < 4:
			arr.append({"char": str(c), "mastery": int(it.get("mastery", 0)),
					"errors": int(it.get("errors", 0))})
	arr.sort_custom(func(a, b) -> bool:
		if int(a.mastery) != int(b.mastery):
			return int(a.mastery) < int(b.mastery)
		if int(a.errors) != int(b.errors):
			return int(a.errors) > int(b.errors)
		return str(a.char) < str(b.char))
	return arr


func _review_chars(limit_day: String, max_n: int) -> Array[String]:
	var out: Array[String] = []
	var pool := _review_pool(limit_day)
	for i in mini(max_n, pool.size()):
		out.append(str(pool[i].char))
	return out


func _week(day: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(6, -1, -1):
		var d := _add_days(day, -i)
		var dd: Dictionary = data.get("days", {}).get(d, {})
		var label := d
		var p := d.split("-")
		if p.size() >= 3:
			label = "%s-%s" % [p[1], p[2]]
		out.append({"day": label, "questions": int(dd.get("questions", 0)),
				"seconds": int(dd.get("seconds", 0))})
	return out


## 家长三行总结
func _summary_lines(day: String, yesterday: String, tomorrow: String, today_stats: Dictionary) -> Dictionary:
	var lines := {}
	# —— 今天 ——
	var questions := int(today_stats.get("questions", 0))
	var sessions := int(today_stats.get("sessions", 0))
	var judgments := int(today_stats.get("judgments", 0))
	var rate := float(today_stats.get("first_try_rate", -1.0))
	if questions <= 0:
		lines["today"] = "今天还没有练习。"
	elif rate < 0.0:
		lines["today"] = "今天：%d 局，拼读 %d 个字。" % [sessions, questions]
	else:
		lines["today"] = "今天：%d 局，拼读 %d 个字，共 %d 次判断，一次答对率 %d%%。" % [
			sessions, questions, judgments, int(round(rate * 100.0))]
	# —— 最弱 ——
	var weakest := ""
	var weakest_attempts := 0
	var weakest_ok := 0
	var weakest_rate := 2.0
	for s in SKILLS:
		var skill := str(s)
		if skill == "other":
			continue
		var info := _skill_two_days(skill, day, yesterday)
		if int(info.attempts) <= 0:
			continue
		var r := float(info.ok) / float(info.attempts)
		if weakest.is_empty() or r < weakest_rate:
			weakest = skill
			weakest_attempts = int(info.attempts)
			weakest_ok = int(info.ok)
			weakest_rate = r
	# other 仅当比其余都低才入选
	var other_info := _skill_two_days("other", day, yesterday)
	if int(other_info.attempts) > 0:
		var other_rate := float(other_info.ok) / float(other_info.attempts)
		if weakest.is_empty():
			weakest = "other"
			weakest_attempts = int(other_info.attempts)
			weakest_ok = int(other_info.ok)
			weakest_rate = other_rate
		elif other_rate < weakest_rate:
			weakest = "other"
			weakest_attempts = int(other_info.attempts)
			weakest_ok = int(other_info.ok)
			weakest_rate = other_rate
	if weakest.is_empty():
		lines["weakest"] = "还没有足够的记录，先练一局看看。"
	else:
		var missing := weakest_attempts - weakest_ok
		# "其他"对家长没有信息量，用"零散的小错"代替技能名
		var display_name := str(SKILL_NAMES.get(weakest, weakest))
		if weakest == "other":
			display_name = "零散的小错"
		lines["weakest"] = "最弱：%s —— 一次答对率 %d%%（%d 次里错 %d 次）。常错：%s。" % [
			display_name, int(round(weakest_rate * 100.0)),
			weakest_attempts, missing, _common_mistakes_text(weakest, day, yesterday)]
	# —— 明天 ——
	var review := _review_chars(tomorrow, 99)
	var focus := _focus_skills(2, day, yesterday)
	var head := ""
	if review.size() > 0:
		var shown: Array[String] = []
		for i in mini(5, review.size()):
			shown.append(review[i])
		var list_str := "、".join(shown)
		if review.size() > 5:
			list_str += "…"
		head = "先复习 %d 个字（%s）" % [review.size(), list_str]
	else:
		head = "暂无待复习的字"
	var tail := ""
	if focus.size() >= 2:
		tail = "重点练 %s 和 %s。" % [str(SKILL_NAMES.get(focus[0], focus[0])), str(SKILL_NAMES.get(focus[1], focus[1]))]
	elif focus.size() == 1:
		tail = "重点练 %s。" % str(SKILL_NAMES.get(focus[0], focus[0]))
	else:
		tail = "继续保持，暂时没有明显的弱项。"
	lines["tomorrow"] = "明天：%s，%s" % [head, tail]
	return lines


## 家长可读的错误值：tone 步骤显示声调名；mark 步骤显示 base 中对应下标的字母（越界/缺 base 退回原样）
func _display_value(step: String, value: Variant, item: Dictionary) -> String:
	if step == "tone":
		var tone_name := str(TONE_NAMES.get(_to_int(value), ""))
		return tone_name if not tone_name.is_empty() else str(value)
	if step == "mark":
		var base := str(item.get("base", ""))
		var idx := _to_int(value)
		if not base.is_empty() and idx >= 0 and idx < base.length():
			return base.substr(idx, 1)
	return str(value)


## 某技能下常错的字（按次数取前 2），如 "诗→si、四→shi"
func _common_mistakes_text(skill: String, day: String, yesterday: String) -> String:
	var by_char := {}
	for d in [day, yesterday]:
		var dd: Dictionary = data.get("days", {}).get(d, {})
		var m: Dictionary = dd.get("mistakes", {})
		var meta: Dictionary = dd.get("mistake_meta", {})
		for k in m.keys():
			var key := str(k)
			var mm: Dictionary = meta.get(key, {})
			if str(mm.get("skill", "")) != skill:
				continue
			var ch := str(mm.get("char", ""))
			if not by_char.has(ch):
				by_char[ch] = {"count": 0, "chosen": str(mm.get("chosen", "")), "chosen_count": 0}
			by_char[ch].count += int(m[k])
			if int(m[k]) > int(by_char[ch].chosen_count):
				by_char[ch].chosen = str(mm.get("chosen", ""))
				by_char[ch].chosen_count = int(m[k])
	if by_char.is_empty():
		return "暂无"
	var chars := by_char.keys()
	chars.sort_custom(func(a, b) -> bool:
		if int(by_char[a].count) != int(by_char[b].count):
			return int(by_char[a].count) > int(by_char[b].count)
		return str(a) < str(b))
	var parts: Array[String] = []
	for i in mini(2, chars.size()):
		parts.append("%s→%s" % [str(chars[i]), str(by_char[chars[i]].chosen)])
	return "、".join(parts)


## 重点练习技能：最近两天（今天、昨天）至少错过 1 次的技能（排除 other），
## 按两天错误次数降序 → need 降序 → SKILLS 顺序；没有候选时返回空
func _focus_skills(n: int, day: String, yesterday: String) -> Array[String]:
	var arr: Array = []
	for s in SKILLS:
		var skill := str(s)
		if skill == "other":
			continue
		var info := _skill_two_days(skill, day, yesterday)
		var errors := int(info.attempts) - int(info.ok)
		if errors <= 0:
			continue
		arr.append({"skill": skill, "errors": errors, "need": need(skill)})
	arr.sort_custom(func(a, b) -> bool:
		if int(a.errors) != int(b.errors):
			return int(a.errors) > int(b.errors)
		if float(a.need) != float(b.need):
			return float(a.need) > float(b.need)
		return SKILLS.find(str(a.skill)) < SKILLS.find(str(b.skill)))
	var out: Array[String] = []
	for i in mini(n, arr.size()):
		out.append(str(arr[i].skill))
	return out


# ---------- 内部：类型容错 ----------

static func _to_int(v: Variant) -> int:
	if v is int:
		return v
	if v is float:
		return int(v)
	if v is String:
		return int(v)
	if v is bool:
		return 1 if v else 0
	return 0


static func _to_counts(v: Variant) -> Dictionary:
	var out := {}
	if v is Dictionary:
		for k in v.keys():
			out[str(k)] = _to_int(v[k])
	return out


static func _to_meta(v: Variant) -> Dictionary:
	var out := {}
	if v is Dictionary:
		for k in v.keys():
			var entry: Variant = v[k]
			if entry is Dictionary:
				var e: Dictionary = entry
				out[str(k)] = {
					"char": str(e.get("char", "")),
					"pinyin": str(e.get("pinyin", "")),
					"step": str(e.get("step", "")),
					"correct": str(e.get("correct", "")),
					"chosen": str(e.get("chosen", "")),
					"skill": str(e.get("skill", "")),
				}
	return out


static func _to_int_array(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for x in v:
			out.append(_to_int(x))
	return out


static func _to_str_array(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for x in v:
			out.append(str(x))
	return out
