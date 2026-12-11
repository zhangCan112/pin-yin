class_name BattleStage
extends Control
## 战斗舞台（TECH_SPEC_B §5.3）：上半屏。world 层（背景/演员/特效，屏幕震动只偏移它）+ hud 层。
## 贴图缺失一律降级（色块 + 名字）；动画时长按 §5.3 预算；
## set_reduced_motion 可关闭震动/漂浮/脉冲，以及开炮的后仰、硝烟和完美暴击的顿帧。

signal fire_impacted
signal attack_anim_done
signal defeat_anim_done
signal enter_anim_done
signal home_pressed
signal mute_pressed
signal replay_pressed
signal reveal_pressed

const GROUND_H := 46
const PANEL_HEIGHT := 330

const FIRE_TIME := 0.35          # 开炮到命中
const HIT_STOP := 0.07           # 完美暴击命中顿帧（减少动态时无）
const SHELL_SAG := 6.0           # 炮弹默认下坠量（px，≤12）
const SHELL_CLEAR := 10.0        # 从气泡下方经过时，弹体中心离气泡底边线的余量（px）
const SHELL_DIP_RUN := 150.0     # 出膛后压到气泡下方所需的过渡距离（px）
const SHELL_RISE_RUN := 300.0    # 临靶前回平到敌人身上的过渡距离上限（px）
const SHELL_AIM_DROP := 14.0     # 命中点最多低于炮口水平线这么多（px）：弹道走平，不从下往上挑
const HURT_TIME := 0.25          # 敌人受击
const ATTACK_TIME := 0.55        # 敌人反击
const DEFEAT_TIME := 1.1         # 敌人倒地
const ENTER_TIME := 0.7          # 新敌人滑入
const BANNER_TIME := 1.2         # 关卡横幅停留
const REPAIR_TIME := 0.6         # 坦克修复闪光

const TANK_X := 290.0
const ENEMY_X := 990.0
const STAND_OFFSET := 6.0        # 敌人底边站在地面上沿 + 6（草方块底座）
const TANK_STAND_OFFSET := 4.0   # 坦克底边 = 地面线 + 4：履带底部压进草皮（顶 6px 是草叶），不悬空

const ENEMY_PALETTE := {
	"zombie_king": [Color("6f9a3e"), Color("3f6a26"), Color("a5d76a")],
	"tnt_golem": [Color("a56a3e"), Color("7d4a2a"), Color("e2c179")],
	"blaze": [Color("f59e2b"), Color("e2622a"), Color("ffd24a")],
}
const ENEMY_HEIGHT := {"zombie_king": 290.0, "tnt_golem": 290.0, "blaze": 310.0}
const THROW_TEX := {"zombie_king": "rock", "tnt_golem": "tnt_block", "blaze": "fireball"}

var world: Node2D
var hud: Control

var _sky: SkyBackground
var _tank: ActorView
var _enemy: ActorView
var _enemy_id := "zombie_king"
var _colors: Array = ENEMY_PALETTE["zombie_king"]
var _throw_tex := "rock"
var _shell: ActorView
var _throwable: ActorView
var _flash: MuzzleFlash
var _shell_trail: ShellTrail = null   # 在飞的炮弹尾焰（画在炮弹之下）
var _shell_prev := Vector2.ZERO       # 炮弹上一帧位置（尾焰按走过的距离落点）
var _shell_dir := Vector2.RIGHT       # 炮弹当前朝向（命中火花往回溅）
var _shell_aim := Vector2.ZERO        # 本发的命中点（出膛时定，命中时沿用）
var _shell_flash: HitFlash = null     # 本发的命中闪光星（爆开时提到最上层）

var _enemy_bar: HpBar
var _player_bar: HpBar
var _charge_bar: ChargeBar
var _wave_label: Label
var _home_btn: IconButton
var _mute_btn: IconButton
var _bubble: CharBubble
var _banner: BannerCard
var _dim_overlay: ColorRect
var _flash_overlay: ColorRect
var _wave_text := ""
var _reduced := false

var _tank_base := Vector2.ZERO
var _enemy_base := Vector2.ZERO
var _state := ""                 # "fire" | "enemy_attack" | "defeat" | "enter" | ""
var _shake_tween: Tween = null
var _shot_clean := false
var _shot_finisher := false
var _last_finisher_idx := -1


func setup() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	anchor_bottom = 1.0
	offset_bottom = -float(PANEL_HEIGHT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	world = Node2D.new()
	world.name = "World"
	add_child(world)

	hud = Control.new()
	hud.name = "Hud"
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(hud)

	# 背景（天空/远城/云/46px 草地条）——world 最底层，震动时一起抖
	_sky = SkyBackground.new()
	_sky.setup(GROUND_H, true, true)
	_sky.set_reduced_motion(_reduced)
	world.add_child(_sky)

	# 终结技压暗层（盖在背景之上、演员之下，默认隐藏避免每帧全屏过度绘制）
	_dim_overlay = ColorRect.new()
	_dim_overlay.color = Color(0.04, 0.06, 0.14, 0.0)
	_dim_overlay.visible = false
	_dim_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	world.add_child(_dim_overlay)

	# 演员（底边中点锚定）；坦克带接地阴影（柔和椭圆，画在本体之下、跟随位移）
	_tank = ActorView.new()
	_tank.setup("tank_idle", 280, 185, "width", Color("5a8a3c"), "坦克")
	_tank.set_contact_shadow(true, 0.72, 13.0)
	world.add_child(_tank)

	_enemy = ActorView.new()
	_enemy.setup(_enemy_id + "_idle", 200, 290, "height", Color("5f8a3a"), "僵尸王")
	world.add_child(_enemy)

	# 炮弹：像素精灵（最近邻过滤）、按弹体中心锚定——position 就是弹心，
	# 弹道、命中点、气泡避让都按中心算
	_shell = ActorView.new()
	_shell.setup("shell", 68, 32, "width", Color("d8d2c2"), "shell")
	_shell.set_center_anchored(true)
	_shell.set_nearest_filter()
	_shell.visible = false
	world.add_child(_shell)

	_throwable = ActorView.new()
	_throwable.setup("rock", 48, 48, "width", Color("8a8a8a"), "rock")
	_throwable.visible = false
	world.add_child(_throwable)

	_flash = MuzzleFlash.new()
	_flash.visible = false
	world.add_child(_flash)

	# HUD
	_enemy_bar = HpBar.new()
	_enemy_bar.setup("")
	_enemy_bar.set_value(1, 1)
	hud.add_child(_enemy_bar)

	_wave_label = Label.new()
	_wave_label.theme_type_variation = &"OutlineLabel"
	_wave_label.add_theme_font_size_override("font_size", 24)
	_wave_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud.add_child(_wave_label)

	_player_bar = HpBar.new()
	_player_bar.setup("坦克")
	_player_bar.set_value(1, 1)
	hud.add_child(_player_bar)

	_charge_bar = ChargeBar.new()
	_charge_bar.set_value(0, 1)
	hud.add_child(_charge_bar)

	_home_btn = IconButton.new()
	_home_btn.setup("home", 56)
	_home_btn.pressed.connect(func() -> void: home_pressed.emit())
	hud.add_child(_home_btn)

	_mute_btn = IconButton.new()
	_mute_btn.setup("speaker_on" if not _muted() else "speaker_off", 56)
	_mute_btn.pressed.connect(func() -> void: mute_pressed.emit())
	hud.add_child(_mute_btn)

	_bubble = CharBubble.new()
	_bubble.setup()
	_bubble.replay_pressed.connect(func() -> void: replay_pressed.emit())
	_bubble.reveal_pressed.connect(func() -> void: reveal_pressed.emit())
	hud.add_child(_bubble)

	# 关卡横幅（盖在 world 之上、hud 之下也行；放最后保证可见）
	_banner = BannerCard.new()
	_banner.visible = false
	add_child(_banner)

	# 终结技命中瞬间白闪层（最顶层、默认隐藏避免每帧全屏过度绘制）
	_flash_overlay = ColorRect.new()
	_flash_overlay.color = Color(1.0, 0.98, 0.9, 0.0)
	_flash_overlay.visible = false
	_flash_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_flash_overlay)

	_layout()


func set_reduced_motion(reduced: bool) -> void:
	_reduced = reduced
	if _sky != null and is_instance_valid(_sky):
		_sky.set_reduced_motion(reduced)


func set_muted_icon(muted: bool) -> void:
	if _mute_btn != null and is_instance_valid(_mute_btn):
		_mute_btn.set_icon_name("speaker_off" if muted else "speaker_on")


# ---------- 状态注入 ----------

func set_wave(index: int, total: int, enemy_name: String) -> void:
	_wave_text = "第 %d/%d 关 · %s" % [index + 1, maxi(1, total), enemy_name]
	if _wave_label != null:
		_wave_label.text = _wave_text


## 敌人 id + 显示名 + 外观参数（enemy 配置项本身）：height 显示高、throw 投掷物、
## palette 可选碎块调色板（缺省从待机贴图取主色）。决定贴图 / 投掷物 / 粒子调色板 / 显示高。
func set_enemy(id: String, display_name: String, style: Dictionary = {}) -> void:
	# 没有贴图的 id 退回僵尸王，保证画面不出色块
	_enemy_id = id if ActorView.load_tex(id + "_idle") != null else "zombie_king"
	var h := float(style.get("height", ENEMY_HEIGHT.get(_enemy_id, 290.0)))
	_colors = _resolve_palette(_enemy_id, style)
	_throw_tex = str(style.get("throw", THROW_TEX.get(_enemy_id, "rock")))
	_enemy.setup(_enemy_id + "_idle", 200, h, "height",
			(_colors[0] as Color), display_name)
	_layout()


