extends McpTestSuite

## 资源测试（TECH_SPEC_B §7.1 test_assets）：
## 1) 三套字体覆盖 data/*.json 与 scripts/**/*.gd 里出现的全部 CJK 字符；
##    ui_bold 另覆盖全部可打印 ASCII 与拼音带调字母。
## 2) 清单里的贴图/图标/精灵/音效/音乐文件存在且能 load。
## 3) 语音覆盖：题库每个字的字音 + 全部提示/UI/称赞语音 key 都在
##    assets/audio/voice/manifest.json 里，对应文件存在且能加载。

const PINYIN_LETTERS := "āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜü"
const MANIFEST_PATH := "res://assets/audio/voice/manifest.json"
const COVERAGE_PATH := "res://assets/fonts/coverage.json"

const UI_KEYS := [
	"step_initial", "step_medial", "step_final", "step_whole", "step_tone",
	"step_mark", "ready_to_fire", "listen_prompt", "repaired", "daily_done",
]
const PRAISE_KINDS := ["step_ok", "question_clean", "hit", "combo", "repair"]
const SKILL_IDS := ["category", "mirror", "retroflex", "rule", "tone", "mark", "other"]
const STEP_IDS := ["initial", "medial", "final", "whole", "tone", "mark"]


func suite_name() -> String:
	return "assets"


# ---------- 1. 字体覆盖 ----------

## 统计一行里字符串字面量外的双引号个数（奇偶判断 # 是否在字符串内用）。
func _count_quotes(s: String) -> int:
	var n := 0
	for i in range(s.length()):
		if s.unicode_at(i) == 34:  # ord('"')
			n += 1
	return n


## 去掉 .gd 源码里的注释（与 tools/build_fonts.py 的 visible_text_of_gd 保持一致）：
## 从第一个"不在字符串字面量里"的 # 起截断——该 # 之前的双引号数量为偶数才算
## 字符串外；为奇数说明 # 在字符串内，尝试下一个 #；没有可用的 # 就保留整行。
func _strip_gd_comments(text: String) -> String:
	var lines := text.split("\n")
	for li in range(lines.size()):
		var line := str(lines[li])
		var cut := line.length()
		var pos := 0
		while true:
			var i := line.find("#", pos)
			if i < 0:
				break  # 没有可用的 #，保留整行
			if _count_quotes(line.substr(0, i)) % 2 == 0:
				cut = i  # # 在字符串外 → 注释起点
				break
			pos = i + 1  # # 在字符串里 → 尝试下一个
		lines[li] = line.substr(0, cut)
	return "\n".join(lines)


## 扫描 data/*.json 与 scripts/**/*.gd（.gd 先去注释——注释里的字永远不会
## 显示，不算"字体必须覆盖"），收集全部 CJK 字符。
func _scan_project_cjk() -> Dictionary:
	var files: PackedStringArray = []
	_collect_files("res://data", ".json", files)
	_collect_files("res://scripts", ".gd", files)
	var chars := {}
	for path in files:
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			continue
		var text := f.get_as_text()
		f = null
		if path.ends_with(".gd"):
			text = _strip_gd_comments(text)
		for i in range(text.length()):
			var code := text.unicode_at(i)
			if _is_cjk(code):
				chars[text.substr(i, 1)] = true
	return chars


func _is_cjk(code: int) -> bool:
	return (code >= 0x3400 and code <= 0x9FFF) \
		or (code >= 0x3000 and code <= 0x303F) \
		or (code >= 0xFF00 and code <= 0xFFEF)


## 递归收集指定扩展名的文件（跳过隐藏项）。
func _collect_files(dir_path: String, ext: String, out: PackedStringArray) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry.begins_with("."):
			entry = dir.get_next()
			continue
		var full := dir_path.path_join(entry)
		if dir.current_is_dir():
			_collect_files(full, ext, out)
		elif entry.ends_with(ext):
			out.append(full)
		entry = dir.get_next()
	dir.list_dir_end()


