class_name HintBuilder
extends RefCounted

## 提示文案（TECH_SPEC_A §4.4）：错误提示 / 主动提示 / UI 语音 / 称赞语 / 拼音转语音。
## 纯逻辑层：key 是稳定键，运行时用它查预生成语音；speech 由 to_speech 改写，
## 不残留拼音拉丁字母。禁止引用自动加载单例。

## 字母口诀（只有这 9 个声母有）
const SONG := {
	"b": "右下半圆 b",
	"p": "右上半圆 p",
	"d": "左下半圆 d",
	"q": "左上半圆 q",
	"f": "一根拐杖 f",
	"t": "一把雨伞 t",
	"m": "两个门洞 m",
	"n": "一个门洞 n",
	"h": "一把椅子 h",
}

const RETROFLEX_PREFIX := ["zh", "ch", "sh", "r"]
const FLAT_PREFIX := ["z", "c", "s"]
const DROP_DOTS_INITIALS := ["j", "q", "x"]

## UI 语音（text = speech）
const UI_LINES := {
	"step_initial": "先选声母",
	"step_medial": "再选介母",
	"step_final": "再选韵母",
	"step_whole": "选出整体认读音节",
	"step_tone": "选声调",
	"step_mark": "把声调符号，点在字母上",
	"ready_to_fire": "拼对啦，点攻击开炮",
	"listen_prompt": "仔细听，这个字读什么",
	"repaired": "坦克修好啦",
	"daily_done": "今天的练习完成啦",
}

## 称赞语
const PRAISE_LINES := {
	"step_ok": "对了",
	"question_clean": "太棒了",
	"hit": "命中",
	"combo": "连击",
	"repair": "修好了",
}

## to_speech 词表：按长度分组，匹配时最长优先
const SPOKEN_4 := {"yuan": "冤", "ying": "英"}
const SPOKEN_3 := {
	"zhi": "知", "chi": "吃", "shi": "诗", "yue": "约", "yun": "晕", "yin": "因",
	"ang": "昂", "eng": "鞥", "ing": "英", "ong": "翁",
}
const SPOKEN_2 := {
	"zh": "知", "ch": "吃", "sh": "诗", "ai": "挨", "ei": "诶", "ui": "威",
	"ao": "熬", "ou": "欧", "iu": "优", "ie": "耶", "üe": "约", "er": "儿",
	"an": "安", "en": "恩", "in": "因", "un": "温", "ün": "晕", "ng": "恩",
	"yu": "迂", "ye": "耶", "yi": "衣", "wu": "屋", "ri": "日", "zi": "资",
	"ci": "疵", "si": "思",
}
const SPOKEN_1 := {
	"b": "玻", "p": "坡", "m": "摸", "f": "佛", "d": "得", "t": "特",
	"n": "讷", "l": "勒", "g": "哥", "k": "科", "h": "喝", "j": "基",
	"q": "欺", "x": "希", "r": "日", "z": "资", "c": "疵", "s": "思",
	"y": "衣", "w": "屋", "a": "啊", "o": "喔", "e": "鹅", "i": "衣",
	"u": "乌", "ü": "迂",
}

var _tone_rows := {}


func _init(tables: Dictionary) -> void:
	for row in tables.get("tones", []):
		if row is Dictionary:
			_tone_rows[int(row.get("tone", 0))] = row


## 错误提示。key = "err|step|skill|chosen|correct|level"（mark 用字母）；
## 文案里嵌了 item 派生值（{py}/{base}/{initial}）时追加 "|char"（汉字本身），
## 保证同 key 必同文本、同 key 必同 speech（同音字不会读错字）。
func error_hint(step: String, item: Dictionary, correct: Variant, chosen: Variant, level: int, skill: String) -> Dictionary:
	var c := _display(step, chosen, item)
	var x := _display(step, correct, item)
	var text := ""
	var speech_src := ""
	if level >= 2:
		text = _level2_text(step, x, item, str(item.get("pinyin", "")))
		speech_src = _level2_text(step, x, item, str(item.get("char", "")))
	else:
		text = _level1_text(step, skill, c, x, item, chosen)
		speech_src = text
	var key := "err|%s|%s|%s|%s|%d" % [step, skill, c, x, level]
	if level >= 2 and _text_uses_item(step, x, item):
		key += "|" + str(item.get("char", ""))
	return {"key": key, "text": text, "speech": to_speech(speech_src)}