func _resolve_palette(enemy_id: String, style: Dictionary) -> Array:
	var custom: Variant = style.get("palette", [])
	if custom is Array and not (custom as Array).is_empty():
		var out: Array = []
		for c: Variant in (custom as Array):
			out.append(c as Color if c is Color else Color(str(c)))
		if not out.is_empty():
			return out
	if ENEMY_PALETTE.has(enemy_id):
		return ENEMY_PALETTE[enemy_id]
	return ActorView.dominant_colors(enemy_id + "_idle", 3)


func set_enemy_hp(hp: int, max_hp: int) -> void:
	if _enemy_bar != null and is_instance_valid(_enemy_bar):
		_enemy_bar.set_value(hp, max_hp)


func set_player_hp(hp: int, max_hp: int) -> void:
	if _player_bar != null and is_instance_valid(_player_bar):
		_player_bar.set_value(hp, max_hp)


func set_charge(current: int, goal: int) -> void:
	if _charge_bar != null and is_instance_valid(_charge_bar):
		_charge_bar.set_value(current, goal)


# ---------- 题目显示 ----------

func show_question(item: Dictionary, listen: bool) -> void:
	if _bubble != null and is_instance_valid(_bubble):
		_bubble.show_char(str(item.get("char", "")))
		set_char_hidden(listen)


func set_char_hidden(hidden: bool) -> void:
	if _bubble != null and is_instance_valid(_bubble):
		_bubble.set_hidden_char(hidden)


func show_pinyin(pinyin: String) -> void:
	if _bubble != null and is_instance_valid(_bubble):
		_bubble.show_pinyin(pinyin)


## 冒烟用：气泡上的「看字」按钮（听音题才可见）
func reveal_button() -> Control:
	if _bubble == null or not is_instance_valid(_bubble):
		return null
	return _bubble.get("_reveal_btn") as Control


# ---------- 动画 ----------

## 开炮：支持三档演出
## - 普通（clean=false）：炮口焰 + 硝烟 + 火花尾焰 + 命中闪光，紧凑轻击
## - 完美暴击（clean=true, finisher=false）：蓄力前摇 + 金色炮弹 + 顿帧/冲击波/强震屏
## - 终结技（finisher=true）：《黄金太阳》风格压暗 + 蓄力光球 + 超级光束/流星/天雷/光柱 + 大爆炸
func play_fire(clean: bool = false, finisher: bool = false) -> void:
	if _state == "fire":
		return
	_state = "fire"
	_shot_clean = clean
	_shot_finisher = finisher
	if finisher:
		_play_finisher_fire()
		return
	if clean:
		_play_crit_fire()
		return
	_launch_shell(false)


func _play_crit_fire() -> void:
	var muzzle := _tank_global(_tank.anchor_point(0.93, 0.42))
	if _in_bubble_x(muzzle.x):
		muzzle.y = maxf(muzzle.y, _bubble_bottom_limit())
	# 蓄力前摇（0.16s）：炮口聚光 + 坦克微压缩蓄势
	var orb := ChargeOrb.new()
	orb.position = muzzle
	orb.max_radius = 28.0
	world.add_child(orb)
	orb.play(0.16, false)
	if not _reduced:
		var prep := create_tween()
		prep.tween_property(_tank, "scale", Vector2(1.06, 0.94), 0.14)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		prep.tween_property(_tank, "scale", Vector2.ONE, 0.06)
	var go := create_tween()
	go.tween_interval(0.16)
	go.tween_callback(func() -> void:
		_launch_shell(true))


func _launch_shell(crit: bool) -> void:
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "fire", 0.0, 0.05)
		if crit:
			audio.call("play_sfx", "combo", -2.0)
	var muzzle := _tank_global(_tank.anchor_point(0.93, 0.42))
	# 炮弹不得穿过汉字气泡：出发点落在气泡横向范围内时压到气泡底边以下
	if _in_bubble_x(muzzle.x):
		muzzle.y = maxf(muzzle.y, _bubble_bottom_limit())
	var target := _shell_aim_point(muzzle.y)
	_shell_aim = target

	# 炮口焰 + 换开火贴图 + 后坐
	_flash.position = muzzle + Vector2(12.0, 0.0)
	_flash.fire(crit)
	_tank.set_tex("tank_fire")
	var recoil_dist := 16.0 if crit else 10.0
	var recoil := create_tween()
	recoil.tween_property(_tank, "position:x", _tank_base.x - recoil_dist, 0.08)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	recoil.tween_property(_tank, "position:x", _tank_base.x, 0.2)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	recoil.tween_callback(func() -> void:
		if _state == "fire":
			_tank.set_tex("tank_idle"))
	if not _reduced:
		# 车体绕底边中点后仰 ≤1.5° 再落回（悬挂吃住后坐力）+ 炮口硝烟 + 轻震
		var pitch := create_tween()
		pitch.tween_property(_tank, "rotation", -0.022 if crit else -0.014, 0.06)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		pitch.tween_property(_tank, "rotation", 0.0, 0.24)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_muzzle_smoke(muzzle, crit)
		_shake_world(3.0 if crit else 2.0, 0.1)

	# 炮弹：出膛瞬间沿弹道拉长再回弹；完美暴击放大、泛金光、尾焰更粗
	var base := 1.45 if crit else 1.0
	var arc := _shell_arc(muzzle, target, base)
	_shell.visible = true
	_shell.position = muzzle
	_shell.rotation = 0.0
	_shell.modulate = Color(1.35, 1.2, 0.55) if crit else Color.WHITE
	_shell.scale = Vector2(base * 1.28, base * 0.78)
	var stretch := create_tween()
	stretch.tween_property(_shell, "scale", Vector2(base, base), 0.1)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	var trail := ShellTrail.new()
	world.add_child(trail)
	world.move_child(trail, _shell.get_index())  # 尾焰画在炮弹之下
	trail.setup(_shell.display_size().x * base * 0.5, crit, _reduced)
	_shell_trail = trail
	_shell_prev = muzzle
	_shell_dir = Vector2.RIGHT
	var tw := create_tween()
	tw.tween_method(_shell_step.bind(muzzle, target, arc), 0.0, 1.0, FIRE_TIME)
	tw.tween_callback(_on_shell_impact)


func _play_finisher_fire() -> void:
	var idx := randi() % 4
	if idx == _last_finisher_idx:
		idx = (idx + 1) % 4
	_last_finisher_idx = idx
	match idx:
		0:
			_finisher_mega_beam()
		1:
			_finisher_meteor_rain()
		2:
			_finisher_thunder_storm()
		_:
			_finisher_solar_pillar()


func _start_finisher_dim(col: Color, banner_text: String) -> void:
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "combo")
	if _dim_overlay != null:
		_dim_overlay.visible = true
		_dim_overlay.color = Color(col.r, col.g, col.b, 0.0)
		var dim_tw := create_tween()
		dim_tw.tween_property(_dim_overlay, "color:a", col.a if not _reduced else col.a * 0.6, 0.25)
	if _banner != null:
		_banner.show_banner(banner_text, 0.95)


func _finish_finisher_climax(target: Vector2, extra_colors: Array, flash_col: Color) -> void:
	if _state == "fire":
		_state = ""
	_tank.set_tex("tank_idle")
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "explode", 2.5)
		audio.call("play_sfx", "hit", 1.5)
	if _flash_overlay != null and not _reduced:
		_flash_overlay.visible = true
		_flash_overlay.color = Color(flash_col.r, flash_col.g, flash_col.b, 0.7)
		var fl := create_tween()
		fl.tween_property(_flash_overlay, "color:a", 0.0, 0.28)
		fl.tween_callback(func() -> void: _flash_overlay.visible = false)
	if _dim_overlay != null:
		var undim := create_tween()
		undim.tween_property(_dim_overlay, "color:a", 0.0, 0.35)
		undim.tween_callback(func() -> void: _dim_overlay.visible = false)
	_spawn_ring(target, Color("fff3b0"), 200.0, 0.5)
	_spawn_ring(target, extra_colors[0] as Color, 130.0, 0.36)
	var colors := _palette().duplicate()
	for c in extra_colors:
		colors.append(c)
	var web := OS.has_feature("web")
	var burst_n := 14 if _reduced else (28 if web else 64)
	_burst(target, colors, burst_n, 360.0, Vector2(3.0, 6.5), 0.85)
	if not _reduced:
		_shake_world(16.0, 0.38)
		var sq := create_tween()
		sq.tween_property(_enemy, "scale", Vector2(0.72, 1.28), 0.08)
		sq.tween_property(_enemy, "scale", Vector2.ONE, 0.22)
	_enemy.modulate = Color.WHITE
	fire_impacted.emit.call_deferred()


