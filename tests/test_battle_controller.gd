extends McpTestSuite
## BattleController 单元测试（TECH_SPEC_B §7.1）：扣血/击败/修复/通关事件序列。

const PLAYER_RESULT_CLEAN := {"clean": true, "errors": 0, "steps": [], "error_log": []}
const PLAYER_RESULT_DIRTY := {"clean": false, "errors": 1, "steps": [], "error_log": [
	{"step": "initial", "correct": "b", "chosen": "p", "skill": "mirror"},
]}


func suite_name() -> String:
	return "battle_controller"


func _cfg() -> Dictionary:
	return {
		"enemies": [
			{"id": "zombie_king", "name": "僵尸王", "hp": 2},
			{"id": "tnt_golem", "name": "TNT 傀儡", "hp": 1},
			{"id": "blaze", "name": "烈焰人", "hp": 2},
		],
		"player_hp": 100,
		"damage_per_error": 10,
		"repair_every_clean_streak": 3,
		"repair_amount": 20,
	}


# ---------- 用例 ----------

func test_init_state() -> void:
	var b := BattleController.new(_cfg())
	assert_eq(int(b.player_hp), 100)
	assert_eq(int(b.player_max_hp), 100)
	assert_eq(int(b.enemy_hp), 2, "首敌血量来自配置")
	assert_eq(int(b.enemy_index), 0)
	assert_eq(str(b.current_enemy().get("id", "")), "zombie_king")
	assert_false(b.won)
	assert_false(b.is_defeated())
	assert_eq(int(b.shots), 0)
	assert_eq(int(b.defeats), 0)


func test_error_damage_and_defeat() -> void:
	var b := BattleController.new(_cfg())
	var ev := b.on_error()
	assert_eq(ev.size(), 1)
	assert_eq(str(ev[0].get("type", "")), "player_damaged")
	assert_eq(int(ev[0].get("amount", 0)), 10)
	assert_eq(int(ev[0].get("hp", 0)), 90)
	var saw_defeat := false
	for i in 9:
		var e2 := b.on_error()
		if e2.size() == 2 and str(e2[1].get("type", "")) == "player_defeated":
			saw_defeat = true
	assert_true(saw_defeat, "第 10 次错误触发 player_defeated")
	assert_true(b.is_defeated())
	assert_eq(int(b.player_hp), 0)
	assert_eq(int(b.defeats), 1)
	assert_eq(int(b.best_streak), 0)
	var ev3 := b.on_error()
	assert_true(ev3.is_empty(), "已毁状态不再扣血")
	assert_eq(int(b.player_hp), 0)


func test_retry_restores_tank() -> void:
	var b := BattleController.new(_cfg())
	for i in 10:
		b.on_error()
	assert_true(b.is_defeated())
	b.retry()
	assert_false(b.is_defeated())
	assert_eq(int(b.player_hp), 100, "一键修复回满")
	assert_eq(int(b.enemy_hp), 2, "敌人血量不变")
	var ev := b.on_error()
	assert_eq(int(ev[0].get("hp", 0)), 90, "修复后继续正常扣血")


func test_clean_repair_and_streak_reset() -> void:
	var b := BattleController.new(_cfg())
	b.on_error()
	b.on_error()
	assert_eq(int(b.player_hp), 80)
	assert_true(b.on_question_result(PLAYER_RESULT_CLEAN).is_empty(), "streak 1 无事件")
	assert_true(b.on_question_result(PLAYER_RESULT_CLEAN).is_empty(), "streak 2 无事件")
	var ev := b.on_question_result(PLAYER_RESULT_CLEAN)
	assert_eq(ev.size(), 1)
	assert_eq(str(ev[0].get("type", "")), "repair")
	assert_eq(int(ev[0].get("amount", 0)), 20)
	assert_eq(int(ev[0].get("hp", 0)), 100, "80 + 20 回满")
	assert_eq(int(b.clean_streak), 0, "修复后连击清零")
	assert_eq(int(b.best_streak), 3, "best_streak 记清零前峰值")
	# 答错清零连击
	b.on_question_result(PLAYER_RESULT_DIRTY)
	assert_eq(int(b.clean_streak), 0)
	assert_eq(int(b.best_streak), 3)
	# 修复不超过上限
	b.on_error()
	var ev2 := b.on_question_result(PLAYER_RESULT_CLEAN)
	assert_true(ev2.is_empty())
	b.on_question_result(PLAYER_RESULT_CLEAN)
	var ev3 := b.on_question_result(PLAYER_RESULT_CLEAN)
	assert_eq(str(ev3[0].get("type", "")), "repair")
	assert_eq(int(ev3[0].get("amount", 0)), 10, "99 + 20 只补到 100")
	assert_eq(int(ev3[0].get("hp", 0)), 100)


func test_repair_every_two_config() -> void:
	var cfg := _cfg()
	cfg["repair_every_clean_streak"] = 2
	cfg["enemies"] = [{"id": "a", "name": "甲", "hp": 5}]
	var b := BattleController.new(cfg)
	b.on_error()
	b.on_error()
	assert_eq(int(b.player_hp), 80)
	b.on_question_result(PLAYER_RESULT_CLEAN)
	var ev := b.on_question_result(PLAYER_RESULT_CLEAN)
	assert_eq(ev.size(), 1)
	assert_eq(str(ev[0].get("type", "")), "repair")
	assert_eq(int(ev[0].get("amount", 0)), 20, "每 2 连击修一次（80 + 20）")
	assert_eq(int(ev[0].get("hp", 0)), 100)
	# 满血时触发修复：amount 上限为 0
	var b2 := BattleController.new(cfg)
	var ev2 := b2.on_question_result(PLAYER_RESULT_CLEAN)
	assert_true(ev2.is_empty())
	var ev3 := b2.on_question_result(PLAYER_RESULT_CLEAN)
	assert_eq(str(ev3[0].get("type", "")), "repair")
	assert_eq(int(ev3[0].get("amount", 0)), 0, "满血时修复量为 0")
	assert_eq(int(ev3[0].get("hp", 0)), 100)


