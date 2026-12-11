class_name TitleScreen
extends BaseScreen
## 标题画面（TECH_SPEC_B §5.1）：标题 + 开始按钮 + 今日进度 + 喇叭/家长入口。
## 角色装饰以底边中点站在地面上（坦克有接地阴影，不做待机浮动）。
## 角色用现有帧动画循环"打个小回合"：坦克开炮 → 一只怪物受击 → 它反击 → 坦克受击，
## 三只怪物轮流，不出声、不分胜负；减少动态时全部静止。

const GROUND_H := 120
const TANK_STAND := 4.0   # 坦克底边 = 草地顶边线 + 4px（草皮盖住履带最底部）

const DEMO_START_DELAY := 1.0    # 标题淡入后再开打
const DEMO_LOOP := 1.9           # 一个回合时长（8 只怪轮番，约 15 秒一轮）
# 首页怪物群（坦克力战群怪）：x 站位、h 显示高、dy 相对草地顶边的抬高（抬高 + 偏小 = 站得靠后）。
# 从左到右错落排开，不互相挡脸；顺序即绘制顺序。最左几只不压到今日进度文字
# （x ≈ 470–805，y ≈ 385–411）：这几只的头顶保持在 y ≥ 412。
const MONSTER_CROWD := [
	{"id": "ghost_sword", "name": "幽灵小剑客", "x": 530.0, "h": 145.0, "dy": -30.0, "float": true},
	{"id": "skeleton_archer", "name": "骷髅弓箭手", "x": 665.0, "h": 180.0, "dy": 0.0},
	{"id": "slime", "name": "史莱姆", "x": 800.0, "h": 175.0, "dy": -8.0},
	{"id": "spider", "name": "洞穴蜘蛛", "x": 918.0, "h": 140.0, "dy": -34.0},
	{"id": "zombie_king", "name": "僵尸王", "x": 1038.0, "h": 190.0, "dy": -8.0},
	{"id": "drowned_zombie", "name": "溺尸", "x": 1128.0, "h": 175.0, "dy": -38.0},
	{"id": "bat_dragon", "name": "小蝠龙", "x": 1232.0, "h": 125.0, "dy": -195.0, "float": true},
	{"id": "blaze", "name": "烈焰人", "x": 1205.0, "h": 180.0, "dy": 0.0},
]
# 首页怪的投掷物（与 data/config.json 的 throw 一致）
const MONSTER_THROW := {
	"skeleton_archer": "arrow", "spider": "web", "drowned_zombie": "water_ball",
	"ghost_sword": "ice_shard", "bat_dragon": "magic_orb", "slime": "slime_ball",
	"zombie_king": "rock", "blaze": "fireball",
}
const FLOAT_AMP := 7.0          # 悬浮怪上下漂浮幅度（px）
const BREATH := 1.03            # 待机呼吸：纵向最大放大比例

var start_button: Button = null

var _speaker_btn: IconButton = null
var _hold_btn: HoldButton = null
var _progress_label: Label = null
var _actors: Array[ActorView] = []
var _tank: ActorView = null
var _monster_ids := {}          # 怪物 ActorView → id（插入顺序 = 绘制顺序）
var _floaters: Array[ActorView] = []
var _lift := {}                 # 怪物 ActorView → 相对草地顶线的抬高（后排/悬浮）
var _float_base := {}           # 悬浮怪 ActorView → 未加漂浮时的站位 y
var _time := 0.0

var _reduced := false
var _demo_i := 0                 # 已打出的回合数（决定本次打谁）
var _stand_x := {}               # 角色下标 → 站位 x
var _shell: ActorView = null
var _trail: BattleStage.ShellTrail = null   # 小回合炮弹的尾焰
var _throwable: ActorView = null
var _flash: BattleStage.MuzzleFlash = null


func open(_payload: Dictionary) -> void:
	_reduced = reduced_motion()
	_build()
	_layout()
	_start_demo()
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method("play_music"):
		audio.call("play_music")

# ---------- 建树 ----------

