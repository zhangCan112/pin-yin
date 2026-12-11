# -*- coding: utf-8 -*-
"""拼音坦克大战 · 语音质检报告（TECH_SPEC_B §6.5 语音阶段）。

对每条成品音频统计时长 / RMS / 大小；列出空文件与时长异常
（单字 <0.15s 或 >1.6s；句子 <0.4s 或 >8s）。
字音的声调质检与择优结果（最终发音人、四声合格/weak/unresolved 统计、
alt_voice_chars、tone_unresolved）由 build_voice 传入 chars_meta；
同音字"共用一条字音"按 §4.1 规则从题库重算分组做抽查说明。
"""
from __future__ import annotations

import os
from collections import Counter
from datetime import datetime

import numpy as np
import soundfile as sf

import voice_post

# 时长合理区间（秒）
CHAR_RANGE = (0.15, 1.6)
LINE_RANGE = (0.4, 8.0)


# ---------------------------------------------------------------- 统计
def homophone_groups(data_dir: str) -> dict:
    """按 TECH_SPEC_A §4.1 的书面规则重算每个题库字的 audio_key，
    返回 {audio_key: [汉字, ...]} 里"同音字组"（≥2 个字）。"""
    import json
    with open(os.path.join(data_dir, "characters.json"), encoding="utf-8") as f:
        bank = json.load(f)
    with open(os.path.join(data_dir, "pinyin_tables.json"), encoding="utf-8") as f:
        tables = json.load(f)
    drop = set(tables.get("drop_dots_initials", []))
    groups: dict = {}
    for row in bank:
        t = str(row.get("type", "normal"))
        if t == "whole":
            base = str(row.get("whole", ""))
        elif t == "zero":
            base = str(row.get("final", ""))
        else:
            base = str(row.get("initial", "")) + str(row.get("medial", "")) + str(row.get("final", ""))
            if str(row.get("initial", "")) in drop:
                base = base.replace("ü", "u")
        key = base + str(int(row.get("tone", 0)))
        groups.setdefault(key, []).append(str(row.get("char", "")))
    return {k: v for k, v in groups.items() if len(v) > 1}


def measure(path: str) -> dict:
    """成品音频的时长 / 整段 RMS / 有效发声段 RMS / 峰值 / 大小。"""
    data, sr = sf.read(path, dtype="float32", always_2d=True)
    x = data.mean(axis=1).astype(np.float64)
    dur = len(x) / sr
    rms = float(np.sqrt(np.mean(x ** 2))) if len(x) else 0.0
    gated = voice_post._gated_rms(x, int(sr)) if len(x) else 0.0
    peak = float(np.max(np.abs(x))) if len(x) else 0.0
    return {
        "duration_s": round(dur, 3),
        "rms_dbfs": round(20 * np.log10(max(rms, 1e-9)), 2),
        "gated_rms_dbfs": round(20 * np.log10(max(gated, 1e-9)), 2),
        "peak_dbfs": round(20 * np.log10(max(peak, 1e-9)), 2),
        "bytes": os.path.getsize(path),
        "sr": int(sr),
    }


