extends McpTestSuite
## Speech 序列播放行为测试（TECH_SPEC_A §5.2）：静音立即生效、播放看门狗、代数防护、音量跟随。
## 官方运行器在单帧内同步跑完用例，因此本套件**同步驱动内部回调**
##（_on_watchdog_timeout / _on_playback_finished）来验证调度逻辑；
## 不依赖音频驱动是否真的触发 finished（无头实测：真实播放的 finished 会触发，
## 但 play() 必须在主循环跑起来之后调用，见套件外探针结论）。

var _speech = null           # Speech 节点实例（入树以便 Timer 可用；同步测试不依赖其计时）
var _finished_count := 0


func suite_name() -> String:
	return "speech_playback"


func _make_tone_wav(seconds: float) -> AudioStreamWAV:
	# 程序生成 16-bit 单声道 PCM（22050 Hz，440 Hz 小幅正弦）
	var rate := 22050
	var frames := int(rate * seconds)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		data.encode_s16(i * 2, int(8000.0 * sin(TAU * 440.0 * float(i) / float(rate))))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav


func _audio_settings(muted: bool, master: float = 0.9) -> Dictionary:
	return {"master_volume": master, "music_volume": 0.12, "muted": muted, "reduced_motion": false}


func setup() -> void:
	_finished_count = 0
	var script: Variant = load("res://scripts/core/speech_service.gd")
	assert_ne(script, null, "speech_service.gd 应能直接 load")
	if _failed:
		return
	_speech = script.new()
	var main_loop := Engine.get_main_loop()
	if main_loop != null and main_loop is SceneTree:
		(main_loop as SceneTree).root.add_child(_speech)  # 触发 _ready（创建播放器与定时器）
	else:
		fail_setup("无场景树，Speech 节点无法入树")
		return
	_speech.finished.connect(_on_finished)
	# 注入测试清单与预加载流：不依赖 manifest.json 与磁盘上的语音文件
	_speech._manifest = {"chars": {"ta1": "res://test_ta1.wav"}, "lines": {"t|k": "res://test_tk.wav"}}
	_speech._streams["res://test_ta1.wav"] = _make_tone_wav(0.1)
	_speech._streams["res://test_tk.wav"] = _make_tone_wav(0.1)
	Audio.apply_settings(_audio_settings(false))


func teardown() -> void:
	if _speech != null:
		_speech.stop()
		# 显式释放播放资源：单帧运行器退出前 AudioServer 侧的 playback 不会自清，避免泄漏告警
		_speech._player.stop()
		_speech._player.stream = null
		_speech._streams.clear()
		var main_loop := Engine.get_main_loop()
		if main_loop != null and main_loop is SceneTree:
			(main_loop as SceneTree).root.remove_child(_speech)
		_speech.free()
		_speech = null
	Audio.apply_settings(_audio_settings(false))  # 恢复共享 Audio 单例状态
	Audio.set_ducked(false)


func _on_finished() -> void:
	_finished_count += 1


# ---------- 用例 ----------

## 静音时 speak_sequence 立即 finished、不闪避；播放中静音立即收尾（问题 1）
func test_muted_takes_effect_immediately() -> void:
	Audio.apply_settings(_audio_settings(true))
	_speech.speak_sequence([{"type": "line", "key": "t|k", "text": "测试句"}])
	assert_eq(_finished_count, 1, "muted 时序列应立即发 finished")
	assert_false(_speech.is_speaking(), "muted 时不应处于播放/等待状态")
	var st: Dictionary = _speech.debug_state()
	assert_eq(int(st.get("queue_size", -1)), 0, "muted 时队列应清空")
	assert_eq(bool(st.get("ducked", true)), false, "muted 时不得触发闪避")

	# 播放中静音：player 等待 → on_audio_settings_changed → 立即收尾
	Audio.apply_settings(_audio_settings(false))
	_speech.speak_sequence([{"type": "item", "item": {"base": "ta", "tone": 1}, "repeat": 2, "gap": 0.7}])
	var st2: Dictionary = _speech.debug_state()
	assert_eq(str(st2.get("await_mode", "")), "player", "未静音时应进入 player 等待")
	assert_true(_speech.is_speaking(), "播放中 is_speaking 应为 true")
	assert_gt(int(st2.get("queue_size", -1)), 0, "读字两遍的序列应还有未播动作")
	Audio.apply_settings(_audio_settings(true))
	_speech.on_audio_settings_changed()
	assert_eq(_finished_count, 2, "播放中静音应立即发 finished")
	assert_false(_speech.is_speaking(), "播放中静音应立即停止")
	var st3: Dictionary = _speech.debug_state()
	assert_eq(int(st3.get("queue_size", -1)), 0, "静音收尾应清空未播队列（第二遍不再读）")
	assert_eq(bool(st3.get("ducked", true)), false, "静音收尾应解除闪避")


