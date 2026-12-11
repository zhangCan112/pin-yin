extends SceneTree
## 结算 + 家长报告 画面预览（截图用）。
## 运行：godot --script res://tests/ui/screens_preview.gd -- --save=test --out=<绝对路径>
## 注入演示学习数据 → 结算画面（1280×720 / 1024×768 各一张）→
## 家长报告（顶部 / 底部 / 4:3 各一张）→ 退出。

var _out := "E:/pinyin-game/build/smoke"
var _frames := 0
var _phase := 0
var _started := false
var _screen: Control = null
var _scroll: ScrollContainer = null

## 题库缺失时的兜底条目（仅演示用）
const FALLBACK_ITEMS := {
	"诗": {"base": "shi", "pinyin": "shī", "tone": 2, "word": "古诗"},
	"四": {"base": "si", "pinyin": "sì", "tone": 4, "word": "四季"},
	"是": {"base": "shi", "pinyin": "shì", "tone": 4, "word": "是的"},
	"马": {"base": "ma", "pinyin": "mǎ", "tone": 3, "word": "小马"},
	"家": {"base": "jia", "pinyin": "jiā", "tone": 1, "word": "回家"},
	"去": {"base": "qu", "pinyin": "qù", "tone": 4, "word": "回去"},
	"水": {"base": "shui", "pinyin": "shuǐ", "tone": 3, "word": "喝水"},
	"月": {"base": "yue", "pinyin": "yuè", "tone": 4, "word": "月亮"},
	"牛": {"base": "niu", "pinyin": "niú", "tone": 2, "word": "小牛"},
	"绿": {"base": "lü", "pinyin": "lǜ", "tone": 1, "word": "绿色"},
	"花": {"base": "hua", "pinyin": "huā", "tone": 1, "word": "花朵"},
	"鸟": {"base": "niao", "pinyin": "niǎo", "tone": 3, "word": "小鸟"},
	"天": {"base": "tian", "pinyin": "tiān", "tone": 1, "word": "天空"},
}


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="):
			_out = s.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	get_root().theme = AppTheme.build_theme()
	_report_assets()
	process_frame.connect(_tick)


func _tick() -> void:
	if not _started:
		_started = true
		_seed_data()
		_show_results()
		return
	_frames += 1
	match _phase:
		0:
			if _frames >= 45:
				_snap("results.png")
				DisplayServer.window_set_size(Vector2i(1024, 768))
				_next()
		1:
			if _frames >= 45:
				_snap("results_4x3.png")
				DisplayServer.window_set_size(Vector2i(1280, 720))
				_swap_to_parent()
				_next()
		2:
			if _frames >= 45:
				_snap("parent_top.png")
				if _scroll != null:
					_scroll.scroll_vertical = 1000000
				_next()
		3:
			if _frames >= 20:
				_snap("parent_bottom.png")
				if _scroll != null:
					_scroll.scroll_vertical = 0
				DisplayServer.window_set_size(Vector2i(1024, 768))
				_next()
		4:
			if _frames >= 45:
				_snap("parent_4x3.png")
				print("[screens_preview] 完成")
				quit(0)


func _next() -> void:
	_phase += 1
	_frames = 0


func _snap(file_name: String) -> void:
	var img := get_root().get_texture().get_image()
	if img == null:
		push_error("[screens_preview] 截图失败：画面镜像为空")
		return
	var path := _out.path_join(file_name)
	img.save_png(path)
	print("[screens_preview] 已保存 ", path, "  ", img.get_size())


func _app() -> Node:
	return get_root().get_node_or_null("App")


func _report_assets() -> void:
	print("[screens_preview] ui 字体: ", "资源字体" if AppTheme.font_ui() != ThemeDB.fallback_font else "内置回退（assets/fonts 未就绪）")
	print("[screens_preview] kai 字体: ", "资源字体" if AppTheme.font_kai() != ThemeDB.fallback_font else "内置回退")
	var found := 0
	for nm in UiIcons.NAMES:
		if UiIcons.get_icon(nm) != null:
			found += 1
	print("[screens_preview] 图标: ", found, "/", UiIcons.NAMES.size(), " 可用（缺失时画简单形状）")


# ---------- 演示数据 ----------