## 大招 1：超级光束炮（蓄力光球 + 多层巨型光束 + 伴随电弧）
func _finisher_mega_beam() -> void:
	var muzzle := _tank_global(_tank.anchor_point(0.93, 0.42))
	var target := _enemy_global(_enemy.anchor_point(0.5, 0.45))
	if _in_bubble_x(muzzle.x):
		muzzle.y = maxf(muzzle.y, _bubble_bottom_limit())
	_start_finisher_dim(Color(0.04, 0.06, 0.14, 0.62), "★ 超级大炮 ★")
	var orb := ChargeOrb.new()
	orb.position = muzzle
	orb.max_radius = 60.0
	world.add_child(orb)
	orb.play(0.70, true)
	if not _reduced:
		var tense := create_tween()
		tense.tween_property(_tank, "scale", Vector2(1.1, 0.9), 0.52)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tense.tween_property(_tank, "position:x", _tank_base.x - 8.0, 0.18)

	var web := OS.has_feature("web")
	var audio := get_node_or_null(^"/root/Audio")
	var seq := create_tween()
	seq.tween_interval(0.70)
	seq.tween_callback(func() -> void:
		if audio != null:
			audio.call("play_sfx", "fire", 2.0)
			audio.call("play_sfx", "explode", -1.0)
		_tank.set_tex("tank_fire")
		_tank.scale = Vector2.ONE
		var recoil := create_tween()
		recoil.tween_property(_tank, "position:x", _tank_base.x - 24.0, 0.08)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		recoil.tween_property(_tank, "position:x", _tank_base.x, 0.32)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		var beam := MegaBeam.new()
		world.add_child(beam)
		beam.fire(muzzle, target, 0.65, _reduced)
		var arc := LightningBolt.new()
		world.add_child(arc)
		arc.strike(muzzle, target, Color("64e9ff"), 0.52, 26.0)
		if not _reduced:
			_shake_world(12.0, 0.58)
		_enemy.set_tex(_enemy_id + "_hurt")
		_enemy.modulate = Color(2.0, 1.85, 1.1)
		_spawn_ring(target, Color("ffd24a"), 135.0, 0.42)
		_burst(target, [Color("ffd24a"), Color("fff3b0"), Color("64e9ff")], 16 if web else 30, 260.0, Vector2(2.5, 5.5), 0.65))
	seq.tween_interval(0.62)
	seq.tween_callback(func() -> void:
		_finish_finisher_climax(target, [Color("ffd24a"), Color("64e9ff"), Color("fff3b0")], Color(1.0, 0.98, 0.9)))


## 大招 2：天降流星雨（信号弹冲天 + 5 颗烈焰流星连环轰炸）
func _finisher_meteor_rain() -> void:
	var muzzle := _tank_global(_tank.anchor_point(0.93, 0.42))
	var target := _enemy_global(_enemy.anchor_point(0.5, 0.45))
	_start_finisher_dim(Color(0.08, 0.04, 0.16, 0.64), "★ 天降火星雨 ★")
	var audio := get_node_or_null(^"/root/Audio")
	var web := OS.has_feature("web")
	# 坦克朝天发射信号弹
	_tank.set_tex("tank_fire")
	if audio != null:
		audio.call("play_sfx", "fire", 1.0)
	var flare := MeteorStrike.new()
	world.add_child(flare)
	flare.launch(muzzle, Vector2(muzzle.x + 140.0, -60.0), 0.34, Color("ffd24a"), 18.0)

	var seq := create_tween()
	seq.tween_interval(0.38)
	# 4 颗小流星连环砸落 + 第 5 颗巨型流星终结
	for i in 4:
		var idx := i
		seq.tween_callback(func() -> void:
			var offset := Vector2(randf_range(-55.0, 55.0), randf_range(-40.0, 25.0))
			var hit_pt := target + offset
			var start_pt := Vector2(hit_pt.x - 240.0 + float(idx) * 35.0, -90.0)
			var m := MeteorStrike.new()
			world.add_child(m)
			m.launch(start_pt, hit_pt, 0.24, Color("ff7b29"), 24.0)
			var impact := create_tween()
			impact.tween_interval(0.22)
			impact.tween_callback(func() -> void:
				if audio != null:
					audio.call("play_sfx", "explode", -1.5)
				_enemy.set_tex(_enemy_id + "_hurt")
				_enemy.modulate = Color(1.9, 1.3, 0.8)
				_spawn_ring(hit_pt, Color("ff7b29"), 95.0, 0.28)
				_burst(hit_pt, [Color("ff7b29"), Color("ffd24a"), Color("fff3b0")], 8 if web else 16, 220.0, Vector2(2.0, 4.5), 0.5)
				if not _reduced:
					_shake_world(8.0, 0.14)))
		seq.tween_interval(0.16)
	# 第 5 颗巨型流星
	seq.tween_callback(func() -> void:
		var big := MeteorStrike.new()
		world.add_child(big)
		big.launch(Vector2(target.x - 220.0, -120.0), target, 0.32, Color("ff4d29"), 46.0))
	seq.tween_interval(0.32)
	seq.tween_callback(func() -> void:
		_finish_finisher_climax(target, [Color("ff7b29"), Color("ffd24a"), Color("ff4d29")], Color(1.0, 0.9, 0.75)))


## 大招 3：雷电风暴（天降连环巨雷 + 狂暴电弧终结）
func _finisher_thunder_storm() -> void:
	var muzzle := _tank_global(_tank.anchor_point(0.93, 0.42))
	var target := _enemy_global(_enemy.anchor_point(0.5, 0.45))
	_start_finisher_dim(Color(0.03, 0.06, 0.18, 0.68), "★ 超级天风击 ★")
	var audio := get_node_or_null(^"/root/Audio")
	var web := OS.has_feature("web")
	var orb := ChargeOrb.new()
	orb.position = muzzle
	orb.max_radius = 40.0
	world.add_child(orb)
	orb.play(0.38, true)

	var seq := create_tween()
	seq.tween_interval(0.38)
	# 3 道天雷连劈
	for i in 3:
		var idx := i
		seq.tween_callback(func() -> void:
			if audio != null:
				audio.call("play_sfx", "hit", 1.0)
				audio.call("play_sfx", "explode", -2.0)
			var dx := float(idx - 1) * 48.0
			var hit_pt := target + Vector2(dx, randf_range(-20.0, 15.0))
			var sky_pt := Vector2(hit_pt.x + randf_range(-40.0, 40.0), -20.0)
			var bolt := LightningBolt.new()
			world.add_child(bolt)
			bolt.strike(sky_pt, hit_pt, Color("64e9ff"), 0.26, 38.0)
			_enemy.set_tex(_enemy_id + "_hurt")
			_enemy.modulate = Color(1.5, 1.9, 2.2)
			_spawn_ring(hit_pt, Color("64e9ff"), 110.0, 0.3)
			_burst(hit_pt, [Color("64e9ff"), Color("fff3b0"), Color("ffd24a")], 10 if web else 18, 250.0, Vector2(2.0, 4.5), 0.5)
			if not _reduced:
				_shake_world(10.0, 0.16))
		seq.tween_interval(0.24)
	# 终结三叉巨雷齐劈
	seq.tween_callback(func() -> void:
		for dx in [-42.0, 0.0, 42.0]:
			var bolt := LightningBolt.new()
			world.add_child(bolt)
			bolt.strike(Vector2(target.x + dx, -20.0), target, Color("fff3b0"), 0.34, 44.0)
		_finish_finisher_climax(target, [Color("64e9ff"), Color("fff3b0"), Color("ffd24a")], Color(0.85, 0.96, 1.0)))


## 大招 4：太阳神之光（黄金太阳致敬 · 魔法光阵 + 通天金光柱）
func _finisher_solar_pillar() -> void:
	var muzzle := _tank_global(_tank.anchor_point(0.93, 0.42))
	var target := _enemy_global(_enemy.anchor_point(0.5, 0.45))
	_start_finisher_dim(Color(0.14, 0.08, 0.02, 0.62), "★ 金日终结 ★")
	var audio := get_node_or_null(^"/root/Audio")
	var web := OS.has_feature("web")
	# 脚下先展开金色光环
	_spawn_ring(_enemy_base, Color("ffd24a"), 150.0, 0.55)
	var orb := ChargeOrb.new()
	orb.position = muzzle
	orb.max_radius = 44.0
	world.add_child(orb)
	orb.play(0.48, false)

	var seq := create_tween()
	seq.tween_interval(0.48)
	seq.tween_callback(func() -> void:
		if audio != null:
			audio.call("play_sfx", "fire", 1.5)
			audio.call("play_sfx", "explode", 0.5)
		_tank.set_tex("tank_fire")
		var pillar := SolarPillar.new()
		world.add_child(pillar)
		pillar.erupt(_enemy_base.x, _enemy_base.y + 10.0, 0.78, _reduced)
		_enemy.set_tex(_enemy_id + "_hurt")
		_enemy.modulate = Color(2.1, 1.9, 1.0)
		_spawn_ring(target, Color("fff3b0"), 160.0, 0.48)
		_burst(target, [Color("ffd24a"), Color("fff3b0"), Color("ff9e2c")], 16 if web else 30, 280.0, Vector2(2.5, 5.5), 0.7)
		if not _reduced:
			_shake_world(13.0, 0.65))
	seq.tween_interval(0.70)
	seq.tween_callback(func() -> void:
		_finish_finisher_climax(target, [Color("ffd24a"), Color("fff3b0"), Color("ff9e2c")], Color(1.0, 0.96, 0.8)))


## 弹道推进：出膛快、临靶略减速（1.3 → 0.7 倍平均速度，总时长仍是 FIRE_TIME），
## 弹体朝向弹道切线，尾焰沿走过的路径落点。
func _shell_step(t: float, from: Vector2, to: Vector2, arc: Dictionary) -> void:
	var k := minf(1.0, 1.3 * t - 0.3 * t * t)
	var p := _shell_path(k, from, to, arc)
	var dir := _shell_path(minf(k + 0.03, 1.0), from, to, arc) - p
	if dir.length() > 0.01:
		_shell_dir = dir.normalized()
	_shell.position = p
	_shell.rotation = _shell_dir.angle()
	if _shell_trail != null and is_instance_valid(_shell_trail):
		_shell_trail.follow(_shell_prev, p, _shell_dir)
	_shell_prev = p


