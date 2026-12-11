extends SceneTree
## UI 组件套件预览：把所有组件的各种状态摆在一屏（1280×960 画布）里并截图。
## 运行：godot --script res://tests/ui/kit_preview.gd -- --out=<绝对路径>
## 第 30 帧截 1280×720（kit_preview.png），再把窗口改成 1024×768（视口 1280×960），
## 再等 30 帧截 kit_preview_4x3.png，然后退出。

var _out := "E:/pinyin-game/build/smoke"
var _ui: Control
var _frames := 0
var _phase := 0


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	get_root().theme = AppTheme.build_theme()  # 根窗口挂主题（等同 get_window().theme）
	_report_assets()
	_build()
	process_frame.connect(_tick)


func _report_assets() -> void:
	var ui_font := AppTheme.font_ui()
	print("[kit_preview] ui 字体: ", "资源字体" if ui_font != ThemeDB.fallback_font else "内置回退（assets/fonts 未就绪）")
	print("[kit_preview] kai 字体: ", "资源字体" if AppTheme.font_kai() != ThemeDB.fallback_font else "内置回退")
	print("[kit_preview] title 字体: ", "资源字体" if AppTheme.font_title() != ThemeDB.fallback_font else "内置回退")
	var found := 0
	for nm in UiIcons.NAMES:
		if UiIcons.get_icon(nm) != null:
			found += 1
	print("[kit_preview] 图标: ", found, "/", UiIcons.NAMES.size(), " 可用（缺失时画简单形状）")


func _tick() -> void:
	_frames += 1
	if _phase == 0 and _frames >= 30:
		_snap("kit_preview.png")
		DisplayServer.window_set_size(Vector2i(1024, 768))
		_phase = 1
		_frames = 0
	elif _phase == 1 and _frames >= 30:
		_snap("kit_preview_4x3.png")
		_phase = 2
		print("[kit_preview] 完成")
		quit(0)


func _snap(file_name: String) -> void:
	var img := get_root().get_texture().get_image()
	if img == null:
		push_error("[kit_preview] 截图失败：画面镜像为空")
		return
	var path := _out.path_join(file_name)
	img.save_png(path)
	print("[kit_preview] 已保存 ", path, "  ", img.get_size())


## 把组件放到画布指定位置，并确保尺寸不小于其最小尺寸
func _put(c: Control, x: float, y: float) -> void:
	_ui.add_child(c)
	c.position = Vector2(x, y)
	var ms := c.get_combined_minimum_size()
	if c.size.x < ms.x or c.size.y < ms.y:
		c.size = ms


func _mk_button(variant: String, txt: String, w: float, h: float,
		pressed := false, disabled := false) -> Button:
	var b := Button.new()
	b.theme_type_variation = variant
	b.text = txt
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(w, h)
	b.size = Vector2(w, h)
	if pressed:
		# 用开关态让"按下"样式常驻，便于截图
		b.toggle_mode = true
		b.set_pressed_no_signal(true)
	if disabled:
		b.disabled = true
	return b


func _mk_label(variant: String, txt: String, fsize := 0) -> Label:
	var l := Label.new()
	l.theme_type_variation = variant
	l.text = txt
	if fsize > 0:
		l.add_theme_font_size_override("font_size", fsize)
	return l


func _build() -> void:
	_ui = Control.new()
	_ui.name = "KitPreview"
	_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	get_root().add_child(_ui)

	var sky := SkyBackground.new()
	sky.setup(260, true, true)
	_ui.add_child(sky)
	sky.set_anchors_preset(Control.PRESET_FULL_RECT)

	_build_tone_cards_and_bubbles()
	_build_buttons()
	_build_tiles_and_labels()
	_build_icons()
	_build_option_groups()
	_build_right_column()


## 第一行：标调卡三种状态 + 汉字气泡两种状态
func _build_tone_cards_and_bubbles() -> void:
	var c1 := ToneMarkCard.new()
	c1.setup()
	c1.set_letters(["m"], 1)  # 拼到一半：字母 + 占位下划线
	_put(c1, 16, 6)

	var c2 := ToneMarkCard.new()
	c2.setup()
	c2.set_letters(["m", "a"], 0)
	c2.set_tone(3)  # 已选调号：三声调号浮动在音节上方
	_put(c2, 328, 6)

	var c3 := ToneMarkCard.new()
	c3.setup()
	c3.show_placed("mǎ")  # 已放好：带调拼音
	_put(c3, 640, 6)

	var bub1 := CharBubble.new()
	bub1.setup()
	bub1.show_char("马")
	_put(bub1, 952, 4)

	var bub2 := CharBubble.new()
	bub2.setup()
	bub2.set_hidden_char(true)  # 听音题：大问号 + 耳朵 + 「看字」
	_put(bub2, 952, 180)