func test_fire_sequence_and_victory() -> void:
	var b := BattleController.new(_cfg())
	var e1 := b.fire()
	assert_eq(e1.size(), 1)
	assert_eq(str(e1[0].get("type", "")), "enemy_hit")
	assert_eq(int(e1[0].get("damage", 0)), 1)
	assert_eq(int(e1[0].get("hp", 0)), 1)
	assert_eq(int(b.shots), 1)
	var e2 := b.fire()
	assert_eq(e2.size(), 2)
	assert_eq(str(e2[0].get("type", "")), "enemy_hit")
	assert_eq(str(e2[1].get("type", "")), "enemy_defeated")
	assert_false(bool(e2[1].get("last", true)))
	var beaten: Dictionary = e2[1].get("enemy", {})
	assert_eq(str(beaten.get("id", "")), "zombie_king")
	assert_eq(int(b.enemy_index), 1)
	assert_eq(int(b.enemy_hp), 1, "第二关敌人血量已装载")
	assert_eq(str(b.current_enemy().get("id", "")), "tnt_golem")
	var e3 := b.fire()
	assert_eq(e3.size(), 2)
	assert_eq(str(e3[1].get("type", "")), "enemy_defeated")
	assert_false(bool(e3[1].get("last", false)))
	assert_eq(str(b.current_enemy().get("id", "")), "blaze")
	assert_eq(int(b.enemy_hp), 2, "第三关敌人血量已装载")
	var e4 := b.fire()
	assert_eq(e4.size(), 1, "boss 还剩 1 血")
	var e5 := b.fire()
	assert_eq(e5.size(), 3)
	assert_eq(str(e5[1].get("type", "")), "enemy_defeated")
	assert_true(bool(e5[1].get("last", false)), "最后一关 last=true")
	assert_eq(str(e5[2].get("type", "")), "session_won")
	assert_true(b.won)
	assert_eq(int(b.shots), 5)
	assert_true(b.fire().is_empty(), "胜利后不再开炮")
	assert_true(b.current_enemy().is_empty(), "没有下一个敌人")


func test_fire_blocked_when_defeated() -> void:
	var b := BattleController.new(_cfg())
	for i in 10:
		b.on_error()
	assert_true(b.is_defeated())
	assert_true(b.fire().is_empty(), "坦克被毁时不能开炮")
	assert_eq(int(b.shots), 0)


func test_dirty_result_resets_streak_before_repair() -> void:
	var b := BattleController.new(_cfg())
	b.on_question_result(PLAYER_RESULT_CLEAN)
	b.on_question_result(PLAYER_RESULT_CLEAN)
	b.on_question_result(PLAYER_RESULT_DIRTY)
	assert_true(b.on_question_result(PLAYER_RESULT_CLEAN).is_empty())
	b.on_question_result(PLAYER_RESULT_CLEAN)
	var ev := b.on_question_result(PLAYER_RESULT_CLEAN)
	assert_eq(ev.size(), 1, "脏结果打断连击，重新数到 3 才修")
	assert_eq(str(ev[0].get("type", "")), "repair")
	assert_eq(int(b.best_streak), 3, "新连击又达到 3，峰值更新")


func test_charge_goal_progressive_and_finisher() -> void:
	var cfg := _cfg()
	cfg["enemies"] = [
		{"id": "zombie_king", "name": "僵尸王", "hp": 5},
		{"id": "blaze", "name": "烈焰人", "hp": 5},
	]
	var b := BattleController.new(cfg)
	# 前期关：5 血允许 80%（4 格）即满气
	assert_eq(int(b.wave_charge_goal), 4, "前期 5 血怪只需 4 格气（80%）")
	assert_eq(int(b.wave_charge), 0)
	# 错 1 题 + 对 4 题仍可触发终结技
	b.on_question_result(PLAYER_RESULT_DIRTY)
	var e1 := b.fire()
	assert_false(bool(e1[0].get("clean", true)))
	assert_false(bool(e1[0].get("finisher", true)))
	assert_eq(int(b.wave_charge), 0, "错后改对不涨气")
	for i in 3:
		b.on_question_result(PLAYER_RESULT_CLEAN)
		var ei := b.fire()
		assert_true(bool(ei[0].get("clean", false)))
		assert_false(bool(ei[0].get("finisher", true)), "未击倒前不触发终结技")
	assert_eq(int(b.wave_charge), 3)
	# 第 5 题一次答对 → 4/4 满气 + 击倒 → 触发终结技
	b.on_question_result(PLAYER_RESULT_CLEAN)
	assert_true(b.is_charge_full())
	var e5 := b.fire()
	assert_true(bool(e5[0].get("finisher", false)), "满气击倒触发终结技")
	assert_true(bool(e5[1].get("finisher", false)), "enemy_defeated 带 finisher=true")
	# 进入最终关：蓄力重置，且要求 100%（5/5）全对才满气
	assert_eq(int(b.wave_charge), 0, "换怪后气槽清零")
	assert_eq(int(b.wave_charge_goal), 5, "最终关 5 血怪需 5/5 全对才满气")
	# 最终关错 1 题 + 对 4 题 → 无法触发终结技
	b.on_question_result(PLAYER_RESULT_DIRTY)
	b.fire()
	for i in 4:
		b.on_question_result(PLAYER_RESULT_CLEAN)
		var ef := b.fire()
		assert_false(bool(ef[0].get("finisher", true)), "最终关未全对不触发终结技")
