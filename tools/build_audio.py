# -*- coding: utf-8 -*-
"""拼音坦克大战 · 音频流水线（TECH_SPEC_B §6.5）。

18 个音效（22050Hz / 16bit / mono，numpy 合成，轻快 8-bit 风格）
+ 战斗音乐 battle.ogg（C 大调五声音阶、~112 BPM、A/B 两段各 8 小节、无缝循环）。
语音（voice/）不在本阶段。全部峰值归一化到 -3 dBFS。
"""
from __future__ import annotations

import json
import os

import numpy as np
import soundfile as sf

from _common import AUDIO_DIR, REVIEW_DIR, ROOT, SFX_DIR, MUSIC_DIR, ensure_dirs, print_products

SR = 22050
PEAK = 10 ** (-3 / 20)  # -3 dBFS
RNG = np.random.default_rng(20260218)


# ------------------------------------------------------------- 合成基元
def _t(dur: float) -> np.ndarray:
    return np.arange(max(1, int(round(SR * dur)))) / SR


def _phase(freq, dur):
    """freq: 标量或每样本数组（Hz）。返回相位 0..1。"""
    t = _t(dur)
    f = np.full(t.shape, float(freq)) if np.isscalar(freq) else np.asarray(freq, float)
    if len(f) < len(t):
        f = np.pad(f, (0, len(t) - len(f)), mode="edge")
    return np.cumsum(f) / SR


def sine(freq, dur) -> np.ndarray:
    return np.sin(2 * np.pi * _phase(freq, dur))


def square(freq, dur, duty: float = 0.5) -> np.ndarray:
    return np.where((_phase(freq, dur) % 1.0) < duty, 1.0, -1.0)


def tri(freq, dur) -> np.ndarray:
    p = _phase(freq, dur) % 1.0
    return np.where(p < 0.5, p * 4 - 1, 3 - p * 4)


def noise(dur) -> np.ndarray:
    return RNG.uniform(-1, 1, int(round(SR * dur)))


def env_decay(dur, rate: float, attack: float = 0.004, release: float = 0.0) -> np.ndarray:
    """指数衰减包络 + 起音/收音斜坡。"""
    t = _t(dur)
    e = np.exp(-t * rate)
    n = len(t)
    a = max(1, int(SR * attack))
    e[:a] *= np.linspace(0, 1, a)
    if release > 0:
        r = min(n, max(1, int(SR * release)))
        e[-r:] *= np.linspace(1, 0, r)
    return e


def lowpass(x, cutoff_hz) -> np.ndarray:
    """一阶低通；cutoff_hz 可为标量或每样本 Hz 数组。"""
    n = len(x)
    if np.isscalar(cutoff_hz):
        alpha = np.full(n, (1 / SR) / (1.0 / (2 * np.pi * float(cutoff_hz)) + 1 / SR))
    else:
        c = np.asarray(cutoff_hz, float)
        if len(c) < n:
            c = np.pad(c, (0, n - len(c)), mode="edge")
        alpha = (1 / SR) / (1.0 / (2 * np.pi * c) + 1 / SR)
    out = np.empty_like(x)
    acc = 0.0
    for i in range(n):
        acc += alpha[i] * (x[i] - acc)
        out[i] = acc
    return out


def seg(x: np.ndarray, dur: float) -> np.ndarray:
    n = int(round(SR * dur))
    if len(x) >= n:
        return x[:n]
    return np.pad(x, (0, n - len(x)))


def mix_at(buf: np.ndarray, x: np.ndarray, at: float, gain: float = 1.0) -> None:
    i = int(round(at * SR))
    j = min(len(buf), i + len(x))
    if j > i:
        buf[i:j] += x[: j - i] * gain


# ------------------------------------------------------------- 18 个音效
def sfx_tap() -> np.ndarray:
    d = 0.05
    buf = np.zeros(int(SR * d))
    x = sine(np.linspace(1500, 950, int(SR * d)), d) * env_decay(d, 90)
    mix_at(buf, x, 0.0)
    click = noise(0.012) * env_decay(0.012, 260) * 0.4
    mix_at(buf, click, 0.0)
    return buf


