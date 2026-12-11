extends Node
## 冒烟测试驱动（TECH_SPEC_B §7.2）。--smoke 时由 App 挂到根节点。
## 用真实画面 + act_* API 驱动 12 个步骤并截图；两处 UI 接线用合成鼠标点击验证。
## 结束写 <out>/report.json，打印 SMOKE DONE steps=N errors=M，退出码 0/1。

const MAIN_TIMEOUT := 20.0
const STEP_TIMEOUT := 20.0

var out_dir := "E:/pinyin-game/build/smoke"
var cap: Logger = null
var steps_done := 0
var failed_steps: Array[String] = []
var _start_ms := 0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="):
			out_dir = s.substr(6)
	DirAccess.make_dir_recursive_absolute(out_dir)
	_start_ms = Time.get_ticks_msec()
	_run()


func _run() -> void:
	# 脚本错误捕获（插件自带）
	var cap_v: Variant = load("res://addons/godot_ai/testing/script_error_capture.gd")
	if cap_v is GDScript:
		cap = (cap_v as GDScript).new()
		OS.add_logger(cap)
		cap.begin_capture()

	print("[smoke] 输出目录: ", out_dir)

	# —— 步骤 1/2：标题 + 4:3 标题 ——
	if not await wait_until(_main_ready, MAIN_TIMEOUT):
		_fail("01_title", "Main/current 未就绪")
		_finish()
		return
	await frames(10)
	if not await try_snap("01_title.png", "01_title"):
		_finish()
		return
	await set_window(Vector2i(1024, 768))
	if not await try_snap("02_title_4x3.png", "02_title_4x3"):
		_finish()
		return
	await set_window(Vector2i(1280, 720))

	# —— 步骤 3：真实点击"开始战斗" → 第 1 题 ——
	var start_btn := await _start_button()
	if start_btn == null:
		_fail("03_battle_initial", "标题页没有 start_button")
		_finish()
		return
	print("[smoke] 真实点击 开始战斗 @ ", start_btn.get_global_rect().get_center())
	await real_click(start_btn.get_global_rect().get_center())
	if not await wait_until(_battle_ready, MAIN_TIMEOUT):
		_fail("03_battle_initial", "点击开始后未进入战斗/第一题未就绪")
		_finish()
		return
	steps_done += 1
	await frames(6)
	await snap("03_battle_initial.png")

	# —— 步骤 4：故意点错声母（真实点击接线已在步骤 3 验证） ——
	if not await _step_wrong_initial():
		_finish()
		return

	# —— 步骤 5：答对到标调完成 ——
	var bs := _battle()
	if bs == null or not await _answer_current(bs):
		_fail("05_battle_ready", "答题循环未就绪")
		_finish()
		return
	if not bs.flow.ready_to_fire:
		_fail("05_battle_ready", "答完所有步骤仍未 ready_to_fire")
		_finish()
		return
	await frames(4)
	await snap("05_battle_ready.png")
	steps_done += 1

	# —— 步骤 6：开炮 ——
	bs.act_attack()
	await frames(12)
	await snap("06_battle_fire.png")
	steps_done += 1
	if not await wait_until(_battle_idle, STEP_TIMEOUT):
		_fail("06_battle_fire", "开炮后未恢复可点")
		_finish()
		return

	# —— 步骤 7：打完第 1 关 → 新敌人入场 ——
	if not await _step_wave2():
		_finish()
		return

	# —— 步骤 8：坦克被毁 → 修坦克层 ——
	if not await _step_repair():
		_finish()
		return

	# —— 步骤 9：4:3 战斗画面 ——
	await set_window(Vector2i(1024, 768))
	if not await try_snap("09_battle_4x3.png", "09_battle_4x3"):
		_finish()
		return
	await set_window(Vector2i(1280, 720))

	# —— 步骤 13–18：四种题型 + 听音题 ——
	if not await _step_question_types():
		_finish()
		return

	# —— 步骤 10：快速通关 → 结算 ——
	if not await _step_fast_win():
		_finish()
		return

	# —— 步骤 11/12：家长报告 → 回标题 ——
	var app := get_node_or_null(^"/root/App")
	if app != null and app.has_method("request_screen"):
		app.call("request_screen", "parent", {"back": "results"})
		await frames(20)
		await snap("11_parent.png")
		steps_done += 1
		app.call("request_screen", "title", {})
		await frames(20)
		await snap("12_title_again.png")
		steps_done += 1
	else:
		_fail("11_parent", "App 不可用")

	_finish()


# ============================================================
# 等待条件（方法而非内联 lambda，规避 GDScript 多行 lambda 传参的解析坑）
# ============================================================