## 读字体覆盖清单（build_fonts.py 产出；文件不存在视为三个空串）。
func _load_coverage() -> Dictionary:
	var f := FileAccess.open(COVERAGE_PATH, FileAccess.READ)
	if f == null:
		return {"ui_missing": "", "kai_missing": "", "title_missing": ""}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f = null
	if parsed is Dictionary:
		return parsed
	return {"ui_missing": "", "kai_missing": "", "title_missing": ""}


## 工程 CJK 字符 × 三套字体：都必须有字形；coverage.json 里登记的
## "源字体本身没有"的字（目前只有 title 缺"鞥"）跳过并单独核对。
func test_fonts_cover_project_text() -> void:
	var chars := _scan_project_cjk()
	assert_gt(chars.size(), 200, "工程里应有大量 CJK 字符，实际 %d" % chars.size())
	var coverage := _load_coverage()
	var ui_missing := str(coverage.get("ui_missing", ""))
	var kai_missing := str(coverage.get("kai_missing", ""))
	var title_missing := str(coverage.get("title_missing", ""))
	# ui / kai 的源字体不允许缺字（coverage 必须为空）。
	assert_true(ui_missing.is_empty(), "font_ui 源字体缺字 %d 个：%s" % [ui_missing.length(), ui_missing])
	assert_true(kai_missing.is_empty(), "font_kai 源字体缺字 %d 个：%s" % [kai_missing.length(), kai_missing])
	var exempt := {
		"ui": ui_missing,
		"kai": kai_missing,
		"title": title_missing,
	}
	var fonts := {
		"kai": AppTheme.font_kai(),
		"title": AppTheme.font_title(),
		"ui": AppTheme.font_ui(),
	}
	for font_name: String in fonts.keys():
		var font: Font = fonts[font_name]
		var skip: String = exempt.get(font_name, "")
		var missing: Array[String] = []
		for ch: String in chars.keys():
			if skip.contains(ch):
				continue  # 源字体本身没有的字形（coverage.json 登记）
			if not font.has_char(ch.unicode_at(0)):
				missing.append(ch)
		assert_true(missing.is_empty(), "font_%s 缺字形 %d 个（前 10：%s）"
			% [font_name, missing.size(), _first(missing, 10)])


## font_ui：全部可打印 ASCII + 拼音带调字母都要有字形。
func test_font_ui_ascii_and_pinyin() -> void:
	var ui := AppTheme.font_ui()
	var missing: Array[String] = []
	for code in range(32, 127):
		if not ui.has_char(code):
			missing.append("%d(%s)" % [code, String.chr(code)])
	for i in range(PINYIN_LETTERS.length()):
		var ch := PINYIN_LETTERS.substr(i, 1)
		if not ui.has_char(ch.unicode_at(0)):
			missing.append(ch)
	assert_true(missing.is_empty(), "font_ui 缺字形 %d 个（前 10：%s）"
		% [missing.size(), _first(missing, 10)])


# ---------- 2. 贴图 / 图标 / 精灵 / 音效 / 音乐 ----------

## 三个 PNG 目录全部可加载为 Texture2D；sprites.json 可解析且含关键键。
func test_sprites_textures_icons_loadable() -> void:
	var bad: Array[String] = []
	var sprites := _check_png_dir("res://assets/sprites", bad)
	var textures := _check_png_dir("res://assets/textures", bad)
	var icons := _check_png_dir("res://assets/ui/icons", bad)
	assert_gt(sprites, 15, "精灵数量 %d" % sprites)
	assert_gt(textures, 10, "贴图数量 %d" % textures)
	assert_gt(icons, 14, "图标数量 %d" % icons)
	assert_true(bad.is_empty(), "贴图加载失败 %d 个（前 10：%s）"
		% [bad.size(), _first(bad, 10)])
	var f := FileAccess.open("res://assets/sprites/sprites.json", FileAccess.READ)
	assert_true(f != null, "sprites.json 存在")
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f = null
	assert_true(parsed is Dictionary, "sprites.json 可解析为对象")
	if parsed is Dictionary:
		var meta: Dictionary = parsed
		assert_has_key(meta, "tank_idle", "sprites.json 含 tank_idle")
		assert_has_key(meta, "zombie_king_idle", "sprites.json 含 zombie_king_idle")


