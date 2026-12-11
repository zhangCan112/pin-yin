extends SceneTree
## 炮弹演出预览（截图用）：战斗舞台上依次打普通炮弹 / 完美暴击 / 减少动态三发，
## 出膛到命中逐帧连拍，把挑出的帧拼成 2×2 分镜图（每格 = 舞台上同一块 960×300 区域）。
## 运行：godot --path . --fixed-fps 60 --script res://tests/ui/shell_preview.gd -- --save=test --out=<绝对路径>
## 产物：<out>/<tag>_<n>.png 分镜（按 PICKS 顺序、从左到右从上到下；--fixed-fps 60 时一格 = 一帧）、
## <out>/<tag>_full_<帧>.png 整帧。tag = normal / crit / reduced。

## 连拍区域：坦克炮口到敌人，含地面（设计像素）
const CROP := Rect2(180.0, 100.0, 960.0, 300.0)
## 普通炮弹：第 0 帧出膛，约第 21 帧命中
const PICKS := [0, 1, 2, 3, 5, 8, 11, 14, 17, 19, 20, 21, 22, 24, 27, 32]
const FULL := [1, 2, 3, 8, 21, 23]
## 完美暴击：先蓄力 0.16s（约第 10 帧出膛），约第 31 帧命中，命中后顿帧再爆
const CRIT_PICKS := [10, 11, 12, 14, 17, 20, 23, 26, 29, 30, 31, 32, 34, 36, 40, 48]
const CRIT_FULL := [10, 11, 12, 20, 31, 34]

var _out := "E:/pinyin-game/build/smoke/shell"
var _stage: BattleStage = null
var _frames := 0


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var s := str(a)
		if s.begins_with("--out="):
			_out = s.substr(6)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	get_root().theme = AppTheme.build_theme()
	_stage = BattleStage.new()
	get_root().add_child(_stage)
	_stage.setup()
	_stage.set_enemy("zombie_king", "僵尸王", {"height": 290.0, "throw": "rock"})
	_stage.set_wave(0, 3, "僵尸王")
	_stage.set_enemy_hp(3, 4)
	_stage.set_player_hp(90, 100)
	_stage.set_charge(1, 3)
	_stage.show_question({"char": "见"}, false)  # 汉字气泡在弹道上，能看出避让
	process_frame.connect(_tick)


func _tick() -> void:
	_frames += 1
	if _frames == 40:
		_run()  # 开头几十帧窗口还没出画，先等一等


func _run() -> void:
	await _shot("normal", false, PICKS, FULL, false)
	await _settle(50)
	await _shot("crit", true, CRIT_PICKS, CRIT_FULL, false)
	await _settle(70)
	await _shot("reduced", false, PICKS, FULL, true)
	await _settle(90)  # 等碎屑、补间都收尾再退出，避免退出时残留实例
	print("[shell_preview] 完成 → ", _out)
	quit(0)


func _settle(n: int) -> void:
	for i in n:
		await process_frame


## 打一发并逐帧连拍；按 picks 拼分镜，full 里的帧另存整帧
func _shot(tag: String, crit: bool, picks: Array, full: Array, reduced: bool) -> void:
	_stage.set_reduced_motion(reduced)
	_stage.play_fire(crit, false)
	var total := 52 if crit else 40
	var shots: Array[Image] = []
	for i in total:
		await RenderingServer.frame_post_draw
		if i in full:
			get_root().get_texture().get_image().save_png(_out.path_join("%s_full_%02d.png" % [tag, i]))
		shots.append(_grab())
	var per := 4
	var cw := int(CROP.size.x)
	var ch := int(CROP.size.y)
	for s in int(ceil(picks.size() / float(per))):
		var sheet := Image.create_empty(cw * 2, ch * 2, false, Image.FORMAT_RGBA8)
		for j in per:
			var idx := s * per + j
			if idx >= picks.size():
				break
			var img: Image = shots[picks[idx]]
			var at := Vector2i((j % 2) * cw, floori(j * 0.5) * ch)
			sheet.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), at)
		sheet.save_png(_out.path_join("%s_%d.png" % [tag, s]))


## 截 CROP 区域（HiDPI 下窗口像素多于设计像素时缩回设计尺寸，分镜格子大小固定）
func _grab() -> Image:
	var full := get_root().get_texture().get_image()
	var k := full.get_width() / get_root().get_visible_rect().size.x
	var img := full.get_region(Rect2i(Vector2i(CROP.position * k), Vector2i(CROP.size * k)))
	if absf(k - 1.0) > 0.001:
		img.resize(int(CROP.size.x), int(CROP.size.y), Image.INTERPOLATE_LANCZOS)
	return img


func _process(_delta: float) -> bool:
	return false