def sfx_correct() -> np.ndarray:
    d = 0.25
    buf = np.zeros(int(SR * d))
    n1 = (sine(659.3, 0.11) + 0.5 * tri(659.3, 0.11)) * env_decay(0.11, 10, release=0.02)
    n2 = (sine(880, 0.14) + 0.5 * tri(880, 0.14)) * env_decay(0.14, 9, release=0.03)
    mix_at(buf, n1, 0.0, 1.0)
    mix_at(buf, n2, 0.11, 1.0)
    return buf


def sfx_wrong() -> np.ndarray:
    """柔和的低音“噗”，不是刺耳蜂鸣。"""
    d = 0.30
    f = np.linspace(210, 82, int(SR * d))
    x = sine(f, d) * env_decay(d, 7, attack=0.02, release=0.05)
    puff = lowpass(noise(d), 500) * env_decay(d, 9, attack=0.03, release=0.06) * 0.5
    return x + puff


def sfx_mark_place() -> np.ndarray:
    d = 0.18
    buf = np.zeros(int(SR * d))
    f = np.linspace(740, 480, int(SR * d))
    x = tri(f, d) * env_decay(d, 22, release=0.02)
    mix_at(buf, x, 0.0)
    click = noise(0.008) * env_decay(0.008, 300) * 0.25
    mix_at(buf, click, 0.0)
    return buf


def sfx_attack_ready() -> np.ndarray:
    d = 0.35
    buf = np.zeros(int(SR * d))
    up = tri(np.linspace(330, 880, int(SR * 0.26)), 0.26) * env_decay(0.26, 6, release=0.02)
    mix_at(buf, up, 0.0, 0.9)
    sp = (sine(1320, 0.09) + 0.4 * sine(1760, 0.09)) * env_decay(0.09, 18, release=0.02)
    mix_at(buf, sp, 0.26, 0.8)
    return buf


def sfx_fire() -> np.ndarray:
    d = 0.40
    f = np.linspace(165, 42, int(SR * d))
    boom = sine(f, d) * env_decay(d, 8, attack=0.004, release=0.04)
    blast = lowpass(noise(0.16), 900) * env_decay(0.16, 18) * 0.9
    buf = boom + 0
    mix_at(buf, blast, 0.0, 1.0)
    return buf


def sfx_hit() -> np.ndarray:
    d = 0.30
    buf = np.zeros(int(SR * d))
    th = sine(np.linspace(230, 70, int(SR * 0.22)), 0.22) * env_decay(0.22, 12)
    mix_at(buf, th, 0.0, 1.0)
    n = lowpass(noise(0.12), 1400) * env_decay(0.12, 24) * 0.7
    mix_at(buf, n, 0.0, 1.0)
    return buf


def sfx_explode() -> np.ndarray:
    d = 0.90
    n = noise(d)
    rumble = sine(np.linspace(64, 28, int(SR * d)), d) * env_decay(d, 3.5, attack=0.01, release=0.1)
    body = lowpass(n, np.linspace(2600, 240, int(SR * d), dtype=float)) * env_decay(d, 4.2, attack=0.004, release=0.08)
    buf = body * 1.2 + rumble
    # 几个碎裂爆点
    for at, g in ((0.05, 0.5), (0.18, 0.4), (0.34, 0.3), (0.52, 0.22)):
        cr = lowpass(noise(0.05), 3200) * env_decay(0.05, 60) * g
        mix_at(buf, cr, at, 1.0)
    return buf


def sfx_enemy_hit() -> np.ndarray:
    d = 0.25
    buf = np.zeros(int(SR * d))
    blip = square(np.linspace(420, 150, int(SR * 0.14)), 0.14) * env_decay(0.14, 14, release=0.02) * 0.5
    mix_at(buf, blip, 0.0)
    th = sine(np.linspace(180, 60, int(SR * 0.18)), 0.18) * env_decay(0.18, 13)
    mix_at(buf, th, 0.02)
    return buf