## 命中点：敌人身体中线偏左（朝坦克一侧）约 1/5 身宽处——炮弹碰到身体就炸，不穿到正中。
## 个子高的敌人不瞄正中：命中点最多低于炮口水平线 SHELL_AIM_DROP，弹道走平、不从下往上挑。
func _shell_aim_point(muzzle_y: float) -> Vector2:
	var center := _enemy.position + _enemy.center_point()
	return Vector2(center.x - _enemy.display_size().x * 0.2,
			maxf(center.y, muzzle_y + SHELL_AIM_DROP))


## 弹道上的一点：直线插值 + 平滑下坠（arc 见 _shell_arc）。不上拱。
func _shell_path(k: float, from: Vector2, to: Vector2, arc: Dictionary) -> Vector2:
	var x := lerpf(from.x, to.x, k)
	var y := lerpf(from.y, to.y, k) + float(arc.get("amp", 0.0)) * _dip_window(x, arc)
	return Vector2(x, y)


## 弹道下坠：坦克恒在左、炮弹向右飞。直线弹道被汉字气泡挡住时，压到
## "弹体中心 ≥ 气泡底边线 + 余量"再从下方通过，没挡住时只轻微下坠（SHELL_SAG）。
## 余量按弹体实际大小算（scale 是弹体放大倍数：完美暴击更大，要多让几像素）。
## 下坠量乘一个平滑窗口——出膛后 SHELL_DIP_RUN 内压下去、气泡横向范围（两端各让出
## 半个弹长）内保持、临靶前回平，全程连续不跳变。
## 返回 {x0, x1, x2, x3, amp}：窗口在 x0→x1 升到 1、x1..x2 保持、x2→x3 降回 0。
func _shell_arc(from: Vector2, to: Vector2, scale := 1.0) -> Dictionary:
	var span := to.x - from.x
	if span < 1.0:
		return {}
	var amp := SHELL_SAG
	var size := _shell.display_size() * scale
	var half_len := size.x * 0.5
	if _bubble != null and is_instance_valid(_bubble):
		var bx0 := _bubble.position.x - 8.0 - half_len
		var bx1 := _bubble.position.x + _bubble.size.x + 8.0 + half_len
		if bx1 > from.x and bx0 < to.x:
			# 过渡段至少留 40px，免得出膛点就是窗口全高（炮弹凭空低一截）
			bx0 = clampf(bx0, from.x + 40.0, to.x)
			bx1 = clampf(bx1, bx0, to.x)
			var y0 := lerpf(from.y, to.y, (bx0 - from.x) / span)
			var y1 := lerpf(from.y, to.y, (bx1 - from.x) / span)
			var need := _bubble_bottom_limit() + SHELL_CLEAR + maxf(0.0, size.y * 0.5 - 12.0) \
					- minf(y0, y1)
			var w := {"x0": maxf(from.x, bx0 - SHELL_DIP_RUN), "x1": bx0,
					"x2": bx1, "x3": minf(to.x, bx1 + SHELL_RISE_RUN)}
			# 过渡段被出膛点截短时窗口在气泡边缘不足 1，按比例加大下坠量补足
			var wmin := minf(_dip_window(bx0, w), _dip_window(bx1, w))
			amp = maxf(amp, need / maxf(wmin, 0.15))
			w["amp"] = amp
			return w
	return {"x0": from.x, "x1": from.x + span * 0.12, "x2": to.x - span * 0.16,
			"x3": to.x - span * 0.05, "amp": amp}


func _dip_window(x: float, w: Dictionary) -> float:
	return _smooth01(float(w.get("x0", 0.0)), float(w.get("x1", 0.0)), x) \
			* (1.0 - _smooth01(float(w.get("x2", 0.0)), float(w.get("x3", 0.0)), x))


static func _smooth01(e0: float, e1: float, x: float) -> float:
	var t := clampf((x - e0) / maxf(e1 - e0, 0.001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func _throw_step(k: float, from: Vector2, to: Vector2) -> void:
	var p := from.lerp(to, k)
	p.y += sin(k * PI) * 8.0  # 轻微下坠，不上拱
	if _in_bubble_x(p.x) and p.y < _bubble_bottom_limit():
		p.y = _bubble_bottom_limit()
	_throwable.position = p


## 气泡底边 + 余量：炮弹/投掷物全程不得高于此线（气泡横向范围内）
func _bubble_bottom_limit() -> float:
	if _bubble != null and is_instance_valid(_bubble):
		return _bubble.position.y + _bubble.size.y + 6.0
	return 232.0


func _in_bubble_x(x: float) -> bool:
	if _bubble != null and is_instance_valid(_bubble):
		return x > _bubble.position.x - 8.0 and x < _bubble.position.x + _bubble.size.x + 8.0
	return false


func _on_shell_impact() -> void:
	_shell.visible = false
	_shell.scale = Vector2.ONE
	_shell.modulate = Color.WHITE
	_shell.rotation = 0.0
	if _shell_trail != null and is_instance_valid(_shell_trail):
		_shell_trail.stop()  # 剩下的尾焰自己淡完
	_shell_trail = null
	if _state == "fire":
		_state = ""
	var crit := _shot_clean
	var target := _shell_aim
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "explode", 1.0 if crit else 0.0)
		audio.call("play_sfx", "hit", 1.0 if crit else 0.0)
	# 命中瞬间：闪光星 + 敌人受击帧亮白定格；完美暴击先顿帧 HIT_STOP 再爆开
	var flash := HitFlash.new()
	flash.position = target
	world.add_child(flash)
	_shell_flash = flash
	var stop := HIT_STOP if crit and not _reduced else 0.0
	flash.play(stop, 0.16 if crit else 0.12, 1.5 if crit else 1.0)
	_enemy.set_tex(_enemy_id + "_hurt")
	_enemy.modulate = Color(1.9, 1.8, 1.2) if crit else Color(1.6, 1.6, 1.6)
	if stop > 0.0:
		var hold := create_tween()
		hold.tween_interval(stop)
		hold.tween_callback(_shell_hit.bind(target, crit))
	else:
		_shell_hit(target, crit)


## 命中爆开：方块碎屑 + 回溅火花（+ 完美暴击的冲击波环 / 强震屏）、敌人后仰，最后通知调用方。
## 与 _on_shell_impact 分开，是为了完美暴击能"先定格、再爆开"（顿帧）。
func _shell_hit(target: Vector2, crit: bool) -> void:
	if crit:
		var colors := _palette().duplicate()
		colors.append(Color("ffd24a"))
		colors.append(Color("fff3b0"))
		_burst(target, colors, 42, 280.0, Vector2(2.5, 5.2), 0.78)
		_spawn_ring(target, Color("ffd24a"), 110.0, 0.32)
		if not _reduced:
			_shake_world(10.0, 0.26)
	else:
		_burst(target, _palette(), 22, 220.0, Vector2(2.0, 4.2), 0.65)
		if not _reduced:
			_shake_world(5.0, 0.18)
	_hit_sparks(target, crit)
	# 闪光星盖在碎屑和火花之上（命中那一眼先看到白光）
	if _shell_flash != null and is_instance_valid(_shell_flash):
		world.move_child(_shell_flash, world.get_child_count() - 1)
	# 敌人受击：后仰回位 + 亮闪退去 + 完美暴击时挤压形变
	var knock := 24.0 if crit else 14.0
	var tw := create_tween()
	tw.tween_property(_enemy, "position:x", _enemy_base.x + knock, 0.08)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if crit and not _reduced:
		tw.parallel().tween_property(_enemy, "scale", Vector2(0.84, 1.16), 0.08)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(_enemy, "modulate", Color.WHITE, HURT_TIME)
	tw.parallel().tween_property(_enemy, "position:x", _enemy_base.x, HURT_TIME)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	if crit and not _reduced:
		tw.parallel().tween_property(_enemy, "scale", Vector2.ONE, HURT_TIME)\
				.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_callback(func() -> void:
		if _state == "":
			_enemy.set_tex(_enemy_id + "_idle"))
	# 命中瞬间通知（调用方先 await 再触发本函数所在的回调链）
	fire_impacted.emit.call_deferred()


## 命中火花：小亮方块大多朝回程方向溅开（像被敌人弹回来），少数四散
func _hit_sparks(pos: Vector2, crit: bool) -> void:
	var sparks := PixelBits.new()
	sparks.setup([Color("fff4d6"), Color("ffd24a")], [Color("f5a623")],
			Vector2(0.14, 0.26), Vector2(4.0, 8.0), Vector2(1.0, 3.0), 500.0, 1.5, 0.3)
	world.add_child(sparks)
	var n := 18 if crit else 12
	if _reduced:
		n = maxi(4, n / 2)
	sparks.burst(pos, -_shell_dir, 1.0, n, Vector2(260.0, 620.0))
	sparks.burst(pos, -_shell_dir, PI, maxi(2, n / 3), Vector2(80.0, 260.0))


## 炮口硝烟：几团浅灰方块朝斜上方飘散、变大、淡去（画在坦克之下）
func _muzzle_smoke(muzzle: Vector2, crit: bool) -> void:
	var smoke := PixelBits.new()
	smoke.setup([Color("fbf8f0")], [Color("d9d3c7")], Vector2(0.38, 0.55),
			Vector2(12.0, 16.0), Vector2(22.0, 30.0), -60.0, 2.5, 0.2, Vector2(0.7, 0.9))
	world.add_child(smoke)
	world.move_child(smoke, _tank.get_index())
	smoke.burst(muzzle + Vector2(14.0, -6.0), Vector2(0.6, -1.0).normalized(), 0.8,
			10 if crit else 7, Vector2(60.0, 150.0) if crit else Vector2(50.0, 120.0))


func _spawn_ring(pos: Vector2, col: Color, max_r: float, dur: float) -> void:
	if _reduced:
		return
	var ring := ShockwaveRing.new()
	ring.position = pos
	world.add_child(ring)
	ring.play(col, max_r, dur)


## 敌人反击：扑击 + 投掷物飞向坦克 → 坦克受击；结束发 attack_anim_done
func play_enemy_attack() -> void:
	if _state == "defeat" or _state == "enter":
		# 这两种状态不可能被打断成反击，但保证 await attack_anim_done 不悬死
		var t := create_tween()
		t.tween_interval(0.15)
		t.tween_callback(attack_anim_done.emit)
		return
	if _state == "enemy_attack":
		return
	_state = "enemy_attack"
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "enemy_throw")
	_enemy.set_tex(_enemy_id + "_attack")
	var hand := _enemy_global(_enemy.anchor_point(0.2, 0.45))
	var chest := _tank_global(_tank.anchor_point(0.5, 0.5))
	# 投掷物不得穿过汉字气泡：出发点落在气泡横向范围内时压到气泡底边以下
	if _in_bubble_x(hand.x):
		hand.y = maxf(hand.y, _bubble_bottom_limit())

	# 扑击（前 40px 再回位）
	var lunge := create_tween()
	lunge.tween_property(_enemy, "position:x", _enemy_base.x - 40.0, 0.22)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	lunge.tween_property(_enemy, "position:x", _enemy_base.x, 0.2)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

	# 投掷物
	_throwable.visible = not _reduced
	_throwable.set_tex(_throw_tex)
	_throwable.position = hand
	var throw_tw := create_tween()
	throw_tw.tween_method(_throw_step.bind(hand, chest), 0.0, 1.0, 0.3)
	throw_tw.tween_callback(_on_throw_hit)

	# 动画收尾：贴图回 idle + 发结束信号
	var done := create_tween()
	done.tween_interval(ATTACK_TIME)
	done.tween_callback(func() -> void:
		_throwable.visible = false
		if _state == "enemy_attack":
			_state = ""
			_enemy.set_tex(_enemy_id + "_idle")
		attack_anim_done.emit())


