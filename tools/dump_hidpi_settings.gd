extends SceneTree
## 诊断：加载工程后打印 HiDPI 相关设置的实际键名与值（只读，不改任何东西）。


func _init() -> void:
	print("=== 包含 hidpi 的所有设置键 ===")
	for prop in ProjectSettings.get_full_property_list():
		var key := str(prop.get("name", ""))
		if key.contains("hidpi"):
			print(key, "  =  ", prop.get("value"))
	print("=== 指定键查询 ===")
	for k in ["display/window/dpi/allow_hidpi", "window/dpi/allow_hidpi.web"]:
		print(k, "  has_setting=", ProjectSettings.has_setting(k),
				"  get=", ProjectSettings.get_setting(k, "<MISSING>"))
	print("=== display 段全部键 ===")
	for prop in ProjectSettings.get_full_property_list():
		var key := str(prop.get("name", ""))
		if key.begins_with("display/"):
			print(key, "  =  ", prop.get("value"))
	quit(0)
