class_name ItemBank
extends RefCounted

## 题库：读取 data/characters.json 与 data/pinyin_tables.json，为每项补齐派生字段
## （base / mark_index / pinyin / tags / vowel_count），按 char 排序（TECH_SPEC_A §4.1/§4.2）。
## 只依赖数据文件，禁止引用自动加载单例。

const STEP_NAMES := {
	"initial": "声母",
	"medial": "介母",
	"final": "韵母",
	"whole": "整体认读",
	"tone": "声调",
	"mark": "标调",
}

## 介母 + 韵母 的合法组合（§4.2 校验用）
const MEDIAL_FINAL_COMBOS := {
	"i": ["a", "ao", "an", "ang"],
	"u": ["a", "o", "ai", "an", "ang"],
	"ü": ["an"],
}

## 元音字母（书面 ü 也是元音；书面 u 也算元音）
const VOWELS := "aoeiuü"

## 带调字母表：取标 = tone - 1
const TONE_LETTERS := {
	"a": "āáǎà",
	"o": "ōóǒò",
	"e": "ēéěè",
	"i": "īíǐì",
	"u": "ūúǔù",
	"ü": "ǖǘǚǜ",
}

## tags 推导用的固定集合（§4.1）
const RETROFLEX_INITIALS := ["z", "c", "s", "zh", "ch", "sh", "r"]
const MIRROR_INITIALS := ["b", "d", "p", "q", "f", "t", "m", "n", "h"]
const MIRROR_FINALS := ["ui", "iu", "an", "ang", "en", "eng", "in", "ing", "ie", "ei", "üe"]
const WHOLE_RETROFLEX := ["zhi", "chi", "shi", "ri", "zi", "ci", "si"]

var items: Array[Dictionary] = []
var tables: Dictionary = {}


func _init(data_dir: String = "res://data") -> void:
	var t: Variant = _read_json(data_dir.path_join("pinyin_tables.json"))
	tables = t if t is Dictionary else {}
	var raw: Variant = _read_json(data_dir.path_join("characters.json"))
	var list: Array = raw if raw is Array else []
	var loaded: Array[Dictionary] = []
	for entry in list:
		if entry is Dictionary:
			loaded.append(entry)
	for entry in loaded:
		items.append(_build_item(entry))
	items.sort_custom(_item_less)


func size() -> int:
	return items.size()


func get_item(char: String) -> Dictionary:
	for it in items:
		if str(it.get("char", "")) == char:
			return it
	return {}