func _on_throw_hit() -> void:
	_throwable.visible = false
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "tank_hit")
	var chest := _tank_global(_tank.anchor_point(0.5, 0.5))
	_burst(chest, [Color(0.45, 0.45, 0.45), Color(0.3, 0.3, 0.3)], 10, 90.0, Vector2(2.0, 3.5), 0.9)
	if not _reduced:
		_shake_world(4.0, 0.16)
	_tank.modulate = Color(1.7, 0.7, 0.6)
	var tw := create_tween()
	tw.tween_property(_tank, "modulate", Color.WHITE, 0.3)


## 敌人倒地：dead 贴图 + 淡出 + 碎块爆散（1.1s）→ defeat_anim_done
func play_enemy_defeated() -> void:
	if _state == "defeat":
		return
	_state = "defeat"
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "block_break")
		audio.call("play_sfx", "explode")
	_enemy.set_tex(_enemy_id + "_dead")
	var center := _enemy_global(_enemy.anchor_point(0.5, 0.5))
	_burst(center, _palette(), 60 if not _reduced else 15, 320.0, Vector2(2.5, 6.0), 1.0)
	var tw := create_tween()
	tw.tween_property(_enemy, "modulate:a", 0.0, DEFEAT_TIME - 0.3)
	tw.tween_callback(func() -> void:
		_enemy.visible = false
		_enemy.modulate = Color.WHITE
		_state = ""
		defeat_anim_done.emit())


## 新敌人入场：右侧滑入 + 中央关卡横幅 → enter_anim_done
func play_enemy_enter() -> void:
	if _state == "enter":
		return
	_state = "enter"
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "enemy_enter")
	_enemy.visible = true
	_enemy.modulate = Color.WHITE
	# 有蓄势帧的怪（烈焰人的 blaze_power 等）登场时先亮这一帧
	var has_power := ActorView.load_tex(_enemy_id + "_power") != null
	_enemy.set_tex(_enemy_id + ("_power" if has_power else "_idle"))
	var tw := create_tween()
	tw.tween_property(_enemy, "position:x", _enemy_base.x, ENTER_TIME)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_callback(func() -> void:
		if has_power and _state == "enter":
			_enemy.set_tex(_enemy_id + "_idle"))
	# 关卡横幅
	if _banner != null:
		_banner.show_banner(_wave_text, BANNER_TIME)
	var done := create_tween()
	done.tween_interval(BANNER_TIME)
	done.tween_callback(func() -> void:
		if _state == "enter":
			_state = ""
		enter_anim_done.emit())


## 坦克被毁：冒烟
func play_player_defeated() -> void:
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "defeat")
	_tank.set_tex("tank_dead")
	var pos := _tank_global(_tank.anchor_point(0.5, 0.6))
	_burst(pos, [Color(0.35, 0.35, 0.35), Color(0.5, 0.5, 0.5), Color(0.25, 0.25, 0.25)],
			16 if not _reduced else 4, 70.0, Vector2(2.5, 5.0), 1.4)


## 修好坦克：金色闪光（"+20" 浮字由画面层负责）
func play_repair() -> void:
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null:
		audio.call("play_sfx", "repair")
	_tank.set_tex("tank_idle")
	_tank.modulate = Color(1.8, 1.6, 0.7)
	var tw := create_tween()
	tw.tween_property(_tank, "modulate", Color.WHITE, REPAIR_TIME)
	var pos := _tank_global(_tank.anchor_point(0.5, 0.4))
	_burst(pos, [Color("ffd24a"), Color("fff3b0"), Color("f5a623")],
			14 if not _reduced else 4, 110.0, Vector2(1.5, 3.0), 0.7)


# ---------- 浮字 ----------

func show_float_text(text: String, kind: String) -> void:
	var cfg := {"size": 34, "color": AppTheme.color("white"), "above_tank": false}
	match kind:
		"combo":
			cfg = {"size": 44, "color": AppTheme.color("gold"), "above_tank": false}
		"perfect":
			cfg = {"size": 34, "color": AppTheme.color("green"), "above_tank": false}
		"repair":
			cfg = {"size": 32, "color": AppTheme.color("green"), "above_tank": true}
		"pinyin":
			cfg = {"size": 48, "color": AppTheme.color("white"), "above_tank": false}
		_:
			pass
	var above: bool = cfg["above_tank"]
	var actor := _tank if above else _enemy
	var base := actor.position + Vector2(0, -actor.display_size().y - 26.0)
	var ft := FloatText.new()
	ft.text = text
	ft.font_size = int(cfg["size"])
	ft.text_color = cfg["color"]
	ft.position = base + Vector2(0, 0)
	world.add_child(ft)
	var tw := create_tween()
	if not _reduced:
		tw.tween_property(ft, "position:y", base.y - 46.0, 1.0)\
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(ft, "modulate:a", 0.0, 1.0)\
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_callback(ft.queue_free)


# ---------- 内部 ----------

func _palette() -> Array:
	return _colors


func _tank_global(local: Vector2) -> Vector2:
	return _tank.position + local


func _enemy_global(local: Vector2) -> Vector2:
	return _enemy.position + local


## 方块碎屑爆散：自管理 BlockBurst（Web 上 CPUParticles2D + color_ramp 颜色不可靠）
func _burst(pos: Vector2, colors: Array, amount: int, speed: float,
		scale_range: Vector2, lifetime: float) -> void:
	var n := maxi(1, amount / 4) if _reduced else maxi(4, amount)
	var burst := BlockBurst.new()
	world.add_child(burst)
	burst.spawn(pos, colors, n, speed, scale_range, lifetime, _reduced)


## 屏幕震动：只偏移 world 层，结束归零
func _shake_world(px: float, dur: float) -> void:
	if _reduced:
		return
	if _shake_tween != null and _shake_tween.is_valid():
		_shake_tween.kill()
	world.position = Vector2.ZERO
	_shake_tween = create_tween()
	for i in 4:
		var off := Vector2(randf_range(-px, px), randf_range(-px * 0.6, px * 0.6))
		_shake_tween.tween_property(world, "position", off, dur / 5.0)
	_shake_tween.tween_property(world, "position", Vector2.ZERO, dur / 5.0)


func _muted() -> bool:
	if not is_inside_tree():
		return false  # 入树前（如探针 _initialize）无法走绝对路径取 App
	var app := get_node_or_null(^"/root/App")
	if app != null and app.has_method("get_setting"):
		return bool(app.call("get_setting", "muted"))
	return false


# ---------- 布局 ----------

func _layout() -> void:
	var sz := size
	if _sky != null and is_instance_valid(_sky):
		_sky.position = Vector2.ZERO
		_sky.size = sz
	if _dim_overlay != null and is_instance_valid(_dim_overlay):
		_dim_overlay.position = Vector2.ZERO
		_dim_overlay.size = sz
	var ground_y := sz.y - float(GROUND_H)
	_tank_base = Vector2(TANK_X, ground_y + TANK_STAND_OFFSET)
	_enemy_base = Vector2(ENEMY_X, ground_y + STAND_OFFSET)
	if _enemy != null and is_instance_valid(_enemy):
		if _state == "enter":
			_enemy.position.x = _enemy_base.x  # 滑入目标同步
			_enemy.position.y = _enemy_base.y
		elif _enemy.visible:
			_enemy.position = _enemy_base
	if _tank != null and is_instance_valid(_tank):
		_tank.position = _tank_base
	if _flash != null and is_instance_valid(_flash):
		_flash.position = _tank_global(_tank.anchor_point(0.93, 0.42))

	# HUD：血条与气泡水平居中；主页贴左、静音贴右
	var bar_w := 300.0
	if _enemy_bar != null and is_instance_valid(_enemy_bar):
		_enemy_bar.position = Vector2((sz.x - bar_w) * 0.5, 14.0)
		_enemy_bar.size = Vector2(bar_w, 28)
	if _wave_label != null:
		_wave_label.position = Vector2((sz.x - bar_w) * 0.5 - 12.0 - 420.0, 13.0)
		_wave_label.size = Vector2(420, 30)
	if _player_bar != null and is_instance_valid(_player_bar):
		_player_bar.position = Vector2(88.0, 44.0)
		_player_bar.size = Vector2(220, 28)
	if _charge_bar != null and is_instance_valid(_charge_bar):
		_charge_bar.position = Vector2(88.0, 78.0)
		_charge_bar.size = Vector2(220, 22)
	if _home_btn != null:
		_home_btn.position = Vector2(20.0, 14.0)
	if _mute_btn != null:
		_mute_btn.position = Vector2(sz.x - 20.0 - 56.0, 14.0)
	if _bubble != null and is_instance_valid(_bubble):
		_bubble.position = Vector2(sz.x * 0.5 - 84.0, 58.0)
	if _banner != null and is_instance_valid(_banner):
		_banner.position = Vector2(sz.x * 0.5, sz.y * 0.4)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout()


