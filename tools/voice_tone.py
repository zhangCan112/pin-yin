# -*- coding: utf-8 -*-
"""拼音坦克大战 · 字音声调质检与择优（TECH_SPEC_B §6.5）。

跟踪（在"与交付一致"的归一信号上）：归一化互相关滑窗跟踪（40ms 帧 / 8ms 步进、
90–520Hz、能量门 0.008、相关峰门限 0.5、与上一帧 ±12 半音校正需相关峰 ≥0.9）
→ **全局中位折叠**（整段中位数比，偏差 ≥9.5 半音折回，循环到落进 ±9.5）
→ **邻域倍频修正**（±4 帧邻域中位数比，偏差 ≥7 半音折回，迭代到稳定）
→ 5 帧滑动中值平滑 → 相对"头 30% 中位数"；"谷前峰"另外相对**起音电平**
（第 1–3 帧中位数）计算。

判定按事件先后（相邻帧跳变 > 5 半音的候选直接判 unreliable，不参与择优）：
- 一声：全程起伏 ≤ 3.5 半音且 |尾| ≤ 3.0；
- 二声：尾 − 谷 ≥ 3.0 且 尾 ≥ 1.5，且最高点在后半段；合理性 3.0 ≤ 起伏 ≤ 9.0；
- 三声：谷位 pos_lo ∈ [0.12, 0.90]；谷前不先升（谷前峰 ≤ 1.2，相对起音电平，
  且第 0 帧不参与）；**回升峰 =
  谷底之后的最高点**（不是全局最大值），回升 rise = 峰 − 谷 ≥ 2.5、回升峰位
  ≥ 0.65、末 12% 中位数 ≥ 峰 − 1.5（升完保持到结尾）；回升只认没有被倍频
  校正改过的帧，且要站得住：离峰 1.5 半音以内的连续可信帧 ≥ 3（只有结尾
  两三帧"跳上去"的是气泡音尾的跟踪假象，不算）；fall = −谷 ≥ 1.5 记
  strong，否则 ok；合理性 2.5 ≤ rise ≤ 8.0 且 fall ≤ 10；不满足 → bad
  （形态另记 ∩升后降 / ↘降到尾 / 其他）；
- 四声：−尾 ≥ 3.5 且最高点在前半段；合理性 fall ≤ 14。

择优（仅 208 个字音）：候选 = 发音人 × 语速（Xiaoxiao/Xiaoyi/Yunxi ×
−15%/−25%/−35%/−5%），优先保持默认发音人 Xiaoxiao——任一语速合格就取评分
余量最大（并列优先 −15%）；全语速不合格才换备选（三声 Xiaoyi → Yunxi，
其余 Xiaoyi → Yunxi）。三声合格候选里优先排序分
min(rise,5) + 0.5·min(fall,4) − pre_peak − max(0, end_hi−tail) 更大者。
"""
from __future__ import annotations

import numpy as np
from numpy.lib.stride_tricks import sliding_window_view

DEFAULT_VOICE = "Xiaoxiao"

VOICE_IDS = {
    "Xiaoxiao": "zh-CN-XiaoxiaoNeural",
    "Xiaoyi": "zh-CN-XiaoyiNeural",
    "Yunxi": "zh-CN-YunxiNeural",
}

# 择优候选语速（契约 §6.5）：语速放慢时三声的下凹—回升更完整
RATES = ("-15%", "-25%", "-35%", "-5%")


def candidates_for(tone: int) -> list:
    """默认发音人 Xiaoxiao 全语速不合格时的备选发音人顺序。"""
    if tone == 3:
        return ["Xiaoyi", "Yunxi"]
    return ["Xiaoyi", "Yunxi"]


F0_MIN = 90.0
F0_MAX = 520.0
WIN_S = 0.04
HOP_S = 0.008
CONF_MIN = 0.5      # 归一化互相关峰门限
ENERGY_FLOOR = 0.008
MIN_FRAMES = 10
FOLD_THR = 7.0            # 邻域倍频修正的半音阈值（和前后 4 帧的中位数比）
FOLD_GLOBAL_THR = 9.5     # 全局折叠阈值（和整段中位数比）：真实调形的最大起伏约 16 半音，
                          # 高起深降的三声离中位数可以有 8–9 半音；离中位 10 半音以上才可能是错八度。
                          # 定在 7 会把深 V 形的两端折回来，既可能造出假的"回升"，也可能毁掉真的回升。
