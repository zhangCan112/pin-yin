# -*- coding: utf-8 -*-
"""拼音坦克大战 · 语音后处理（TECH_SPEC_B §6.5 语音阶段）。

解码缓存 MP3 → 裁掉首尾静音（阈值 -40 dBFS，保留约 60ms 头、150ms 尾）
→ 响度归一（loudness_v5）→ 交给编码器落盘。

响度规则（v5，契约 §6.5"语音片段的响度"）：
- 目标是**有效发声段** RMS −18 dBFS（20ms 帧，取第 95 百分位帧 −30dB 以内且不低于
  −50dBFS 的帧），不是整段 RMS——首尾静音和句间停顿会把整段 RMS 拉低 1–3dB；
- "归一到目标 → 限峰"交替迭代（通常 2–3 轮）：限峰削掉的能量由下一轮归一补回，
  直到峰值不超上限且 RMS 到达目标；
- 增益曲线按 min(1, 峰值上限 / 包络) 足额计算；前视最小值滤波 ~3ms（衰减先于峰值到位）；
  释放平滑 30ms（攻击瞬时，恢复斜率受限）；
- 累计限峰量 ≤8 dB；预算用完仍到不了目标的片段整体降增益，RMS 略低（计入报告）；
- PCM 钳只作保险（命中样点比例计入报告，目标 < 0.01%）；
- 交付 ogg 解码后峰值 ≤ −5 dBFS（PCM 上限 −6.5，留 1.5 dB 编码余量）。
"""
from __future__ import annotations

import math

import numpy as np
import soundfile as sf
from numpy.lib.stride_tricks import sliding_window_view

TARGET_SR = 24000
TRIM_THRESH_DB = -40.0   # 静音判定阈值
HEAD_S = 0.06            # 语音前保留
TAIL_S = 0.15            # 语音后保留
FADE_S = 0.008           # 首尾去咔哒斜坡
RMS_DB = -18.0           # 目标响度（loudness_v5，按有效发声段计）
PEAK_DB = -5.0           # 交付文件解码后峰值上限（契约）
PEAK_HEADROOM_DB = 1.5   # OGG 有损编码余量 → PCM 增益上限 = PEAK_DB − 1.5
LIMIT_MAX_DB = 8.0       # 累计限峰量上限；预算用完仍到不了目标的片段整体降增益
LOOKAHEAD_MS = 3.0       # 增益前视最小值滤波窗
RELEASE_MS = 30.0        # 释放（恢复）时间：远大于基音周期，增益不会在一个周期内起伏（避免谐波失真）
GATE_REL_DB = 30.0       # 有效发声帧：不低于第 95 百分位帧 −30dB
GATE_MIN_DB = -50.0      # 且不低于 −50dBFS


def load_audio(path: str):
    """解码为 float32 单声道，并重采样到 24kHz。"""
    data, sr = sf.read(path, dtype="float32", always_2d=True)
    x = data.mean(axis=1).astype(np.float32)
    if int(sr) != TARGET_SR:
        return _resample(x, int(sr), TARGET_SR), TARGET_SR
    return x, TARGET_SR


def _resample(x: np.ndarray, sr: int, target: int) -> np.ndarray:
    """线性插值重采样（edge-tts 输出本来就是 24kHz，此函数只是保险）。"""
    if len(x) == 0:
        return x.astype(np.float32)
    n_out = max(1, int(round(len(x) * target / sr)))
    pos = np.linspace(0.0, len(x) - 1.0, n_out)
    i0 = pos.astype(np.int32)
    i1 = np.minimum(i0 + 1, len(x) - 1)
    frac = (pos - i0).astype(np.float32)
    return ((1.0 - frac) * x[i0] + frac * x[i1]).astype(np.float32)