# ---------- 内部类 ----------

## 炮口焰（像素风：白炽方核 + 金色十字 + 橙色斜刺，朝炮管方向更长）。
## fire() 后瞬间炸开、DUR 秒内淡出并自动隐藏；节点复用，位置由调用方设。
class MuzzleFlash:
	extends Node2D

	const DUR := 0.13
	var _age := 0.0
	var _big := false       # 完美暴击：更大更亮

	func fire(big := false) -> void:
		_big = big
		_age = 0.0
		scale = Vector2.ONE
		modulate = Color.WHITE
		visible = true
		set_process(true)
		queue_redraw()

	func _process(delta: float) -> void:
		if not visible:
			set_process(false)
			return
		_age += delta
		if _age >= DUR:
			visible = false
			set_process(false)
			return
		queue_redraw()

	func _draw() -> void:
		var k := clampf(_age / DUR, 0.0, 1.0)
		var m := 1.6 if _big else 1.0
		var open := minf(1.0, k / 0.25)            # 前 1/4 炸开
		var a := 1.0 - smoothstep(0.25, 1.0, k)    # 后 3/4 淡出
		var orange := AppTheme.fade(Color("ffb347") if _big else Color("f5a623"), a)
		var gold := AppTheme.fade(Color("ffe27a") if _big else Color("ffd24a"), a)
		var white := AppTheme.fade(Color(1.0, 0.97, 0.88), a)
		var reach := Px.snap((44.0 + 16.0 * open) * m)    # 前向主刺
		var side := Px.snap((20.0 + 12.0 * open) * m)     # 上下副刺
		var th := Px.snap(maxf(4.0, (16.0 - 8.0 * open) * m))
		var core := Px.snap(maxf(4.0, (24.0 - 12.0 * open) * m))
		# 尾端（炮管里）只留一小截
		Px.star(self, -12.0 * m, reach, side, th, core, Px.snap((26.0 + 18.0 * open) * m),
				orange, gold, white)


## 命中闪光：像素四芒星（白核 + 金十字 + 橙色斜刺）。先定格 hold 秒（顿帧用），
## 再炸开淡出，结束后自毁。
class HitFlash:
	extends Node2D

	var _age := 0.0
	var _hold := 0.0
	var _dur := 0.12
	var _m := 1.0

	func play(hold: float, dur: float, m := 1.0) -> void:
		_hold = maxf(0.0, hold)
		_dur = maxf(0.04, dur)
		_m = m
		queue_redraw()

	func _process(delta: float) -> void:
		_age += delta
		if _age >= _hold + _dur:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var k := clampf((_age - _hold) / _dur, 0.0, 1.0)
		var e := 1.0 - (1.0 - k) * (1.0 - k)     # 先快后慢地炸开
		var a := 1.0 - k * k
		var orange := AppTheme.fade(Color("f5a623"), a)
		var gold := AppTheme.fade(Color("ffd24a"), a)
		var white := AppTheme.fade(Color(1.0, 0.97, 0.88), a)
		var arm := Px.snap((18.0 + 34.0 * e) * _m)
		var th := Px.snap(maxf(4.0, (12.0 - 8.0 * e) * _m))
		var core := Px.snap(maxf(4.0, (22.0 - 14.0 * e) * _m))
		Px.star(self, -arm, arm, arm, th, core, Px.snap((24.0 + 26.0 * e) * _m),
				orange, gold, white)


## 像素特效的共用画法
class Px:
	## 长度吸附到 4px 网格（最小 4），保持像素画的硬边
	static func snap(v: float) -> float:
		return maxf(4.0, floorf(v / 4.0) * 4.0)

	## 像素星芒：橙色斜刺 + 金色十字 + 白炽方核。十字横向两端到 x_min（负）/ x_max，
	## 纵向 ±side；th 是十字臂厚、core 是方核边长、diag 是斜刺伸出的长度
	static func star(ci: CanvasItem, x_min: float, x_max: float, side: float, th: float,
			core: float, diag: float, orange: Color, gold: Color, white: Color) -> void:
		# 斜刺：沿四条对角线排出去、越远越小的方块（像素画里 45° 的尖刺只能这样画）
		var step := diag / 3.2
		var d := step * 0.7
		var s := th
		for i in 3:
			for sx in [-1.0, 1.0]:
				for sy in [-1.0, 1.0]:
					ci.draw_rect(Rect2(floorf(sx * d - s * 0.5), floorf(sy * d - s * 0.5), s, s), orange)
			d += step
			s = maxf(4.0, floorf(s * 0.62))
		# 十字（橙底金心）
		ci.draw_rect(Rect2(x_min - th, -th * 0.5, x_max - x_min + th * 2.0, th), orange)
		ci.draw_rect(Rect2(-th * 0.5, -side, th, side * 2.0), orange)
		ci.draw_rect(Rect2(x_min * 0.5 - th * 0.5, -th * 0.25, (x_max - x_min) * 0.5 + th, th * 0.5), gold)
		ci.draw_rect(Rect2(-th * 0.25, -side * 0.7, th * 0.5, side * 1.4), gold)
		ci.draw_rect(Rect2(-core * 0.5, -core * 0.5, core, core), white)


## 像素碎屑组：一个节点自管理全部小方块（每帧一次 _draw，Web 上开销最小）。
## burst() 一次性扇形喷出（命中火花 / 炮口硝烟）；start_trail() + follow() 沿路径按
## 走过的距离等距落点（尾焰）。每粒按寿命从 size0 缩到 size1、从起始色变到结束色，
## 最后一段淡出。不再生成且碎屑清空后自行 queue_free。
class PixelBits:
	extends Node2D

	var _bits: Array = []          # {p, v, age, life, s0, s1, c0, c1, a}
	var _c0: Array = []            # 起始色（随机取）
	var _c1: Array = []            # 结束色（随机取；空 = 不变色）
	var _life := Vector2(0.2, 0.3)
	var _size0 := Vector2(6.0, 8.0)
	var _size1 := Vector2(2.0, 3.0)
	var _grav := 0.0
	var _drag := 0.0
	var _fade := 0.4               # 寿命走过这一比例后开始线性淡出
	var _alpha := Vector2(0.85, 1.0)
	var _step := 0.0               # > 0：尾焰模式，按走过的距离等距生成
	var _per_step := 1
	var _carry := 0.0
	var _active := false           # 尾焰还在跟随

	## life / size0 / size1 / alpha 是 (最小, 最大)；grav 重力（负 = 上飘）、drag 速度衰减
	func setup(colors: Array, colors_end: Array, life: Vector2, size0: Vector2, size1: Vector2,
			grav := 0.0, drag := 0.0, fade_from := 0.4, alpha := Vector2(0.85, 1.0)) -> void:
		_c0 = colors
		_c1 = colors_end
		_life = life
		_size0 = size0
		_size1 = size1
		_grav = grav
		_drag = drag
		_fade = clampf(fade_from, 0.0, 0.99)
		_alpha = alpha

	## 一次性喷出 count 粒：以 dir 为轴、±spread 弧度内随机方向，速度在 speed 范围内
	func burst(pos: Vector2, dir: Vector2, spread: float, count: int, speed: Vector2) -> void:
		var axis := dir.angle()
		for i in maxi(1, count):
			var ang := axis + randf_range(-spread, spread)
			_spawn(pos, Vector2.from_angle(ang) * randf_range(speed.x, speed.y))

	## 尾焰模式：之后每调一次 follow()，都沿 from→to 每 step 像素落 per_step 粒
	func start_trail(step: float, per_step := 1) -> void:
		_step = maxf(2.0, step)
		_per_step = maxi(1, per_step)
		_active = true

	func follow(from: Vector2, to: Vector2, vel: Vector2, jitter: float) -> void:
		if _step <= 0.0 or not _active:
			return
		var dist := from.distance_to(to)
		if dist < 0.01:
			return
		var t := _carry
		while t < dist:
			var at := from.lerp(to, t / dist)
			for i in _per_step:
				var off := Vector2(randf_range(-jitter, jitter), randf_range(-jitter, jitter))
				_spawn(at + off, vel + off * 3.0)
			t += _step
		_carry = t - dist

	func stop() -> void:
		_active = false

	func _spawn(pos: Vector2, vel: Vector2) -> void:
		var c1: Variant = null
		if _c1.size() > 0:
			c1 = _c1[randi() % _c1.size()]
		_bits.append({
			"p": pos, "v": vel,
			"age": 0.0, "life": randf_range(_life.x, _life.y),
			"s0": randf_range(_size0.x, _size0.y), "s1": randf_range(_size1.x, _size1.y),
			"c0": _c0[randi() % _c0.size()], "c1": c1,
			"a": randf_range(_alpha.x, _alpha.y),
		})

	func _process(delta: float) -> void:
		if _bits.is_empty():
			if not _active:
				queue_free()
			return
		var i := _bits.size() - 1
		while i >= 0:
			var b: Dictionary = _bits[i]
			b["age"] = float(b["age"]) + delta
			if float(b["age"]) >= float(b["life"]):
				_bits.remove_at(i)
			else:
				var v: Vector2 = b["v"]
				v.y += _grav * delta
				if _drag > 0.0:
					v *= maxf(0.0, 1.0 - _drag * delta)
				b["v"] = v
				b["p"] = (b["p"] as Vector2) + v * delta
			i -= 1
		queue_redraw()

	func _draw() -> void:
		for b_v in _bits:
			var b: Dictionary = b_v
			var k := float(b["age"]) / float(b["life"])
			var s := maxf(2.0, floorf(lerpf(float(b["s0"]), float(b["s1"]), k)))
			var col: Color = b["c0"]
			if b["c1"] != null:
				col = col.lerp(b["c1"] as Color, k)
			var a := float(b["a"])
			if k > _fade:
				a *= 1.0 - (k - _fade) / (1.0 - _fade)
			col.a = a
			# 位置取整：像素方块不糊
			var p: Vector2 = b["p"]
			draw_rect(Rect2(floorf(p.x - s * 0.5), floorf(p.y - s * 0.5), s, s), col)


