class_name BattleScreen
extends BaseScreen
## 战斗画面（TECH_SPEC_B §5.2）：舞台 + 答题面板 + 答题流程 + 修坦克层 + 主页确认层。
## act_* 与真实点击走同一批内部函数；is_busy() 在开炮/换怪/修坦克层期间为 true。

var stage: BattleStage = null
var panel: AnswerPanel = null
var flow: QuestionFlow = null
var battle: BattleController = null

var repair_overlay: Control = null
var repair_button: Button = null

var _app: Node = null
var _speech: Node = null
var _hints: HintBuilder = null
var _question: Dictionary = {}
var _busy := false
var _tutorial := false
var _tutorial_known := false
var _last_step_spoken := ""
var _speech_pending := false     # 出题开场序列待发（由 _refresh 统一拼装并发出）
var _last_spoken_seq: Array = [] # 重听喇叭：本题最近一次"提示类"朗读的 entries（换题清空）
var _start_ms := 0
var _entering := false


func open(_payload: Dictionary) -> void:
	_app = get_node_or_null(^"/root/App")
	_speech = get_node_or_null(^"/root/Speech")
	# 舞台自己画背景，BaseScreen 建的背景移除
	if background != null and is_instance_valid(background):
		background.queue_free()
		background = null

	var config: Dictionary = {}
	var tables: Dictionary = {}
	if _app != null:
		var cfg_v: Variant = _app.get("config")
		if cfg_v is Dictionary:
			config = cfg_v
		if _app.has_method("battle_config"):
			var bc_v: Variant = _app.call("battle_config")
			if bc_v is Dictionary:
				config = bc_v
		var bank: Variant = _app.get("bank")
		if bank != null:
			var tb: Variant = bank.get("tables")
			if tb is Dictionary:
				tables = tb
	_hints = HintBuilder.new(tables)
	battle = BattleController.new(config)
	flow = QuestionFlow.new(_hints, ErrorClassifier.new(tables))
	_start_ms = Time.get_ticks_msec()

	_build()


func _build() -> void:
	stage = BattleStage.new()
	stage.name = "Stage"
	add_child(stage)
	stage.setup()
	stage.set_reduced_motion(reduced_motion())
	if _app != null and _app.has_method("get_setting"):
		stage.set_muted_icon(bool(_app.call("get_setting", "muted")))
	stage.home_pressed.connect(_on_home_pressed)
	stage.mute_pressed.connect(_on_mute_pressed)
	# 气泡喇叭：永远重播这个字的读音（听音可重播、不扣分）
	stage.replay_pressed.connect(_speak_item)
	stage.reveal_pressed.connect(_on_reveal)

	panel = AnswerPanel.new()
	panel.name = "Panel"
	add_child(panel)
	panel.setup()
	panel.set_reduced_motion(reduced_motion())
	panel.option_pressed.connect(_choose)
	panel.letter_tapped.connect(act_place_mark)
	panel.attack_pressed.connect(_on_attack)
	# 反馈条"重听"：重播最近一句提示
	panel.replay_pressed.connect(_replay_last_hint)

	_start_wave(0)
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method("play_music"):
		audio.call("play_music")


# ---------- 冒烟/自动化 API ----------

func current_question() -> Dictionary:
	return _question


func current_step() -> String:
	if flow == null:
		return ""
	return flow.current_step()


func act_choose(value: Variant) -> Dictionary:
	return _choose(flow.current_step(), value)


func act_place_mark(letter_index: int) -> Dictionary:
	var r := flow.place_mark(letter_index)
	_handle(r)
	return r


func act_attack() -> void:
	_on_attack()


func act_replay() -> void:
	_replay_last_hint()


## 反馈条"重听"：重播本题最近一次提示类朗读（听音题=提示+字音、
## 声调答错后=提示句+字音两遍）；还没有提示就重播字音
func _replay_last_hint() -> void:
	if not _last_spoken_seq.is_empty() and _speech != null \
			and _speech.has_method("speak_sequence"):
		_speech.call("speak_sequence", _last_spoken_seq.duplicate(true))
	else:
		_speak_item()


func act_reveal() -> void:
	if flow == null:
		return
	flow.revealed = true
	stage.set_char_hidden(false)


func is_busy() -> bool:
	return _busy or (repair_overlay != null and is_instance_valid(repair_overlay))


# ---------- 测试钩子 ----------

