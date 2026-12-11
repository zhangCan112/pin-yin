extends Node
## 自动加载 Speech（TECH_SPEC_A §5.2）：
## 单个专用播放器；speak_sequence 依次播放（读字默认两遍、间隔 0.7 秒）；
## 任何新的 speak_* / stop() 都清空未播队列并使旧序列的等待回调失效（代数计数）。
## 注意：被新序列顶替时，旧序列**不**发 finished（新序列播完时会发自己的 finished）；
## 序列播放期间闪避背景音乐（Audio.set_ducked），播完 / stop() 后解除；
## App.set_setting 后调用 on_audio_settings_changed()：muted → 按 stop() 收尾，否则音量立即跟随；
## player 等待挂看门狗：坏流 / Web 音频上下文挂起导致 finished 不来时强制推进，防止队列卡死；
## muted 时完全静默（不出声、不闪避、不调 Web）；Web 平台找不到语音文件时用 speechSynthesis 兜底。

signal finished           # 整个序列播完（或被 stop()）时发出；被新序列顶替时旧序列不发

const MANIFEST_PATH := "res://assets/audio/voice/manifest.json"
const ITEM_GAP := 0.7     # 字音两遍之间的静默秒数
const VOICE_GAIN_DB := 2.5   # 语音播放器固定增益（TECH_SPEC_A §5.1 混音目标）
const SILENT_DB := -80.0
const WATCHDOG_MIN_SEC := 1.0

var _manifest := {}
var _player: AudioStreamPlayer
var _streams := {}                 # 路径 → AudioStream（失败也缓存，避免重复 load 报错）
var _queue: Array[Dictionary] = [] # 展平后的动作序列：{"kind":"play"|"wait", ...}
var _generation := 0               # 代数计数：新序列使旧回调失效
var _active_gen := -1              # 当前等待所属的代
var _await_mode := ""              # "" | "player" | "timer"
var _gap_timer: Timer              # "wait" 动作（两遍之间 / Web 兜底 hold）
var _watchdog: Timer               # player 等待的卡死兜底（单开一个，不与 gap_timer 共用）
## Web 无声模式（启动参数带 --audio-driver Dummy，平板崩溃重试时自动启用）：
## 音频驱动没有输出能力，语音全部改走浏览器朗读（speechSynthesis）。
var _no_audio_hw := false


func _ready() -> void:
	_no_audio_hw = _detect_no_audio_hw()
	_player = AudioStreamPlayer.new()
	_player.name = "Voice"
	add_child(_player)
	_player.finished.connect(_on_playback_finished)
	_gap_timer = Timer.new()
	_gap_timer.name = "GapTimer"
	_gap_timer.one_shot = true
	add_child(_gap_timer)
	_gap_timer.timeout.connect(_on_gap_timeout)
	_watchdog = Timer.new()
	_watchdog.name = "WatchdogTimer"
	_watchdog.one_shot = true
	add_child(_watchdog)
	_watchdog.timeout.connect(_on_watchdog_timeout)
	_manifest = _load_manifest()


## Web 兜底：无音频输出能力（--audio-driver Dummy）时语音全部走浏览器朗读。
## 按启动参数判断：引擎参数形如 [--main-pack, index.pck, --audio-driver, Dummy]。
func _detect_no_audio_hw() -> bool:
	if not OS.has_feature("web"):
		return false
	var args := OS.get_cmdline_args()
	for i in range(args.size() - 1):
		if str(args[i]) == "--audio-driver" and str(args[i + 1]) == "Dummy":
			return true
	return false


func has_voice() -> bool:
	var chars: Dictionary = _manifest.get("chars", {})
	var lines: Dictionary = _manifest.get("lines", {})
	return chars.size() > 0 or lines.size() > 0 or OS.has_feature("web")


## 读这个字：字音 → 静默 0.7 秒 → 再读一遍
func speak_item(item: Dictionary) -> void:
	speak_sequence([{"type": "item", "item": item, "repeat": 2, "gap": ITEM_GAP}])


## 读一句提示 / UI 语音
func speak_line(key: String, fallback_text: String = "") -> void:
	speak_sequence([{"type": "line", "key": key, "text": fallback_text}])


