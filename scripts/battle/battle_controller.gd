class_name BattleController extends RefCounted
## 战斗纯逻辑（TECH_SPEC_A §4.9）：事件驱动、无节点依赖。
## on_error / on_question_result / fire 按顺序返回事件数组，交给舞台播放。

var enemies: Array = []
var enemy_index: int = 0
var enemy_hp: int = 0
var player_hp: int = 0
var player_max_hp: int = 0
var clean_streak: int = 0
var best_streak: int = 0
var wave_charge: int = 0
var wave_charge_goal: int = 1
var last_shot_clean: bool = false
var shots: int = 0
var defeats: int = 0
var won: bool = false
var defeated: bool = false            # 坦克被打坏，等待修好

var _damage_per_error: int = 10
var _repair_every: int = 3
var _repair_amount: int = 20


func _init(config: Dictionary) -> void:
	enemies = config.get("enemies", [])
	player_max_hp = maxi(1, int(config.get("player_hp", 100)))
	player_hp = player_max_hp
	_damage_per_error = int(config.get("damage_per_error", 10))
	_repair_every = maxi(1, int(config.get("repair_every_clean_streak", 3)))
	_repair_amount = int(config.get("repair_amount", 20))
	enemy_hp = _enemy_max_hp()
	wave_charge = 0
	wave_charge_goal = _calc_charge_goal()


func current_enemy() -> Dictionary:
	if enemy_index < 0 or enemy_index >= enemies.size():
		return {}
	var e: Variant = enemies[enemy_index]
	if e is Dictionary:
		return e
	return {}


## 每答错一次调用：坦克掉血，血量归零则被击毁
func on_error() -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	if defeated:
		return events
	player_hp = maxi(0, player_hp - _damage_per_error)
	events.append({"type": "player_damaged", "amount": _damage_per_error, "hp": player_hp})
	if player_hp <= 0:
		defeated = true
		defeats += 1
		events.append({"type": "player_defeated"})
	return events


## 每题结束调用：连击修复 + 终结技蓄力逻辑
func on_question_result(result: Dictionary) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	if bool(result.get("clean", false)):
		last_shot_clean = true
		wave_charge = mini(wave_charge_goal, wave_charge + 1)
		clean_streak += 1
		# best_streak 记清零前的峰值
		best_streak = maxi(best_streak, clean_streak)
		if clean_streak % _repair_every == 0:
			var amount := maxi(0, mini(_repair_amount, player_max_hp - player_hp))
			player_hp = mini(player_max_hp, player_hp + amount)
			clean_streak = 0
			events.append({"type": "repair", "amount": amount, "hp": player_hp})
	else:
		last_shot_clean = false
		clean_streak = 0
	return events


## 当前波次蓄力是否已满（满气时击倒敌人触发华丽终结技）
func is_charge_full() -> bool:
	return wave_charge_goal > 0 and wave_charge >= wave_charge_goal


## 孩子点"攻击"时调用；被毁或已胜利时不开炮
func fire() -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	if defeated or won or enemies.is_empty():
		return events
	var clean := last_shot_clean
	var will_defeat := (enemy_hp - 1) <= 0
	var finisher := will_defeat and is_charge_full()
	last_shot_clean = false
	shots += 1
	enemy_hp -= 1
	events.append({
		"type": "enemy_hit",
		"damage": 1,
		"hp": enemy_hp,
		"clean": clean,
		"finisher": finisher,
	})
	if enemy_hp <= 0:
		var beaten := current_enemy()
		enemy_index += 1
		var last := enemy_index >= enemies.size()
		events.append({
			"type": "enemy_defeated",
			"enemy": beaten,
			"last": last,
			"finisher": finisher,
		})
		if last:
			won = true
			events.append({"type": "session_won"})
		else:
			enemy_hp = _enemy_max_hp()
			wave_charge = 0
			wave_charge_goal = _calc_charge_goal()
	return events


## 修好坦克继续（敌人血量不变）
func retry() -> void:
	defeated = false
	player_hp = player_max_hp


func is_defeated() -> bool:
	return defeated


func _enemy_max_hp() -> int:
	var e := current_enemy()
	if e.is_empty():
		return 0
	return maxi(1, int(e.get("hp", 1)))


## 渐进式蓄力门槛：前期波次允许 80% 正确率即可满气；最终关或低血量怪需全对满气
func _calc_charge_goal() -> int:
	var e := current_enemy()
	if e.is_empty():
		return 1
	if e.has("charge_goal"):
		return clampi(int(e.get("charge_goal", 1)), 1, _enemy_max_hp())
	var max_hp := _enemy_max_hp()
	var is_last_wave := enemy_index >= enemies.size() - 1
	if is_last_wave or max_hp <= 2:
		return max_hp
	return maxi(1, int(floor(float(max_hp) * 0.8)))
