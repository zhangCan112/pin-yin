class_name BaseScreen
extends Control
## 画面基类：全屏锚点 + 通用背景 + 0.25s 淡入。
## 子类在 _ready() 里先 super._ready() 再建内容，保证内容盖在背景之上。

var background: SkyBackground


func _ready() -> void:
	# 已入树时 set_anchors_preset 不会重置 offsets（画面会停在 0×0），
	# 必须用 set_anchors_and_offsets_preset 才能真正拉满全屏。
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background = make_background(120, true, true)
	if not reduced_motion():
		modulate.a = 0.0
		var tw := create_tween()
		tw.tween_property(self, "modulate:a", 1.0, 0.25)


func make_background(ground_height: int, with_city: bool, with_trees: bool) -> SkyBackground:
	if background != null and is_instance_valid(background):
		background.queue_free()
	background = SkyBackground.new()
	background.setup(ground_height, with_city, with_trees)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)
	return background


## 由 Main 在 add_child 之后调用；子类覆盖
func open(payload: Dictionary) -> void:
	pass  # 默认无参数


## App.get_setting("reduced_motion") 的防御式读取；App 未就绪时返回 false。
## 用节点路径而非编译期标识符取 App，保证 --check-only（不加载自动加载）也能编译。
func reduced_motion() -> bool:
	var app := get_node_or_null(^"/root/App")
	if app != null and app.has_method("get_setting"):
		var v: Variant = app.call("get_setting", "reduced_motion")
		return v == true
	return false