func find_by_tag(skill: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for it in items:
		var tags: Array = it.get("tags", [])
		if tags.has(skill):
			out.append(it)
	return out


func validate_all() -> Dictionary:
	var errors: Array[String] = []
	var seen := {}
	var initials: Array = tables.get("initials", [])
	var medials: Array = tables.get("medials", [])
	var finals: Array = tables.get("finals", [])
	var wholes: Array = tables.get("whole_syllables", [])
	var drop: Array = tables.get("drop_dots_initials", [])
	for it in items:
		var c := str(it.get("char", ""))
		if c.length() != 1:
			errors.append("%s: char 不是单个汉字" % c)
		if seen.has(c):
			errors.append("%s: char 重复" % c)
		seen[c] = true
		var tone := int(it.get("tone", 0))
		if tone < 1 or tone > 4:
			errors.append("%s: tone 越界 (%d)" % [c, tone])
		var type := str(it.get("type", "normal"))
		var base := str(it.get("base", ""))
		if type == "normal":
			var ini := str(it.get("initial", ""))
			var med := str(it.get("medial", ""))
			var fin := str(it.get("final", ""))
			if ini != "" and not initials.has(ini):
				errors.append("%s: 声母不在表内 (%s)" % [c, ini])
			if med != "" and not medials.has(med):
				errors.append("%s: 介母不在表内 (%s)" % [c, med])
			if fin == "" or not finals.has(fin):
				errors.append("%s: 韵母不在表内 (%s)" % [c, fin])
			if med != "" and fin != "":
				var legal: Array = MEDIAL_FINAL_COMBOS.get(med, [])
				if not legal.has(fin):
					errors.append("%s: 介母+韵母组合非法 (%s+%s)" % [c, med, fin])
			if drop.has(ini) and base.contains("ü"):
				errors.append("%s: j/q/x 后书面音节仍含 ü (%s)" % [c, base])
		elif type == "whole":
			var w := str(it.get("whole", ""))
			if w == "" or not wholes.has(w):
				errors.append("%s: 整体认读音节不在表内 (%s)" % [c, w])
		elif type == "zero":
			var fin2 := str(it.get("final", ""))
			if fin2 == "" or not finals.has(fin2):
				errors.append("%s: 零声母韵母不在表内 (%s)" % [c, fin2])
		else:
			errors.append("%s: 未知 type (%s)" % [c, type])
		var mi := int(it.get("mark_index", -1))
		if mi < 0 or mi >= base.length() or not VOWELS.contains(base.substr(mi, 1)):
			errors.append("%s: mark_index 未指向元音字母 (%s@%d)" % [c, base, mi])
		if not _pinyin_matches(str(it.get("pinyin", "")), base):
			errors.append("%s: pinyin 与 base 不符 (%s vs %s)" % [c, str(it.get("pinyin", "")), base])
	return {"ok": errors.is_empty(), "errors": errors}


## 书面音节：normal = initial+medial+final（j/q/x 后 ü 去点）；whole = whole；zero = final。
static func compute_base(item: Dictionary, tables: Dictionary) -> String:
	var type := str(item.get("type", "normal"))
	match type:
		"whole":
			return str(item.get("whole", ""))
		"zero":
			return str(item.get("final", ""))
		_:
			var syl: String = str(item.get("initial", "")) + str(item.get("medial", "")) + str(item.get("final", ""))
			var drop: Array = tables.get("drop_dots_initials", [])
			if drop.has(str(item.get("initial", ""))):
				syl = syl.replace("ü", "u")
			return syl


## 调号在 base 中的下标：normal 在 final 内找再加介母偏移；whole/zero 直接在自身字母里找。
static func compute_mark_index(item: Dictionary, tables: Dictionary) -> int:
	var base := compute_base(item, tables)
	var offset := 0
	var region := base
	if str(item.get("type", "normal")) == "normal":
		offset = str(item.get("initial", "")).length() + str(item.get("medial", "")).length()
		if offset > base.length():
			return -1
		region = base.substr(offset)
	return _find_mark(region) + offset


## 标调口诀（§4.1）：1) 有 a 标 a；2) 没 a 有 o/e 标先出现者；3) 只剩 i/u/ü 标最后一个。
static func _find_mark(region: String) -> int:
	var ia := region.find("a")
	if ia >= 0:
		return ia
	var io := region.find("o")
	var ie := region.find("e")
	if io >= 0 and ie >= 0:
		return mini(io, ie)
	if io >= 0:
		return io
	if ie >= 0:
		return ie
	var last := -1
	for i in range(region.length()):
		if VOWELS.contains(region.substr(i, 1)):
			last = i
	return last


## 带调拼音：把 base 中 mark_index 处的字母换成对应声调的字形。
static func make_pinyin(base: String, mark_index: int, tone: int) -> String:
	if mark_index < 0 or mark_index >= base.length():
		return base
	var letter := base.substr(mark_index, 1)
	var forms := str(TONE_LETTERS.get(letter, ""))
	if forms == "" or tone < 1 or tone > 4:
		return base
	return base.substr(0, mark_index) + forms.substr(tone - 1, 1) + base.substr(mark_index + 1)


## 语音键：base + 声调数字，如 "ma3" "shi2"。
static func audio_key(item: Dictionary) -> String:
	return str(item.get("base", "")) + str(int(item.get("tone", 0)))


## 步骤 id → 中文名。
static func step_names() -> Dictionary:
	return STEP_NAMES.duplicate()


# ----- 私有辅助 -----

func _item_less(a: Dictionary, b: Dictionary) -> bool:
	return str(a.get("char", "")) < str(b.get("char", ""))


func _build_item(raw: Dictionary) -> Dictionary:
	var tone := int(raw.get("tone", 0))
	var item := {
		"char": _str_field(raw, "char", ""),
		"type": _str_field(raw, "type", "normal"),
		"initial": _str_field(raw, "initial", ""),
		"medial": _str_field(raw, "medial", ""),
		"final": _str_field(raw, "final", ""),
		"whole": _str_field(raw, "whole", ""),
		"word": _str_field(raw, "word", ""),
		"tone": tone,
	}
	var base := compute_base(item, tables)
	var mark := compute_mark_index(item, tables)
	item["base"] = base
	item["mark_index"] = mark
	item["pinyin"] = make_pinyin(base, mark, tone)
	item["vowel_count"] = _count_vowels(base)
	item["tags"] = _derive_tags(item)
	return item


## 读取 JSON；失败返回 null（错误由调用方兜底）。
func _read_json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var text := f.get_as_text()
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return null
	return parser.get_data()


static func _str_field(raw: Dictionary, key: String, def: String) -> String:
	var v: Variant = raw.get(key, def)
	if v == null:
		return def
	return str(v)


static func _count_vowels(s: String) -> int:
	var n := 0
	for i in range(s.length()):
		if VOWELS.contains(s.substr(i, 1)):
			n += 1
	return n


## tags 推导（§4.1），去重保序。
static func _derive_tags(item: Dictionary) -> Array[String]:
	var tags: Array[String] = ["tone", "category"]
	var initial := str(item.get("initial", ""))
	var medial := str(item.get("medial", ""))
	var final := str(item.get("final", ""))
	var whole := str(item.get("whole", ""))
	var type := str(item.get("type", "normal"))
	if RETROFLEX_INITIALS.has(initial):
		tags.append("retroflex")
	if MIRROR_INITIALS.has(initial):
		tags.append("mirror")
	if MIRROR_FINALS.has(final):
		tags.append("mirror")
	if final.contains("ü") or medial.contains("ü") or medial != "" or type == "whole" or type == "zero":
		tags.append("rule")
	if WHOLE_RETROFLEX.has(whole):
		tags.append("retroflex")
	if int(item.get("vowel_count", 0)) >= 2:
		tags.append("mark")
	var uniq: Array[String] = []
	for t in tags:
		if not uniq.has(t):
			uniq.append(t)
	return uniq


## pinyin 恰含一个带调字母，且去掉调号后等于 base。
static func _pinyin_matches(pinyin: String, base: String) -> bool:
	if pinyin.length() != base.length():
		return false
	var accented := 0
	var stripped := ""
	for i in range(pinyin.length()):
		var ch := pinyin.substr(i, 1)
		var plain := _plain_letter(ch)
		if plain != ch:
			accented += 1
		stripped += plain
	return accented == 1 and stripped == base


## 带调字母反查书面字母；非带调字符原样返回。
static func _plain_letter(ch: String) -> String:
	for key: String in TONE_LETTERS:
		var forms := str(TONE_LETTERS[key])
		if forms.find(ch) >= 0:
			return key
	return ch
