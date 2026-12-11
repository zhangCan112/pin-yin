extends Node
## 自动加载 App（TECH_SPEC_A §5.3）：存档、设置、参数解析、会话调度入口。
## 画面层消费 screen_requested 信号；本层只负责发信号。

signal screen_requested(screen: String, payload: Dictionary)

const CONFIG_PATH := "res://data/config.json"
const DEFAULT_SAVE_NAME := "pinyin_save"
const DEFAULT_SETTINGS := {
	"master_volume": 0.9,
	"music_volume": 0.12,
	"muted": false,
	"reduced_motion": false,
}
const OLD_MUSIC_DEFAULT := 0.35   # v1 存档的旧默认值（迁移用）
const SETTINGS_VERSION := 2

var learner: LearnerModel
var bank: RefCounted = null       # ItemBank 用动态加载（并行开发，文件可能暂缺）
var save: SaveStore
var rng := RandomNumberGenerator.new()
var config: Dictionary = {}
var settings: Dictionary = {}
var session: SessionScheduler = null
var last_summary: Dictionary = {}
var smoke: bool = false
var _no_save := false              # Web 排查开关（--nosave）：禁用一切 user:// 写入


func _ready() -> void:
	_no_save = OS.get_cmdline_args().has("--nosave")
	# 平板（iPadOS 16/17）启动几秒后进程被系统杀掉的循环自愈：连续两次"启动后
	# 60 秒内又启动"视为崩溃循环，跳转 ?noaudio=1 用无声模式重进（语音改走浏览器
	# 朗读）。记录写在 user://（IndexedDB，能活过进程被杀）；浏览器 crash-reload
	# 不会重新拉页面、sessionStorage 也保不住，这层是游戏内的保险。
	if OS.has_feature("web"):
		if not _no_save:
			_web_crash_loop_guard()
		_start_mem_heartbeat()
	config = load_json(CONFIG_PATH)
	settings = DEFAULT_SETTINGS.duplicate()

	# —— 用户参数（-- 之后）：--save=NAME / --seed=N / --smoke ——
	var save_name := DEFAULT_SAVE_NAME
	var seed_value := -1
	for arg in OS.get_cmdline_user_args():
		var a := str(arg)
		if a.begins_with("--save="):
			save_name = _sanitize_save_name(a.substr(7))
		elif a.begins_with("--seed="):
			seed_value = int(a.substr(7))
		elif a == "--smoke":
			smoke = true
	# --smoke 隐含 --save=smoke + 固定种子
	if smoke:
		if save_name == DEFAULT_SAVE_NAME:
			save_name = "smoke"
		if seed_value < 0:
			seed_value = 12345
	if seed_value >= 0:
		rng.seed = seed_value

	save = SaveStore.new("user://%s.json" % save_name)
	if smoke:
		save.erase()
	var raw := save.load()
	learner = LearnerModel.new()
	learner.load_from_dict(_as_dict(raw.get("learner", {})))
	var saved_settings := _as_dict(raw.get("settings", {}))
	for k in saved_settings.keys():
		settings[str(k)] = saved_settings[k]
	# 旧存档迁移：music_volume 旧默认 0.35 → 0.12，并写 settings_version（变化才落盘）
	var migrated := migrate_settings(settings)
	if migrated != settings:
		settings = migrated
		_persist()

	_load_bank()
	# 设置应用到 Audio（autoload 顺序保证 Audio 已就绪）
	Audio.apply_settings(settings)

	if smoke:
		# 冒烟驱动在 _ready 之后挂到根节点（文件不存在则跳过）
		call_deferred("_load_smoke_harness")


func today() -> String:
	var d := Time.get_date_dict_from_system()
	return "%04d-%02d-%02d" % [int(d.get("year", 1970)), int(d.get("month", 1)), int(d.get("day", 1))]


func get_setting(key: String) -> Variant:
	return settings.get(key, DEFAULT_SETTINGS.get(key, null))


func set_setting(key: String, value: Variant) -> void:
	settings[key] = value
	_persist()
	Audio.apply_settings(settings)
	# 播放中静音立即收尾 / 语音音量立即跟随主音量（_ready 里那次 apply 无需调用）
	Speech.on_audio_settings_changed()