func debug_set_player_hp(hp: int) -> void:
	if battle == null:
		return
	battle.player_hp = clampi(hp, 0, battle.player_max_hp)
	stage.set_player_hp(battle.player_hp, battle.player_max_hp)


func debug_set_enemy_hp(hp: int) -> void:
	if battle == null:
		return
	battle.enemy_hp = clampi(hp, 0, _enemy_max_hp())
	stage.set_enemy_hp(battle.enemy_hp, _enemy_max_hp())


# ---------- 主流程 ----------

func _start_wave(index: int) -> void:
	_busy = true
	panel.set_busy(true)
	_entering = true
	var enemy := battle.current_enemy()
	stage.set_enemy(str(enemy.get("id", "zombie_king")), str(enemy.get("name", "僵尸王")), enemy)
	stage.set_wave(battle.enemy_index, battle.enemies.size(), str(enemy.get("name", "")))
	stage.set_enemy_hp(battle.enemy_hp, _enemy_max_hp())
	stage.set_player_hp(battle.player_hp, battle.player_max_hp)
	stage.set_charge(battle.wave_charge, battle.wave_charge_goal)
	stage.play_enemy_enter()
	await stage.enter_anim_done
	if not is_instance_valid(self) or stage == null:
		return
	_entering = false
	panel.set_busy(false)
	_busy = false
	_next_question()


func _next_question() -> void:
	var q_v: Variant = _app.call("next_question") if _app != null and _app.has_method("next_question") else {}
	var q: Dictionary = q_v if q_v is Dictionary else {}
	if q.is_empty():
		app_end_session("quit")
		return
	var sess: Variant = _app.get("session") if _app != null else null
	if sess != null:
		sess.set("wave", battle.enemy_index)
	_present_question(q)


## 展示一道题（真实出题与 debug_load_question 走同一路径）。
## 不直接 speak：开场序列（听题提示 + 字音 + 引导第一步提示）由结尾的 _refresh 统一发出。
func _present_question(q: Dictionary) -> void:
	_question = q
	flow.start(q)
	panel.setup_question(q)
	stage.show_question(q.get("item", {}) as Dictionary, bool(q.get("listen", false)))
	_last_spoken_seq = []
	if not _tutorial_known:
		_tutorial_known = true
		_tutorial = bool(_app.call("is_tutorial")) if _app != null and _app.has_method("is_tutorial") else false
		_last_step_spoken = ""
	_speech_pending = true
	_refresh()


## 冒烟辅助：直接装填指定汉字的题目（仅 is_busy() 为假时调用）
func debug_load_question(char: String, listen: bool = false) -> void:
	if is_busy() or _app == null:
		return
	var bank: Variant = _app.get("bank")
	if bank == null or not bank.has_method("get_item"):
		return
	var item: Dictionary = bank.call("get_item", char)
	if item.is_empty():
		return
	var rng: Variant = _app.get("rng")
	var factory := QuestionFactory.new(bank, rng)
	var q: Dictionary = factory.build(item, {}, listen)
	_present_question(q)


func _refresh() -> void:
	var snap := flow.snapshot()
	var hint_text := ""
	var step := flow.current_step()
	if step != "":
		var skills: Array = (_question.get("trap_skills", {}) as Dictionary).get(step, [])
		if step == "tone":
			skills = ["tone"]
		elif step == "mark":
			skills = ["mark"]
		# 主动提示：取脚手架等级最高的考查技能
		var learner: Variant = _app.get("learner") if _app != null else null
		var best := 0
		var best_skill := ""
		for s in skills:
			var lv := 0
			if learner != null and learner.has_method("scaffold"):
				lv = int(learner.call("scaffold", str(s)))
			if lv > best:
				best = lv
				best_skill = str(s)
		if best >= 1 and best_skill != "":
			var tip := _hints.proactive_tip(best_skill, step, best)
			if not tip.is_empty():
				hint_text = str(tip.get("text", ""))
	panel.apply_snapshot(snap, hint_text, "hint")
	# 朗读时序（见 §5.2 朗读时序规则）：全部经 speech_plan 拼 entries，不用定时器排队
	if _speech_pending:
		# 出题开场序列：普通 [item×2]；听音 [listen_prompt, item×2]；
		# 首次引导的第一步把 {line ui|step_*} 排在字音之后
		_speech_pending = false
		var first_key := ""
		if _tutorial and step != "" and flow.step_index == 0:
			first_key = "ui|step_" + step
			_last_step_spoken = step
		_speak_plan(speech_plan("opening", _question.get("item", {}) as Dictionary,
				bool(_question.get("listen", false)), first_key), true)
	elif _tutorial and step != "" and step != _last_step_spoken:
		# 首次引导的后续步骤：单句
		_last_step_spoken = step
		_speak_plan(speech_plan("step", {}, false, "ui|step_" + step), true)


