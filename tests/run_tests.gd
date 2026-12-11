extends SceneTree

## 无头测试运行器：递归发现 res://tests/ 下全部 test_*.gd（跳过 smoke/ui 子目录），
## 第一帧同步跑完全部套件后退出（TECH_SPEC_B §7.1）。
## 用法：godot --headless --path <项目> --script res://tests/run_tests.gd -- --save=test
## 退出码：0 = 全过；1 = 有失败（加载失败、实例化失败或断言失败）。

const SKIP_DIRS := ["res://tests/smoke", "res://tests/ui"]
const SETTLE_MS := 400     # 退出前留给音频线程回收播放对象的时间（否则单帧退出会报 ObjectDB 残留）

var _ran := false
var _exit_code := 0
var _settle_until_ms := 0
var _passed := 0
var _failed := 0


func _process(_delta: float) -> bool:
	# 只跑一轮：不依赖 _initialize 时自动加载是否就绪。
	# 跑完后不立刻退出：等音频线程回收已停止的播放对象，再带着结果码退出。
	var now := Time.get_ticks_msec()
	if _ran:
		if now < _settle_until_ms:
			return false
		quit(_exit_code)
		return true
	_ran = true
	_exit_code = _run_all()
	_settle_until_ms = now + SETTLE_MS
	return false


func _run_all() -> int:
	var files: Array[String] = []
	_collect(files, "res://tests")
	files.sort()
	if files.is_empty():
		print("[FAIL] res://tests —— 未发现任何 test_*.gd")
		print("TESTS 0 passed, 0 failed")
		return 1
	for path in files:
		_run_suite(path)
	print("TESTS %d passed, %d failed" % [_passed, _failed])
	return 0 if _failed == 0 else 1


## 递归收集 test_*.gd，跳过 tests/smoke 与 tests/ui。
func _collect(out: Array[String], dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		var full := dir_path.path_join(entry)
		if dir.current_is_dir():
			if not entry.begins_with(".") and not SKIP_DIRS.has(full):
				_collect(out, full)
		elif entry.begins_with("test_") and entry.ends_with(".gd"):
			out.append(full)
		entry = dir.get_next()


func _run_suite(path: String) -> void:
	var script: Script = load(path)
	if script == null:
		print("[FAIL] %s —— 脚本加载失败" % path)
		_failed += 1
		return
	var s: McpTestSuite = null
	if script.can_instantiate():
		var inst: Variant = script.new()
		if inst is McpTestSuite:
			s = inst
	if s == null:
		print("[FAIL] %s —— 无法实例化或不是 McpTestSuite" % path)
		_failed += 1
		return
	# 收集 test_ 开头的方法，按名字排序。
	var methods: Array[String] = []
	for info in s.get_method_list():
		var mname := str(info.get("name", ""))
		if mname.begins_with("test_"):
			methods.append(mname)
	methods.sort()
	# 套件级生命周期。
	s.suite_setup({})
	if s._suite_failed:
		print("[FAIL] %s —— suite_setup: %s" % [s.suite_name(), s._suite_failed_message])
		_failed += 1
		s.suite_teardown()
		s._free_tracked()
		return
	# 逐用例：_reset → setup → 执行 → teardown。
	for m in methods:
		s._reset()
		s.setup()
		s.call(m)
		s.teardown()
		s._free_tracked()
		if s._skipped:
			print("[SKIP] %s::%s —— %s" % [s.suite_name(), m, s._skip_reason])
		elif s._failed:
			print("[FAIL] %s::%s —— %s" % [s.suite_name(), m, s._message])
			_failed += 1
		else:
			print("[PASS] %s::%s (%d 次断言)" % [s.suite_name(), m, s._assertion_count])
			_passed += 1
	s.suite_teardown()
	s._free_tracked()