DISC_THR = 5.0      # 相邻帧跳变超过此值判 unreliable
# 合理性上下界（超出上界判 unreliable）
B3_RISE = (2.5, 8.0)
B3_FALL_MAX = 10.0
RISE_MIN_FRAMES = 3   # 回升平台至少要有多少个连续帧（24ms）
B2_RISE = (3.0, 9.0)
B4_FALL_MAX = 14.0


# ---------------------------------------------------------------- 跟踪
def track_frames(x: np.ndarray, sr: int):
    """归一化互相关逐帧跟踪 → [(时间秒, F0, 相关峰, 帧能量)]。"""
    x = x.astype(np.float64)
    n = int(WIN_S * sr)
    h = int(HOP_S * sr)
    lag_min, lag_max = int(sr / F0_MAX), int(sr / F0_MIN)
    out = []
    prev = None
    for s in range(0, len(x) - lag_max - n, h):
        seg = x[s:s + n]
        if float(np.sqrt(np.mean(seg ** 2))) < ENERGY_FLOOR:
            continue
        seg = seg - seg.mean()
        e0 = float(np.sqrt(np.dot(seg, seg)))
        if e0 <= 0:
            continue
        refs = sliding_window_view(x[s + lag_min:s + lag_max + n], n)
        refs = refs - refs.mean(axis=1, keepdims=True)
        er = np.sqrt(np.sum(refs ** 2, axis=1))
        with np.errstate(divide="ignore", invalid="ignore"):
            v = (refs @ seg) / (e0 * er)
        v[er <= 0] = 0.0
        k = int(np.argmax(v))
        best_v = float(v[k])
        if best_v < CONF_MIN:
            continue
        lag = lag_min + k
        if prev is not None:  # 与上一帧比：±12 半音且相关峰足够高才折
            for alt in (lag // 2, lag * 2):
                j = alt - lag_min
                if 0 <= j < len(v) and v[j] >= 0.9 * best_v:
                    if abs(12 * np.log2((sr / alt) / prev)) < abs(12 * np.log2((sr / lag) / prev)):
                        lag, best_v = alt, float(v[j])
        out.append((s / sr, sr / lag, best_v, float(np.sqrt(np.mean(seg ** 2)))))
        prev = out[-1][1]
    return out


def fold_global(st: np.ndarray, thr: float = FOLD_GLOBAL_THR) -> np.ndarray:
    """相对整段中位数的倍频折叠：偏差 ≥thr 半音就 ±12，循环到落进 ±thr。"""
    c = np.asarray(st, dtype=np.float64).copy()
    med = float(np.median(c))
    for i in range(len(c)):
        while c[i] - med > thr:
            c[i] -= 12.0
        while c[i] - med < -thr:
            c[i] += 12.0
    return c


def octave_fix(st: np.ndarray, passes: int = 6) -> np.ndarray:
    """按 ±4 帧邻域中位数做倍频修正：偏差 ≥7 半音视为错八度，折回。"""
    c = np.asarray(st, dtype=np.float64).copy()
    m = len(c)
    for _ in range(passes):
        changed = 0
        for i in range(m):
            lo_i, hi_i = max(0, i - 4), min(m, i + 5)
            neigh = np.concatenate([c[lo_i:i], c[i + 1:hi_i]])
            if len(neigh) >= 3:
                med = float(np.median(neigh))
                if c[i] - med < -FOLD_THR:
                    c[i] += 12.0
                    changed += 1
                elif c[i] - med > FOLD_THR:
                    c[i] -= 12.0
                    changed += 1
        if not changed:
            break
    return c


def run_median(c: np.ndarray, w: int = 5) -> np.ndarray:
    """w 帧滑动中值（边缘用端值填充）。"""
    c = np.asarray(c, dtype=np.float64)
    m = len(c)
    if m < w:
        return c.copy()
    pad = w // 2
    cp = np.concatenate([np.full(pad, c[0]), c, np.full(pad, c[-1])])
    out = np.empty(m)
    for i in range(m):
        out[i] = np.median(cp[i:i + w])
    return out


def contour(x: np.ndarray, sr: int):
    """跟踪 + 全局折叠 + 邻域倍频修正 + 平滑 → {"rel"(相对头 30% 中位的平滑
    轨迹), "onset_rel"(起音电平相对同一基准), "corrected"(哪些帧被倍频校正改过),
    "med_f0", "voiced_s"}；有声帧不足返回 None。"""
    frames = track_frames(np.asarray(x, dtype=np.float32), sr)
    if len(frames) < MIN_FRAMES:
        return None
    fs = np.array([p[1] for p in frames])
    raw = 12.0 * np.log2(fs / np.median(fs))
    st = octave_fix(fold_global(raw))
    # 被倍频校正改动 ≥6 半音的帧：它"升上去"可能只是折回来的假象，不能单独当作回升证据
    corrected = np.abs(st - raw) >= 6.0
    n = len(st)
    skip = int(n * 0.10)
    core = run_median(st[skip:])                    # 跳过起音 10%
    head = float(np.median(core[:max(2, int(len(core) * 0.30))]))
    # 起音电平取第 1–3 帧的中位数：第 0 帧没有被平滑，可能是前字元音尾或噪声。
    # "谷底之前升了多高"必须相对起音电平算——相对头 30% 中位数会把"起步后一路下降"
    # 的正常三声误判成"先升后降"。
    onset = float(np.median(core[1:4])) if len(core) >= 5 else float(core[0])
    return {"rel": core - head, "onset_rel": onset - head, "corrected": corrected[skip:],
            "med_f0": round(float(np.median(fs)), 1), "voiced_s": round(n * HOP_S, 3)}


# ---------------------------------------------------------------- 判定
def _features(rel: np.ndarray, onset_rel: float = 0.0, corrected=None) -> dict:
    """相对轨迹（头 30% 中位 = 0）的事件特征。回升峰取"谷底之后"的最高点，
    谷前峰相对起音电平；回升是否站得住另用 rise_run / peak_corrected 衡量。"""
    m = len(rel)
    tail20 = float(np.median(rel[-max(2, int(m * 0.20)):]))
    tail12 = float(np.median(rel[-max(2, int(m * 0.12)):]))
    i_lo, i_hi = int(np.argmin(rel)), int(np.argmax(rel))
    pos_lo = i_lo / max(1, m - 1)
    pos_hi = i_hi / max(1, m - 1)                  # 全局最高点（用于 ∩ / 顺序条件）
    lo, hi = float(rel[i_lo]), float(rel[i_hi])
    pre_from = 1 if i_lo >= 2 else 0               # 第 0 帧不参与（未平滑，可能是残留）
    pre_peak = float(np.max(rel[pre_from:i_lo + 1])) - onset_rel   # 到谷底之前比起音高了多少
    corr = np.zeros(m, dtype=bool) if corrected is None else np.asarray(corrected, dtype=bool)
    if len(corr) != m:
        corr = np.zeros(m, dtype=bool)
    # 回升只认"没被倍频校正改过"的帧：被折回来的帧不能单独当回升证据
    # （气泡音尾常被跟成低八度，折回后像是在结尾突然"升上去"）。
    post_vals = rel[i_lo:][~corr[i_lo:]]
    if post_vals.size:
        post_max = float(post_vals.max())          # 谷底之后（可信帧）升到多高
        i_pk = i_lo + int(np.flatnonzero(~corr[i_lo:])[int(np.argmax(post_vals))])
    else:
        post_max, i_pk = lo, i_lo
    pos_peak = i_pk / max(1, m - 1)                # 回升峰位（三声判据用这个）
    end_drop = post_max - tail20
    # 回升平台：谷底之后、离回升峰 1.5 半音以内、且不是倍频校正改出来的连续帧数（最长一段）
    near = (rel >= post_max - 1.5) & ~corr
    rise_run = best = 0
    for i in range(i_lo, m):
        best = best + 1 if near[i] else 0
        rise_run = max(rise_run, best)
    return {"m": m, "tail20": tail20, "tail12": tail12, "i_lo": i_lo, "i_hi": i_hi,
            "i_peak": i_pk, "pos_lo": round(pos_lo, 2), "pos_hi": round(pos_hi, 2),
            "pos_peak": round(pos_peak, 2), "lo": round(lo, 2), "hi": round(hi, 2),
            "pre_peak": round(pre_peak, 2), "post_max": round(post_max, 2),
            "end_drop": round(end_drop, 2), "fall": round(-lo, 2),
            "rise": round(post_max - lo, 2), "rise_run": int(rise_run),
            "peak_corrected": False}


def _tone3_shape(f: dict) -> str:
    if f["pos_hi"] < f["pos_lo"] - 0.05 and f["hi"] >= 1.5 and f["hi"] - f["lo"] >= 3.0:
        return "∩升后降"
    if f["pos_lo"] > 0.90 and f["fall"] >= 1.5:
        return "↘降到尾"
    return "其他"


def judge_contour(cont: dict, tone: int) -> dict:
    """按事件先后判定 → {"verdict", "margin", "shape", "feat"}。

    verdict：ok|strong（合格）、bad（不合格）、unreliable（不连续或超出
    合理性上下界，不参与择优）、unknown（有声帧不足）。
    """
    rel = cont["rel"]
    f = _features(rel, float(cont.get("onset_rel", 0.0)), cont.get("corrected"))
    rng = f["hi"] - f["lo"]
    margin = None
    verdict, shape = "bad", "其他"
    # 不连续即不可信（四声调通用；平滑轨迹上相邻帧跳变 >5 半音在真实语音里不会发生）
    disc = float(np.max(np.abs(np.diff(rel)))) if f["m"] >= 2 else 0.0
    if disc > DISC_THR:
        return {"verdict": "unreliable", "margin": None, "shape": "其他",
                "feat": {**f, "max_jump": round(disc, 2)}}
    if tone == 3:
        # 回升必须站得住：谷后离回升峰 1.5 半音以内的连续可信帧 ≥ RISE_MIN_FRAMES。
        # 只有结尾两三帧"跳上去"的，多半是气泡音尾的跟踪假象。
        rise_solid = f["rise_run"] >= RISE_MIN_FRAMES
        ok = (0.12 <= f["pos_lo"] <= 0.90 and f["pre_peak"] <= 1.2
              and f["rise"] >= B3_RISE[0] and f["pos_peak"] >= 0.65
              and f["tail12"] >= f["post_max"] - 1.5 and rise_solid)
        reliable = (f["rise"] <= B3_RISE[1] and f["fall"] <= B3_FALL_MAX)
        margin = round(min(f["rise"], 5.0) + 0.5 * min(f["fall"], 4.0)
                       - f["pre_peak"] - max(0.0, f["post_max"] - f["tail12"]), 2)
        if ok and reliable:
            verdict = "strong" if f["fall"] >= 1.5 else "ok"
            shape = "V降后升" if f["fall"] >= 1.5 else "v浅降后升"
        elif not reliable:
            verdict = "unreliable"
            shape = _tone3_shape(f)
        else:
            shape = _tone3_shape(f)
    elif tone == 1:
        ok = rng <= 3.5 and abs(f["tail20"]) <= 3.0
        margin = round(min(3.5 - rng, 3.0 - abs(f["tail20"])), 2)
        verdict = "ok" if ok else "bad"
        shape = "→平" if ok else "其他"
    elif tone == 2:
        ok = f["tail20"] - f["lo"] >= 3.0 and f["tail20"] >= 1.5 and f["pos_hi"] >= 0.5
        reliable = B2_RISE[0] <= rng <= B2_RISE[1]
        margin = round(min(f["tail20"] - f["lo"] - 3.0, f["tail20"] - 1.5), 2)
        verdict = ("ok" if ok else "bad") if reliable else "unreliable"
        shape = "↗升" if (ok and reliable) else "其他"
    elif tone == 4:
        ok = -f["tail20"] >= 3.5 and f["pos_hi"] <= 0.5
        reliable = f["fall"] <= B4_FALL_MAX
        margin = round(-f["tail20"] - 3.5, 2)
        verdict = ("ok" if ok else "bad") if reliable else "unreliable"
        shape = "↘降" if (ok and reliable) else "其他"
    return {"verdict": verdict, "margin": margin, "shape": shape, "feat": {**f, "max_jump": round(disc, 2)}}


def judge_wave(x: np.ndarray, sr: int, tone: int) -> dict:
    """交付一致路径：对处理后的波形做跟踪 + 判定。"""
    cont = contour(x, sr)
    if cont is None:
        return {"verdict": "unknown", "margin": None, "shape": "其他",
                "feat": {}, "voiced_s": 0.0, "med_f0": None}
    res = judge_contour(cont, tone)
    res["voiced_s"] = cont["voiced_s"]
    res["med_f0"] = cont["med_f0"]
    return res
