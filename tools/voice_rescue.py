# -*- coding: utf-8 -*-
"""拼音坦克大战 · 字音定向救援：词内截取（TECH_SPEC_B §6.5 语音阶段）。

单独读一个字时，神经 TTS 会按"句尾"语调改变调形（一声带降尾、三声下凹
不足）。把字放进双字词里合成，再**切出该字所在的音节**：
- 一声 → 词**首**（黑→"黑板"、蛙→"蛙跳"），非句尾位置一声更平；
  切点用纯能量谷（≥60ms 间隙）即可；
- 三声 → 词**尾**（你→"给你"、短→"太短"），短语末尾的三声读出完整的
  "降—低—升"。切点优先用引擎的 WordBoundary 事件（token 起点），找不到
  单独 token 的字退回纯能量谷词尾切片，两种切法都要过验收。

切点与修边：
- 词首：第一个有声帧起，到第一个 ≥60ms 低能量间隙；前后各留约 30ms；
- 词尾（boundary）：token offset −10ms；只有起点之后是真正的塞音闭塞
  （谷底比平台低 ≥20dB、谷底 ≤ −45dBFS、低能量段 ≥40ms）时，才切到闭塞段里
  （谷底之后、爆破之前），避免带进前一个字的元音尾；
  切点处 10ms 淡入，末尾照常裁尾静音（8ms 去咔哒）；
- 目标音节确认：时长 0.15–0.5s；
- 评分时丢弃切点后 25ms 内的帧（淡入区可能混进前字的元音尾）。

验收（全部满足才采用）：
(a) 归一后的切片过 voice_tone 的该声调判据；
(b) 切片发声时长在同字 Xiaoxiao −15% 单字候选的 0.6–1.9 倍之间；
(c) 仅能量谷切点：短语里最响的元音核（最大 RMS 帧）落在切出的部分里
    （引擎给了 token 起点时切点可信，不做这一条）。
"""
from __future__ import annotations

import json
import math
import os

import numpy as np

import voice_post
import voice_tone

HEAD_GAP_S = 0.06    # 词首截断的低能量间隙长度
TAIL_GAP_S = 0.04    # 词尾截断（能量谷法）的间隙长度（词内音节连接紧，需放宽）
PAD_S = 0.03         # 首尾保留
FADE_S = 0.008       # 去咔哒斜坡
FADE_CUT_S = 0.010   # 词尾 boundary 切点的淡入
VOICED_DB = -35.0    # 有声判定阈值
TRIM_DB = -40.0      # 尾部静音判定阈值
TAIL_KEEP_S = 0.15   # 目标音节之后的尾部保留
MIN_SYL_S = 0.15     # 目标音节的合理时长下限
MAX_SYL_S = 0.80     # 上限（含 150ms 尾部保留；短语末尾的三声带一长段低音，−25%/−35% 语速下常见 0.55–0.7s）
MAX_SYL_S_ENERGY = 0.60  # 能量谷切点没有引擎边界兜底，上限更严，防止把两个音节一起切出来
JUDGE_SKIP_S = 0.025 # 评分丢弃切点后 25ms 的帧（淡入区混入前字元音尾）
VOWEL_RATIO = (0.6, 1.6)        # 验收 (b)：切片发声时长 / 同字单字发声时长（引擎边界切点）
VOWEL_RATIO_ENERGY = (0.6, 1.5)  # 能量谷切点同上；两个音节的切片一般在 1.7 倍以上，要挡住


def _db(v: float) -> float:
    return 20.0 * math.log10(max(float(v), 1e-9))


def _fade_in(seg: np.ndarray, sr: int, fade_s: float) -> None:
    fade = min(len(seg), int(fade_s * sr))
    if fade > 0:
        seg[:fade] *= np.linspace(0.0, 1.0, fade, dtype=np.float32)