def trim_silence(x: np.ndarray, sr: int = TARGET_SR) -> np.ndarray:
    """按幅度阈值裁掉首尾静音；全静音原样返回（质检会报异常）。"""
    thresh = float(10 ** (TRIM_THRESH_DB / 20))
    idx = np.nonzero(np.abs(x) > thresh)[0]
    if idx.size == 0:
        return x.astype(np.float32)
    start = max(0, int(idx[0]) - int(HEAD_S * sr))
    end = min(len(x), int(idx[-1]) + 1 + int(TAIL_S * sr))
    seg = x[start:end].astype(np.float32).copy()
    fade = min(len(seg) // 2, int(FADE_S * sr))
    if fade > 0:
        seg[:fade] *= np.linspace(0.0, 1.0, fade, dtype=np.float32)
        seg[-fade:] *= np.linspace(1.0, 0.0, fade, dtype=np.float32)
    return seg


def _rms(x: np.ndarray) -> float:
    return float(np.sqrt(np.mean(x.astype(np.float64) ** 2)))


def _slide_max(a: np.ndarray, k: int) -> np.ndarray:
    """滑窗最大（窗 k，尾部复制填充）。"""
    k = max(1, min(k, len(a)))
    if k <= 1 or len(a) <= k:
        return a.astype(np.float64).copy()
    v = sliding_window_view(a, k).max(axis=-1)
    return np.concatenate([v, np.full(k - 1, v[-1])])


def _slide_min(a: np.ndarray, k: int) -> np.ndarray:
    """滑窗最小（窗 k，尾部复制填充）。"""
    k = max(1, min(k, len(a)))
    if k <= 1 or len(a) <= k:
        return a.astype(np.float64).copy()
    v = sliding_window_view(a, k).min(axis=-1)
    return np.concatenate([v, np.full(k - 1, v[-1])])


def _limit(x: np.ndarray, sr: int, ceiling: float,
           max_red_db: float = LIMIT_MAX_DB) -> tuple:
    """前视限峰器（足额增益）→ (限峰后波形, 应用到的最小增益)。

    增益 = min(1, ceiling/包络) 足额 → 前视 3ms 最小值滤波（衰减先于峰值到位）
    → 释放平滑（攻击瞬时，恢复斜率受限，≤30ms 恢复）→ 钳到 [floor, 1]。
    """
    n = len(x)
    a = np.abs(x.astype(np.float64))
    k_env = max(1, int(0.002 * sr))
    env = _slide_max(a, k_env)                     # 峰值包络
    gain = np.minimum(1.0, ceiling / np.maximum(env, 1e-12))
    floor = float(10 ** (-max_red_db / 20))
    gain = np.maximum(gain, floor)                 # 限峰量 ≤ max_red_db
    k_look = max(1, int(LOOKAHEAD_MS / 1000 * sr))
    gain = _slide_min(gain, k_look)                # 前视最小：衰减提前到位
    # 释放平滑：攻击瞬时（新低点立即生效），恢复斜率受限（向后窗 + 斜坡补偿）
    step = 1.0 / max(1, int(RELEASE_MS / 1000 * sr))
    k_rel = min(n, max(1, int(RELEASE_MS / 1000 * sr)))
    gs = gain - step * np.arange(n)
    pad = np.full(k_rel - 1, gs[0])
    g_min = sliding_window_view(np.concatenate([pad, gs]), k_rel).min(axis=-1)
    gain = g_min + step * np.arange(n)
    gain = np.clip(gain, floor, 1.0)
    return (x.astype(np.float64) * gain).astype(np.float32), float(gain.min())


def _gated_rms(x: np.ndarray, sr: int = TARGET_SR) -> float:
    """有效发声段 RMS：20ms 帧，取"不低于第 95 百分位帧 −30dB、且不低于 −50dBFS"的帧。

    整段 RMS 会被首尾保留的静音和句间停顿拉低：同一个目标下，短字音会比长句子响，
    所以响度目标按有效发声段算。
    """
    n = int(0.020 * sr)
    m = len(x) // n
    if m < 3:
        return _rms(x)
    fr = np.sqrt(np.mean(x[:m * n].reshape(m, n).astype(np.float64) ** 2, axis=1))
    fr_db = 20.0 * np.log10(np.maximum(fr, 1e-9))
    gate = max(GATE_MIN_DB, float(np.percentile(fr_db, 95)) - GATE_REL_DB)
    sel = fr[fr_db >= gate]
    return float(np.sqrt(np.mean(sel ** 2))) if sel.size else _rms(x)


def _env_peak(x: np.ndarray, sr: int = TARGET_SR) -> float:
    """包络峰值（1ms 滑窗最大），用于迭代收敛判定。"""
    return float(np.max(_slide_max(np.abs(x.astype(np.float64)), max(1, int(0.001 * sr)))))


def master(x: np.ndarray, sr: int = TARGET_SR):
    """loudness_v5 全链路 → (y, stats)。

    "归一到目标响度 → 限峰"交替进行：限峰会削掉一部分能量、把 RMS 拉低，所以要
    重新归一再限一次，直到峰值不超上限且有效发声段 RMS 到达 −18（通常 2–3 轮）。
    累计限峰量不超过 LIMIT_MAX_DB；预算用完仍到不了目标的片段整体降增益到峰值
    合规为止（RMS 略低于目标，报告里能看到）。最后 PCM 保险钳（统计命中样点比例）。
    """
    ceiling = float(10 ** ((PEAK_DB - PEAK_HEADROOM_DB) / 20))   # PCM 上限 −6.5 dBFS
    target = float(10 ** (RMS_DB / 20))
    if _rms(x) <= 1e-9:
        return x.astype(np.float32), {"limit_db": 0.0, "pcm_clamp_ratio": 0.0,
                                      "rms_db": -120.0, "below_target": True}
    y = x.astype(np.float64)
    red_db = 0.0                       # 累计限峰量（各轮最小增益的分贝和，保守上界）
    for _ in range(6):
        y = y * (target / max(_gated_rms(y, sr), 1e-12))          # 归一到目标（按有效发声段）
        if _env_peak(y, sr) <= ceiling:
            break                                                    # 峰值合规，收工
        remain = LIMIT_MAX_DB - red_db
        if remain <= 0.1:
            # 限峰预算用尽：不再补增益，整体降到峰值合规（RMS 会略低于目标）
            y = y * (ceiling / max(_env_peak(y, sr), 1e-12))
            break
        y, mg = _limit(y.astype(np.float32), sr, ceiling, max_red_db=remain)
        y = y.astype(np.float64)
        red_db += -20.0 * math.log10(max(mg, 1e-12))
        if abs(20.0 * math.log10(target / max(_gated_rms(y, sr), 1e-12))) < 0.1:
            break                                                    # RMS 已到目标
    # 峰值兜底：限峰器输出理论上 ≤ 上限；若仍有个别样点超出（float32 舍入或预算用尽后的残差），
    # 整体微降增益而不是硬削波——硬削波是失真和编码回冲的来源。保险钳只留作最后一道。
    peak = float(np.max(np.abs(y))) if len(y) else 0.0
    if peak > ceiling * 1.0002:
        y = y * (ceiling / peak)
    over = int(np.count_nonzero(np.abs(y) > ceiling * 1.0002))
    y = np.clip(y, -ceiling, ceiling)
    final_db = 20.0 * math.log10(max(_gated_rms(y, sr), 1e-12))
    stats = {"limit_db": round(red_db, 2),
             "pcm_clamp_ratio": round(over / max(1, len(y)), 8),
             "rms_db": round(final_db, 2),
             "below_target": bool(final_db < RMS_DB - 0.5)}
    return y.astype(np.float32), stats


def normalize(x: np.ndarray, sr: int = TARGET_SR) -> np.ndarray:
    """同 master，只返回波形（兼容旧调用方）。"""
    return master(x, sr)[0]


def decoded_peak(path: str) -> float:
    """解码后的峰值（线性幅度）。"""
    data, _sr = sf.read(path, dtype="float32", always_2d=True)
    return float(np.max(np.abs(data))) if data.size else 0.0


def decoded_peak_dbfs(path: str) -> float:
    """解码后的峰值（dBFS，静音按 −120 记）。"""
    return round(20.0 * math.log10(max(decoded_peak(path), 1e-9)), 2)


def process(mp3_path: str) -> np.ndarray:
    """缓存 MP3 → 裁剪 + 响度归一后的 24kHz 单声道波形。"""
    x, sr = load_audio(mp3_path)
    return normalize(trim_silence(x, sr), sr)


def process_detailed(mp3_path: str):
    """同 process，另返回响度统计（限峰量 / PCM 钳命中比例）。"""
    x, sr = load_audio(mp3_path)
    return master(trim_silence(x, sr), sr)