## 主动提示（技能脚手架）；无对应组合返回 {}。
func proactive_tip(skill: String, step: String, level: int) -> Dictionary:
	var text := ""
	if skill == "category":
		text = "想一想：音节最前面是声母，后面是韵母。" if level <= 1 else "声母在前，韵母在后，别把韵母当成声母。"
	elif skill == "retroflex":
		text = "想一想：舌头要放平，还是翘起来？" if level <= 1 else "z、c、s 舌尖放平；zh、ch、sh 舌尖翘起。"
	elif skill == "mirror":
		if step == "initial" or step == "whole":
			text = "看清楚字母的方向，b、d、p、q 长得很像。" if level <= 1 else "右下半圆 b b b，左下半圆 d d d，右上半圆 p p p，左上半圆 q q q。"
		elif step == "final":
			text = "看清楚字母的顺序和尾巴。" if level <= 1 else "ui 和 iu 顺序相反；ang 的尾巴比 an 长。"
	elif skill == "rule":
		if step == "initial":
			text = "这个字可能没有声母。" if level <= 1 else "没有声母的字，一开口就是韵母。"
		elif step == "medial":
			text = "这是三拼音节：声母、介母、韵母。" if level <= 1 else "中间的介母读得快，别漏掉。"
		elif step == "final":
			text = "ü 见了 j、q、x 要脱帽（去掉两点）。" if level <= 1 else "小 ü 见了 j、q、x，去掉两点还读 ü。"
		elif step == "whole":
			text = "整体认读音节不用拼，看到 y、w 开头要整体记。" if level <= 1 else "整体认读音节有 16 个，整体记住，不用拼。"
	elif skill == "tone" and step == "tone":
		text = "听一听：声音是平的、往上、先降后升，还是往下降？" if level <= 1 else "一声平，二声扬，三声弯，四声降。"
	elif skill == "mark" and step == "mark":
		text = "调号只戴在韵母的元音字母上。" if level <= 1 else "有 a 不放过，没 a 找 o、e，i、u 并列标在后。"
	if text == "":
		return {}
	var key := "tip|%s|%s|%d" % [skill, step, level]
	return {"key": key, "text": text, "speech": to_speech(text)}


## UI 语音；未知 key 返回 {}。
func ui_line(key: String) -> Dictionary:
	if not UI_LINES.has(key):
		return {}
	var text := str(UI_LINES[key])
	return {"key": "ui|" + key, "text": text, "speech": to_speech(text)}


## 称赞语；未知 kind 返回 {}。
func praise(kind: String) -> Dictionary:
	if not PRAISE_LINES.has(kind):
		return {}
	var text := str(PRAISE_LINES[kind])
	return {"key": "praise|" + kind, "text": text, "speech": to_speech(text)}


## 把拼音拉丁字母串换成读音相近的汉字（最长匹配）；调号字形与「」去掉；
## TNT 等含大写的非拼音词保持原样。
func to_speech(text: String) -> String:
	var out := ""
	var i := 0
	var n := text.length()
	while i < n:
		var ch := text.substr(i, 1)
		if _is_pinyin_letter(ch):
			var j := i + 1
			while j < n and _is_pinyin_letter(text.substr(j, 1)):
				j += 1
			var run := text.substr(i, j - i)
			if _has_uppercase(run):
				out += run
			else:
				out += _convert_run(run)
			i = j
		elif ch == "ˉ" or ch == "ˊ" or ch == "ˇ" or ch == "ˋ" or ch == "「" or ch == "」":
			i += 1
		else:
			out += ch
			i += 1
	return out


