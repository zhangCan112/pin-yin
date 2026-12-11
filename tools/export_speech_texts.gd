extends SceneTree

## 导出全部需要语音合成的文本（TECH_SPEC_B §6.5 语音流水线的输入）：
## chars = 每个不同读音（audio_key）一条；lines = 按**语音文本**去重后的
## 错误提示 + 主动提示 + UI 语音 + 称赞语，每条 {id(文本 md5), text, keys(共享该语音的全部 key)}。
## 用法：godot --headless --path <项目> --script res://tools/export_speech_texts.gd -- --out=<路径>
## 缺省输出 res://build/gen/speech_texts.json；结束打印 EXPORT chars=<n> lines=<m> keys=<k>。

const SKILL_IDS := ["category", "mirror", "retroflex", "rule", "tone", "mark", "other"]
const STEP_IDS := ["initial", "medial", "final", "whole", "tone", "mark"]
const UI_KEYS := [
	"step_initial", "step_medial", "step_final", "step_whole", "step_tone",
	"step_mark", "ready_to_fire", "listen_prompt", "repaired", "daily_done",
]
const PRAISE_KINDS := ["step_ok", "question_clean", "hit", "combo", "repair"]

var _ran := false


func _process(_delta: float) -> bool:
	# 只跑一轮：不依赖 _initialize 时自动加载是否就绪。
	if _ran:
		return true
	_ran = true
	_run()
	return true


func _run() -> void:
	var out_path := "res://build/gen/speech_texts.json"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_path = arg.substr(6)
	var bank := ItemBank.new()
	var hints := HintBuilder.new(bank.tables)
	var clf := ErrorClassifier.new(bank.tables)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261210
	var factory := QuestionFactory.new(bank, rng)
	# 单字读音：每个不同的 audio_key 取第一个汉字
	var chars: Array = []
	var seen_audio := {}
	for item in bank.items:
		var ak := ItemBank.audio_key(item)
		if seen_audio.has(ak):
			continue
		seen_audio[ak] = true
		chars.append({"key": ak, "text": str(item.get("char", ""))})
	# 提示语音：字 × 步骤 × 可能错误 × level 1/2（同文本共用一条语音）
	var text_keys := {}
	for item in bank.items:
		var q := factory.build(item, {})
		for step in q.steps:
			var st := str(step)
			var correct: Variant = q.correct[st]
			for wrong in factory.possible_wrong_values(st, item):
				var skill := clf.classify(st, item, correct, wrong)
				for level in [1, 2]:
					var h := hints.error_hint(st, item, correct, wrong, level, skill)
					_register_line(text_keys, str(h.get("key", "")), str(h.get("speech", "")))
	# 主动提示：7 技能 × 6 步骤 × level 1/2，非空的
	for skill in SKILL_IDS:
		for step in STEP_IDS:
			for level in [1, 2]:
				var tip := hints.proactive_tip(str(skill), str(step), level)
				if not tip.is_empty():
					_register_line(text_keys, str(tip.get("key", "")), str(tip.get("speech", "")))
	# UI 语音与称赞语
	for ui_key in UI_KEYS:
		var line := hints.ui_line(str(ui_key))
		if not line.is_empty():
			_register_line(text_keys, str(line.get("key", "")), str(line.get("speech", "")))
	for kind in PRAISE_KINDS:
		var pr := hints.praise(str(kind))
		if not pr.is_empty():
			_register_line(text_keys, str(pr.get("key", "")), str(pr.get("speech", "")))
	var lines: Array = []
	var key_total := 0
	for speech in text_keys:
		var keys: Array = (text_keys[speech] as Dictionary).keys()
		keys.sort()
		key_total += keys.size()
		lines.append({"id": speech.md5_text(), "text": speech, "keys": keys})
	lines.sort_custom(_line_less)
	if not _write_json(out_path, {"chars": chars, "lines": lines}):
		quit(1)
		return
	print("EXPORT chars=%d lines=%d keys=%d" % [chars.size(), lines.size(), key_total])
	quit(0)


## 把一条 key 记到它的语音文本下（语音合成按文本做，同文本共享一条语音）。
func _register_line(text_keys: Dictionary, key: String, speech: String) -> void:
	if speech == "" or key == "":
		return
	if not text_keys.has(speech):
		text_keys[speech] = {}
	(text_keys[speech] as Dictionary)[key] = true


## lines 按 id（文本 md5）升序。
func _line_less(a: Dictionary, b: Dictionary) -> bool:
	return str(a.get("id", "")) < str(b.get("id", ""))


## 写出 JSON；目录不存在则创建。失败返回 false。
func _write_json(path: String, payload: Dictionary) -> bool:
	var dir := path.get_base_dir()
	if dir != "" and dir != "." and not DirAccess.dir_exists_absolute(dir):
		var err := DirAccess.make_dir_recursive_absolute(dir)
		if err != OK:
			push_error("无法创建目录 %s（错误码 %d）" % [dir, err])
			return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("无法写出 %s" % path)
		return false
	f.store_string(JSON.stringify(payload, "  "))
	f.close()
	return true