## 依次播放一组语音。元素格式：
##   {"type": "line", "key": String, "text": String}
##   {"type": "item", "item": Dictionary, "repeat": 2, "gap": 0.7}
## 新调用清空未播队列并立即开始播新内容（孩子的操作优先）。
func speak_sequence(entries: Array) -> void:
	_generation += 1
	_cancel_pending()
	_queue.clear()
	if Audio.is_muted():
		# muted：不出声、不触发闪避与 Web speechSynthesis，序列视为立即结束
		Audio.set_ducked(false)
		finished.emit()
		return
	_flatten(entries)
	Audio.set_ducked(true)  # 已在闪避中则保持，不闪一下
	_run_next()


func stop() -> void:
	_generation += 1
	_cancel_pending()
	_queue.clear()
	Audio.set_ducked(false)
	finished.emit()


## 序列仍在播放（含间隔等待）时为 true
func is_speaking() -> bool:
	return _await_mode != "" or _player.playing


## App.set_setting 之后由 App 调用：
## muted → 按 stop() 同样收尾（清队列、解除闪避、发 finished）；
## 否则正在播的语音音量立即跟随新主音量。
func on_audio_settings_changed() -> void:
	if Audio.is_muted():
		stop()
		return
	if _player.playing or _await_mode == "player":
		_player.volume_db = _voice_db()


## 测试 / 诊断用：序列内部状态快照
func debug_state() -> Dictionary:
	return {
		"await_mode": _await_mode,
		"queue_size": _queue.size(),
		"generation": _generation,
		"active_gen": _active_gen,
		"playing": _player != null and _player.playing,
		"ducked": bool(Audio._ducked),
		"watchdog_sec_left": _watchdog.time_left if _watchdog != null else 0.0,
	}


# ---------- 内部：序列调度 ----------

## 把契约元素展平为 play/wait 动作队列
func _flatten(entries: Array) -> void:
	var web := OS.has_feature("web")
	for e in entries:
		var entry: Dictionary = e
		if str(entry.get("type", "line")) == "item":
			var item: Dictionary = entry.get("item", {})
			var repeat := clampi(int(entry.get("repeat", 2)), 1, 3)
			var gap := maxf(0.0, float(entry.get("gap", ITEM_GAP)))
			var fallback := str(item.get("char", ""))
			var path := _manifest_path("chars", _item_key(item))
			if web and repeat >= 2 and (path.is_empty() or _no_audio_hw):
				# Web 兜底：一次排队两遍，两遍之间 setTimeout(gap)；hold ≈ 间隔 + 2 倍时长
				_queue.append({"kind": "play", "path": "", "fallback": fallback,
						"web_shots": repeat, "web_gap": gap,
						"web_hold": gap + 2.0 * _estimate_duration(fallback)})
			else:
				for r in repeat:
					if r > 0:
						_queue.append({"kind": "wait", "sec": gap})
					_queue.append({"kind": "play", "path": path, "fallback": fallback})
		else:
			var key := str(entry.get("key", ""))
			var text := str(entry.get("text", ""))
			var path2 := _manifest_path("lines", key)
			if web and (path2.is_empty() or _no_audio_hw) and not text.is_empty():
				_queue.append({"kind": "play", "path": "", "fallback": text,
						"web_shots": 1, "web_gap": ITEM_GAP,
						"web_hold": 2.0 * _estimate_duration(text)})
			else:
				_queue.append({"kind": "play", "path": path2, "fallback": text})


## 取下一个动作；队列空则整段结束
func _run_next() -> void:
	while true:
		if _queue.is_empty():
			_finish()
			return
		var a: Dictionary = _queue.pop_front()
		match str(a.get("kind", "")):
			"play":
				if Audio.is_muted():
					continue  # muted：不出声、不闪避、不调 Web
				var stream := _resolve_stream(str(a.get("path", "")))
				if stream != null and not _no_audio_hw:
					if OS.has_feature("web"):
						JavaScriptBridge.eval("window.pgLog && window.pgLog('voice_play')", true)
					_await_mode = "player"
					_active_gen = _generation
					_player.stream = stream
					_player.volume_db = _voice_db()
					_player.play()
					# 看门狗：finished 不来（坏流 / Web 音频上下文挂起）时强制推进
					_start_watchdog(maxf(stream.get_length() + 0.6, WATCHDOG_MIN_SEC))
					return
				if OS.has_feature("web"):
					_speak_web(str(a.get("fallback", "")), int(a.get("web_shots", 1)),
							float(a.get("web_gap", ITEM_GAP)))
					_await_mode = "timer"
					_active_gen = _generation
					_gap_timer.start(maxf(0.05, float(a.get("web_hold", 1.0))))
					return
				continue  # 无文件且非 Web：静默跳过
			"wait":
				_await_mode = "timer"
				_active_gen = _generation
				_gap_timer.start(maxf(0.05, float(a.get("sec", 0.05))))
				return
			_:
				continue