# ----- 私有辅助 -----

## 拼音字母（含 ü；大写也算字母，用于整串保护）
func _is_pinyin_letter(ch: String) -> bool:
	if ch == "ü":
		return true
	var code := ch.unicode_at(0)
	return (code >= 65 and code <= 90) or (code >= 97 and code <= 122)


## 串里是否含大写字母（如 TNT：含大写的拉丁串原样保留，不做替换）
func _has_uppercase(run: String) -> bool:
	for i in range(run.length()):
		var code := run.unicode_at(i)
		if code >= 65 and code <= 90:
			return true
	return false


func _table_for(len: int) -> Dictionary:
	match len:
		4:
			return SPOKEN_4
		3:
			return SPOKEN_3
		2:
			return SPOKEN_2
		_:
			return SPOKEN_1


## 在连续字母串内部最长匹配；匹配不到的字符原样保留。
func _convert_run(run: String) -> String:
	var out := ""
	var i := 0
	while i < run.length():
		var han := ""
		var matched := 0
		for l in [4, 3, 2, 1]:
			if i + l <= run.length():
				var sub := run.substr(i, l)
				var table := _table_for(l)
				if table.has(sub):
					han = str(table[sub])
					matched = l
					break
		if matched == 0:
			out += run.substr(i, 1)
			i += 1
		else:
			out += han
			i += matched
	return out


## 值的展示形式：mark 步骤把下标换成字母。
func _display(step: String, value: Variant, item: Dictionary) -> String:
	if step == "mark":
		var idx := int(value)
		var base := str(item.get("base", ""))
		if idx >= 0 and idx < base.length():
			return base.substr(idx, 1)
		return str(idx)
	if step == "tone":
		return str(int(value))
	return str(value)


## level 2 文案是否嵌入 item 派生值（决定 key 是否追加汉字后缀）。
func _text_uses_item(step: String, x: String, item: Dictionary) -> bool:
	if step == "whole" or step == "tone" or step == "mark":
		return true
	if step == "final" and x == "ü" and DROP_DOTS_INITIALS.has(str(item.get("initial", ""))):
		return true
	return false


func _tone_info(t: int) -> Dictionary:
	return _tone_rows.get(t, {})


## 是否翘舌音（声母或整体认读音节按开头判断）
func _is_retroflex(v: String) -> bool:
	for p in RETROFLEX_PREFIX:
		if v.begins_with(p):
			return true
	return false


## 是否平舌音（z/c/s 后不接 h）
func _is_flat(v: String) -> bool:
	for p in FLAT_PREFIX:
		if v.begins_with(p) and not v.begins_with(p + "h"):
			return true
	return false


## 平翘舌提示：一平一翘按所选说，都翘舌另有说法。
func _retroflex_l1(c: String, x: String) -> String:
	if _is_flat(c):
		return "%s 是平舌音，这个字要翘起舌头读。再听一听。" % c
	if _is_retroflex(c) and not _is_retroflex(x):
		return "%s 是翘舌音，这个字不翘舌读。再听一听。" % c
	return "%s 和 %s 都是翘舌音，长得不一样。再听一听。" % [c, x]


## 标调提示：按（所选字母，正确字母）定口诀，保证同 key 同文案。
func _mark_l1(item: Dictionary, chosen: Variant, c: String, x: String) -> String:
	if x == "a":
		return "有 a 不放过：a 在，调号就标在 a 上。"
	if x == "o" or x == "e":
		return "没 a 找 o、e：调号标在 %s 上。" % x
	if (c == "i" and x == "u") or (c == "u" and x == "i"):
		return "i、u 并列标在后：调号标在 %s 上。" % x
	if _clicks_medial(item, int(chosen)):
		return "介母不戴调号，调号标在韵母上。"
	return "调号标在韵母的元音上。"