func _build() -> void:
	# BaseScreen 已建背景（地面高 120，有远城和树）
	if background != null and is_instance_valid(background):
		background.set_reduced_motion(reduced_motion())

	var title := Label.new()
	title.name = "Title"
	title.theme_type_variation = &"TitleLabel"
	title.text = "拼音坦克大战"
	title.add_theme_font_size_override("font_size", 104)
	title.add_theme_color_override("font_color", AppTheme.color("gold"))
	title.add_theme_constant_override("outline_size", 10)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(title)

	var subtitle := Label.new()
	subtitle.name = "Subtitle"
	subtitle.theme_type_variation = &"OutlineLabel"
	subtitle.text = "看字拼拼音，开炮打怪物！"
	subtitle.add_theme_font_size_override("font_size", 30)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(subtitle)

	start_button = Button.new()
	start_button.name = "StartButton"
	start_button.theme_type_variation = &"AttackButton"
	start_button.text = "开始战斗"
	start_button.focus_mode = Control.FOCUS_NONE
	start_button.custom_minimum_size = Vector2(400, 92)
	start_button.pressed.connect(_on_start)
	add_child(start_button)

	_progress_label = Label.new()
	_progress_label.name = "Progress"
	_progress_label.theme_type_variation = &"OutlineLabel"
	_progress_label.add_theme_font_size_override("font_size", 26)
	_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_progress_label)
	_update_progress_text()

	_actors = [
		_make_tank(190),
		_make_actor("hero_idle", 345, 106, 190, "height", Color(0.3, 0.6, 0.8), "英雄"),
	]
	# 怪物群：按数组顺序入树 = 绘制顺序（后排 → 悬浮 → 前排），形成纵深
	for m: Dictionary in MONSTER_CROWD:
		var id := str(m.get("id", ""))
		var fb := Color("5f8a3a")
		var pal: Array = ActorView.dominant_colors(id + "_idle", 1)
		if not pal.is_empty():
			fb = pal[0]
		var actor := _make_actor(id + "_idle", float(m.get("x", 900.0)), float(m.get("h", 180.0)),
				float(m.get("h", 180.0)), "height", fb, str(m.get("name", "")))
		_monster_ids[actor] = id
		_lift[actor] = float(m.get("dy", 0.0))
		if bool(m.get("float", false)):
			_floaters.append(actor)
	_actors.append_array(_monster_ids.keys())
	_tank = _actors[0]
	_clamp_actors_right()
	_start_breathing()

	var bottom := HBoxContainer.new()
	bottom.name = "BottomRow"
	bottom.add_theme_constant_override("separation", 24)
	bottom.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(bottom)

	_speaker_btn = IconButton.new()
	_speaker_btn.setup("speaker_on" if not _muted() else "speaker_off", 64)
	_speaker_btn.pressed.connect(_toggle_mute)
	bottom.add_child(_speaker_btn)

	_hold_btn = HoldButton.new()
	_hold_btn.setup("家长（长按）")
	_hold_btn.custom_minimum_size = Vector2(220, 60)
	_hold_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_hold_btn.hold_completed.connect(_on_parent)
	bottom.add_child(_hold_btn)

	# 小回合用的炮弹 / 投掷物 / 炮口光斑（画在所有角色之上）；炮弹按弹体中心锚定
	_shell = ActorView.new()
	_shell.setup("shell", 68, 32, "width", Color("d8d2c2"), "shell")
	_shell.set_center_anchored(true)
	_shell.set_nearest_filter()
	_shell.visible = false
	add_child(_shell)
	_throwable = ActorView.new()
	_throwable.setup("rock", 48, 48, "width", Color("8a8a8a"), "rock")
	_throwable.visible = false
	add_child(_throwable)
	_flash = BattleStage.MuzzleFlash.new()
	_flash.visible = false
	add_child(_flash)


# ---------- 小回合（纯装饰，不出声） ----------

func _start_demo() -> void:
	if _reduced:
		return
	var seq := create_tween().set_loops()
	seq.tween_interval(DEMO_START_DELAY)
	seq.tween_callback(_demo_fire)
	seq.tween_interval(DEMO_LOOP)


func _demo_fire() -> void:
	# 步长 5 与 8 互质：相邻两回合打的怪隔得开，8 回合正好每只挨一发
	var monsters := _monster_ids.keys()
	var monster: ActorView = monsters[(_demo_i * 5 + 2) % monsters.size()]
	_demo_i += 1
	var muzzle := _tank.position + _tank.anchor_point(0.93, 0.42)
	# 打在怪物身体朝向坦克的一侧（不穿到正中）
	var target := monster.position + monster.center_point() \
			- Vector2(monster.display_size().x * 0.2, 0.0)
	_flash.position = muzzle + Vector2(12.0, 0.0)
	_flash.fire()
	_tank.set_tex("tank_fire")
	var base_x := _tank.position.x
	var recoil := create_tween()
	recoil.tween_property(_tank, "position:x", base_x - 10.0, 0.08)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	recoil.tween_property(_tank, "position:x", base_x, 0.2)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	recoil.tween_callback(func() -> void: _tank.set_tex("tank_idle"))
	_launch_shell(muzzle, target, monster)


