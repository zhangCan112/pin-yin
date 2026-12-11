extends SceneTree
## 首页预览（截图用）：标题画面连拍 4 张（间隔约 1.2s），能看到怪物群与小回合交火。
## 运行：godot --path . --script res://tests/ui/title_preview.gd -- --save=test --out=<绝对路径>

var _out := "build/smoke/title"
var _frames := 0
var _shots := 0
var _opened := false
var _screen: Control = null


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="):
			_out = s.substr(6)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	get_root().theme = AppTheme.build_theme()
	_screen = TitleScreen.new()
	get_root().add_child(_screen)
	# 与 Main 一致：先 add_child（_ready 建背景），再 open（建角色，画在背景之上）
	process_frame.connect(_tick)


func _tick() -> void:
	if not _opened:
		_opened = true
		_screen.call("open", {})
		return
	_frames += 1
	if _frames >= 80 + _shots * 72:
		var img := get_root().get_texture().get_image()
		if img != null:
			img.save_png(_out.path_join("title_%d.png" % _shots))
		_shots += 1
		if _shots >= 4:
			print("[title_preview] 完成")
			quit(0)


func _process(_delta: float) -> bool:
	return false