## 遥测：网页端画面切换时回传（平板"启动几秒被杀"的定位用）
func web_stage_event(name: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.pgLog && window.pgLog('%s')" % name, true)


## 清学习记录，保留设置
func reset_progress() -> void:
	learner = LearnerModel.new()
	_persist()


# ---------- 平板崩溃循环自愈（仅 Web） ----------

const BOOT_TRACE_PATH := "user://boot_trace.json"
const BOOT_GUARD_WINDOW_SEC := 600.0   # 距上次启动超过 10 分钟：计数清零（正常开关应用）
const BOOT_GUARD_ALIVE_SEC := 60.0     # 活过 60 秒才算"稳了"，清掉未竟标记

## 检测连续快速启动（上次没活过 60 秒）→ 跳转无声模式。
## 之所以在游戏内做：浏览器 crash-reload 用的是自身缓存里的旧页面，
## 网页端的 sessionStorage 重试标记也会随进程被杀而丢失。
func _web_crash_loop_guard() -> void:
	var trace := load_json(BOOT_TRACE_PATH)
	var now := Time.get_unix_time_from_system()
	var pending := bool(trace.get("pending", false))
	var count := int(trace.get("count", 0))
	if not pending or now - float(trace.get("last_ts", 0.0)) > BOOT_GUARD_WINDOW_SEC:
		count = 0
	if pending and count >= 1 and not _noaudio_boot():
		push_warning("App: 检测到启动崩溃循环（上次未活过 %ds），跳转无声模式重进"
				% int(BOOT_GUARD_ALIVE_SEC))
		_go_noaudio()
		return
	_set_boot_trace(true, count + 1, now)
	_clear_boot_pending_later()


## 60 秒后还活着 → 清掉"未竟"标记与计数（正常会话不积累）
func _clear_boot_pending_later() -> void:
	await get_tree().create_timer(BOOT_GUARD_ALIVE_SEC).timeout
	_set_boot_trace(false, 0, Time.get_unix_time_from_system())


func _set_boot_trace(pending: bool, count: int, ts: float) -> void:
	if _no_save:
		return
	var f := FileAccess.open(BOOT_TRACE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_text(JSON.stringify({"pending": pending, "count": count, "last_ts": ts}))
		f = null


## 本次启动是否已带音频驱动参数（无声模式里不再跳转，避免死循环刷新）
func _noaudio_boot() -> bool:
	var args := OS.get_cmdline_args()
	return args.has("--audio-driver")


## 跳转到 ?noaudio=1：新 URL 会绕过浏览器 crash-reload 的页面缓存，
## 拿到最新网页壳（也就把最新网页端代码带过去了）
func _go_noaudio() -> void:
	var url := "window.location.pathname + '?noaudio=1'"
	JavaScriptBridge.eval("window.location.href = %s;" % url, true)


# ---------- Web 内存心跳（平板秒死定位用） ----------

## 每 2 秒上报一次引擎内存用量：进程被杀是静默的，内存曲线能看出
## 死前是否在暴涨（jetsam/OOM）还是平稳（其他原因）。
func _start_mem_heartbeat() -> void:
	var t := Timer.new()
	t.name = "MemHeartbeat"
	t.wait_time = 2.0
	add_child(t)
	t.timeout.connect(_mem_heartbeat)
	t.start()


func _mem_heartbeat() -> void:
	var heap := int(Performance.get_monitor(Performance.MEMORY_STATIC))
	JavaScriptBridge.eval("window.pgLog && window.pgLog('mem', {heap: %d})" % heap, true)


func start_session() -> void:
	if bank == null:
		push_error("App: 题库脚本缺失（scripts/data/item_bank.gd），无法开始练习")
		return
	var d := today()
	learner.set_today(d)
	session = SessionScheduler.new(bank, learner, rng, d, config)
	request_screen("battle", {})


## 本局战斗配置：enemies 换成按局号轮换的怪物阵容（弱→强分档，见 EnemyRoster）
func battle_config() -> Dictionary:
	var cfg := config.duplicate(true)
	cfg["enemies"] = EnemyRoster.build(config, learner.total_sessions() if learner != null else 0)
	return cfg


func next_question() -> Dictionary:
	if session == null:
		return {}
	return session.next_question()


## 记录本题结果并立即保存
func submit_result(question: Dictionary, result: Dictionary) -> void:
	if session == null:
		return
	session.submit_result(question, result)
	_persist()


## 汇总、记时长、保存、跳结算页；返回 summary
func end_session(reason: String, extra: Dictionary = {}) -> Dictionary:
	if session == null:
		return {}
	var payload := extra.duplicate()
	if not payload.has("reason"):
		payload["reason"] = reason
	if not payload.has("counts_as_session"):
		# 弃局规则：一局题数 < 3 不计入每日目标
		payload["counts_as_session"] = session.question_count() >= 3
	var counts_as_session := bool(payload.get("counts_as_session", true))
	var summary := session.summary(payload)
	# 一局的全部数据（题目、时长、局数）都锚定开局那天：跨午夜时 today() 已是第二天，
	# 若用它记账会把局数/时长记到新的一天，与记在前一天的题目、以及按开局日算的 summary 对不上
	var session_day := str(session.day)
	if session_day.is_empty():
		session_day = today()
	learner.record_session_end(session_day, int(payload.get("seconds", 0)), counts_as_session)
	_persist()
	last_summary = summary
	session = null
	request_screen("results", summary)
	return summary


func daily_progress() -> Dictionary:
	return learner.daily_progress(today(), int(config.get("daily_session_target", 2)))


func request_screen(screen: String, payload: Dictionary = {}) -> void:
	screen_requested.emit(screen, payload)


## 第一次玩（一条记录都没有）
func is_tutorial() -> bool:
	return learner.total_questions() == 0


# ---------- 内部 ----------

## 存档文件结构 {"learner": {...}, "settings": {...}}
func _persist() -> void:
	if _no_save:
		return
	if save == null or learner == null:
		return
	save.save({"learner": learner.to_dict(), "settings": settings})


func _load_bank() -> void:
	bank = null
	# 导出后脚本被编译成 .gdc，res:// 原路径无法用 FileAccess 探测；直接 load，ResourceLoader 会处理重映射
	var script: Variant = load("res://scripts/data/item_bank.gd")
	if script != null:
		bank = script.new()


func _load_smoke_harness() -> void:
	# 仅开发/冒烟期使用；res:// 探测一律走 ResourceLoader（导出后 file_exists 不可靠）
	var path := "res://tests/smoke/harness.gd"
	if not ResourceLoader.exists(path):
		return
	var script: Variant = load(path)
	if script == null:
		return
	var node: Variant = script.new()
	if node is Node:
		var harness: Node = node
		harness.name = "SmokeHarness"
		get_tree().root.add_child(harness)


func _sanitize_save_name(name: String) -> String:
	var clean := name.strip_edges().validate_filename()
	if clean.is_empty():
		clean = DEFAULT_SAVE_NAME
	return clean


## 读打包进 PCK 的 JSON（*.json 经 include_filter 原样打包，FileAccess 可直接打开）。
## 不要先 file_exists：导出后 res:// 上大部分资源路径探测恒为 false。
static func load_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text := f.get_as_text()
	f = null
	var parser := JSON.new()
	if parser.parse(text) != OK or not (parser.data is Dictionary):
		return {}
	return parser.data


## 旧存档设置迁移（TECH_SPEC_A §5.1/§5.3）：
## settings_version < 2 且 music_volume 缺失或等于旧默认 0.35 → 改为 0.12，并写 settings_version = 2；
## 家长手动调过的音量保持不动；已带 settings_version ≥ 2 的存档原样返回。
static func migrate_settings(settings: Dictionary) -> Dictionary:
	var out := settings.duplicate()
	var version := int(out.get("settings_version", 0))
	if version >= SETTINGS_VERSION:
		return out
	if not out.has("music_volume") or is_equal_approx(float(out["music_volume"]), OLD_MUSIC_DEFAULT):
		out["music_volume"] = DEFAULT_SETTINGS["music_volume"]
	out["settings_version"] = SETTINGS_VERSION
	return out


static func _as_dict(v: Variant) -> Dictionary:
	if v is Dictionary:
		return v
	return {}
