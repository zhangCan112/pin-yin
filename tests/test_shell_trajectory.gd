extends McpTestSuite
## 炮弹弹道单元测试（TECH_SPEC_B §5.3 弹道规则）：
## 命中点落在敌人身上、全程不进汉字气泡（按弹体实际大小算）、逐帧连续不跳变且终点是命中点、
## 没被气泡挡住时只轻微下坠（不上拱）；以及 ActorView 的中心锚定。
## 舞台按 1280×720 的设计尺寸手工摆好（不依赖容器布局），逐个装上 config.json 里的怪。

const DESIGN_STAGE := Vector2(1280.0, 720.0 - 330.0)
const SHELL_SCALES := [1.0, 1.45]     # 普通 / 完美暴击


func suite_name() -> String:
	return "shell_trajectory"


# ---------- 工具 ----------

func _enemies() -> Array:
	var f := FileAccess.open("res://data/config.json", FileAccess.READ)
	var parsed: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
	f = null
	var out: Array = []
	if parsed is Dictionary:
		for t: Variant in (parsed as Dictionary).get("enemy_tiers", []):
			if t is Dictionary:
				out.append_array((t as Dictionary).get("enemies", []))
	return out


## 入树的战斗舞台，尺寸 = 设计尺寸；气泡按它的最小尺寸（168×168）摆好
func _stage() -> BattleStage:
	var stage := BattleStage.new()
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.root.add_child(stage)
	track(stage)
	stage.setup()
	# 锚点归零后才能直接给尺寸（等值锚点 + 设 size 会触发引擎告警）
	stage.set_anchors_preset(Control.PRESET_TOP_LEFT)
	stage.size = DESIGN_STAGE
	stage.show_question({"char": "见"}, false)
	var bubble: Control = stage._bubble
	bubble.size = CharBubble.BUBBLE_SIZE
	stage._layout()
	return stage


func _fire_geo(stage: BattleStage, scale: float) -> Dictionary:
	var muzzle: Vector2 = stage._tank.position + stage._tank.anchor_point(0.93, 0.42)
	var aim: Vector2 = stage._shell_aim_point(muzzle.y)
	return {
		"from": muzzle, "to": aim, "arc": stage._shell_arc(muzzle, aim, scale),
		"size": (stage._shell as ActorView).display_size() * scale,
	}


# ---------- 用例 ----------

## 每只怪：命中点在身体范围内、偏朝坦克一侧；高个子压到炮口水平线下方，矮个子瞄正中
func test_aim_point_is_on_enemy_body() -> void:
	var stage := _stage()
	var enemies := _enemies()
	assert_gt(enemies.size(), 10, "config.json 里应有多只怪")
	for e_v in enemies:
		var e: Dictionary = e_v
		stage.set_enemy(str(e.get("id", "")), str(e.get("name", "")), e)
		var enemy: ActorView = stage._enemy
		var muzzle_y: float = stage._tank.position.y + stage._tank.anchor_point(0.93, 0.42).y
		var aim: Vector2 = stage._shell_aim_point(muzzle_y)
		var center: Vector2 = enemy.position + enemy.center_point()
		var half: Vector2 = enemy.display_size() * 0.5
		var id := str(e.get("id", ""))
		assert_true(aim.x <= center.x + 0.001 and aim.x > center.x - half.x,
				"%s 命中点应在身体中线到左缘之间，实际 x=%.1f（中线 %.1f，左缘 %.1f）"
				% [id, aim.x, center.x, center.x - half.x])
		assert_true(aim.y >= center.y - half.y and aim.y <= center.y + half.y,
				"%s 命中点应在身体高度内，实际 y=%.1f" % [id, aim.y])
		assert_true(absf(aim.y - maxf(center.y, muzzle_y + BattleStage.SHELL_AIM_DROP)) < 0.001,
				"%s 命中点高度 = max(正中, 炮口线下方 %d)" % [id, int(BattleStage.SHELL_AIM_DROP)])
		assert_true(center.distance_to(stage._enemy_base + Vector2(0.0, -float(e.get("height", 290.0)) * 0.5)) < 0.01,
				"%s center_point 是显示包围盒的中心" % id)


## 每只怪 × 两种弹体大小：弹体横向扫过气泡的范围里，中心一直在气泡底边线 + 余量以下
func test_path_clears_bubble_for_every_enemy() -> void:
	var stage := _stage()
	var bubble: Control = stage._bubble
	var limit: float = stage._bubble_bottom_limit()
	assert_true(limit > 200.0 and limit < stage.size.y, "气泡底边线落在舞台内")
	var left := bubble.position.x - 8.0
	var right := bubble.position.x + bubble.size.x + 8.0
	for e_v in _enemies():
		var e: Dictionary = e_v
		stage.set_enemy(str(e.get("id", "")), str(e.get("name", "")), e)
		for scale_v in SHELL_SCALES:
			var scale: float = scale_v
			var g := _fire_geo(stage, scale)
			var size: Vector2 = g["size"]
			var need := BattleStage.SHELL_CLEAR + maxf(0.0, size.y * 0.5 - 12.0)
			var worst := INF
			var covered := false
			for i in 201:
				var p: Vector2 = stage._shell_path(float(i) / 200.0, g["from"], g["to"], g["arc"])
				if p.x + size.x * 0.5 > left and p.x - size.x * 0.5 < right:
					covered = true
					worst = minf(worst, p.y - limit)
			assert_true(covered, "弹道应经过气泡下方（%s ×%.2f）" % [str(e.get("id", "")), scale])
			assert_true(worst >= need - 0.01, "%s ×%.2f 弹体进了气泡：中心离底边线只有 %.1fpx（应 ≥ %.1f）"
					% [str(e.get("id", "")), scale, worst, need])