def first_syllable(x: np.ndarray, sr: int, gap_s: float = HEAD_GAP_S):
    """切出词音频的第一个音节 → (片段, 时长秒)；切不出返回 (None, 0.0)。"""
    x = np.asarray(x, dtype=np.float32)
    frame = max(1, int(0.02 * sr))
    n_frames = int(len(x) / frame)
    if n_frames == 0:
        return None, 0.0
    rms = np.sqrt(np.mean(x[:n_frames * frame].reshape(n_frames, frame) ** 2, axis=1))
    thresh = float(10 ** (VOICED_DB / 20))
    voiced = np.where(rms >= thresh)[0]
    if voiced.size == 0:
        return None, 0.0
    start_f = int(voiced[0])
    end_f = n_frames
    run = 0
    for f in range(start_f, n_frames):
        if rms[f] < thresh:
            run += 1
            if run * 0.02 >= gap_s:
                end_f = f - run + 1
                break
        else:
            run = 0
    a = max(0, start_f * frame - int(PAD_S * sr))
    b = min(len(x), end_f * frame + int(PAD_S * sr))
    if b <= a:
        return None, 0.0
    seg = x[a:b].astype(np.float32).copy()
    fade = min(len(seg) // 2, int(FADE_S * sr))
    if fade > 0:
        seg[:fade] *= np.linspace(0.0, 1.0, fade, dtype=np.float32)
        seg[-fade:] *= np.linspace(1.0, 0.0, fade, dtype=np.float32)
    return seg, len(seg) / sr


def last_syllable(x: np.ndarray, sr: int, gap_s: float = TAIL_GAP_S):
    """切出词音频的最后一个音节（能量谷法，boundary 不可用时的二次尝试）。"""
    x = np.asarray(x, dtype=np.float32)
    frame = max(1, int(0.02 * sr))
    n_frames = int(len(x) / frame)
    if n_frames == 0:
        return None, 0.0
    rms = np.sqrt(np.mean(x[:n_frames * frame].reshape(n_frames, frame) ** 2, axis=1))
    thresh = float(10 ** (VOICED_DB / 20))
    voiced = np.where(rms >= thresh)[0]
    if voiced.size == 0:
        return None, 0.0
    end_f = int(voiced[-1]) + 1
    start_f = 0
    run = 0
    for f in range(end_f - 1, -1, -1):
        if rms[f] < thresh:
            run += 1
            if run * 0.02 >= gap_s:
                start_f = f + run
                break
        else:
            run = 0
    a = max(0, start_f * frame - int(PAD_S * sr))
    b = min(len(x), end_f * frame + int(PAD_S * sr))
    if b <= a:
        return None, 0.0
    seg = x[a:b].astype(np.float32).copy()
    fade = min(len(seg) // 2, int(FADE_S * sr))
    if fade > 0:
        seg[:fade] *= np.linspace(0.0, 1.0, fade, dtype=np.float32)
        seg[-fade:] *= np.linspace(1.0, 0.0, fade, dtype=np.float32)
    return seg, len(seg) / sr


def _trim_tail(seg: np.ndarray, sr: int) -> np.ndarray:
    """裁掉尾部静音（保留 TAIL_KEEP_S），8ms 去咔哒。"""
    frame = max(1, int(0.02 * sr))
    n_frames = int(len(seg) / frame)
    if n_frames == 0:
        return seg
    rms = np.sqrt(np.mean(seg[:n_frames * frame].reshape(n_frames, frame) ** 2, axis=1))
    thresh = float(10 ** (TRIM_DB / 20))
    voiced = np.where(rms >= thresh)[0]
    if voiced.size == 0:
        return seg
    b = min(len(seg), (int(voiced[-1]) + 1) * frame + int(TAIL_KEEP_S * sr))
    out = seg[:max(1, b)].astype(np.float32).copy()
    fade = min(len(out) // 2, int(FADE_S * sr))
    if fade > 0:
        out[-fade:] *= np.linspace(1.0, 0.0, fade, dtype=np.float32)
    return out


def tail_cut_by_boundary(x: np.ndarray, sr: int, bounds: list, target_char: str):
    """用 WordBoundary 事件定词尾音节切点 → (片段, cut 样本位) 或 (None, -1)。

    默认切在 token 起点 offset − 10ms（鼻音/边音/零声母/擦音起音：闭塞段或噪声段
    属于目标字，不能切掉）。只有当起点之后是一段**真正的塞音闭塞**时才把切点
    挪到闭塞段里：谷底比之前的平台低 ≥ 20dB、谷底 ≤ −45dBFS、低能量段 ≥ 40ms
    ——这时切在谷底之后、爆破之前，既不带进前一个字的元音尾，也不碰爆破音。
    """
    tokens = [b for b in bounds if b.get("text") == target_char]
    if not tokens:
        return None, -1
    t0 = float(tokens[-1]["offset_s"])
    cut = max(0, int((t0 - 0.010) * sr))
    win = max(1, int(0.010 * sr))
    step = max(1, int(0.005 * sr))
    w0 = max(0, int((t0 - 0.040) * sr))
    w1 = min(len(x) - win, int((t0 + 0.120) * sr))
    if w1 - w0 > 16 * step:
        starts = np.arange(w0, w1, step)
        dbs = np.array([_db(float(np.sqrt(np.mean(
            x[i:i + win].astype(np.float64) ** 2)))) for i in starts])
        plateau_db = float(np.median(dbs[:8]))          # 起点 −40ms … −4ms 的电平
        vi = int(np.argmin(dbs))
        if plateau_db - dbs[vi] >= 20.0 and dbs[vi] <= -45.0:
            low = dbs <= plateau_db - 12.0
            a = vi
            while a > 0 and low[a - 1]:
                a -= 1
            b = vi
            while b < len(dbs) - 1 and low[b + 1]:
                b += 1
            if (b - a) * step >= int(0.040 * sr):
                cut = max(0, min(int(starts[min(vi + 1, b)]), len(x) - 1))
    seg = x[cut:].astype(np.float32).copy()
    _fade_in(seg, sr, FADE_CUT_S)
    return seg, cut


def _max_rms_pos(x: np.ndarray, sr: int, step_s: float = 0.01) -> int:
    """最响元音核（最大 RMS 帧）的样本位。"""
    step = max(1, int(step_s * sr))
    n_frames = int(len(x) / step)
    if n_frames == 0:
        return 0
    rms = np.sqrt(np.mean(x[:n_frames * step].reshape(n_frames, step) ** 2, axis=1))
    return int(np.argmax(rms)) * step


def _accept(seg: np.ndarray, sr: int, tone: int, baseline_voiced_s: float,
            cut_sample: int, word_x: np.ndarray, check_nucleus: bool = True,
            ratio: tuple = VOWEL_RATIO) -> dict | None:
    """验收 (a)(b)(c)：判据合格 + 发声时长比 + 最响元音核在切片内。

    (c) 只对能量谷切点（没有引擎边界）生效：切早了会把前一个字也带进来，
    用"全短语最响的元音核必须在切片里"兜底。引擎给了 token 起点时切点是可信的，
    而短语末尾的三声常常比前一个字轻（给你、太短），再用 (c) 会把正确的切片错杀。
    """
    judge_seg = seg[int(JUDGE_SKIP_S * sr):]   # 丢弃切点后 25ms 的帧（淡入区）
    res = voice_tone.judge_wave(voice_post.normalize(judge_seg, sr), sr, tone)
    if res["verdict"] not in ("ok", "strong"):
        return None  # (a)
    vd = float(res.get("voiced_s", 0.0))
    if baseline_voiced_s > 0 and not (ratio[0] <= vd / baseline_voiced_s <= ratio[1]):
        return None  # (b)
    if check_nucleus and cut_sample >= 0 and word_x is not None and len(word_x):
        if _max_rms_pos(word_x, sr) < cut_sample:
            return None  # (c)
    return res


def try_rescue_head(word: str, mp3_path: str, tone: int) -> dict | None:
    """一声词首救援：能量谷切第一个音节 → 归一 → 判据（hei1/wa1 用）。"""
    if not os.path.isfile(mp3_path):
        return None
    x, sr = voice_post.load_audio(mp3_path)
    seg, _dur = first_syllable(x, sr)
    if seg is None or not (MIN_SYL_S <= len(seg) / sr <= MAX_SYL_S):
        return None
    res = voice_tone.judge_wave(voice_post.normalize(seg, sr), sr, tone)
    if res["verdict"] not in ("ok", "strong"):
        return None
    return {"wave": seg, "verdict": res["verdict"], "margin": res["margin"],
            "shape": res["shape"], "feat": res["feat"], "judge": res,
            "duration_s": round(len(seg) / sr, 3), "word": word, "pos": "head"}


def try_rescue_tail_boundary(word: str, mp3_path: str, bounds_path: str,
                             target_char: str, tone: int,
                             baseline_voiced_s: float) -> dict | None:
    """三声词尾救援（boundary 切点）：切 + 验收 (a)(b)(c) → info 或 None。"""
    if not (os.path.isfile(mp3_path) and os.path.isfile(bounds_path)):
        return None
    with open(bounds_path, encoding="utf-8") as f:
        bounds = json.load(f)
    x, sr = voice_post.load_audio(mp3_path)
    seg, cut = tail_cut_by_boundary(x, sr, bounds, target_char)
    if seg is None:
        return None
    seg = _trim_tail(seg, sr)
    if not (MIN_SYL_S <= len(seg) / sr <= MAX_SYL_S):
        return None
    res = _accept(seg, sr, tone, baseline_voiced_s, cut, x, check_nucleus=False)
    if res is None:
        return None
    return {"wave": seg, "verdict": res["verdict"], "margin": res["margin"],
            "shape": res["shape"], "feat": res["feat"], "judge": res,
            "duration_s": round(len(seg) / sr, 3), "voiced_s": res["voiced_s"],
            "word": word, "pos": "tail"}


def try_rescue_tail_energy(word: str, mp3_path: str, target_char: str,
                           tone: int, baseline_voiced_s: float) -> dict | None:
    """三声词尾救援（能量谷切点，boundary 不可用时的二次尝试）：切 + 验收。"""
    if not os.path.isfile(mp3_path):
        return None
    x, sr = voice_post.load_audio(mp3_path)
    seg, _dur = last_syllable(x, sr)
    if seg is None or not (MIN_SYL_S <= len(seg) / sr <= MAX_SYL_S_ENERGY):
        return None
    # (c) 的近似：能量谷法取最后一段——最响帧须在词的后 60% 里
    res = _accept(seg, sr, tone, baseline_voiced_s, int(len(x) * 0.4), x,
                  check_nucleus=True, ratio=VOWEL_RATIO_ENERGY)
    if res is None:
        return None
    return {"wave": seg, "verdict": res["verdict"], "margin": res["margin"],
            "shape": res["shape"], "feat": res["feat"], "judge": res,
            "duration_s": round(len(seg) / sr, 3), "voiced_s": res["voiced_s"],
            "word": word, "pos": "tail_energy"}