func _seed_data() -> void:
	var app := _app()
	if app == null:
		push_warning("[screens_preview] 找不到 /root/App，跳过数据注入")
		return
	var today := str(app.call("today"))
	var fresh := LearnerModel.new()
	app.set("learner", fresh)  # 用全新模型，避免旧存档干扰
	for e in [
		{"res": _res(_item_of(app, "诗"), [
			_plan("whole", ["retroflex"], "shi", false, "si", "retroflex"),
			_plan("tone", ["tone"], 2, false, 3, "tone"),
			_plan("mark", ["mark"], 2)]), "day": today},
		{"res": _res(_item_of(app, "四"), [
			_plan("initial", ["retroflex"], "s"),
			_plan("final", [], "i"),
			_plan("tone", ["tone"], 4, false, 1, "tone"),
			_plan("mark", ["mark"], 1)]), "day": today},
		{"res": _res(_item_of(app, "是"), [
			_plan("whole", ["retroflex"], "shi", false, "si", "retroflex"),
			_plan("tone", ["tone"], 4),
			_plan("mark", ["mark"], 2)]), "day": today},
		{"res": _res(_item_of(app, "马"), [
			_plan("initial", ["mirror"], "m"),
			_plan("final", [], "a"),
			_plan("tone", ["tone"], 3),
			_plan("mark", ["mark"], 1)]), "day": today},
		{"res": _res(_item_of(app, "家"), [
			_plan("initial", ["mirror"], "j"),
			_plan("final", [], "ia"),
			_plan("tone", ["tone"], 1),
			_plan("mark", ["mark"], 2)]), "day": today},
		{"res": _res(_item_of(app, "水"), [
			_plan("initial", ["retroflex"], "sh"),
			_plan("final", ["mirror"], "ui"),
			_plan("tone", ["tone"], 3),
			_plan("mark", ["mark"], 2, false, 1, "mark")]), "day": today},
		{"res": _res(_item_of(app, "月"), [
			_plan("whole", ["rule"], "yue"),
			_plan("tone", ["tone"], 4),
			_plan("mark", ["mark"], 2)]), "day": today},
		{"res": _res(_item_of(app, "牛"), [
			_plan("initial", ["mirror"], "n"),
			_plan("final", ["mirror"], "iu"),
			_plan("tone", ["tone"], 2, false, 4, "tone"),
			_plan("mark", ["mark"], 2)]), "day": today},
		{"res": _res(_item_of(app, "绿"), [
			_plan("initial", ["mirror"], "l"),
			_plan("final", ["rule"], "ü"),
			_plan("tone", ["tone"], 1),
			_plan("mark", ["mark"], 1)]), "day": today},
		{"res": _res(_item_of(app, "去"), [
			_plan("initial", ["mirror"], "q"),
			_plan("final", ["rule"], "ü"),
			_plan("tone", ["tone"], 4),
			_plan("mark", ["mark"], 1)]), "day": today},
		{"res": _res(_item_of(app, "马"), [
			_plan("initial", ["mirror"], "m"),
			_plan("final", [], "a"),
			_plan("tone", ["tone"], 3),
			_plan("mark", ["mark"], 1)]), "day": _day_offset(-1)},
		{"res": _res(_item_of(app, "四"), [
			_plan("initial", ["retroflex"], "s", false, "sh", "retroflex"),
			_plan("final", [], "i"),
			_plan("tone", ["tone"], 4),
			_plan("mark", ["mark"], 1)]), "day": _day_offset(-1)},
		{"res": _res(_item_of(app, "水"), [
			_plan("initial", ["retroflex"], "sh"),
			_plan("final", ["mirror"], "ui"),
			_plan("tone", ["tone"], 3),
			_plan("mark", ["mark"], 2)]), "day": _day_offset(-1)},
		{"res": _res(_item_of(app, "是"), [
			_plan("whole", ["retroflex"], "shi"),
			_plan("tone", ["tone"], 4),
			_plan("mark", ["mark"], 2)]), "day": _day_offset(-1)},
		{"res": _res(_item_of(app, "家"), [
			_plan("initial", ["mirror"], "j"),
			_plan("final", [], "ia"),
			_plan("tone", ["tone"], 1),
			_plan("mark", ["mark"], 2)]), "day": _day_offset(-3)},
		{"res": _res(_item_of(app, "月"), [
			_plan("whole", ["rule"], "yue"),
			_plan("tone", ["tone"], 4),
			_plan("mark", ["mark"], 2)]), "day": _day_offset(-3)},
	]:
		fresh.record_question(e.res, e.day)
	fresh.record_session_end(today, 300)
	fresh.record_session_end(_day_offset(-1), 240)
	fresh.record_session_end(_day_offset(-3), 180)
	print("[screens_preview] 演示数据已注入（今天 10 题 / 昨天 4 题 / 3 天前 2 题）")