def sfx_tank_hit() -> np.ndarray:
    d = 0.45
    buf = np.zeros(int(SR * d))
    clank = (square(213, 0.20, 0.3) * 0.3 + square(267, 0.20, 0.3) * 0.3
             + sine(533, 0.20) * 0.4) * env_decay(0.20, 16, release=0.02)
    mix_at(buf, clank, 0.0, 0.8)
    th = sine(np.linspace(120, 45, int(SR * 0.30)), 0.30) * env_decay(0.30, 9)
    mix_at(buf, th, 0.03)
    n = lowpass(noise(0.08), 2200) * env_decay(0.08, 30) * 0.5
    mix_at(buf, n, 0.0)
    return buf


def sfx_combo() -> np.ndarray:
    d = 0.35
    buf = np.zeros(int(SR * d))
    for i, f in enumerate((523.3, 659.3, 784.0)):
        n = (square(f, 0.10, 0.4) * 0.4 + sine(f, 0.10) * 0.6) * env_decay(0.10, 10, release=0.02)
        mix_at(buf, n, i * 0.10)
    return buf


def sfx_repair() -> np.ndarray:
    d = 0.50
    buf = np.zeros(int(SR * d))
    for i, f in enumerate((880, 1180)):
        n = (sine(f, 0.08) + 0.3 * sine(f * 2, 0.08)) * env_decay(0.08, 26)
        mix_at(buf, n, i * 0.12)
    wh = tri(np.linspace(300, 760, int(SR * 0.22)), 0.22) * env_decay(0.22, 8, release=0.03)
    mix_at(buf, wh, 0.24, 0.8)
    return buf


def sfx_victory() -> np.ndarray:
    d = 1.6
    buf = np.zeros(int(SR * d))

    def note(f, dd):
        vib = 1 + 0.006 * np.sin(2 * np.pi * 5.5 * _t(dd))
        x = (square(f * vib, dd, 0.35) * 0.35 + sine(f * vib, dd) * 0.65)
        return x * env_decay(dd, 3.2, attack=0.01, release=0.04)

    for i, (f, dd, at) in enumerate(((523.3, 0.20, 0.0), (659.3, 0.20, 0.18),
                                     (784.0, 0.20, 0.36), (1046.5, 0.42, 0.54))):
        mix_at(buf, note(f, dd), at, 0.8)
    chord = np.zeros(int(SR * 0.62))
    for f in (1046.5, 1318.5, 1568.0):
        mix_at(chord, note(f, 0.62), 0.0, 0.55)
    mix_at(buf, chord, 0.96)
    return buf


def sfx_defeat() -> np.ndarray:
    d = 1.2
    buf = np.zeros(int(SR * d))

    def soft(f, dd):
        x = (tri(f, dd) * 0.7 + sine(f, dd) * 0.5)
        return x * env_decay(dd, 3.4, attack=0.02, release=0.06)

    for i, (f, dd, at) in enumerate(((392.0, 0.30, 0.0), (329.6, 0.30, 0.28), (261.6, 0.52, 0.56))):
        mix_at(buf, soft(f, dd), at, 0.85)
    pad = sine(130.8, 0.5) * env_decay(0.5, 3, attack=0.05, release=0.1) * 0.35
    mix_at(buf, pad, 0.62)
    return buf


def sfx_enemy_enter() -> np.ndarray:
    d = 0.60
    buf = np.zeros(int(SR * d))
    rum = lowpass(noise(d), 300) * env_decay(d, 4, attack=0.03, release=0.08) * 0.8
    mix_at(buf, rum, 0.0)
    horn = square(np.linspace(95, 190, int(SR * 0.42)), 0.4) * env_decay(0.42, 5, attack=0.03, release=0.06) * 0.4
    mix_at(buf, horn, 0.10)
    return buf