def build_report(chars_meta: list, lines_meta: list, encoder_name: str,
                 encode_cfg: dict, manifest: dict, data_dir: str = "",
                 loud_stats: dict | None = None) -> dict:
    """chars_meta / lines_meta: [{key, file, ...}]，file 为 res:// 路径 → 转磁盘路径测量。

    chars_meta 额外携带 voice（最终发音人）、tone_verdict（调形判定）、
    st_head/st_tail/st_range/mean_f0（半音域轨迹摘要，来自 voice_tone）。
    """
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if not data_dir:
        data_dir = os.path.join(root, "data")

    def _disk(res_path: str) -> str:
        rel = res_path.replace("res://", "").replace("\\", "/").lstrip("/")
        return os.path.join(root, rel.replace("/", os.sep))

    char_rows = []
    anomalies = {"empty": [], "char_duration": [], "line_duration": []}
    total_dur = 0.0
    for meta in chars_meta:
        m = measure(_disk(meta["file"]))
        total_dur += m["duration_s"]
        row = {"key": meta["key"], "file": meta["file"], **m}
        row.update({k: v for k, v in meta.items()
                    if k in ("tone", "voice", "rate", "tone_verdict", "strength",
                             "shape", "source", "rescue_word", "cut_duration_s",
                             "fall", "rise", "pos_lo", "mean_f0")})
        char_rows.append(row)
        if m["duration_s"] < 0.05:
            anomalies["empty"].append(row["key"])
        elif not (CHAR_RANGE[0] <= m["duration_s"] <= CHAR_RANGE[1]):
            anomalies["char_duration"].append({"key": row["key"], "duration_s": m["duration_s"]})

    line_rows = []
    for meta in lines_meta:
        m = measure(_disk(meta["file"]))
        total_dur += m["duration_s"]
        row = {"file": meta["file"], "keys": meta.get("keys", []), **m}
        line_rows.append(row)
        if m["duration_s"] < 0.05:
            anomalies["empty"].append(meta["file"])
        elif not (LINE_RANGE[0] <= m["duration_s"] <= LINE_RANGE[1]):
            anomalies["line_duration"].append({"file": meta["file"], "duration_s": m["duration_s"]})

    # ---- 声调质检与择优统计（按最终选用音频的判定；strong/ok 都算合格）----
    tone_stats = {}
    for row in char_rows:
        t = str(row.get("tone", 0))
        slot = tone_stats.setdefault(t, {"total": 0, "strong": 0, "ok": 0, "weak": 0,
                                         "bad": 0, "unreliable": 0, "unknown": 0,
                                         "unresolved": 0})
        slot["total"] += 1
        v = str(row.get("tone_verdict", "unknown"))
        slot[v] = slot.get(v, 0) + 1
        if v not in ("ok", "strong"):
            slot["unresolved"] += 1
    alt_voice_chars = [r["key"] for r in char_rows
                       if str(r.get("voice", "Xiaoxiao")) != "Xiaoxiao"]
    tone_unresolved = [r["key"] for r in char_rows
                       if str(r.get("tone_verdict")) not in ("ok", "strong")]
    voice_counts = dict(Counter(str(r.get("voice", "Xiaoxiao")) for r in char_rows))

    # ---- 响度分布（契约 §6.5"语音片段的响度"：有效发声段 RMS −18 / 解码峰值 ≤ −5）----
    def _dist(values):
        return {"min": round(float(min(values)), 2),
                "median": round(float(np.median(values)), 2),
                "max": round(float(max(values)), 2)}

    all_rows = char_rows + line_rows
    gated_values = [r["gated_rms_dbfs"] for r in all_rows]
    in_range = sum(1 for v in gated_values if -19.5 <= v <= -17.5)
    loudness = {
        "rms_dbfs": _dist([r["rms_dbfs"] for r in all_rows]),
        "gated_rms_dbfs": _dist(gated_values),
        "gated_in_range_ratio": round(in_range / max(1, len(gated_values)), 4),
        "peak_dbfs": _dist([r["peak_dbfs"] for r in all_rows]),
        "version": encode_cfg.get("loudness_v"),
        "cfg": encode_cfg.get("loudness_cfg"),
        "limit_db_median": (loud_stats or {}).get("limit_db_median"),
        "pcm_clamp_ratio": (loud_stats or {}).get("pcm_clamp_ratio"),
        "limit_at_cap_clips": (loud_stats or {}).get("limit_at_cap_clips"),
        "below_target_clips": (loud_stats or {}).get("below_target_clips"),
    }

    # 同音字抽查：题库里同 base+声调 的多个汉字共用一条字音（按 §4.1 规则从题库重算）
    shared = homophone_groups(data_dir)
    samples = []
    for key, group in list(sorted(shared.items()))[:8]:
        file = ""
        for meta in chars_meta:
            if meta.get("audio_key", meta["key"]) == key:
                file = meta["file"]
                break
        samples.append({"key": key, "chars": group, "file": file})

    total_bytes = sum(r["bytes"] for r in char_rows) + sum(r["bytes"] for r in line_rows)
    return {
        "generated": datetime.now().isoformat(timespec="seconds"),
        "encoder": encoder_name,
        "encode": encode_cfg,
        "counts": {"chars": len(char_rows), "lines": len(line_rows),
                   "line_keys": len(manifest.get("lines", {}))},
        "total_bytes": total_bytes,
        "total_duration_s": round(total_dur, 1),
        "avg_char_duration_s": round(float(np.mean([r["duration_s"] for r in char_rows])), 3),
        "avg_line_duration_s": round(float(np.mean([r["duration_s"] for r in line_rows])), 3),
        "anomalies": anomalies,
        "voice_counts": voice_counts,
        "tone_stats": tone_stats,
        "alt_voice_chars": sorted(alt_voice_chars),
        "tone_unresolved": sorted(tone_unresolved),
        "loudness": loudness,
        "homophones": {
            "shared_groups": len(shared),
            "note": "同 base+声调 的汉字（如 木/目 同读 mu4）共用一条字音——与题库 audio_key 语义一致，属设计而非缺陷；"
                    "提示语音的 level 2 文本用汉字本身朗读，同音字各说各的字，不受共用影响。",
            "samples": samples,
        },
        "chars": char_rows,
        "lines": line_rows,
    }