## 炮弹尾焰：自带两层碎屑（亮焰 + 烟团），按炮弹走过的距离等距落点。
## 挂在炮弹所在的父节点里、排在炮弹之前（画在炮弹下面）；follow() 跟随弹体，
## stop() 之后等碎屑淡完自行销毁。
class ShellTrail:
	extends Node2D

	var _flame: PixelBits = null
	var _smoke: PixelBits = null
	var _tail := 28.0         # 弹尾到弹体中心的距离
	var _jitter := 5.0
	var _on := false

	## tail_half：弹体半长；crit：完美暴击（更粗更金）；reduced：减少动态（只留稀疏亮焰）
	func setup(tail_half: float, crit: bool, reduced: bool) -> void:
		_tail = tail_half * 0.86
		var hot: Array = [Color("fff4d6"), Color("ffd24a")]
		var cool: Array = [Color("f5a623"), Color("ff7b29")]
		if crit:
			hot = [Color("fffbe6"), Color("ffe27a"), Color("ffd24a")]
			cool = [Color("ffb347"), Color("ff7b29")]
		_flame = PixelBits.new()
		_flame.setup(hot, cool, Vector2(0.18, 0.28),
				Vector2(15.0, 20.0) if crit else Vector2(9.0, 13.0),
				Vector2(6.0, 8.0) if crit else Vector2(3.0, 5.0), 0.0, 3.0, 0.35)
		_flame.start_trail(18.0 if reduced else (7.0 if crit else 6.0), 2 if crit else 1)
		add_child(_flame)
		_jitter = 4.0 if reduced else (10.0 if crit else 4.0)
		_on = true
		if reduced:
			return
		_smoke = PixelBits.new()
		_smoke.setup([Color("ffe9b0")] if crit else [Color("fbf7ee")],
				[Color("e0c48a")] if crit else [Color("d6d0c4")],
				Vector2(0.16, 0.26), Vector2(7.0, 10.0), Vector2(14.0, 20.0),
				-40.0, 1.5, 0.2, Vector2(0.45, 0.65))
		_smoke.start_trail(22.0 if crit else 26.0)
		add_child(_smoke)

	## 沿上一帧位置到当前位置的路落点；dir 是弹体朝向
	func follow(from: Vector2, to: Vector2, dir: Vector2) -> void:
		if not _on:
			return
		var back := -dir * _tail
		var drift := -dir * 45.0
		_flame.follow(from + back, to + back, drift, _jitter)
		if _smoke != null:
			# 烟团落在尾焰上方一点，往上飘
			var lift := Vector2(0.0, -9.0)
			_smoke.follow(from + back + lift, to + back + lift, drift + Vector2(0.0, -28.0), _jitter)

	func stop() -> void:
		_on = false
		if _flame != null:
			_flame.stop()
		if _smoke != null:
			_smoke.stop()

	func _process(_delta: float) -> void:
		if _on:
			return
		var flame_gone := _flame == null or not is_instance_valid(_flame)
		var smoke_gone := _smoke == null or not is_instance_valid(_smoke)
		if flame_gone and smoke_gone:
			queue_free()