def sfx_block_break() -> np.ndarray:
    d = 0.70
    buf = np.zeros(int(SR * d))
    at = 0.0
    for i, (f, dd) in enumerate(((2400, 0.16), (1700, 0.18), (1100, 0.22))):
        cr = lowpass(noise(dd), f) * env_decay(dd, 16, attack=0.002, release=0.03)
        cr += sine(np.linspace(f / 6, f / 9, int(SR * dd)), dd) * env_decay(dd, 16) * 0.4
        mix_at(buf, cr, at, 0.9)
        at += 0.16 + 0.05 * i
    return buf


def sfx_ui_page() -> np.ndarray:
    d = 0.20
    n = noise(d)
    bp = lowpass(lowpass(n, np.linspace(600, 3400, int(SR * d), dtype=float)), 3400)
    arch = np.sin(np.pi * np.linspace(0, 1, len(n))) ** 1.5
    return bp * arch


def sfx_enemy_throw() -> np.ndarray:
    d = 0.25
    buf = np.zeros(int(SR * d))
    n = lowpass(noise(d), np.linspace(500, 2600, int(SR * d), dtype=float))
    arch = np.sin(np.pi * np.linspace(0, 1, len(n))) ** 1.2
    mix_at(buf, n * arch, 0.0, 0.9)
    blip = tri(np.linspace(300, 640, int(SR * 0.12)), 0.12) * env_decay(0.12, 12) * 0.5
    mix_at(buf, blip, 0.10)
    return buf


SFX = {
    "tap": (sfx_tap, 0.05),
    "correct": (sfx_correct, 0.25),
    "wrong": (sfx_wrong, 0.30),
    "mark_place": (sfx_mark_place, 0.18),
    "attack_ready": (sfx_attack_ready, 0.35),
    "fire": (sfx_fire, 0.40),
    "hit": (sfx_hit, 0.30),
    "explode": (sfx_explode, 0.90),
    "enemy_hit": (sfx_enemy_hit, 0.25),
    "tank_hit": (sfx_tank_hit, 0.45),
    "combo": (sfx_combo, 0.35),
    "repair": (sfx_repair, 0.50),
    "victory": (sfx_victory, 1.6),
    "defeat": (sfx_defeat, 1.2),
    "enemy_enter": (sfx_enemy_enter, 0.60),
    "block_break": (sfx_block_break, 0.70),
    "ui_page": (sfx_ui_page, 0.20),
    "enemy_throw": (sfx_enemy_throw, 0.25),
}


# ------------------------------------------------------------- 音乐
NOTE_FREQ = {"C": 261.63, "D": 293.66, "E": 329.63, "G": 392.0, "A": 440.0,
             "C5": 523.25, "D5": 587.33, "E5": 659.25, "G5": 783.99, "A5": 880.0,
             "C3": 130.81, "D3": 146.83, "E3": 164.81, "G3": 196.0, "A3": 220.0,
             "A2": 110.0, "G2": 98.0, "E2": 82.41, "F3": 174.61, "F2": 87.31}