## 正式配置里每一档的每一只怪：idle / attack / hurt / dead 四帧贴图都能加载，
## 配置的投掷物贴图存在，并能从待机贴图取到 3 个主色（碎块调色板）。
func test_every_config_monster_has_frames() -> void:
	var f := FileAccess.open("res://data/config.json", FileAccess.READ)
	assert_true(f != null, "config.json 存在")
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f = null
	if not (parsed is Dictionary):
		assert_true(false, "config.json 可解析为对象")
		return
	var tiers: Variant = (parsed as Dictionary).get("enemy_tiers", [])
	if not (tiers is Array):
		assert_true(false, "config.json 有 enemy_tiers")
		return
	var throws := {}
	for t: Variant in (tiers as Array):
		if t is Dictionary:
			for e: Variant in (t as Dictionary).get("enemies", []):
				if e is Dictionary:
					throws[str((e as Dictionary).get("id", ""))] = str((e as Dictionary).get("throw", ""))
	assert_gt(throws.size(), 10, "配置里的怪物应远多于原来的 3 只，实际 %d" % throws.size())
	var missing: Array[String] = []
	for id: String in throws.keys():
		for frame in ["idle", "attack", "hurt", "dead"]:
			if ActorView.load_tex(id + "_" + frame) == null:
				missing.append(id + "_" + frame)
		if ActorView.load_tex(str(throws[id])) == null:
			missing.append(str(throws[id]))
		if ActorView.load_tex(id + "_idle") != null:
			assert_eq(ActorView.dominant_colors(id + "_idle", 3).size(), 3,
					"%s 能从待机贴图取到 3 个主色" % id)
	assert_true(missing.is_empty(), "怪物贴图缺失 %d 个（前 10：%s）"
		% [missing.size(), _first(missing, 10)])


## 音效 18 个 WAV 全部可加载；战斗音乐 OGG 可加载。
func test_sfx_and_music_loadable() -> void:
	var files: PackedStringArray = []
	_collect_files("res://assets/audio/sfx", ".wav", files)
	var bad: Array[String] = []
	for path in files:
		if not (load(path) is AudioStream):
			bad.append(path)
	assert_gt(files.size(), 17, "音效应有 18 个，实际 %d" % files.size())
	assert_true(bad.is_empty(), "音效加载失败（前 10：%s）" % _first(bad, 10))
	assert_true(FileAccess.file_exists("res://assets/audio/music/battle.ogg"),
		"battle.ogg 存在")
	var music: Variant = load("res://assets/audio/music/battle.ogg")
	assert_true(music is AudioStream, "battle.ogg 可加载为 AudioStream")


func _check_png_dir(dir_path: String, bad: Array[String]) -> int:
	var files: PackedStringArray = []
	_collect_files(dir_path, ".png", files)
	var ok := 0
	for path in files:
		if load(path) is Texture2D:
			ok += 1
		else:
			bad.append(path)
	return ok


# ---------- 3. 语音覆盖 ----------