func _demo_impact(monster: ActorView) -> void:
	_shell.visible = false
	if _trail != null and is_instance_valid(_trail):
		_trail.stop()  # 剩下的尾焰自己淡完
	var id := _monster_id(monster)
	# 爆点 = 炮弹命中处（身体朝坦克的一侧）
	var center := monster.position + monster.center_point() \
			- Vector2(monster.display_size().x * 0.2, 0.0)
	_burst(center, ActorView.dominant_colors(id + "_idle", 3), 14)
	monster.set_tex(id + "_hurt")
	monster.modulate = Color(1.6, 1.6, 1.6)
	var base_x := monster.position.x
	var tw := create_tween()
	tw.tween_property(monster, "position:x", base_x + 14.0, 0.08)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(monster, "modulate", Color.WHITE, 0.25)
	tw.parallel().tween_property(monster, "position:x", base_x, 0.25)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_callback(func() -> void: monster.set_tex(id + "_idle"))
	# 缓一口气，轮到它反击
	var next := create_tween()
	next.tween_interval(0.65)
	next.tween_callback(_demo_attack.bind(monster))


func _demo_attack(monster: ActorView) -> void:
	var id := _monster_id(monster)
	monster.set_tex(id + "_attack")
	var base_x := monster.position.x
	var lunge := create_tween()
	lunge.tween_property(monster, "position:x", base_x - 40.0, 0.22)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	lunge.tween_property(monster, "position:x", base_x, 0.2)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	lunge.tween_callback(func() -> void: monster.set_tex(id + "_idle"))
	_throwable.set_tex(str(MONSTER_THROW.get(id, "rock")))
	_launch(_throwable, monster.position + monster.anchor_point(0.2, 0.5),
			_tank.position + _tank.anchor_point(0.5, 0.5), 0.3, _demo_tank_hit)


func _demo_tank_hit() -> void:
	_throwable.visible = false
	var chest := _tank.position + _tank.anchor_point(0.5, 0.5)
	_burst(chest, [Color(0.45, 0.45, 0.45), Color(0.3, 0.3, 0.3)], 8)
	_tank.modulate = Color(1.7, 0.7, 0.6)
	var tw := create_tween()
	tw.tween_property(_tank, "modulate", Color.WHITE, 0.3)


## 小回合的炮弹：带尾焰沿直线飞到怪物身上，到达后回调
func _launch_shell(from: Vector2, to: Vector2, monster: ActorView) -> void:
	if _trail != null and is_instance_valid(_trail):
		_trail.stop()
	_trail = BattleStage.ShellTrail.new()
	add_child(_trail)
	move_child(_trail, _shell.get_index())  # 尾焰画在炮弹之下
	_trail.setup(_shell.display_size().x * 0.5, false, false)
	_shell.visible = true
	_shell.position = from
	var dir := (to - from).normalized()
	_shell.rotation = dir.angle()
	var trail := _trail
	var on_step := func(prev: Vector2, cur: Vector2) -> void: trail.follow(prev, cur, dir)
	_launch(_shell, from, to, 0.35, func() -> void: _demo_impact(monster), on_step)


## 弹体沿直线飞到目标点，到达后回调；on_step 非空时每帧带（上一帧位置, 当前位置）调用
func _launch(proj: ActorView, from: Vector2, to: Vector2, dur: float, on_done: Callable,
		on_step: Callable = Callable()) -> void:
	proj.visible = true
	proj.position = from
	var tw := create_tween()
	tw.tween_method(func(k: float) -> void:
		var prev: Vector2 = proj.position
		proj.position = from.lerp(to, k)
		if on_step.is_valid():
			on_step.call(prev, proj.position), 0.0, 1.0, dur)
	tw.tween_callback(on_done)


func _burst(pos: Vector2, colors: Array, amount: int) -> void:
	var burst := BattleStage.BlockBurst.new()
	add_child(burst)
	burst.spawn(pos, colors, amount, 200.0, Vector2(2.0, 4.0), 0.6, _reduced)


func _monster_id(actor: ActorView) -> String:
	return str(_monster_ids.get(actor, "zombie_king"))


# ---------- 待机动态（呼吸 / 悬浮）

## 每只怪错开相位做轻微呼吸（以底边中点为轴，纵向 1.0 ↔ 1.03），像活着而不是贴纸
func _start_breathing() -> void:
	if _reduced:
		return
	var i := 0
	for actor: ActorView in _monster_ids.keys():
		var tw := create_tween().set_loops()
		tw.tween_interval(0.17 * float(i))
		tw.tween_property(actor, "scale", Vector2(1.0, BREATH), 1.25)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		tw.tween_property(actor, "scale", Vector2.ONE, 1.25)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		i += 1
	set_process(true)


func _process(delta: float) -> void:
	if _reduced or _floaters.is_empty():
		return
	_time += delta
	var i := 0
	for actor: ActorView in _floaters:
		actor.position.y = _float_base.get(actor, actor.position.y) \
				+ sin(_time * 2.1 + float(i) * 1.7) * FLOAT_AMP
		i += 1