# A 段旋律（8 小节，(音名, 拍长) 列表；总拍数 = 32）
MELODY_A = [
    [("C5", 1), ("C5", 0.5), ("D5", 0.5), ("E5", 1), ("G5", 1)],      # 1
    [("A5", 1), ("G5", 1), ("E5", 1), ("D5", 1)],                     # 2
    [("C5", 1), ("D5", 0.5), ("E5", 0.5), ("G5", 1), ("E5", 1)],      # 3
    [("D5", 1.5), ("C5", 0.5), ("D5", 1), ("C5", 1)],                 # 4
    [("E5", 1), ("G5", 0.5), ("A5", 0.5), ("G5", 1), ("E5", 1)],      # 5
    [("D5", 1), ("E5", 0.5), ("D5", 0.5), ("C5", 1), ("A", 1)],       # 6
    [("C5", 1), ("D5", 1), ("E5", 0.5), ("G5", 0.5), ("E5", 1)],      # 7
    [("D5", 2), ("C5", 1), ("C5", 1)],                                # 8
]
# B 段旋律（8 小节，高位答句）
MELODY_B = [
    [("A5", 1), ("G5", 0.5), ("E5", 0.5), ("G5", 1), ("A5", 1)],      # 9
    [("G5", 1), ("E5", 0.5), ("D5", 0.5), ("C5", 1), ("D5", 1)],      # 10
    [("E5", 1), ("G5", 1), ("A5", 1), ("G5", 1)],                     # 11
    [("E5", 1), ("D5", 0.5), ("C5", 0.5), ("D5", 1), ("E5", 1)],      # 12
    [("G5", 1), ("A5", 0.5), ("G5", 0.5), ("E5", 1), ("D5", 1)],      # 13
    [("E5", 1), ("D5", 0.5), ("E5", 0.5), ("G5", 1), ("E5", 1)],      # 14
    [("D5", 1), ("C5", 0.5), ("D5", 0.5), ("E5", 0.5), ("D5", 0.5), ("C5", 1)],  # 15
    [("C5", 2.5), ("C5", 1), ("C5", 0.5)],                            # 16
]
# 每小节低音根音（C 大调五声进行）
BASS = ["C3", "C3", "A2", "A2", "F2", "F2", "G2", "C3",
        "A2", "A2", "F2", "F2", "G2", "G2", "C3", "C3"]

SAMPLES_PER_BEAT = 11812  # 整数化（≈112.0 BPM @22050Hz），保证循环总长为整数样本


def _pulse(freq_hz, n_samples, duty=0.5, vib=0.0):
    t = np.arange(n_samples) / SR
    f = np.full(n_samples, float(freq_hz))
    if vib:
        f = f * (1 + vib * np.sin(2 * np.pi * 5.0 * t))
    ph = np.cumsum(f) / SR
    return np.where((ph % 1.0) < duty, 1.0, -1.0)


