extends McpTestSuite
## App 设置迁移测试（TECH_SPEC_A §5.1/§5.3）。
## 直接 load("res://scripts/core/app.gd") 调用静态 migrate_settings，不依赖自动加载实例。

var _app_script = null


func suite_name() -> String:
	return "app_settings"


func setup() -> void:
	_app_script = load("res://scripts/core/app.gd")
	assert_ne(_app_script, null, "app.gd 应能直接 load（导出安全）")


func _migrate(settings: Dictionary) -> Dictionary:
	return _app_script.migrate_settings(settings)


func test_empty_settings_get_new_defaults_and_version() -> void:
	var out: Dictionary = _migrate({})
	assert_true(is_equal_approx(float(out.get("music_volume", -1.0)), 0.12), "空设置补新默认 0.12")
	assert_eq(int(out.get("settings_version", 0)), 2, "写入 settings_version = 2")


func test_old_default_music_volume_migrated() -> void:
	var out: Dictionary = _migrate({"music_volume": 0.35})
	assert_true(is_equal_approx(float(out.get("music_volume", -1.0)), 0.12), "旧默认 0.35 → 0.12")
	assert_eq(int(out.get("settings_version", 0)), 2)


func test_user_tuned_music_volume_kept() -> void:
	var out: Dictionary = _migrate({"music_volume": 0.5})
	assert_true(is_equal_approx(float(out.get("music_volume", -1.0)), 0.5), "家长手动调过的不动")
	assert_eq(int(out.get("settings_version", 0)), 2)


func test_current_version_settings_not_touched() -> void:
	var out: Dictionary = _migrate({"music_volume": 0.35, "settings_version": 2})
	assert_true(is_equal_approx(float(out.get("music_volume", -1.0)), 0.35), "已是 v2：不再迁移")
	assert_eq(int(out.get("settings_version", 0)), 2)


func test_other_keys_preserved() -> void:
	var out: Dictionary = _migrate({
		"master_volume": 0.7,
		"music_volume": 0.5,
		"muted": true,
		"reduced_motion": true,
		"custom_key": "x",
	})
	assert_true(is_equal_approx(float(out.get("master_volume", -1.0)), 0.7))
	assert_true(bool(out.get("muted", false)))
	assert_true(bool(out.get("reduced_motion", false)))
	assert_eq(str(out.get("custom_key", "")), "x")
	assert_eq(int(out.get("settings_version", 0)), 2)


func test_migration_does_not_mutate_input() -> void:
	var input := {"music_volume": 0.35}
	_migrate(input)
	assert_true(is_equal_approx(float(input.get("music_volume", -1.0)), 0.35), "入参字典不被原地修改")
