extends McpTestSuite
## 导出安全回归：res:// 上的脚本/媒体在导出后被编译/重映射成 .gdc/.remap，
## 原路径在 PCK 里不存在，FileAccess.file_exists 对它们恒为 false。
## 运行时代码必须用 load()（ResourceLoader 处理重映射）或 ResourceLoader.exists()；
## 只有 include_filter 原样打包的 *.json 可以用 FileAccess.open 直接读。

const EXCLUDED := ["res://scripts/core/save_store.gd"]  # 只操作 user:// 存档，允许 FileAccess


func suite_name() -> String:
	return "export_safety"


## scripts/ 下所有脚本（save_store.gd 除外）不得出现 res:// 路径探测
func test_no_res_path_probing_in_scripts() -> void:
	var files: Array[String] = []
	_collect_gd_files("res://scripts", files)
	assert_gt(files.size(), 0, "应能枚举 res://scripts 下的脚本")
	var offenders: Array[String] = []
	for f in files:
		if EXCLUDED.has(f):
			continue
		var lines := _read_text(f).split("\n")
		for i in lines.size():
			var line := lines[i]
			if line.contains("FileAccess.file_exists"):
				offenders.append("%s:%d 用了 FileAccess.file_exists（导出后 res:// 探测恒 false，改用 load()/ResourceLoader.exists()）" % [f, i + 1])
			if line.contains("DirAccess.open(\"res://"):
				offenders.append("%s:%d 用了 DirAccess.open(\"res://…）（导出后目录不可枚举）" % [f, i + 1])
	assert_true(offenders.is_empty(), "发现导出不安全的 res:// 路径探测：\n%s" % "\n".join(offenders))


## 正向证明：load() 才是导出后可靠的获取方式
func test_load_resolves_exported_scripts() -> void:
	assert_ne(load("res://scripts/data/item_bank.gd"), null, "item_bank.gd 应能直接 load")
	assert_ne(load("res://scripts/learning/question_factory.gd"), null, "question_factory.gd 应能直接 load")


func _collect_gd_files(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name == "." or name == ".." or name.begins_with("."):
			name = dir.get_next()
			continue
		var full := dir_path + "/" + name
		if dir.current_is_dir():
			_collect_gd_files(full, out)
		elif name.ends_with(".gd"):
			out.append(full)
		name = dir.get_next()
	dir.list_dir_end()


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var text := f.get_as_text()
	f = null
	return text
