extends Control
## 主入口（TECH_SPEC_B §4）：挂主题、连画面切换信号、维护当前画面。
## 自动加载用节点路径取（--check-only 下无法解析 App 标识符）。

const SCREENS := {
	"title": "res://scripts/screens/title_screen.gd",
	"battle": "res://scripts/screens/battle_screen.gd",
	"results": "res://scripts/screens/results_screen.gd",
	"parent": "res://scripts/screens/parent_screen.gd",
}

var current: Control = null


func _ready() -> void:
	get_window().theme = AppTheme.build_theme()
	var app := get_node_or_null(^"/root/App")
	if app != null and app.has_signal("screen_requested"):
		app.connect("screen_requested", _on_screen_requested)
	_show("title", {})


func _on_screen_requested(screen: String, payload: Dictionary) -> void:
	_show(screen, payload)


func _exit_tree() -> void:
	# 退出清理：冲掉会在 ObjectDB 退出检查里报残留的静态/全局引用
	UiIcons.clear_cache()
	ActorView.clear_cache()
	var window := get_window()
	if window != null:
		window.theme = null
	if current != null and is_instance_valid(current):
		remove_child(current)
		current.free()  # 立即释放（queue_free 在退出冲刷时机不定）
	current = null


## 切画面：旧画面立即移除并释放；新画面 add_child 后有 open() 就调用。
func _show(screen: String, payload: Dictionary) -> void:
	if not SCREENS.has(screen):
		push_warning("Main: 未知画面 %s" % screen)
		return
	if current != null and is_instance_valid(current):
		remove_child(current)
		current.queue_free()
	current = null
	var packed: Variant = load(SCREENS[screen])
	if packed == null:
		push_error("Main: 画面脚本加载失败 %s" % SCREENS[screen])
		return
	var node: Variant = (packed as GDScript).new()
	if not (node is Control):
		push_error("Main: 画面不是 Control：%s" % SCREENS[screen])
		return
	current = node as Control
	current.name = screen.capitalize()
	add_child(current)
	# 遥测：画面切换上报（平板"启动几秒被杀"定位用；失败静默）
	var app := get_node_or_null(^"/root/App")
	if app != null and app.has_method("web_stage_event"):
		app.call("web_stage_event", screen)
	if current.has_method("open"):
		current.call("open", payload)