func _choose(step: String, value: Variant) -> Dictionary:
	if flow == null:
		return {}
	var r := flow.choose(value)
	_handle(r)
	return r


func _handle(r: Dictionary) -> void:
	if r.is_empty() or bool(r.get("ignored", true)):
		return
	if bool(r.get("ok", false)):
		var sfx := "mark_place" if str(r.get("step", "")) == "mark" else "correct"
		play_sfx(sfx)
		_refresh()
		if bool(r.get("finished", false)):
			panel.show_feedback(AnswerPanel.READY_TEXT, "praise")
			play_sfx("attack_ready")
			_speak_ready_line()
		return
	# —— 答错 ——
	play_sfx("wrong")
	_refresh()  # 瓦片 ✗ 禁用、步骤状态
	panel.show_feedback(str(r.get("hint", {}).get("text", "")), "hint")
	# 声调步骤答错：提示句播完自动重读字音；其他步骤只读提示句
	var hint: Dictionary = r.get("hint", {}) as Dictionary
	if str(r.get("step", "")) == "tone":
		_speak_plan(speech_plan("tone_wrong", _question.get("item", {}) as Dictionary,
				false, "", hint), true)
	else:
		_speak_plan(speech_plan("hint", {}, false, "", hint), true)
	if int(r.get("level", 0)) >= 2:
		panel.pulse_correct(str(r.get("step", "")), r.get("correct"))
	_play_events(battle.on_error())
	if battle.is_defeated() and repair_overlay == null:
		_show_repair_overlay_delayed()


## 攻击按钮 / act_attack：开炮 → 命中 → 下一题 / 换关 / 结束
func _on_attack() -> void:
	if flow == null or not flow.ready_to_fire or _busy:
		return
	_busy = true
	panel.set_busy(true)
	var result := flow.result()
	if _app != null and _app.has_method("submit_result"):
		_app.call("submit_result", _question, result)
	# 首次引导只对第一次玩的第 1 题生效
	_tutorial = false
	_play_events(battle.on_question_result(result))
	stage.set_charge(battle.wave_charge, battle.wave_charge_goal)
	if battle.clean_streak >= 2:
		stage.show_float_text("连击 ×%d" % battle.clean_streak, "combo")
	var events := battle.fire()
	var is_clean := bool(result.get("clean", false))
	var is_finisher := false
	for e in events:
		if str(e.get("type", "")) == "enemy_hit":
			is_clean = bool(e.get("clean", is_clean))
			is_finisher = bool(e.get("finisher", false))
	_play_events(events)
	stage.play_fire(is_clean, is_finisher)
	await stage.fire_impacted
	if not is_instance_valid(self) or stage == null:
		return
	var item: Dictionary = _question.get("item", {})
	# 命中瞬间：血条已在 fire 事件里刷新；这里补拼音反馈并立刻准备下一题
	stage.show_pinyin(str(item.get("pinyin", "")))
	stage.show_float_text(str(item.get("pinyin", "")) + "!", "pinyin")
	if is_finisher:
		stage.show_float_text("超级终结!", "combo")
	elif is_clean:
		stage.show_float_text("完美重击!", "perfect")
	var won := false
	var defeated := false
	for e in events:
		if str(e.get("type", "")) == "session_won":
			won = true
		elif str(e.get("type", "")) == "enemy_defeated":
			defeated = true
	if won:
		play_sfx("victory")
		stage.play_enemy_defeated()
		await stage.defeat_anim_done
		if not is_instance_valid(self):
			return
		app_end_session("victory")
		return
	if defeated:
		stage.play_enemy_defeated()
		await stage.defeat_anim_done
		if not is_instance_valid(self) or stage == null:
			return
		_start_wave(battle.enemy_index)
		return
	_busy = false
	panel.set_busy(false)
	_next_question()