## 60fps 逐帧推进：每帧位移有上限（没有跳变）、先快后慢、终点 = 命中点、弹体朝向贴着弹道
func test_flight_is_continuous_and_lands_on_aim() -> void:
	var stage := _stage()
	for e_v in _enemies():
		var e: Dictionary = e_v
		stage.set_enemy(str(e.get("id", "")), str(e.get("name", "")), e)
		var g := _fire_geo(stage, 1.0)
		var from: Vector2 = g["from"]
		var to: Vector2 = g["to"]
		var arc: Dictionary = g["arc"]
		var shell: ActorView = stage._shell
		var frames := int(round(BattleStage.FIRE_TIME * 60.0))
		var avg := from.distance_to(to) / float(frames)
		var prev := from
		var max_step := 0.0
		var first_third := 0.0
		var last_third := 0.0
		var third := int(frames / 3.0)
		for i in range(1, frames + 1):
			stage._shell_step(float(i) / float(frames), from, to, arc)
			var step := prev.distance_to(shell.position)
			max_step = maxf(max_step, step)
			if i <= third:
				first_third += step
			elif i > frames - third:
				last_third += step
			# 弹体朝向贴着弹道：与本步位移方向的夹角 < 7°（朝向取的是往前一小段的切线，
			# 弹道拐弯处与这一步的位移方向会差一点点）
			assert_true(absf(angle_difference(shell.rotation, (shell.position - prev).angle())) < 0.12,
					"%s 弹体朝向应贴着弹道（帧 %d）" % [str(e.get("id", "")), i])
			prev = shell.position
		var id := str(e.get("id", ""))
		assert_true(max_step <= avg * 1.4, "%s 每帧位移 %.1f 超过上限 %.1f（跳变了）" % [id, max_step, avg * 1.4])
		assert_true(first_third > last_third * 1.4, "%s 应出膛快、临靶慢（前 1/3 路 %.0fpx，后 1/3 路 %.0fpx）"
				% [id, first_third, last_third])
		assert_true(prev.distance_to(to) < 0.01, "%s 终点应是命中点，差 %.2f" % [id, prev.distance_to(to)])


## 气泡不在弹道上：只轻微下坠（≤12px），且全程不上拱
func test_without_bubble_only_slight_sag() -> void:
	var stage := _stage()
	stage.set_enemy("zombie_king", "僵尸王", {"height": 290.0})
	var bubble: Control = stage._bubble
	bubble.position = Vector2(-400.0, 58.0)
	var g := _fire_geo(stage, 1.0)
	var arc: Dictionary = g["arc"]
	assert_true(absf(float(arc["amp"]) - BattleStage.SHELL_SAG) < 0.001,
			"没被挡住时下坠量 = SHELL_SAG，实际 %.2f" % float(arc["amp"]))
	var max_sag := -INF
	for i in 201:
		var k := float(i) / 200.0
		var p: Vector2 = stage._shell_path(k, g["from"], g["to"], arc)
		var line_y: float = lerpf((g["from"] as Vector2).y, (g["to"] as Vector2).y, k)
		max_sag = maxf(max_sag, p.y - line_y)
		assert_true(p.y >= line_y - 0.01, "弹道不上拱：k=%.2f 高出直线 %.2f" % [k, line_y - p.y])
	assert_true(absf(max_sag - BattleStage.SHELL_SAG) < 0.01 and max_sag <= 12.0,
			"最大下坠 %.2f，应等于 SHELL_SAG 且 ≤ 12" % max_sag)


## ActorView：默认锚定底边中点；set_center_anchored 后原点、几何中心、body 锚点都在贴图中心
func test_actor_view_center_anchor() -> void:
	var v := ActorView.new()
	track(v)
	v.setup("shell", 68, 32, "width", Color.WHITE, "shell")
	var sp: Sprite2D = v.get("_sprite")
	assert_true(sp != null and sp.texture != null, "shell 贴图应能加载")
	if sp == null or sp.texture == null:
		return
	var tex := sp.texture.get_size()
	assert_true(absf(v.display_size().x - 68.0) < 0.01, "按宽度适配：显示宽 = 68")
	assert_true(sp.offset.is_equal_approx(Vector2(-tex.x * 0.5, -tex.y)), "默认：原点在底边中点")
	assert_true(v.center_point().is_equal_approx(Vector2(0.0, -tex.y * 0.5)), "中心在原点上方半个高度")
	var body_bottom: Vector2 = v.anchor_point(0.5, 0.5)
	v.set_center_anchored(true)
	assert_true(sp.offset.is_equal_approx(Vector2(-tex.x * 0.5, -tex.y * 0.5)), "中心锚定：贴图居中")
	assert_true(v.center_point().is_equal_approx(Vector2.ZERO), "中心锚定：中心 = 原点")
	assert_true(v.anchor_point(0.5, 0.5).is_equal_approx(body_bottom + Vector2(0.0, tex.y * 0.5)),
			"中心锚定后锚点整体上移半个贴图高度")
	assert_eq(sp.texture_filter, CanvasItem.TEXTURE_FILTER_PARENT_NODE, "默认跟随父节点的过滤方式")
	v.set_nearest_filter()
	assert_eq(sp.texture_filter, CanvasItem.TEXTURE_FILTER_NEAREST, "可切到最近邻")
	# 贴图缺失的降级色块同样适用
	var fb := ActorView.new()
	track(fb)
	fb.setup("no_such_tex_for_test", 64, 32, "width", Color.WHITE, "x")
	assert_true(fb.center_point().is_equal_approx(Vector2(0.0, -16.0)))
	fb.set_center_anchored(true)
	assert_true(fb.center_point().is_equal_approx(Vector2.ZERO))
