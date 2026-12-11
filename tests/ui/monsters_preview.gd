extends SceneTree
## 怪物在战斗舞台上的画面预览（截图用）：config.json 里每一档每一只怪各截一张。
## 运行：godot --path . --script res://tests/ui/monsters_preview.gd -- --save=test --out=<绝对路径>

var _out := "build/smoke/monsters"
var _stage: BattleStage = null
var _lineup: Array = []
var _i := -1
var _wait := 0
var _warm := 30                 # 开头几十帧窗口还没出画，先不截


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="):
			_out = s.substr(6)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	get_root().theme = AppTheme.build_theme()
	var f := FileAccess.open("res://data/config.json", FileAccess.READ)
	var parsed: Variant = JSON.parse_string(f.get_as_text()) if f != null else {}
	f = null
	if parsed is Dictionary:
		for t: Variant in (parsed as Dictionary).get("enemy_tiers", []):
			if t is Dictionary:
				_lineup.append_array((t as Dictionary).get("enemies", []))
	_stage = BattleStage.new()
	get_root().add_child(_stage)
	_stage.setup()
	_stage.set_reduced_motion(true)
	process_frame.connect(_tick)


func _tick() -> void:
	if _warm > 0:
		_warm -= 1
		return
	if _wait > 0:
		_wait -= 1
		if _wait == 0:
			_snap()
		return
	_i += 1
	if _i >= _lineup.size():
		print("[monsters_preview] 完成 %d 张" % _i)
		quit(0)
		return
	var e: Dictionary = _lineup[_i]
	var id := str(e.get("id", ""))
	_stage.set_enemy(id, str(e.get("name", "")), e)
	_stage.set_wave(_i % 3, 3, str(e.get("name", "")))
	_stage.set_enemy_hp(int(e.get("hp", 3)), int(e.get("hp", 3)))
	_wait = 8


## 等怪换好、舞台重绘之后再截当前这一只
func _snap() -> void:
	var e: Dictionary = _lineup[_i]
	var img := get_root().get_texture().get_image()
	if img != null:
		img.save_png(_out.path_join("%02d_%s.png" % [_i, str(e.get("id", ""))]))


func _process(_delta: float) -> bool:
	return false
