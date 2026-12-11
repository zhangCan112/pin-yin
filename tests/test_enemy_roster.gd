extends McpTestSuite
## EnemyRoster 单元测试：弱→强分档、按局号轮换、缺配置时退回固定 enemies。

const TIERS := [
	{"name": "弱", "enemies": [{"id": "a", "name": "甲", "hp": 3}, {"id": "b", "name": "乙", "hp": 3}]},
	{"name": "强", "enemies": [{"id": "x", "name": "丙", "hp": 5}, {"id": "y", "name": "丁", "hp": 5},
		{"id": "z", "name": "戊", "hp": 5}]},
]


func suite_name() -> String:
	return "enemy_roster"


func test_one_monster_per_tier_weakest_first() -> void:
	var lineup: Array = EnemyRoster.build({"enemy_tiers": TIERS}, 0)
	assert_eq(lineup.size(), 2, "两档 = 两关，每关一个怪")
	assert_eq(str((lineup[0] as Dictionary).get("id", "")), "a", "第 1 关出自最弱档")
	assert_eq(str((lineup[1] as Dictionary).get("id", "")), "x", "第 2 关出自更强档")
	assert_true(int((lineup[0] as Dictionary).get("hp", 0)) < int((lineup[1] as Dictionary).get("hp", 0)),
			"越靠后的关血量越高")


func test_rotation_covers_pool_before_repeating() -> void:
	var seen := {}
	for s in 6:
		var lineup: Array = EnemyRoster.build({"enemy_tiers": TIERS}, s)
		var first := str((lineup[0] as Dictionary).get("id", ""))
		assert_eq(first, ["a", "b"][s % 2], "第 1 关按局号在弱档里轮换（局 %d）" % s)
		seen[first] = true
	assert_eq(seen.size(), 2, "弱档 2 只怪都出过场")
	var l5: Array = EnemyRoster.build({"enemy_tiers": TIERS}, 5)
	assert_eq(str((l5[1] as Dictionary).get("id", "")), "z", "强档 3 只，第 5 局轮到第 3 只")


func test_negative_and_large_session_no_wrap() -> void:
	var lm: Array = EnemyRoster.build({"enemy_tiers": TIERS}, -1)
	assert_eq(str((lm[0] as Dictionary).get("id", "")), "b", "负局号不越界")
	var big: Array = EnemyRoster.build({"enemy_tiers": TIERS}, 300)
	assert_eq(big.size(), 2, "大局号仍有两关")


func test_result_is_a_copy() -> void:
	var cfg := {"enemy_tiers": TIERS}
	var lineup: Array = EnemyRoster.build(cfg, 0)
	(lineup[0] as Dictionary)["hp"] = 99
	var again: Array = EnemyRoster.build(cfg, 0)
	assert_eq(int((again[0] as Dictionary).get("hp", 0)), 3, "改返回值不污染配置")


func test_falls_back_to_fixed_enemies() -> void:
	var fixed := [{"id": "zombie_king", "name": "僵尸王", "hp": 4}]
	assert_eq(EnemyRoster.build({"enemies": fixed}, 3).size(), 1, "没有分档时用固定 enemies")
	assert_eq(EnemyRoster.build({"enemy_tiers": []}, 0).size(), 0, "空分档且无 enemies → 空")
	var broken := EnemyRoster.build({"enemy_tiers": [{"enemies": "x"}, "nope"]}, 0)
	assert_true(broken.is_empty(), "分档内容不合法时跳过")


func test_real_config_lineup_is_well_formed() -> void:
	var f := FileAccess.open("res://data/config.json", FileAccess.READ)
	assert_true(f != null, "config.json 存在")
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f = null
	assert_true(parsed is Dictionary, "config.json 可解析")
	if not (parsed is Dictionary):
		return
	var config: Dictionary = parsed
	var lineup0: Array = EnemyRoster.build(config, 0)
	assert_eq(lineup0.size(), 3, "正式配置一局 3 关")
	var last_hp := 0
	for i in lineup0.size():
		var e: Dictionary = lineup0[i]
		assert_true(int(e.get("hp", 0)) > last_hp, "第 %d 关的血量比上一关高" % (i + 1))
		last_hp = int(e.get("hp", 0))
		assert_true(not str(e.get("name", "")).is_empty(), "第 %d 关有名字" % (i + 1))
		assert_true(not str(e.get("throw", "")).is_empty(), "第 %d 关配了投掷物" % (i + 1))
		assert_true(float(e.get("height", 0.0)) > 0.0, "第 %d 关配了显示高度" % (i + 1))