## 所点下标是否落在介母上
func _clicks_medial(item: Dictionary, index: int) -> bool:
	if str(item.get("type", "normal")) != "normal":
		return false
	var start := str(item.get("initial", "")).length()
	var end := start + str(item.get("medial", "")).length()
	return end > start and index >= start and index < end


func _initial_l1(skill: String, c: String, x: String) -> String:
	match skill:
		"mirror":
			var song := str(SONG.get(c, ""))
			if song == "":
				return "不对哦。再听一听，这个字的开头是什么？"
			return "不对哦。%s 是%s，再看一看方向。" % [c, song]
		"retroflex":
			return _retroflex_l1(c, x)
		"category":
			if c == "":
				return "这个字一开头就有声母，再听听开头。"
			return "%s 是韵母，不能放在最前面当声母。" % c
		"rule":
			return "这个字没有声母，一开口就是韵母。"
		_:
			return "不对哦。再听一听，这个字的开头是什么？"


func _level1_text(step: String, skill: String, c: String, x: String, item: Dictionary, chosen: Variant) -> String:
	match step:
		"initial":
			return _initial_l1(skill, c, x)
		"medial":
			return "中间的介母不对。三拼音节：声母、介母、韵母，再读一读。"
		"final":
			match skill:
				"mirror":
					return "%s 和 %s 长得像，读音不一样。再读一读后半截。" % [c, x]
				"rule":
					return "%s 和 %s 不一样：读 ü 的时候嘴巴是扁扁的。" % [c, x]
				"category":
					return "%s 是声母，不能当韵母。韵母在声母后面。" % c
				_:
					return "不对哦。再听一听，这个字的后半截是什么？"
		"whole":
			match skill:
				"retroflex":
					return _retroflex_l1(c, x)
				"rule":
					return "%s 不能自己给字注音，整体认读音节有固定写法。再想一想。" % c
				"mirror":
					return "%s 和 %s 就差一个长尾巴，再读一读。" % [c, x]
				"category":
					return "%s 是声母，不是完整的音节。" % c
				_:
					return "不对哦。再听一听这个字的读音。"
		"tone":
			var info := _tone_info(int(c))
			var name_c := str(info.get("name", ""))
			var contour_c := str(info.get("contour", ""))
			return "你选的是%s，%s。这个字不是%s，再听一听。" % [name_c, contour_c, name_c]
		"mark":
			if skill == "category":
				return "%s 是声母。调号只能戴在韵母的元音字母上。" % c
			return _mark_l1(item, chosen, c, x)
		_:
			return "不对哦。再听一听这个字的读音。"


## level 2 直接报答案；py_value 在 text 版用带调拼音、speech 版用汉字本身。
func _level2_text(step: String, x: String, item: Dictionary, py_value: String) -> String:
	match step:
		"initial":
			if str(item.get("type", "normal")) == "zero" or str(item.get("initial", "")) == "":
				return "这个字没有声母，点「无声母」。"
			var song := str(SONG.get(x, ""))
			if song != "":
				return "声母是 %s。%s。" % [x, song]
			return "声母是 %s。" % x
		"medial":
			return "介母是 %s。" % x
		"final":
			if x == "ü":
				var ini := str(item.get("initial", ""))
				if DROP_DOTS_INITIALS.has(ini):
					return "韵母是 ü。ü 见了 %s 要脱帽，写成 %s。" % [ini, str(item.get("base", ""))]
				return "韵母是 ü，两点不能丢。"
			return "韵母是 %s。" % x
		"whole":
			return "这个字读 %s，是整体认读音节 %s。" % [py_value, x]
		"tone":
			var info := _tone_info(int(x))
			return "这个字读 %s，是%s，%s。" % [py_value, str(info.get("name", "")), str(info.get("contour", ""))]
		"mark":
			return "调号标在 %s 上：%s。" % [x, py_value]
		_:
			return "再听一听这个字的读音。"