## 事件 → 舞台表现（不阻塞答题）
func _play_events(events: Array) -> void:
	# 换关的 enemy_hit 不提前回满血条：直接显示 0
	var has_defeat := false
	for e_v in events:
		if e_v is Dictionary and str((e_v as Dictionary).get("type", "")) == "enemy_defeated":
			has_defeat = true
	for e_v in events:
		if not (e_v is Dictionary):
			continue
		var e: Dictionary = e_v
		match str(e.get("type", "")):
			"player_damaged":
				stage.set_player_hp(int(e.get("hp", battle.player_hp)), battle.player_max_hp)
				stage.play_enemy_attack()
			"repair":
				if int(e.get("amount", 0)) > 0:
					stage.set_player_hp(int(e.get("hp", battle.player_hp)), battle.player_max_hp)
					stage.play_repair()
					stage.show_float_text("+%d" % int(e.get("amount", 20)), "repair")
			"enemy_hit":
				if has_defeat:
					stage.set_enemy_hp(0, _enemy_max_hp())
				else:
					stage.set_enemy_hp(int(e.get("hp", battle.enemy_hp)), _enemy_max_hp())
			"player_defeated":
				stage.play_player_defeated()
			_:
				pass  # enemy_defeated / session_won 由攻击流程处理


# ---------- 修坦克层 ----------

func _show_repair_overlay_delayed() -> void:
	await stage.attack_anim_done
	if not is_instance_valid(self) or not battle.is_defeated():
		return
	if repair_overlay != null and is_instance_valid(repair_overlay):
		return
	_show_repair_overlay()


func _show_repair_overlay() -> void:
	_busy = true
	panel.set_busy(true)
	repair_overlay = _dialog_layer()
	repair_button = Button.new()
	repair_button.name = "RepairButton"
	repair_button.theme_type_variation = &"PrimaryButton"
	repair_button.text = "修好坦克，继续"
	repair_button.focus_mode = Control.FOCUS_NONE
	repair_button.custom_minimum_size = Vector2(360, 88)
	repair_button.pressed.connect(_on_repair)
	# _dialog_card 内部会把 layer add_child 到本画面
	_dialog_card(repair_overlay, "坦克被击坏了！修一修，再来一次。", repair_button)


func _on_repair() -> void:
	battle.retry()
	stage.set_player_hp(battle.player_hp, battle.player_max_hp)
	stage.play_repair()
	_speak_line("ui|repaired")
	if repair_overlay != null and is_instance_valid(repair_overlay):
		repair_overlay.queue_free()
	repair_overlay = null
	repair_button = null
	_busy = false
	panel.set_busy(false)
	_refresh()  # 当前题与提示保持不变


# ---------- 主页 / 静音 ----------

func _on_home_pressed() -> void:
	if _entering or is_busy():
		return
	var layer := _dialog_layer()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	var stay := Button.new()
	stay.theme_type_variation = &"PrimaryButton"
	stay.text = "继续战斗"
	stay.focus_mode = Control.FOCUS_NONE
	stay.custom_minimum_size = Vector2(220, 72)
	stay.pressed.connect(func() -> void: layer.queue_free())
	var leave := Button.new()
	leave.theme_type_variation = &"SecondaryButton"
	leave.text = "回家"
	leave.focus_mode = Control.FOCUS_NONE
	leave.custom_minimum_size = Vector2(220, 72)
	leave.pressed.connect(func() -> void: app_end_session("quit"))
	row.add_child(stay)
	row.add_child(leave)
	_dialog_card(layer, "要结束这一局吗？", row)


func _on_mute_pressed() -> void:
	if _app != null and _app.has_method("set_setting"):
		var now: bool = bool(_app.call("get_setting", "muted"))
		_app.call("set_setting", "muted", not now)
		stage.set_muted_icon(not now)


func _on_reveal() -> void:
	act_reveal()


# ---------- 通用对话框骨架 ----------

## 全屏半透明遮罩（阻断输入）
func _dialog_layer() -> Control:
	var layer := Control.new()
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0.08, 0.05, 0.02, 0.62)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(dim)
	return layer


## 居中奶油卡：文案 + 内容控件
func _dialog_card(layer: Control, text: String, content: Control) -> void:
	layer.mouse_filter = Control.MOUSE_FILTER_STOP
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(center)
	var card := PanelContainer.new()
	var sb := AppTheme.flat_stylebox(AppTheme.color("cream"), AppTheme.color("brown"), 14, 4)
	sb.shadow_color = AppTheme.color("dirt_dark")
	sb.shadow_offset = Vector2(0, 5)
	sb.content_margin_left = 32
	sb.content_margin_right = 32
	sb.content_margin_top = 24
	sb.content_margin_bottom = 24
	card.add_theme_stylebox_override("panel", sb)
	center.add_child(card)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 20)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	card.add_child(box)
	var label := Label.new()
	label.theme_type_variation = &"InkLabel"
	label.text = text
	label.add_theme_font_size_override("font_size", 30)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(560, 0)
	box.add_child(label)
	content.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(content)
	add_child(layer)