func _load_manifest() -> Dictionary:
	var f := FileAccess.open(MANIFEST_PATH, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f = null
	if parsed is Dictionary:
		return parsed
	return {}


## 题库每个读音（audio_key）都有字音文件，且能加载为 AudioStream。
func test_voice_chars_cover_item_bank() -> void:
	var manifest := _load_manifest()
	assert_gt(manifest.size(), 0, "语音 manifest 存在且非空")
	var chars: Dictionary = manifest.get("chars", {})
	var bank := ItemBank.new()
	var distinct := {}
	var missing: Array[String] = []
	var unloadable: Array[String] = []
	for item in bank.items:
		var key := ItemBank.audio_key(item)
		distinct[key] = true
		if not chars.has(key):
			missing.append("%s(%s)" % [key, str(item.get("char", ""))])
			continue
		var path := str(chars.get(key, ""))
		if not FileAccess.file_exists(path):
			missing.append(path)
			continue
		var stream: Variant = load(path)
		if not (stream is AudioStream):
			unloadable.append(path)
		stream = null
	assert_eq(chars.size(), distinct.size(), "manifest.chars 恰好覆盖题库全部读音")
	assert_true(missing.is_empty(), "字音缺失 %d 个（前 10：%s）"
		% [missing.size(), _first(missing, 10)])
	assert_true(unloadable.is_empty(), "字音无法加载 %d 个（前 10：%s）"
		% [unloadable.size(), _first(unloadable, 10)])


## 全部提示 key（错误提示 × level、主动提示、UI 语音、称赞语）都有句子语音。
func test_voice_lines_cover_all_hint_keys() -> void:
	var manifest := _load_manifest()
	var lines: Dictionary = manifest.get("lines", {})
	var bank := ItemBank.new()
	var hints := HintBuilder.new(bank.tables)
	var clf := ErrorClassifier.new(bank.tables)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261210
	var factory := QuestionFactory.new(bank, rng)
	var keys := {}
	# 错误提示：每个字 × 每个步骤 × 可能错误选项 × level 1/2
	for item in bank.items:
		var q := factory.build(item, {})
		for step in q.steps:
			var st := str(step)
			var correct: Variant = q.correct[st]
			for wrong in factory.possible_wrong_values(st, item):
				var skill := clf.classify(st, item, correct, wrong)
				for level in [1, 2]:
					var h := hints.error_hint(st, item, correct, wrong, level, skill)
					keys[str(h.get("key", ""))] = true
	# 主动提示：7 技能 × 6 步骤 × level 1/2 里非空的
	for skill in SKILL_IDS:
		for step in STEP_IDS:
			for level in [1, 2]:
				var tip := hints.proactive_tip(str(skill), str(step), level)
				if not tip.is_empty():
					keys[str(tip.get("key", ""))] = true
	# UI 语音与称赞语
	for ui_key in UI_KEYS:
		var line := hints.ui_line(str(ui_key))
		if not line.is_empty():
			keys[str(line.get("key", ""))] = true
	for kind in PRAISE_KINDS:
		var praise := hints.praise(str(kind))
		if not praise.is_empty():
			keys[str(praise.get("key", ""))] = true
	assert_gt(keys.size(), 4000, "提示语音 key 应有数千个，实际 %d" % keys.size())
	# 每个 key 都在 manifest.lines 里，文件存在且能加载。
	var missing: Array[String] = []
	var unloadable: Array[String] = []
	for key: String in keys.keys():
		if not lines.has(key):
			missing.append(key)
			continue
		var path := str(lines.get(key, ""))
		if not FileAccess.file_exists(path):
			missing.append(path)
			continue
		var stream: Variant = load(path)
		if not (stream is AudioStream):
			unloadable.append(path)
		stream = null
	assert_true(missing.is_empty(), "语音 key 缺失 %d 个（前 10：%s）"
		% [missing.size(), _first(missing, 10)])
	assert_true(unloadable.is_empty(), "语音文件无法加载 %d 个（前 10：%s）"
		% [unloadable.size(), _first(unloadable, 10)])
	assert_eq(lines.size(), keys.size(), "manifest.lines 恰好覆盖全部提示 key")


# ---------- 辅助 ----------

## 报错消息里取前 n 项。
func _first(arr: Array[String], n: int) -> String:
	var parts: Array[String] = []
	for i in range(mini(n, arr.size())):
		parts.append(arr[i])
	return "、".join(parts)
