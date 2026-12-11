class_name SaveStore extends RefCounted
## 存档读写（TECH_SPEC_A §4.10）：原子写（先写 .tmp 再 rename 覆盖）。

var path: String


func _init(path: String = "user://pinyin_save.json") -> void:
	self.path = path


## 文件不存在 / 损坏 → {}
func load() -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text := f.get_as_text()
	f = null
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return {}
	if not (parser.data is Dictionary):
		return {}
	return parser.data


## 原子写：先写 path + ".tmp"，再 rename 覆盖
func save(data: Dictionary) -> bool:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_warning("SaveStore: 无法写入临时文件 %s" % tmp)
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.flush()
	f = null
	# user:// 转成系统绝对路径，rename 在 Windows 上更稳
	var from := ProjectSettings.globalize_path(tmp)
	var to := ProjectSettings.globalize_path(path)
	var err := DirAccess.rename_absolute(from, to)
	if err != OK:
		push_warning("SaveStore: 原子替换失败（%s → %s），错误码 %d" % [tmp, path, err])
		DirAccess.remove_absolute(from)
		return false
	return true


func erase() -> void:
	for p in [path, path + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