func _main_ready() -> bool:
	var m := get_node_or_null(^"/root/Main")
	return m != null and m.current != null and is_instance_valid(m.current)


func _battle() -> Node:
	var m := get_node_or_null(^"/root/Main")
	if m != null and m.current != null and is_instance_valid(m.current) \
			and (m.current as Node).has_method("act_attack"):
		return m.current
	return null


func _battle_ready() -> bool:
	var b := _battle()
	return b != null and not b.is_busy() and not (b.current_question() as Dictionary).is_empty()


func _battle_idle() -> bool:
	var b := _battle()
	return b != null and not b.is_busy()


func _wave2_done() -> bool:
	var b := _battle()
	return b != null and not b.is_busy() and b.battle != null and b.battle.enemy_index >= 1


func _repair_shown() -> bool:
	var b := _battle()
	return b != null and b.repair_overlay != null and is_instance_valid(b.repair_overlay)


func _repair_closed() -> bool:
	var b := _battle()
	return b == null or b.repair_overlay == null or not is_instance_valid(b.repair_overlay)


func _results_shown() -> bool:
	var m := get_node_or_null(^"/root/Main")
	return m != null and m.current != null and is_instance_valid(m.current) \
			and not (m.current as Node).has_method("act_attack")


# ============================================================
# 步骤实现
# ============================================================

## 故意点错声母；零声母字先答对换下一题（最多试 3 次）
func _step_wrong_initial() -> bool:
	var attempts := 0
	while attempts < 3 and _battle() != null:
		attempts += 1
		var bs := _battle()
		var q: Dictionary = bs.current_question()
		var correct := str(q.get("correct", {}).get("initial", "_"))
		if correct == "_":
			break
		if correct == "":
			# 零声母：跳过本题（答对开炮，换下一题再试）
			print("[smoke] 零声母字，先答对换下一题")
			if not await _answer_current(bs):
				_fail("04_battle_wrong", "零声母题未答完")
				return false
			bs.act_attack()
			if not await wait_until(_battle_ready, STEP_TIMEOUT):
				_fail("04_battle_wrong", "换题超时")
				return false
			continue
		var wrong := ""
		for v in (q.get("options", {}).get("initial", []) as Array):
			if str(v) != correct:
				wrong = str(v)
				break
		if wrong == "":
			break
		var r: Dictionary = bs.act_choose(wrong)
		if bool(r.get("ignored", true)):
			_fail("04_battle_wrong", "答错输入被忽略")
			return false
		await frames(20)
		await snap("04_battle_wrong.png")
		steps_done += 1
		return true
	_fail("04_battle_wrong", "找不到可答错的声母题")
	return false


## 打完第 1 关：敌人血量设 1 → 答对当前题 → 开炮 → 等新敌人入场
func _step_wave2() -> bool:
	var bs := _battle()
	if bs == null:
		_fail("07_wave2", "战斗画面丢失")
		return false
	bs.debug_set_enemy_hp(1)
	if not await _answer_current(bs):
		_fail("07_wave2", "答题循环未就绪")
		return false
	bs.act_attack()
	if not await wait_until(_wave2_done, STEP_TIMEOUT):
		_fail("07_wave2", "换关超时")
		return false
	await frames(4)
	await snap("07_wave2.png")
	steps_done += 1
	return true


## 坦克被毁 → 修坦克层 → 真实点击"修好坦克，继续"
func _step_repair() -> bool:
	var bs := _battle()
	if bs == null:
		_fail("08_defeat_overlay", "战斗画面丢失")
		return false
	bs.debug_set_player_hp(10)
	var q: Dictionary = bs.current_question()
	var step := str(bs.current_step())
	var wrong: Variant = _wrong_value(q, step)
	if wrong == null:
		_fail("08_defeat_overlay", "当前步骤没有可答错的选项（step=%s）" % step)
		return false
	if step == "mark":
		bs.act_place_mark(int(wrong))
	else:
		bs.act_choose(wrong)
	if not await wait_until(_repair_shown, STEP_TIMEOUT):
		_fail("08_defeat_overlay", "修坦克层未出现")
		return false
	await frames(4)
	await snap("08_defeat_overlay.png")
	steps_done += 1
	# 真实点击"修好坦克，继续"
	var btn: Control = bs.repair_button
	if btn == null or not is_instance_valid(btn):
		_fail("08_defeat_overlay", "找不到修坦克按钮")
		return false
	print("[smoke] 真实点击 修好坦克 @ ", btn.get_global_rect().get_center())
	await real_click(btn.get_global_rect().get_center())
	if not await wait_until(_repair_closed, STEP_TIMEOUT):
		_fail("08_defeat_overlay", "点击修复后遮罩未关闭")
		return false
	return true


