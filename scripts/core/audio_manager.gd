extends Node
## 自动加载 Audio（TECH_SPEC_A §5.1）：6 个音效播放器轮转 + 1 个音乐播放器。
## 混音目标：语音 +2.5dB×master（Speech 自己设）、音乐 linear_to_db(master×music)、
## 音效 linear_to_db(master)−5dB；语音播放期间音乐闪避再降 8 dB（0.2 秒补间）。
## 不建总线，直接设播放器 volume_db；资源缺失时静默降级。

const SFX_DIR := "res://assets/audio/sfx"
const MUSIC_PATHS: Array[String] = [
	"res://assets/audio/music/battle.ogg",
	"res://assets/audio/music/battle.wav",
]
const POOL_SIZE := 6
const SILENT_DB := -80.0
const SFX_GAIN_DB := -5.0     # 音效通道固定增益（峰值比语音低约 5.5 dB，不压人声）
const DUCK_DB := 8.0          # 语音播放期间音乐额外压低量
const DUCK_TWEEN_SEC := 0.2

const SFX_LIST := [
	"tap", "correct", "wrong", "mark_place", "attack_ready", "fire", "hit",
	"explode", "enemy_hit", "tank_hit", "combo", "repair", "victory", "defeat",
	"enemy_enter", "block_break", "ui_page", "enemy_throw",
]

var _sfx_players: Array[AudioStreamPlayer] = []
var _music_player: AudioStreamPlayer
var _next := 0
var _streams := {}                # 名字 → AudioStream（加载失败也缓存，避免重复探测）
var _warned := {}                 # 缺失音效只提示一次
var _rng := RandomNumberGenerator.new()

var _master_volume := 0.9
var _music_volume := 0.12
var _muted := false
var _ducked := false
var _duck_tween: Tween
var _no_music := false            # Web 排查开关（--nomusic）：不播音乐


func _ready() -> void:
	_rng.randomize()
	_no_music = OS.get_cmdline_args().has("--nomusic")
	for i in POOL_SIZE:
		var p := AudioStreamPlayer.new()
		p.name = "Sfx%d" % i
		add_child(p)
		_sfx_players.append(p)
	_music_player = AudioStreamPlayer.new()
	_music_player.name = "Music"
	add_child(_music_player)
	_load_music()


func sfx_names() -> Array[String]:
	var out: Array[String] = []
	out.assign(SFX_LIST)
	return out


## 供 Speech 查询：muted 时三类声音都不出
func is_muted() -> bool:
	return _muted


## 供 Speech 计算语音增益（+2.5 dB 再乘 master_volume）
func get_master_volume() -> float:
	return _master_volume


func play_sfx(sfx_name: String, volume_db: float = 0.0, pitch_jitter: float = 0.0) -> void:
	if _muted or sfx_name.is_empty():
		return
	var stream := _get_stream(sfx_name)
	if stream == null:
		return
	var p := _sfx_players[_next]
	_next = (_next + 1) % _sfx_players.size()
	p.stream = stream
	p.volume_db = _sfx_base_db() + volume_db
	if pitch_jitter > 0.0:
		p.pitch_scale = clampf(1.0 + _rng.randf_range(-pitch_jitter, pitch_jitter), 0.1, 4.0)
	else:
		p.pitch_scale = 1.0
	p.play()


func play_music() -> void:
	if _no_music:
		return
	if _music_player.stream == null:
		return
	if not _music_player.playing:
		_music_player.volume_db = _music_target_db()
		_music_player.play()


func stop_music() -> void:
	if _music_player != null:
		_music_player.stop()


func apply_settings(settings: Dictionary) -> void:
	_master_volume = clampf(float(settings.get("master_volume", 0.9)), 0.0, 1.0)
	_music_volume = clampf(float(settings.get("music_volume", 0.12)), 0.0, 1.0)
	_muted = bool(settings.get("muted", false))
	for p in _sfx_players:
		p.volume_db = _sfx_base_db()
	# 设置变化立即生效（不补间）；若正被闪避，目标值叠加闪避量
	_kill_duck_tween()
	_music_player.volume_db = _music_target_db()


## 语音播放期间把音乐在原有基础上再压低 8 dB（0.2 秒补间）；恢复时同样补间
func set_ducked(on: bool) -> void:
	if _ducked == on:
		return  # 新序列替换旧序列时已 ducked：不闪一下
	_ducked = on
	if _music_player == null:
		return
	_kill_duck_tween()
	_duck_tween = create_tween()
	_duck_tween.tween_property(_music_player, "volume_db", _music_target_db(), DUCK_TWEEN_SEC)


# ---------- 内部 ----------

func _load_music() -> void:
	for path in MUSIC_PATHS:
		# 导出后 .ogg/.wav 会重映射，必须用 ResourceLoader.exists 探测
		if not ResourceLoader.exists(path):
			continue
		var stream: Variant = load(path)
		if stream == null:
			continue
		# 循环播放
		if stream is AudioStreamOggVorbis:
			(stream as AudioStreamOggVorbis).loop = true
		elif stream is AudioStreamWAV:
			var wav := stream as AudioStreamWAV
			wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
			wav.loop_begin = 0
			wav.loop_end = int(wav.get_length() * float(wav.mix_rate))
		_music_player.stream = stream
		return


func _get_stream(sfx_name: String) -> AudioStream:
	if _streams.has(sfx_name):
		return _streams[sfx_name]
	var path := "%s/%s.wav" % [SFX_DIR, sfx_name]
	var stream: AudioStream = null
	# 导出后 .wav 会重映射，必须用 ResourceLoader.exists 探测
	if ResourceLoader.exists(path):
		var loaded: Variant = load(path)
		if loaded is AudioStream:
			stream = loaded
	else:
		# 缺失时静默跳过，只提示一次
		if not _warned.has(sfx_name):
			_warned[sfx_name] = true
			print_debug("Audio: 音效缺失，已跳过 %s" % path)
	_streams[sfx_name] = stream
	return stream


## 音乐通道：linear_to_db(master × music)，闪避时再 −8 dB；静音或 0 音量 → 无声
func _music_target_db() -> float:
	if _muted or _music_volume <= 0.001:
		return SILENT_DB
	var vol := clampf(_master_volume * _music_volume, 0.0001, 1.0)
	var db := linear_to_db(vol)
	if _ducked:
		db -= DUCK_DB
	return maxf(db, SILENT_DB)


## 音效通道：linear_to_db(master) − 5 dB；静音或 master 0 → 无声
func _sfx_base_db() -> float:
	if _muted or _master_volume <= 0.001:
		return SILENT_DB
	return linear_to_db(_master_volume) + SFX_GAIN_DB


func _kill_duck_tween() -> void:
	if _duck_tween != null and _duck_tween.is_valid():
		_duck_tween.kill()
	_duck_tween = null