## 未静音时拖主音量：正在播的语音音量立即跟随（问题 1 的另一半）
func test_volume_follows_master_when_not_muted() -> void:
	_speech.speak_sequence([{"type": "line", "key": "t|k", "text": "音量"}])
	var st: Dictionary = _speech.debug_state()
	assert_eq(str(st.get("await_mode", "")), "player")
	var before := float(_speech._player.volume_db)
	Audio.apply_settings(_audio_settings(false, 0.25))
	_speech.on_audio_settings_changed()
	var after := float(_speech._player.volume_db)
	var expected := linear_to_db(0.25) + 2.5   # Speech.VOICE_GAIN_DB（TECH_SPEC_A §5.1）
	assert_true(is_equal_approx(after, expected),
			"语音增益应立即跟随主音量：期望 %.2f dB，实际 %.2f dB（改前 %.2f dB）" % [expected, after, before])
	_speech.stop()


## 播放看门狗：正常 finished 先到 → 取消看门狗并整段收尾（问题 2）
func test_normal_finish_cancels_watchdog() -> void:
	_speech.speak_sequence([{"type": "line", "key": "t|k", "text": "单句"}])
	var st: Dictionary = _speech.debug_state()
	assert_eq(str(st.get("await_mode", "")), "player")
	assert_gt(float(st.get("watchdog_sec_left", 0.0)), 0.0, "player 等待应启动看门狗")
	_speech._on_playback_finished()   # 正常播放完成（同步模拟）
	assert_eq(_finished_count, 1, "正常结束应发 finished")
	var st2: Dictionary = _speech.debug_state()
	assert_eq(float(st2.get("watchdog_sec_left", 0.0)), 0.0, "正常结束应取消看门狗")
	assert_eq(str(st2.get("await_mode", "")), "", "结束后不应仍在等待")
	assert_eq(bool(st2.get("ducked", true)), false, "结束应解除闪避")
	assert_false(_speech.is_speaking())


## 播放看门狗：到点仍是 player 等待 → 强制推进队列 / 整段收尾并解除闪避（问题 2）
func test_watchdog_forwards_stuck_playback() -> void:
	# 队列放一个"无文件的 play"：看门狗推进后它会被静默跳过 → 整段收尾
	_speech._queue.clear()
	_speech._queue.append({"kind": "play", "path": "", "fallback": ""})
	_speech._await_mode = "player"
	_speech._active_gen = _speech._generation
	_speech._start_watchdog(0.05)
	var st: Dictionary = _speech.debug_state()
	assert_gt(float(st.get("watchdog_sec_left", 0.0)), 0.0, "看门狗应已启动")
	Audio.set_ducked(true)   # 模拟序列播放中的闪避状态
	_speech._on_watchdog_timeout()
	assert_eq(_finished_count, 1, "看门狗推进后应整段收尾并发 finished")
	var st2: Dictionary = _speech.debug_state()
	assert_eq(str(st2.get("await_mode", "")), "", "看门狗收尾后不应仍在等待")
	assert_eq(int(st2.get("queue_size", -1)), 0, "看门狗收尾后队列应清空")
	assert_eq(bool(st2.get("ducked", true)), false, "看门狗收尾应解除闪避")
	assert_false(_speech.is_speaking())


## 播放看门狗：双重条件防误伤（非 player 等待 / 代数不匹配时不得推进）
func test_watchdog_double_condition_guards() -> void:
	# (1) await_mode 已不是 player（被切换成 wait）→ 看门狗不得推进
	_speech.speak_sequence([{"type": "line", "key": "t|k", "text": "第二句"}])
	_speech._await_mode = "timer"   # 模拟极端时序：已推进到 wait 但看门狗到点
	_speech._queue.clear()
	var count_before := _finished_count
	_speech._on_watchdog_timeout()
	assert_eq(_finished_count, count_before, "非 player 等待时看门狗不得推进")
	# (2) 代数不匹配（新序列已启动）→ 旧回调不得推进：新序列的 player 等待原样保留
	_speech.speak_sequence([{"type": "line", "key": "t|k", "text": "第三句"}])
	var st_before: Dictionary = _speech.debug_state()
	_speech._generation += 1   # 模拟新序列在回调执行前启动
	var count_before2 := _finished_count
	_speech._on_watchdog_timeout()
	assert_eq(_finished_count, count_before2, "代数不匹配时看门狗不得推进")
	var st: Dictionary = _speech.debug_state()
	assert_eq(str(st.get("await_mode", "")), "player", "新序列的 player 等待应原样保留")
	assert_eq(int(st.get("queue_size", -1)), int(st_before.get("queue_size", -1)), "队列不被旧看门狗动过")
	_speech.stop()
	assert_eq(_finished_count, count_before2 + 1, "stop() 应收尾新序列并发 finished")
	assert_false(_speech.is_speaking())