## 快速通关：敌血 1 → 答对 → 开炮，循环直到进入结算画面
func _step_fast_win() -> bool:
	var loops := 0
	while loops < 30 and _battle() != null:
		loops += 1
		var bs := _battle()
		bs.debug_set_enemy_hp(1)
		if not await wait_until(_battle_ready, STEP_TIMEOUT):
			break
		bs = _battle()
		if bs == null:
			break
		if not await _answer_current(bs):
			break
		bs.act_attack()
		# 等待：或战斗画面结束（进结算），或恢复可点（换关/下一题）
		await wait_until(_battle_idle_or_gone, STEP_TIMEOUT)
	if not await wait_until(_results_shown, STEP_TIMEOUT):
		_fail("10_results", "未进入结算画面")
		return false
	if not _results_shown():
		_fail("10_results", "30 次循环后仍在战斗画面")
		return false
	await frames(20)
	await snap("10_results.png")
	steps_done += 1
	return true


## 四种题型 + 听音题：debug_load_question 装题 → 等 10 帧 → 截图；
## 三拼题用真实点击选介母，听音题用真实点击「看字」
func _step_question_types() -> bool:
	# 三拼（家 jiā：j + i + a）
	if not await _load_and_snap("家", false, "13_three_part_medial.png", "13_three_part_medial"):
		return false
	var bs := _battle()
	if bs == null:
		_fail("14_three_part_final", "战斗画面丢失")
		return false
	# 先答对声母，介母列才会激活可点
	var q: Dictionary = bs.current_question()
	bs.act_choose(q.get("correct", {}).get("initial"))
	await frames(4)
	var pt: Vector2 = bs.panel.debug_tap_point("medial", "i")
	if pt == Vector2.INF:
		_fail("14_three_part_final", "找不到介母 i 瓦片")
		return false
	print("[smoke] 真实点击 介母 i @ ", pt)
	await real_click(pt)
	await frames(10)
	var picked: Dictionary = (bs.flow.snapshot() as Dictionary).get("picked", {})
	if not picked.has("medial"):
		_fail("14_three_part_final", "点击介母 i 未被接受")
		return false
	await snap("14_three_part_final.png")
	steps_done += 1
	# 整体认读 / 零声母 / 听音
	if not await _load_and_snap("诗", false, "15_whole.png", "15_whole"):
		return false
	if not await _load_and_snap("耳", false, "16_zero.png", "16_zero"):
		return false
	if not await _load_and_snap("马", true, "17_listen.png", "17_listen"):
		return false
	# 听音题：真实点击「看字」
	bs = _battle()
	if bs == null:
		_fail("18_listen_revealed", "战斗画面丢失")
		return false
	var reveal_btn: Control = bs.stage.reveal_button()
	if reveal_btn == null or not is_instance_valid(reveal_btn) or not reveal_btn.visible:
		_fail("18_listen_revealed", "找不到「看字」按钮")
		return false
	print("[smoke] 真实点击 看字 @ ", reveal_btn.get_global_rect().get_center())
	await real_click(reveal_btn.get_global_rect().get_center())
	await frames(10)
	await snap("18_listen_revealed.png")
	steps_done += 1
	# 轻量回归：听音题开场序列立即开始播放，且 2 秒后仍在播（提示句→字音 的排队生效）
	var b3 := _battle()
	var speech := get_node_or_null(^"/root/Speech")
	if b3 != null and speech != null:
		b3.debug_load_question("草", true)
		await frames(2)
		var speaking_now: bool = bool(speech.call("is_speaking"))
		await get_tree().create_timer(2.0).timeout
		var speaking_later: bool = bool(speech.call("is_speaking"))
		if not speaking_now or not speaking_later:
			_fail("18_listen_revealed",
					"听音题开场序列未按序播放（立即=%s，2秒后=%s）" % [speaking_now, speaking_later])
			return false
		print("[smoke] listen-opening-sequence OK (speaking now and after 2s)")
	return true


## 装填指定汉字的题目并截图
func _load_and_snap(char: String, listen: bool, file_name: String, step_name: String) -> bool:
	var bs := _battle()
	if bs == null:
		_fail(step_name, "战斗画面丢失")
		return false
	bs.debug_load_question(char, listen)
	await frames(10)
	var q: Dictionary = bs.current_question()
	if q.is_empty() or str(q.get("item", {}).get("char", "")) != char:
		_fail(step_name, "装题失败（%s）" % char)
		return false
	await snap(file_name)
	steps_done += 1
	return true


func _battle_idle_or_gone() -> bool:
	return _battle() == null or _battle().is_busy() == false


# ============================================================
# 工具
# ============================================================