## 第二~四行：主题按钮各状态 + HoldButton + 标签变体
func _build_buttons() -> void:
	_put(_mk_button("SecondaryButton", "再来一局", 150, 52), 16, 178)
	_put(_mk_button("SecondaryButton", "继续战斗", 150, 52, true), 176, 178)
	_put(_mk_button("SecondaryButton", "家长报告", 150, 52, false, true), 336, 178)

	var hold := HoldButton.new()
	hold.setup("家长（长按）")
	_put(hold, 506, 174)

	_put(_mk_label("TitleLabel", "拼音坦克大战", 34), 726, 176)
	_put(_mk_label("OutlineLabel", "描边文字 26"), 726, 224)

	_put(_mk_button("PrimaryButton", "开始战斗", 190, 56), 16, 264)
	_put(_mk_button("PrimaryButton", "修好坦克", 190, 56, true), 216, 264)
	_put(_mk_button("PrimaryButton", "继续战斗", 190, 56, false, true), 416, 264)
	_put(_mk_button("AttackButton", "开始战斗", 230, 72), 626, 262)

	_put(_mk_button("AttackButton", "攻击！", 230, 72, true), 16, 356)
	_put(_mk_button("AttackButton", "攻击！", 230, 72, false, true), 256, 356)
	_put(_mk_label("PinyinLabel", "pīn yīn mǎ"), 506, 356)
	_put(_mk_label("MutedLabel", "弱化说明文字 22"), 506, 404)
	_put(_mk_label("HanziLabel", "拼音汉字", 44), 686, 352)
	_put(_mk_label("InkLabel", "普通文字 Ink 26"), 686, 414)


## 第五行：OptionTile 各种字号/状态（b/d/p 方向辨识是重点）
func _build_tiles_and_labels() -> void:
	# [文字, 字号, 按下, 禁用] —— 用真实 OptionTile 组件（文字自绘，尺寸恒 142×70）
	var specs := [["b", 64, false, false], ["d", 64, true, false], ["p", 64, false, true],
			["ang", 56, false, false], ["iao", 46, false, false], ["", 30, false, false]]
	var tx := 16.0
	for ts in specs:
		var tb := OptionGroup.OptionTile.new()
		tb.label_text = "无声母" if ts[0] == "" else ts[0]
		tb.label_size = ts[1]
		if ts[2]:
			tb.toggle_mode = true
			tb.set_pressed_no_signal(true)
		if ts[3]:
			tb.disabled = true
		_put(tb, tx, 452)
		tx += 150.0


## 第六行：全部 IconButton 图标（此刻多为降级形状）
func _build_icons() -> void:
	var ix := 16.0
	for nm in UiIcons.NAMES:
		var ib := IconButton.new()
		ib.setup(nm, 56)
		_put(ib, ix, 528)
		ix += 61.0


## 下面两行：OptionGroup 六种形态
func _build_option_groups() -> void:
	var g1 := OptionGroup.new()
	g1.setup("选声母", ["b", "p", "m", "d"])
	g1.set_step_number(1)
	g1.set_active(true)
	_put(g1, 16, 584)

	var g2 := OptionGroup.new()
	g2.setup("选韵母", ["an", "ang", "o", "e"])
	g2.set_step_number(2)
	g2.mark_wrong("ang")   # ✗ 禁用
	g2.mark_correct("an")  # ✓
	_put(g2, 326, 584)

	var g3 := OptionGroup.new()
	g3.setup("选韵母", ["i", "in", "ing", "ie"])
	g3.set_active(false)  # 非当前步骤：变灰
	_put(g3, 636, 584)

	var g4 := OptionGroup.new()
	g4.setup("选声调", [1, 2, 3, 4], true)
	g4.set_step_number(3)
	g4.set_active(true)
	_put(g4, 16, 774)

	var g5 := OptionGroup.new()
	g5.setup("选声母", ["", "b", "m", "d"])  # 含"无声母"
	_put(g5, 326, 774)

	var g6 := OptionGroup.new()
	g6.setup("选介母", ["i", "u", "ü"])  # 3 个选项 + 1 空格
	_put(g6, 636, 774)


## 右列：气泡 / 反馈条 / 血条 / 星星 / DarkPanel
func _build_right_column() -> void:
	var kinds := [["选出声母", "info"], ["想一想哦", "hint"], ["答错了哦", "wrong"],
			["答对啦！", "correct"], ["太棒了！", "praise"]]
	var y := 356.0
	for k in kinds:
		var b := FeedbackBanner.new()
		b.setup()
		b.custom_minimum_size = Vector2(312, 50)
		b.show_message(k[0], k[1])
		b.set_replay_visible(k[1] != "info")
		_put(b, 952, y)
		y += 51.0

	var hps := [["坦克", 80, 100], ["敌人", 40, 100], ["敌人", 15, 100]]
	var hy := 620.0
	for h in hps:
		var bar := HpBar.new()
		bar.setup(h[0])
		bar.set_value(h[1], h[2])
		bar.custom_minimum_size = Vector2(312, 28)
		_put(bar, 952, hy)
		hy += 33.0

	var s1 := StarRow.new()
	s1.setup(3)
	s1.set_filled(3)
	_put(s1, 952, 724)

	var s2 := StarRow.new()
	s2.setup(3)
	s2.set_filled(2)
	_put(s2, 952, 788)

	var panel := PanelContainer.new()
	panel.theme_type_variation = &"DarkPanel"
	var pv := VBoxContainer.new()
	panel.add_child(pv)
	pv.add_child(_mk_label("TitleLabel", "DarkPanel 面板", 24))
	pv.add_child(_mk_label("MutedLabel", "半透明深色面板"))
	panel.custom_minimum_size = Vector2(312, 0)
	_put(panel, 952, 852)