func _finish() -> void:
	_await_mode = ""
	_stop_watchdog()
	_player.stop()  # 序列结束 ⇒ player 不在播（is_speaking 恢复 false）
	Audio.set_ducked(false)
	finished.emit()


func _cancel_pending() -> void:
	_await_mode = ""
	_stop_watchdog()
	_gap_timer.stop()
	_player.stop()


func _on_playback_finished() -> void:
	if _await_mode == "player" and _active_gen == _generation:
		_stop_watchdog()
		_run_next()


func _on_gap_timeout() -> void:
	if _await_mode == "timer" and _active_gen == _generation:
		_run_next()


func _on_watchdog_timeout() -> void:
	# 播放卡死兜底：同一代的 player 等待到点仍未收到 finished → 强制推进
	if _await_mode == "player" and _active_gen == _generation:
		_await_mode = ""  # 先清状态，防止 stop() 万一触发 finished 造成双重推进
		_player.stop()
		_run_next()


func _start_watchdog(sec: float) -> void:
	_watchdog.stop()
	_watchdog.start(maxf(0.05, sec))


func _stop_watchdog() -> void:
	_watchdog.stop()


# ---------- 内部：语音资源 ----------

func _load_manifest() -> Dictionary:
	# manifest.json 经 include_filter 原样打包，直接尝试打开即可（导出后 file_exists 不可靠）
	var f := FileAccess.open(MANIFEST_PATH, FileAccess.READ)
	if f == null:
		return {}
	var text := f.get_as_text()
	f = null
	var parser := JSON.new()
	if parser.parse(text) != OK or not (parser.data is Dictionary):
		return {}
	return parser.data


## 字音在清单里的键：base + tone，如 "ma3"
func _item_key(item: Dictionary) -> String:
	return "%s%d" % [str(item.get("base", "")), int(item.get("tone", 0))]


func _manifest_path(section: String, key: String) -> String:
	return str((_manifest.get(section, {}) as Dictionary).get(key, ""))


## 直接 load（导出后语音文件会被重映射，不能用 FileAccess 探测），失败也缓存
func _resolve_stream(path: String) -> AudioStream:
	if path.is_empty():
		return null
	if _streams.has(path):
		return _streams[path]
	var stream: AudioStream = null
	var loaded: Variant = load(path)
	if loaded is AudioStream:
		stream = loaded
	_streams[path] = stream
	return stream


## 语音片段已由流水线归一（RMS −18、解码后峰值 ≤ −5）：播放器固定 +2.5 dB 再乘 master_volume。
## 余量放在文件里而不是增益里：输出峰值 ≈ −3.4 dBFS（master 0.9），与音效峰值叠加不致明显削波。
func _voice_db() -> float:
	var master := float(Audio.get_master_volume())
	if Audio.is_muted() or master <= 0.001:
		return SILENT_DB
	return linear_to_db(master) + VOICE_GAIN_DB


## Web 兜底无法获知真实时长：按字数近似估计
func _estimate_duration(text: String) -> float:
	return clampf(0.8 + 0.18 * float(text.length()), 1.0, 5.0)


## Web speechSynthesis 兜底（调用方已保证 web 且未静音）；
## shots ≥ 2 时第一遍立即读、第二遍 setTimeout(gap) 排队
func _speak_web(text: String, shots: int, gap: float) -> void:
	JavaScriptBridge.eval("window.pgLog && window.pgLog('speak_web')", true)
	var t := text.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", " ").replace("\r", "")
	var js := "(function(){try{var mk=function(){var u=new SpeechSynthesisUtterance(\"%s\");u.lang='zh-CN';u.rate=0.85;speechSynthesis.speak(u);};mk();" % t
	if shots >= 2:
		js += "setTimeout(mk, %d);" % int(round(gap * 1000.0))
	js += "}catch(e){}})();"
	JavaScriptBridge.eval(js, true)