# ---------- 朗读计划（纯函数，可单测） ----------

## 把各类朗读拼成 speak_sequence 的 entries（§5.2 朗读时序规则）：
##   "opening"    出题：普通 [item×2]；听音 [line ui|listen_prompt, item×2]；
##                首次引导的第一步（step_key 非空）把 {line ui|step_*} 排在字音之后
##   "tone_wrong" 声调答错：[line hint, item×2]
##   "step"       首次引导的后续步骤单句：[line ui|step_*]
##   "hint"       其他答错的单句：[line hint]
## item 元素的 repeat/gap 显式给默认值（读两遍、间隔 0.7s）；ui| 键的 text 从 UI_LINES 取。
static func speech_plan(kind: String, item: Dictionary, listen := false,
		step_key := "", hint := {}) -> Array:
	var entries: Array = []
	match kind:
		"opening":
			if listen:
				entries.append(_line_entry("ui|listen_prompt"))
			entries.append(_item_entry(item))
			if not step_key.is_empty():
				entries.append(_line_entry(step_key))
		"tone_wrong":
			entries.append(_hint_entry(hint))
			entries.append(_item_entry(item))
		"step":
			if not step_key.is_empty():
				entries.append(_line_entry(step_key))
		"hint":
			entries.append(_hint_entry(hint))
		_:
			pass
	return entries


## 提示句：Web 兜底朗读优先用 speech（已做读音改写），没有再用显示文本
static func _hint_entry(hint: Dictionary) -> Dictionary:
	return _line_entry(str(hint.get("key", "")), str(hint.get("speech", hint.get("text", ""))))


static func _line_entry(key: String, text := "") -> Dictionary:
	if text.is_empty() and key.begins_with("ui|"):
		text = str(HintBuilder.UI_LINES.get(key.substr(3), ""))  # Web 兜底朗读的文本
	return {"type": "line", "key": key, "text": text}


static func _item_entry(item: Dictionary) -> Dictionary:
	return {"type": "item", "item": item, "repeat": 2, "gap": 0.7}


# ---------- 小工具 ----------

func _enemy_max_hp() -> int:
	return maxi(1, int((battle.current_enemy() as Dictionary).get("hp", 1)))


func _extra() -> Dictionary:
	var seconds := 0
	if _start_ms > 0:
		seconds = int(float(Time.get_ticks_msec() - _start_ms) / 1000.0)
	return {
		"won": battle.won,
		"best_streak": battle.best_streak,
		"shots": battle.shots,
		"defeats": battle.defeats,
		"seconds": seconds,
	}


func app_end_session(reason: String) -> void:
	if _app != null and _app.has_method("end_session"):
		_app.call("end_session", reason, _extra())


func play_sfx(sfx_name: String) -> void:
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method("play_sfx"):
		audio.call("play_sfx", sfx_name)


func _speak_item() -> void:
	if _speech == null or not _speech.has_method("speak_item"):
		return
	_speech.call("speak_item", _question.get("item", {}))


## 发出朗读计划；record_hint 为真时记入 _last_spoken_seq（供"重听"重播）
func _speak_plan(entries: Array, record_hint := false) -> void:
	if entries.is_empty() or _speech == null or not _speech.has_method("speak_sequence"):
		return
	if record_hint:
		_last_spoken_seq = entries.duplicate(true)
	_speech.call("speak_sequence", entries)


func _speak_line(key: String, fallback_text: String = "") -> void:
	# 只用于无需排队的单句（ui|repaired / ui|ready_to_fire 等）
	if _speech == null or not _speech.has_method("speak_line"):
		return
	if key.begins_with("ui|") and _hints != null:
		var line := _hints.ui_line(key.substr(3))
		fallback_text = str(line.get("text", "")) if fallback_text.is_empty() else fallback_text
	_speech.call("speak_line", key, fallback_text)


## 前 3 局内（约 ≤39 题）在"拼对啦"时朗读 ready_to_fire
func _speak_ready_line() -> void:
	var learner: Variant = _app.get("learner") if _app != null else null
	var total := -1
	if learner != null and learner.has_method("total_questions"):
		total = int(learner.call("total_questions"))
	if total >= 0 and total <= 39:
		_speak_line("ui|ready_to_fire")