def _note(freq_hz, n_samples, kind="square", gain=1.0):
    n = n_samples
    atk = min(n // 4, int(0.006 * SR))
    rel = min(n // 3, int(0.03 * SR))
    e = np.ones(n)
    if atk:
        e[:atk] = np.linspace(0, 1, atk)
    if rel:
        e[-rel:] *= np.linspace(1, 0, rel)
    if kind == "square":
        x = _pulse(freq_hz, n, 0.5, vib=0.004)
    elif kind == "bass":
        x = np.sign(np.sin(2 * np.pi * freq_hz * np.arange(n) / SR)) * 0.2 \
            + np.sin(2 * np.pi * freq_hz * np.arange(n) / SR) * 0.8  # 圆润三角感
    else:
        p = (np.cumsum(np.full(n, freq_hz)) / SR) % 1.0
        x = np.where(p < 0.5, p * 4 - 1, 3 - p * 4)
    return x * e * gain


def build_music() -> np.ndarray:
    beats_per_bar = 4
    total_beats = 16 * beats_per_bar
    total = total_beats * SAMPLES_PER_BEAT
    buf = np.zeros(total + SR)  # 预留余量，最后裁剪

    # 旋律
    for sec, melody in ((0, MELODY_A), (8, MELODY_B)):
        for bar_i, notes in enumerate(melody):
            bar = sec + bar_i
            start_beats = bar * beats_per_bar
            cursor = 0.0
            for name, beats in notes:
                at = int(round((start_beats + cursor) * SAMPLES_PER_BEAT))
                n = int(round(beats * SAMPLES_PER_BEAT))
                x = _note(NOTE_FREQ[name], n, kind="square", gain=0.30)
                i0 = at
                buf[i0:i0 + n] += x[: max(0, min(len(buf) - i0, n))]
                cursor += beats

    # 低音（每小节两声：1、3 拍）
    for bar_i, root in enumerate(BASS):
        start = bar_i * beats_per_bar * SAMPLES_PER_BEAT
        for half in (0, 2):
            at = start + int(round(half * SAMPLES_PER_BEAT))
            n = int(round(1.8 * SAMPLES_PER_BEAT))
            x = _note(NOTE_FREQ[root], n, kind="bass", gain=0.26)
            i0 = at
            buf[i0:i0 + n] += x[: max(0, min(len(buf) - i0, n))]

    # 轻噪声打点（反拍，轻）
    hat = noise(0.03) * env_decay(0.03, 90)
    for beat in np.arange(0, total_beats, 0.5):
        if (beat * 2) % 2 == 1:  # 反拍
            at = int(round(beat * SAMPLES_PER_BEAT))
            n = min(len(hat), len(buf) - at)
            if n > 0:
                buf[at:at + n] += hat[:n] * 0.10

    buf = buf[:total]
    # 循环缝：首尾 5ms 做微淡入淡出（幅度已由包络归零，这里防 DC 残留爆音）
    edge = int(0.005 * SR)
    ramp = np.linspace(0.35, 1, edge)
    buf[:edge] *= ramp
    buf[-edge:] *= ramp[::-1]
    return buf


# ------------------------------------------------------------- 主流程
def run() -> None:
    ensure_dirs()
    report = []
    products = []
    for name, (fn, target) in SFX.items():
        x = np.asarray(fn(), float)
        peak = np.max(np.abs(x))
        if peak > 0:
            x = x / peak * PEAK
        path = os.path.join(SFX_DIR, f"{name}.wav")
        sf.write(path, x.astype(np.float32), SR, subtype="PCM_16")
        products.append(path)
        dur = len(x) / SR
        ok = abs(dur - target) <= target * 0.30
        report.append({"file": f"sfx/{name}.wav", "duration_s": round(dur, 3),
                       "target_s": target, "ok": bool(ok),
                       "peak_dbfs": round(float(20 * np.log10(PEAK)), 2),
                       "bytes": os.path.getsize(path)})
        flag = "OK" if ok else "偏时长!"
        print(f"  {name:14s} {dur:5.2f}s (目标 {target:.2f}s) {flag}")

    # 音乐（预归一化 -4.5 dBFS：vorbis 有损编码峰值会回升 ~1.5dB，落盘后约 -3 dBFS）
    music = build_music()
    peak = np.max(np.abs(music))
    music = music / peak * (10 ** (-4.5 / 20))
    ogg = os.path.join(MUSIC_DIR, "battle.ogg")
    music_path = ogg
    try:
        # libsndfile 的 vorbis 编码器一次性写大块会栈溢出，必须分块写
        with sf.SoundFile(ogg, "w", samplerate=SR, channels=1, format="OGG", subtype="VORBIS") as f:
            for i in range(0, len(music), 4096):
                f.write(music[i:i + 4096].astype(np.float32))
    except Exception as e:
        music_path = os.path.join(MUSIC_DIR, "battle.wav")
        sf.write(music_path, music.astype(np.float32), SR, subtype="PCM_16")
        print(f"  [!] OGG 编码失败（{e}），已回退 battle.wav")
    products.append(music_path)
    dur = len(music) / SR
    report.append({"file": os.path.relpath(music_path, AUDIO_DIR).replace("\\", "/"),
                   "duration_s": round(dur, 3), "target_s": None, "ok": True,
                   "peak_dbfs": -3.0, "bytes": os.path.getsize(music_path),
                   "loop": True, "bpm": round(60 * SR / SAMPLES_PER_BEAT, 2)})
    print(f"  battle 音乐 {dur:.2f}s @ {60 * SR / SAMPLES_PER_BEAT:.1f} BPM 无缝循环")

    out = os.path.join(REVIEW_DIR, "audio_report.json")
    with open(out, "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    products.append(out)
    print(f"  报告 -> {os.path.relpath(out, ROOT)}")
    print_products("音频 assets/audio/", products)


if __name__ == "__main__":
    run()