func _make_actor(tex_name: String, x: float, dw: float, dh: float, fit: String,
		fb_color: Color, label_text: String) -> ActorView:
	var actor := ActorView.new()
	actor.setup(tex_name, dw, dh, fit, fb_color, label_text)
	actor.position = Vector2(x, 0)
	add_child(actor)
	return actor


func _make_tank(x: float) -> ActorView:
	var actor := _make_actor("tank_idle", x, 250, 165, "width", Color("5a8a3c"), "坦克")
	actor.set_contact_shadow(true, 0.72, 13.0)  # 柔和接地阴影，跟随位移
	return actor


## 右侧角色不得超出右缘（按精灵实际宽高比校验）：先等比缩小，再左移兜底
func _clamp_actors_right(limit := 1272.0) -> void:
	for i in range(2, _actors.size()):
		var actor: ActorView = _actors[i]
		var guard := 0
		while actor.position.x + actor.display_size().x * 0.5 > limit and guard < 20:
			guard += 1
			actor.set_display_height(maxf(actor.display_size().y * 0.95, 120.0))
		var overflow := actor.position.x + actor.display_size().x * 0.5 - limit
		if overflow > 0.0:
			actor.position.x -= overflow


# ---------- 布局 ----------

func _layout() -> void:
	var sz := size
	var title: Label = get_node_or_null(^"Title") as Label
	if title != null:
		title.position = Vector2(0, 70)
		title.size = Vector2(sz.x, 130)
	var subtitle: Label = get_node_or_null(^"Subtitle") as Label
	if subtitle != null:
		subtitle.position = Vector2(0, 190)
		subtitle.size = Vector2(sz.x, 40)
	if start_button != null:
		start_button.position = Vector2((sz.x - 400.0) * 0.5, 270)
		start_button.size = Vector2(400, 92)
	if _progress_label != null:
		_progress_label.position = Vector2(0, 380)
		_progress_label.size = Vector2(sz.x, 36)
	if background != null and is_instance_valid(background):
		var g_top := background.ground_top_y()
		for i in range(_actors.size()):
			var actor: ActorView = _actors[i]
			# 坦克底边略压进草皮（草地顶边线 + 4px），其余角色踩在草地顶边线上；
			# 后排/悬浮怪按 _lift 抬高（更远 / 悬空）
			var y := g_top + float(_lift.get(actor, 0.0)) + (TANK_STAND if actor == _tank else 0.0)
			actor.position.y = y
			if _floaters.has(actor):
				_float_base[actor] = y
			# 站位 x 只在首次布局时记下；之后窗口变化只恢复站位，不跟着位移补间跑偏
			if not _stand_x.has(i):
				_stand_x[i] = actor.position.x
			else:
				actor.position.x = _stand_x[i]
	var bottom := get_node_or_null(^"BottomRow") as HBoxContainer
	if bottom != null:
		bottom.position = Vector2((sz.x - 308.0) * 0.5, sz.y - 24.0 - 64.0)
		bottom.size = Vector2(308, 64)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout()


# ---------- 行为 ----------

func _on_start() -> void:
	var app := get_node_or_null(^"/root/App")
	if app != null and app.has_method("start_session"):
		app.call("start_session")


func _on_parent() -> void:
	var app := get_node_or_null(^"/root/App")
	if app != null and app.has_method("request_screen"):
		app.call("request_screen", "parent", {"back": "title"})


func _toggle_mute() -> void:
	var app := get_node_or_null(^"/root/App")
	if app == null or not app.has_method("set_setting"):
		return
	var now := _muted()
	app.call("set_setting", "muted", not now)
	if _speaker_btn != null:
		_speaker_btn.set_icon_name("speaker_off" if not now else "speaker_on")


func _update_progress_text() -> void:
	var app := get_node_or_null(^"/root/App")
	var text := ""
	if app != null and app.has_method("daily_progress"):
		var p: Dictionary = app.call("daily_progress")
		if bool(p.get("done", false)):
			text = "今日目标完成！可以再练一局，也可以休息啦"
		else:
			text = "今日 第 %d/%d 局 · 已练 %d 分钟" % [
				maxi(0, int(p.get("sessions", 0))), maxi(1, int(p.get("target", 2))),
				maxi(0, int(p.get("minutes", 0)))]
	else:
		text = "今日 第 0/2 局 · 已练 0 分钟"
	if _progress_label != null:
		_progress_label.text = text


func _muted() -> bool:
	var app := get_node_or_null(^"/root/App")
	if app != null and app.has_method("get_setting"):
		return bool(app.call("get_setting", "muted"))
	return false