## 浮起并淡出的文字
class FloatText:
	extends Node2D
	var text := ""
	var font_size := 34
	var text_color := Color.WHITE

	func _draw() -> void:
		var f := AppTheme.font_ui()
		var half := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x * 0.5
		draw_string_outline(f, Vector2(-half, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				font_size, 8, AppTheme.color("ink"))
		draw_string(f, Vector2(-half, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				font_size, text_color)


## 关卡横幅：奶油底棕边卡 + 大字
class BannerCard:
	extends Control

	const CARD := Vector2(560, 96)
	var _text := ""

	func show_banner(text: String, hold: float) -> void:
		_text = text
		visible = true
		modulate = Color(1, 1, 1, 0)
		scale = Vector2(0.9, 0.9)
		pivot_offset = Vector2.ZERO
		var tw := create_tween()
		tw.tween_property(self, "modulate:a", 1.0, 0.2)
		tw.parallel().tween_property(self, "scale", Vector2.ONE, 0.25)\
				.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_interval(maxf(hold - 0.55, 0.1))
		tw.tween_property(self, "modulate:a", 0.0, 0.35)
		tw.tween_callback(func() -> void: visible = false)

	func _draw() -> void:
		var sb := AppTheme.flat_stylebox(AppTheme.color("cream"), AppTheme.color("brown"), 14, 4)
		sb.shadow_color = AppTheme.color("dirt_dark")
		sb.shadow_offset = Vector2(0, 5)
		draw_style_box(sb, Rect2(-CARD * 0.5, CARD))
		var f := AppTheme.font_title()
		var fs := 40
		var half := f.get_string_size(_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x * 0.5
		draw_string_outline(f, Vector2(-half, 12), _text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				fs, 8, AppTheme.color("ink"))
		draw_string(f, Vector2(-half, 12), _text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
				AppTheme.color("white"))


## 手写方块碎屑（Web 上 CPUParticles2D + color_ramp 颜色不可靠，不用粒子系统）。
## spawn 后自管理：重力积分 + 旋转 + 生命最后 40% 淡出，结束后整体 queue_free。
class BlockBurst:
	extends Node2D

	const TEX_PATH := "res://assets/sprites/particle_square.png"
	const GRAVITY := 900.0

	var _lifetime := 0.7
	var _age := 0.0
	var _blocks: Array = []   # {node: Node2D, vel: Vector2, spin: float, base: Color}

	func spawn(pos: Vector2, colors: Array, count: int, speed: float,
			size_range: Vector2, lifetime: float, reduced: bool) -> void:
		position = pos
		_lifetime = maxf(lifetime, 0.05)
		var tex: Texture2D = null
		if ResourceLoader.exists(TEX_PATH):
			tex = load(TEX_PATH) as Texture2D
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		for i in maxi(1, count):
			var col: Color = (colors[rng.randi() % colors.size()] as Color) if colors.size() > 0 else Color.WHITE
			var node: Node2D
			if tex != null:
				var sp := Sprite2D.new()
				sp.texture = tex
				sp.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
				node = sp
			else:
				# 贴图缺失：画 8×8 白方块（与贴图尺寸一致，缩放语义不变）
				var poly := Polygon2D.new()
				poly.polygon = PackedVector2Array([Vector2(-4, -4), Vector2(4, -4), Vector2(4, 4), Vector2(-4, 4)])
				poly.color = Color.WHITE
				node = poly
			node.scale = Vector2.ONE * rng.randf_range(size_range.x, size_range.y)
			node.rotation = rng.randf_range(0.0, TAU)
			node.modulate = col
			add_child(node)
			var ang := rng.randf_range(0.0, TAU)
			var vel := Vector2(cos(ang), sin(ang)) * rng.randf_range(speed * 0.4, speed)
			var spin := 0.0 if reduced else rng.randf_range(-TAU, TAU)  # ±360°/秒
			_blocks.append({"node": node, "vel": vel, "spin": spin, "base": col})

	func _process(delta: float) -> void:
		_age += delta
		var k := _age / _lifetime
		if k >= 1.0:
			queue_free()
			return
		# 生命最后 40% 线性淡出
		var alpha := 1.0
		if k > 0.6:
			alpha = 1.0 - (k - 0.6) / 0.4
		for b in _blocks:
			var d: Dictionary = b
			var vel: Vector2 = d["vel"]
			vel.y += GRAVITY * delta
			d["vel"] = vel
			var node: Node2D = d["node"]
			node.position += vel * delta
			node.rotation += float(d["spin"]) * delta
			var base: Color = d["base"]
			base.a = alpha
			node.modulate = base


## 终结技蓄力条（分段金色能量格，满格时泛亮；仅数值变化时重绘，避免 WebGL 每帧开销）
class ChargeBar:
	extends Control

	var _current := 0
	var _goal := 1

	func set_value(current: int, goal: int) -> void:
		_goal = maxi(1, goal)
		_current = clampi(current, 0, _goal)
		queue_redraw()

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var full := _current >= _goal
		var bg := Color(0.14, 0.12, 0.10, 0.78)
		var border := Color("ffd24a") if full else AppTheme.color("brown")
		var sb := AppTheme.flat_stylebox(bg, border, 7, 2)
		draw_style_box(sb, Rect2(Vector2.ZERO, Vector2(w, h)))
		var pad := 4.0
		var gap := 4.0
		var inner_w := w - pad * 2.0
		var seg_w := (inner_w - gap * float(_goal - 1)) / float(_goal)
		for i in _goal:
			var x := pad + float(i) * (seg_w + gap)
			var rect := Rect2(Vector2(x, pad), Vector2(maxf(2.0, seg_w), h - pad * 2.0))
			if i < _current:
				var col := Color(1.0, 0.9, 0.35) if full else Color("f5b82e")
				draw_rect(rect, col)
			else:
				draw_rect(rect, Color(1.0, 1.0, 1.0, 0.14))
		var f := AppTheme.font_ui()
		var txt := "★ 能量满 · 终结技就绪 ★" if full else ("能量 %d/%d" % [_current, _goal])
		var fs := 14
		var tw := f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var pos := Vector2((w - tw) * 0.5, h * 0.5 + fs * 0.36)
		draw_string_outline(f, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, AppTheme.color("ink"))
		draw_string(f, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
				Color("fff3b0") if full else Color.WHITE)


## 命中扩散冲击波环
class ShockwaveRing:
	extends Node2D

	var _color := Color("ffd24a")
	var _radius := 12.0
	var _max_radius := 110.0
	var _alpha := 1.0
	var _age := 0.0
	var _dur := 0.32

	func play(col: Color, max_r: float, dur: float) -> void:
		_color = col
		_max_radius = max_r
		_dur = maxf(dur, 0.05)

	func _process(delta: float) -> void:
		_age += delta
		var k := _age / _dur
		if k >= 1.0:
			queue_free()
			return
		var ease_k := 1.0 - pow(1.0 - k, 3.0)
		_radius = lerpf(12.0, _max_radius, ease_k)
		_alpha = 1.0 - k
		queue_redraw()

	func _draw() -> void:
		var c := _color
		c.a = _alpha * 0.9
		draw_arc(Vector2.ZERO, _radius, 0.0, TAU, 28, c, maxf(2.0, 8.0 * _alpha), false)


## 炮口聚能光球（蓄力前摇 / 终结技蓄力）
class ChargeOrb:
	extends Node2D

	var max_radius := 48.0
	var _age := 0.0
	var _dur := 0.5
	var _epic := false

	func play(dur: float, epic: bool) -> void:
		_dur = maxf(dur, 0.05)
		_epic = epic

	func _process(delta: float) -> void:
		_age += delta
		if _age >= _dur:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var k := clampf(_age / _dur, 0.0, 1.0)
		var r := max_radius * (0.25 + 0.75 * k)
		var outer := Color("64e9ff") if _epic else Color("ffd24a")
		outer.a = 0.45 + 0.35 * k
		draw_circle(Vector2.ZERO, r * 1.35, outer)
		var mid := Color("ffd24a")
		mid.a = 0.85
		draw_circle(Vector2.ZERO, r, mid)
		draw_circle(Vector2.ZERO, r * 0.55, Color(1.0, 1.0, 0.95, 0.95))
		# 旋转汇聚光线
		var rays := 8 if _epic else 6
		var spin := _age * 7.0
		for i in rays:
			var ang := spin + TAU * float(i) / float(rays)
			var dir := Vector2(cos(ang), sin(ang))
			var far := r * (2.4 - 1.1 * k)
			draw_line(dir * (r * 0.8), dir * far, Color(1.0, 0.95, 0.6, 0.75), 3.0 if _epic else 2.0, false)


## 《黄金太阳》风格多层超级光束
class MegaBeam:
	extends Node2D

	var _from := Vector2.ZERO
	var _to := Vector2.ZERO
	var _age := 0.0
	var _dur := 0.6
	var _reduced := false

	func fire(from: Vector2, to: Vector2, dur: float, reduced: bool) -> void:
		_from = from
		_to = to
		_dur = maxf(dur, 0.05)
		_reduced = reduced

	func _process(delta: float) -> void:
		_age += delta
		if _age >= _dur:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var k := clampf(_age / _dur, 0.0, 1.0)
		var pulse := 1.0 if _reduced else (1.0 + 0.14 * sin(_age * 45.0))
		var fade := 1.0 if k < 0.72 else (1.0 - (k - 0.72) / 0.28)
		var w_scale := pulse * fade
		var extend := minf(1.0, k / 0.14)
		var end_pt := _from.lerp(_to, extend)
		# 外层青蓝辉光 + 中层金色能量 + 内层炽白光核
		draw_line(_from, end_pt, Color(0.35, 0.9, 1.0, 0.45 * fade), 76.0 * w_scale, false)
		draw_line(_from, end_pt, Color(1.0, 0.82, 0.25, 0.85 * fade), 44.0 * w_scale, false)
		draw_line(_from, end_pt, Color(1.0, 1.0, 0.95, 0.98 * fade), 20.0 * w_scale, false)
		draw_circle(_from, 34.0 * w_scale, Color(1.0, 0.95, 0.7, 0.9 * fade))
		draw_circle(end_pt, 46.0 * w_scale, Color(1.0, 0.88, 0.4, 0.85 * fade))
		draw_circle(end_pt, 24.0 * w_scale, Color(1.0, 1.0, 0.95, 0.95 * fade))


## 锯齿电弧 / 天雷（程序化折线 + 外层辉光）
class LightningBolt:
	extends Node2D

	var _pts: PackedVector2Array = PackedVector2Array()
	var _color := Color("64e9ff")
	var _age := 0.0
	var _dur := 0.3

	func strike(from: Vector2, to: Vector2, col: Color, dur: float, jitter: float) -> void:
		_color = col
		_dur = maxf(dur, 0.05)
		_pts.clear()
		var segs := 9
		var dir := (to - from).normalized()
		var perp := Vector2(-dir.y, dir.x)
		_pts.append(from)
		for i in range(1, segs):
			var t := float(i) / float(segs)
			var base := from.lerp(to, t)
			_pts.append(base + perp * randf_range(-jitter, jitter))
		_pts.append(to)
		queue_redraw()

	func _process(delta: float) -> void:
		_age += delta
		if _age >= _dur:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		if _pts.size() < 2:
			return
		var fade := 1.0 - clampf(_age / _dur, 0.0, 1.0)
		var outer := _color
		outer.a = 0.55 * fade
		draw_polyline(_pts, outer, 16.0 * fade + 3.0, false)
		draw_polyline(_pts, Color(1.0, 1.0, 0.95, 0.95 * fade), 5.0 * fade + 1.5, false)


## 烈焰流星（斜向高速坠落 + 火焰尾迹）
class MeteorStrike:
	extends Node2D

	var _from := Vector2.ZERO
	var _to := Vector2.ZERO
	var _age := 0.0
	var _dur := 0.28
	var _color := Color("ff7b29")
	var _radius := 24.0

	func launch(from: Vector2, to: Vector2, dur: float, col: Color, radius: float) -> void:
		_from = from
		_to = to
		_dur = maxf(dur, 0.05)
		_color = col
		_radius = radius
		queue_redraw()

	func _process(delta: float) -> void:
		_age += delta
		if _age >= _dur:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var k := clampf(_age / _dur, 0.0, 1.0)
		var head := _from.lerp(_to, k)
		var tail := _from.lerp(_to, maxf(0.0, k - 0.35))
		var outer := _color
		outer.a = 0.65
		draw_line(tail, head, outer, _radius * 1.5, false)
		draw_line(tail.lerp(head, 0.4), head, Color(1.0, 0.92, 0.45, 0.9), _radius * 0.85, false)
		draw_circle(head, _radius, _color)
		draw_circle(head, _radius * 0.58, Color(1.0, 0.97, 0.85, 0.98))


## 《黄金太阳》致敬 · 通天太阳金光柱
class SolarPillar:
	extends Node2D

	var _x := 0.0
	var _bottom_y := 0.0
	var _age := 0.0
	var _dur := 0.78
	var _reduced := false

	func erupt(x: float, bottom_y: float, dur: float, reduced: bool) -> void:
		_x = x
		_bottom_y = bottom_y
		_dur = maxf(dur, 0.05)
		_reduced = reduced
		queue_redraw()

	func _process(delta: float) -> void:
		_age += delta
		if _age >= _dur:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var k := clampf(_age / _dur, 0.0, 1.0)
		var grow := minf(1.0, k / 0.16)
		var fade := 1.0 if k < 0.72 else (1.0 - (k - 0.72) / 0.28)
		var pulse := 1.0 if _reduced else (1.0 + 0.10 * sin(_age * 38.0))
		var w := 170.0 * grow * pulse * fade
		var top_y := -40.0
		var h := _bottom_y - top_y
		# 外层暖金光柱 + 中层亮金 + 内层炽白光核
		draw_rect(Rect2(_x - w * 0.5, top_y, w, h), Color(1.0, 0.68, 0.15, 0.42 * fade))
		draw_rect(Rect2(_x - w * 0.30, top_y, w * 0.60, h), Color(1.0, 0.86, 0.32, 0.80 * fade))
		draw_rect(Rect2(_x - w * 0.14, top_y, w * 0.28, h), Color(1.0, 1.0, 0.94, 0.96 * fade))
		# 地面汇聚光盘
		draw_circle(Vector2(_x, _bottom_y - 12.0), w * 0.55, Color(1.0, 0.88, 0.4, 0.7 * fade))
		draw_circle(Vector2(_x, _bottom_y - 12.0), w * 0.28, Color(1.0, 1.0, 0.95, 0.95 * fade))
