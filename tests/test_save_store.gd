extends McpTestSuite
## SaveStore 单元测试（TECH_SPEC_B §7.1）：往返、损坏文件、erase、原子写残留。

var _path := ""


func suite_name() -> String:
	return "save_store"


func teardown() -> void:
	if _path.is_empty():
		return
	for p in [_path, _path + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	_path = ""


func _tmp_path() -> String:
	_path = "user://test_l2_%d_%d.json" % [Time.get_ticks_usec(), randi() % 1000000]
	return _path


## JSON 会把整数字面量读成 float：两边都递归归一化（int → float）后比较结构
func _norm(v: Variant) -> Variant:
	if v is Dictionary:
		var out := {}
		for k in v.keys():
			out[str(k)] = _norm(v[k])
		return out
	if v is Array:
		var arr: Array = []
		for x in v:
			arr.append(_norm(x))
		return arr
	if v is int:
		return float(v)
	return v


# ---------- 用例 ----------

func test_roundtrip() -> void:
	var s := SaveStore.new(_tmp_path())
	assert_false(FileAccess.file_exists(s.path), "初始无文件")
	var d := {
		"learner": {"streak_days": 3, "last_day": "2026-12-10",
				"items": {"马": {"seen": 1, "mastery": 2, "tags": ["tone"]}}},
		"settings": {"master_volume": 0.5, "muted": true, "reduced_motion": false},
	}
	assert_true(s.save(d), "save 返回 true")
	assert_true(FileAccess.file_exists(s.path))
	assert_false(FileAccess.file_exists(s.path + ".tmp"), "无残留临时文件")
	var loaded := s.load()
	assert_eq(_norm(loaded), _norm(d), "往返一致（含嵌套结构，数值归一化）")
	assert_eq(int(loaded.get("learner", {}).get("streak_days", 0)), 3, "整数字段可取回")
	assert_true(bool((loaded.get("settings", {}) as Dictionary).get("muted", false)))
	# 再存一轮，内容稳定
	assert_true(s.save(loaded))
	assert_eq(_norm(s.load()), _norm(loaded), "二次往返稳定")


func test_load_missing_returns_empty() -> void:
	var s := SaveStore.new(_tmp_path())
	assert_eq(s.load(), {}, "文件不存在 → {}")


func test_load_corrupt_returns_empty() -> void:
	var path := _tmp_path()
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("{这不是 JSON")
	f = null
	var s := SaveStore.new(path)
	assert_eq(s.load(), {}, "损坏文件 → {}")
	# 合法 JSON 但不是对象
	var f2 := FileAccess.open(path, FileAccess.WRITE)
	f2.store_string("[1, 2, 3]")
	f2 = null
	assert_eq(s.load(), {}, "顶层非对象 → {}")


func test_overwrite_wins() -> void:
	var s := SaveStore.new(_tmp_path())
	assert_true(s.save({"v": 1}))
	assert_true(s.save({"v": 2}), "第二次覆盖")
	assert_eq(int(s.load().get("v", 0)), 2)
	assert_false(FileAccess.file_exists(s.path + ".tmp"))


func test_erase() -> void:
	var s := SaveStore.new(_tmp_path())
	assert_true(s.save({"a": 1}))
	s.erase()
	assert_false(FileAccess.file_exists(s.path))
	assert_eq(s.load(), {}, "erase 后读回 {}")
	s.erase()
	assert_true(true, "重复 erase 不报错")


func test_atomic_write_survives_odd_content() -> void:
	var s := SaveStore.new(_tmp_path())
	var d := {"text": "带中文与引号 \"ü\" 的内容\n换行", "n": 3, "arr": [1, 2.5, true]}
	assert_true(s.save(d))
	assert_eq(_norm(s.load()), _norm(d), "特殊字符与数值类型往返一致")