## 把当前题答到 ready_to_fire（只补剩余步骤）
func _answer_current(bs: Node) -> bool:
	var guard := 0
	while guard < 12:
		guard += 1
		if bs.flow == null or bs.flow.ready_to_fire:
			return true
		var step := str(bs.current_step())
		if step == "":
			return bs.flow.ready_to_fire
		var q: Dictionary = bs.current_question()
		var correct: Variant = q.get("correct", {}).get(step)
		if step == "mark":
			bs.act_place_mark(int(correct))
		else:
			bs.act_choose(correct)
		await frames(2)
	return bs.flow.ready_to_fire


## 当前步骤的一个错误值（找不到返回 null；mark 用错误字母下标）
func _wrong_value(q: Dictionary, step: String) -> Variant:
	var correct: Variant = q.get("correct", {}).get(step)
	if step == "mark":
		var base := str(q.get("item", {}).get("base", ""))
		for i in base.length():
			if i != int(correct):
				return i
		return null
	var opts: Array = q.get("options", {}).get(step, [])
	for v in opts:
		if _same_value(v, correct):
			continue
		return v
	return null


func _same_value(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return int(a) == int(b)
	return str(a) == str(b)


func _start_button() -> Control:
	var m := get_node_or_null(^"/root/Main")
	if m == null or m.current == null:
		return null
	var btn: Control = m.current.get("start_button")
	if btn == null:
		btn = (m.current as Node).find_child("StartButton", true, false) as Control
	return btn


## 窗口尺寸切换（等待布局稳定）
func set_window(sz: Vector2i) -> void:
	DisplayServer.window_set_size(sz)
	await frames(12)


## 带步骤名登记的截图；失败记一步
func try_snap(file_name: String, step_name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null:
		_fail(step_name, "截图失败：画面为空")
		return false
	img.save_png(out_dir.path_join(file_name))
	print("[smoke] 已保存 ", out_dir.path_join(file_name), " ", img.get_size())
	steps_done += 1
	return true


func snap(file_name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null:
		print("[smoke] 截图失败（画面为空）: ", file_name)
		return
	img.save_png(out_dir.path_join(file_name))
	print("[smoke] 已保存 ", out_dir.path_join(file_name), " ", img.get_size())


## 合成鼠标点击（移动 + 按下 + 抬起）
func real_click(p: Vector2) -> void:
	var mv := InputEventMouseMotion.new()
	mv.position = p
	mv.global_position = p
	get_viewport().push_input(mv, true)
	await frames(1)
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = p
		ev.global_position = p
		get_viewport().push_input(ev, true)
		await frames(2)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## 条件等待；超时返回 false
func wait_until(cond: Callable, timeout := STEP_TIMEOUT) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(cond.call()):
			return true
		await get_tree().process_frame
	return bool(cond.call())


func _fail(step: String, why: String) -> void:
	if not failed_steps.has(step):
		failed_steps.append(step)
	print("[smoke] 步骤失败: ", step, " —— ", why)


func _finish() -> void:
	# 音频收尾：退出时仍在播放/持有 OGG 流会让 AudioServer 侧回放对象残留
	# （--verbose 显示残留的全是 OggPacketSequence / AudioStreamPlaybackOggVorbis）
	for svc_path in ["/root/Audio", "/root/Speech"]:
		var svc := get_node_or_null(NodePath(svc_path))
		if svc == null:
			continue
		if svc.has_method("stop_music"):
			svc.call("stop_music")
		if svc.has_method("stop"):
			svc.call("stop")
		for child in svc.get_children():
			if child is AudioStreamPlayer:
				(child as AudioStreamPlayer).stop()
				(child as AudioStreamPlayer).stream = null
	# 冲刷 deferred 删除与尚未触发的补间（3 帧），避免退出时残留
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var errs := PackedStringArray()
	if cap != null:
		errs = cap.end_capture()
		OS.remove_logger(cap)
		cap = null
	var err_list := []
	for e in errs:
		err_list.append(str(e))
	var questions := 0
	var app := get_node_or_null(^"/root/App")
	if app != null and app.get("last_summary") is Dictionary:
		questions = int((app.get("last_summary") as Dictionary).get("questions", 0))
	var elapsed := int(float(Time.get_ticks_msec() - _start_ms) / 1000.0)
	var report := {
		"steps": steps_done,
		"failed_steps": failed_steps,
		"errors": err_list,
		"questions": questions,
		"elapsed_s": elapsed,
	}
	var f := FileAccess.open(out_dir.path_join("report.json"), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
		f.close()
	print("[smoke] report.json → ", out_dir.path_join("report.json"))
	print("SMOKE DONE steps=%d errors=%d" % [steps_done, err_list.size()])
	get_tree().quit(0 if (failed_steps.is_empty() and err_list.is_empty()) else 1)