func _item_of(app: Node, c: String) -> Dictionary:
	var bank: Variant = app.get("bank")
	if bank != null and bank.has_method("get_item"):
		var it: Dictionary = bank.call("get_item", c)
		if not it.is_empty():
			return it
	var fb: Dictionary = FALLBACK_ITEMS.get(c, {})
	return {"char": c, "base": str(fb.get("base", "")), "pinyin": str(fb.get("pinyin", "")),
			"tone": int(fb.get("tone", 1)), "word": str(fb.get("word", "")), "type": "normal",
			"initial": "", "medial": "", "final": "", "whole": "", "mark_index": 0, "tags": []}


## 一个步骤的计划：ok=false 时 wrong 为选错的值，skill 为该错误的技能
func _plan(step: String, skills: Array, correct: Variant, ok := true,
		wrong: Variant = null, skill := "") -> Dictionary:
	return {"step": step, "skills": skills, "correct": correct, "ok": ok,
			"wrong": wrong, "skill": skill}


## 按 §4.6 的 result() 结构手工构造结果（只错一次的步骤记 1 个错误）
func _res(item: Dictionary, plans: Array) -> Dictionary:
	var steps: Array = []
	var err_log: Array = []
	var ok_skills: Array[String] = []
	var errors := 0
	for p_v in plans:
		var p: Dictionary = p_v
		var ok := bool(p.get("ok", true))
		var e := 0 if ok else 1
		errors += e
		steps.append({
			"step": str(p.get("step", "")),
			"ok": ok,
			"errors": e,
			"skills": p.get("skills", []),
			"correct": p.get("correct", null),
			"first_wrong": null if ok else p.get("wrong", null),
		})
		if ok:
			for s in p.get("skills", []):
				var ss := str(s)
				if not ss.is_empty() and not ok_skills.has(ss):
					ok_skills.append(ss)
		else:
			var skill_id := str(p.get("skill", ""))
			if skill_id.is_empty():
				var sk_arr: Array = p.get("skills", [])
				skill_id = "other" if sk_arr.is_empty() else str(sk_arr[0])
			err_log.append({"step": str(p.get("step", "")), "correct": p.get("correct", null),
					"chosen": p.get("wrong", null), "skill": skill_id})
	return {
		"char": str(item.get("char", "")), "item": item, "listen": false, "revealed": false,
		"clean": errors == 0, "errors": errors, "steps": steps,
		"skills_ok": ok_skills, "error_log": err_log,
	}


func _char_entry(app: Node, c: String, errors: int) -> Dictionary:
	var it := _item_of(app, c)
	return {"char": c, "pinyin": str(it.get("pinyin", "")), "word": str(it.get("word", "")),
			"errors": errors, "clean": errors == 0}


## 手工构造的结算 summary：13 张字卡，其中 4 张带错
func _fake_summary(app: Node, today: String) -> Dictionary:
	var chars: Array = []
	var specs := [["诗", 2], ["四", 1], ["是", 1], ["水", 1], ["牛", 1],
			["马", 0], ["家", 0], ["去", 0], ["月", 0], ["绿", 0],
			["花", 0], ["鸟", 0], ["天", 0]]
	for sp in specs:
		chars.append(_char_entry(app, str(sp[0]), int(sp[1])))
	return {
		"won": true, "reason": "victory",
		"questions": 13, "clean": 9, "errors": 5, "judgments": 66,
		"first_try_rate": 1.0 - 5.0 / 66.0,
		"stars": 3, "best_streak": 6, "shots": 13, "defeats": 0, "seconds": 245,
		"chars": chars,
		"weak_skills": ["retroflex", "tone", "mark"],
		"day": today, "sessions_today": 2, "daily_target": 2, "daily_done": true,
	}


# ---------- 画面切换 ----------

func _show_results() -> void:
	var app := _app()
	var today := str(app.call("today")) if app != null else ""
	_screen = ResultsScreen.new()
	_screen.name = "PreviewResults"
	get_root().add_child(_screen)
	_screen.open(_fake_summary(app, today))


func _swap_to_parent() -> void:
	if _screen != null and is_instance_valid(_screen):
		get_root().remove_child(_screen)
		_screen.queue_free()
	_screen = null
	_scroll = null
	_screen = ParentScreen.new()
	_screen.name = "PreviewParent"
	get_root().add_child(_screen)
	_screen.open({"back": "results"})
	_scroll = _screen.find_child("ParentScroll", true, false) as ScrollContainer


## 本地日期 + offset 天（演示数据用）
func _day_offset(offset: int) -> String:
	var now := Time.get_unix_time_from_system()
	var dt := Time.get_datetime_dict_from_unix_time(int(now) + offset * 86400)
	return "%04d-%02d-%02d" % [int(dt.year), int(dt.month), int(dt.day)]
