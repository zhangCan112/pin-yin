# -*- coding: utf-8 -*-
"""拼音坦克大战 · 语音流水线入口（TECH_SPEC_B §6.5 语音阶段）。

用法：
    python tools/build_voice.py            # 全量（增量：已有缓存/成品直接跳过）

流程：读取 build/gen/speech_texts.json（缺则调用 Godot 导出器生成）
→ edge-tts 合成（缓存 build/voice_cache/，键 = md5(发音人|档位|文本)，并发 5）
→ 字音声调质检与择优（默认 Xiaoxiao；调形不合格按声调顺序试 Xiaoyi/Yunxi，
  见 voice_tone.py；全部不合格保留 Xiaoxiao 并记入 tone_unresolved）
→ 裁静音 + 响度归一 → 编码 OGG（24kHz 单声道）到 assets/audio/voice/
→ 写 manifest.json（lines 覆盖全部 key）→ 清理陈旧产物 → 质检报告。
"""
from __future__ import annotations

import json
import os
import shutil
import statistics
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import voice_encode
import voice_post
import voice_report
import voice_rescue
import voice_tone
import voice_tts
from _common import ROOT, REVIEW_DIR, human

TEXTS_PATH = os.path.join(ROOT, "build", "gen", "speech_texts.json")
CACHE_DIR = os.path.join(ROOT, "build", "voice_cache")
VOICE_DIR = os.path.join(ROOT, "assets", "audio", "voice")
CHARS_DIR = os.path.join(VOICE_DIR, "chars")
LINES_DIR = os.path.join(VOICE_DIR, "lines")
MANIFEST_PATH = os.path.join(VOICE_DIR, "manifest.json")
STATE_PATH = os.path.join(CACHE_DIR, "state.json")
GODOT_EXE = os.environ.get("GODOT_EXE", r"E:\godot\4.7.2-stable\Godot_v4.7.2-stable_win64_console.exe")

BITRATE = {"chars": 48000, "lines": 40000}  # ABR 目标码率（规格约 40–48 kbps）
VBR_Q = {"chars": None, "lines": 0.0}       # 句子走 libvorbis q0 VBR：实测比 ABR 更小且更稳
LOUDNESS_V = 5   # 响度规则版本：v5 = 有效发声段 RMS −18 + 归一/限峰交替迭代（释放 30ms），解码峰值上限 −5
LOUDNESS_CFG = {"limiter": True, "lookahead_ms": 3.0, "release_ms": 30.0,
                "limit_max_db": 8.0, "pcm_headroom_db": 1.5, "decode_verify": 2, "rms": "gated"}

# 一声字"词首截取"救援词表（能量谷切首音节；判据与交付一致）
RESCUE_HEAD_WORDS = {
    "hei1": [{"word": "黑色"}, {"word": "黑板"}, {"word": "黑夜"}],
    "wa1": [{"word": "蛙跳"}, {"word": "蛙声"}, {"word": "蛙泳"}],
}
# 三声字"词尾截取"语境表：末字 = 目标字（短语末尾的三声读完整"降—低—升"）。
# 引擎分词把目标字单独切成 token 时才能精确切点；逐个语境探测，取第一个可切的。
RESCUE3_CONTEXTS = {
    "liang3": ["斤两", "几两"], "jiu3": ["长久", "好久", "许久"], "ye3": ["我也", "他也"],
    "wu3": ["十五", "初五"], "yi3": ["可以", "难以", "所以"], "san3": ["雨伞", "阳伞", "跳伞"],
    "ni3": ["给你", "问你"], "bei3": ["东北", "华北"], "chang3": ["工厂", "出厂"],
    "you3": ["朋友", "好友", "战友"], "fan3": ["相反", "反正"], "kou3": ["路口", "门口", "出口"],
    "tu3": ["铲土", "泥土", "挖土"],
    "nai3": ["牛奶", "喝奶"], "hao3": ["问好", "安好", "刚好"], "jie3": ["我姐", "大姐", "表姐"],
    "xiao3": ["大小", "缩小", "减小"], "chi3": ["一尺", "公尺", "市尺"], "wei3": ["结尾", "末尾"],
    "zuo3": ["向左", "靠左", "往左"], "ying3": ["倒影", "背影", "电影"], "wo3": ["忘我", "有我", "是我"],
    "shou3": ["拍手", "高手", "摆手"], "da3": ["殴打"], "ba3": ["一把", "那把"],
    "zao3": ["赶早", "一早", "起早"], "ben3": ["课本", "脚本", "样本"], "guo3": ["苹果", "结果", "水果"],
    "bi3": ["对比", "相比", "无比", "我比", "不比"], "shui3": ["喝水", "倒水", "山水"], "hai3": ["大海", "沿海"],
    "huo3": ["开火", "点火", "炉火"], "dian3": ["观点", "起点", "雨点"], "gou3": ["小狗", "猎狗"],
    "duan3": ["太短", "很短", "不短"], "zhi3": ["白纸", "废纸", "剪纸"], "mei3": ["赞美", "优美", "完美", "很美", "真美"],
    "lao3": ["敬老"], "er3": ["木耳", "银耳", "左耳"], "cao3": ["稻草", "青草", "野草"],
    "gu3": ["山谷", "幽谷"], "zou3": ["行走", "奔走", "逃走"], "qi3": ["跃起", "竖起", "奋起", "站起"],
    "yuan3": ["永远", "偏远"], "cai3": ["开采"],
    # "里"在 这里/那里/哪里 里读轻声，不能当三声语境；用保持上声的双字词
    "li3": ["公里", "千里", "万里"], "ke3": ["认可", "许可", "岂可", "方可"],
    "nü3": ["少女", "长女", "儿女", "之女", "嫁女"],
    "shan3": ["躲闪"], "yu3": ["下雨", "大雨", "细雨"], "xue3": ["下雪", "大雪", "残雪"],
    "ma3": ["骑马", "白马", "战马"], "niao3": ["小鸟", "飞鸟", "候鸟"],
}
# 词尾救援的发音人/语速顺序：只用女声（Xiaoxiao 四档 → Xiaoyi 四档）。男声 Yunxi 只作为
# 单字读音的最后备选，不参与切片。
FEMALE_VOICES = ("Xiaoxiao", "Xiaoyi")
_RESCUE_ORDER = [(voice_tone.DEFAULT_VOICE, "-15%"), (voice_tone.DEFAULT_VOICE, "-25%"),
                 (voice_tone.DEFAULT_VOICE, "-35%"), (voice_tone.DEFAULT_VOICE, "-5%"),
                 ("Xiaoyi", "-15%"), ("Xiaoyi", "-25%"), ("Xiaoyi", "-35%"), ("Xiaoyi", "-5%")]


def _rate_key() -> str:
    """编码/码率/响度规则的序列化（作 state.json 的增量键，不一致全量重做）。"""
    return json.dumps([BITRATE, VBR_Q, LOUDNESS_V, LOUDNESS_CFG], sort_keys=True)


# ---------------------------------------------------------------- 路径互换
def disk_to_res(disk: str) -> str:
    """磁盘绝对路径 → res:// 路径（单斜杠，例如 res://assets/audio/voice/...）。"""
    return "res://" + os.path.relpath(disk, ROOT).replace(os.sep, "/")


def res_to_disk(res_path: str) -> str:
    """res:// 路径 → 磁盘绝对路径（容忍多余斜杠）。"""
    rel = res_path.replace("res://", "").replace("\\", "/").lstrip("/")
    return os.path.join(ROOT, rel.replace("/", os.sep))


# ---------------------------------------------------------------- 输入
def load_texts() -> dict:
    """读取导出的合成文本；缺失或失败时调用 Godot 导出器重新生成。"""
    if not os.path.isfile(TEXTS_PATH):
        _run_export()
    with open(TEXTS_PATH, encoding="utf-8") as f:
        data = json.load(f)
    chars = data.get("chars", [])
    lines = data.get("lines", [])
    if not chars or not lines:
        print("  [!] 导出文本为空，重新生成 …")
        _run_export()
        with open(TEXTS_PATH, encoding="utf-8") as f:
            data = json.load(f)
    return data


def _run_export() -> None:
    if not os.path.isfile(GODOT_EXE):
        raise SystemExit(f"缺少合成文本 {TEXTS_PATH}，且找不到 Godot（{GODOT_EXE}）。"
                         f"请先运行 export_speech_texts.gd 导出。")
    cmd = [GODOT_EXE, "--headless", "--path", ROOT,
           "--script", "res://tools/export_speech_texts.gd", "--",
           "--save=test", "--out=res://build/gen/speech_texts.json"]
    print("  导出合成文本（Godot）…")
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=300,
                          encoding="utf-8", errors="replace")
    tail = (proc.stdout or "").strip().splitlines()
    print("    " + (tail[-1] if tail else "(无输出)"))
    if proc.returncode != 0 or not os.path.isfile(TEXTS_PATH):
        raise SystemExit("导出合成文本失败，退出码 %d" % proc.returncode)


def _migrate_cache(aliases: list) -> None:
    """一次性迁移：旧缓存键 md5(档位|文本) → 新键 md5(发音人|档位|文本)。

    aliases: [(新键, 旧键)]。旧文件存在而新文件缺失时复制过去，
    避免换键导致 937 条全部重合成。
    """
    moved = 0
    for new_key, legacy in aliases:
        new_p = os.path.join(CACHE_DIR, new_key + ".mp3")
        old_p = os.path.join(CACHE_DIR, legacy + ".mp3")
        if not os.path.isfile(new_p) and os.path.isfile(old_p):
            shutil.copyfile(old_p, new_p)
            moved += 1
    if moved:
        print(f"  缓存键迁移：{moved} 条（旧键 → md5(发音人|档位|文本)）")


def _char_tone(key: str) -> int:
    """audio_key 末位的声调数字。"""
    return int(key[-1]) if key[-1:].isdigit() else 0


# ---------------------------------------------------------------- 字音择优
def select_char_voices(chars_rows: list) -> dict:
    """对 208 个字音按"发音人 × 语速"做调形评分与择优（契约 §6.5）。

    优先保持默认发音人 Xiaoxiao：扫完它的全部语速（-15%/-25%/-35%/-5%），
    有合格（ok/strong）候选就取评分余量最大的（并列按语速顺序优先 -15%）；
    全语速不合格才换备选发音人（三声 Yunxi → Xiaoyi，其余 Xiaoyi → Yunxi），
    同样先扫完一个发音人的全部语速。三声合格候选里优先排序分更大者
    （min(rise,5) + 0.5·min(fall,4) − pre_peak − max(0, end_hi−tail)）。
    全部不合格的字保留 Xiaoxiao −15% 单字读音，计入 tone_unresolved。
    返回 {audio_key: {"voice","rate","ckey","verdict","margin","shape","judge"}}。
    """
    infos = {}
    for row in chars_rows:
        key = str(row.get("key", ""))
        infos[key] = {"key": key, "text": str(row.get("text", "")),
                      "tone": _char_tone(key), "voice": None, "rate": None,
                      "ckey": None, "verdict": "unknown", "margin": None,
                      "shape": "其他", "judge": None,
                      "baseline": None}  # Xiaoxiao -15% 尝试（兜底用）

    def _voice_for(info: dict, phase: int) -> str:
        return voice_tone.DEFAULT_VOICE if phase == 0 \
            else voice_tone.candidates_for(info["tone"])[phase - 1]

    todo = list(infos.values())
    for phase in range(3):
        todo = [i for i in todo if i["verdict"] not in ("ok", "strong")]
        if not todo:
            break
        tasks = []
        seen = set()
        for info in todo:
            vid = voice_tone.VOICE_IDS[_voice_for(info, phase)]
            for rate in voice_tone.RATES:
                sig = (info["text"], vid, rate)
                if sig in seen:
                    continue
                seen.add(sig)
                tasks.append((voice_tts.cache_key("c", info["text"], vid, rate),
                              info["text"], rate, vid))
        label = "、".join(sorted({_voice_for(i, phase) for i in todo}))
        print(f"  择优阶段 {phase + 1}/3：发音人 {label}，候选 {len(tasks)} 条（待定 {len(todo)} 字）…")
        voice_tts.synth(tasks, CACHE_DIR, raise_on_fail=(phase == 0))
        for info in todo:
            vn = _voice_for(info, phase)
            best = None
            for rate in voice_tone.RATES:
                vid = voice_tone.VOICE_IDS[vn]
                ckey = voice_tts.cache_key("c", info["text"], vid, rate)
                mp3 = os.path.join(CACHE_DIR, ckey + ".mp3")
                if not os.path.isfile(mp3):
                    continue  # 该候选合成失败 → 跳过
                sig = voice_post.process(mp3)  # 与交付一致的处理后信号
                res = voice_tone.judge_wave(sig, voice_post.TARGET_SR, info["tone"])
                cand = {"voice": vn, "rate": rate, "ckey": ckey, "verdict": res["verdict"],
                        "margin": res["margin"], "shape": res["shape"], "judge": res}
                if rate == "-15%" and vn == voice_tone.DEFAULT_VOICE:
                    info["baseline"] = dict(cand)  # 兜底：保持默认发音人的单独读音
                if res["verdict"] in ("ok", "strong") and (best is None or res["margin"] > best["margin"]):
                    best = cand  # 合格候选里取余量最大（并列时靠前的语速胜出）
            if best is not None:
                info.update(best)  # ok/strong → 已解决，不再尝试后续发音人
    # 收尾：仍未解决的退回 Xiaoxiao -15% 基线（保持默认发音人，如实计入未解决）
    for info in infos.values():
        if info["verdict"] not in ("ok", "strong") and info["baseline"]:
            info.update({k: info["baseline"][k]
                         for k in ("voice", "rate", "ckey", "verdict", "margin",
                                   "shape", "judge")})
    return infos


# ---------------------------------------------------------------- 后处理
def post_process(items: list, enc: voice_encode.Encoder, state_aliases: list) -> dict:
    """缓存 MP3（或救援切片波形）→ 成品音频；返回 {缓存键: {"out": res://路径}}。

    items: [(缓存键, 成品名, 阶段, 波形或 None)]；波形非 None 时为词首切片，
    直接响度归一（切片已自带首尾保留），否则按原流程读缓存 MP3 并裁静音。
    增量：state.json 记录编码器/码率配置与每条成品；未变且成品仍在时直接跳过。
    state_aliases: [(新键, 旧键)]，用于把旧 state 条目迁移到新键下（保持复用）。
    """
    state = {"encoder": "", "bitrates": "", "items": {}}
    if os.path.isfile(STATE_PATH):
        try:
            with open(STATE_PATH, encoding="utf-8") as f:
                old = json.load(f)
            if old.get("encoder") == enc.name and str(old.get("bitrates")) == _rate_key():
                state = old
                # 兼容历史 state：路径规范成 res:// 单斜杠；键迁移到 md5(发音人|档位|文本)
                for item in state.get("items", {}).values():
                    if item.get("out"):
                        item["out"] = disk_to_res(res_to_disk(str(item["out"])))
                for new_key, legacy in state_aliases:
                    items_map = state.setdefault("items", {})
                    if new_key not in items_map and legacy in items_map:
                        items_map[new_key] = items_map[legacy]
        except Exception:
            state = {"encoder": "", "bitrates": "", "items": {}}
    reencoded = 0
    results = {}
    files_map = state.setdefault("files", {})  # 成品文件名 → 所属缓存键（防同名文件被不同内容复用）
    started = time.time()
    for ckey, name, stage, wave in items:
        item = state.get("items", {}).get(ckey, {})
        res_path = item.get("out", "")
        # 命中条件：文件属于该缓存键，且记录的"解码后峰值"满足契约（≤ −5 dBFS）
        hit = False
        if res_path:
            disk = res_to_disk(res_path)
            base = os.path.basename(disk)
            if (os.path.isfile(disk) and os.path.getsize(disk) > 100
                    and files_map.get(base) == ckey
                    and float(item.get("decoded_peak_dbfs", 0.0)) <= voice_post.PEAK_DB + 0.05):
                # 只有"文件确实属于该缓存键"才复用：择优在不同候选间切换时，
                # 同名文件（chars/<key>.ogg）可能已被另一个候选的内容写过。
                results[ckey] = {"out": res_path}
                hit = True
        if not hit:
            if wave is not None:
                x, st_x = voice_post.master(wave, voice_post.TARGET_SR)  # 词内切片已裁好首尾，只需响度归一
            else:
                mp3 = os.path.join(CACHE_DIR, ckey + ".mp3")
                if not os.path.isfile(mp3):
                    raise SystemExit(f"缓存缺失 {ckey}（{stage} {name}）——请重跑以重新合成")
                x, st_x = voice_post.process_detailed(mp3)
            disk = os.path.join(CHARS_DIR if stage == "chars" else LINES_DIR, name + enc.ext)
            res_path = disk_to_res(disk)
            voice_encode.encode(enc, x, voice_post.TARGET_SR, disk, BITRATE[stage], VBR_Q[stage])
            # 解码复核：限峰后 MDCT 回冲可能顶破 −5，按解码峰值等比回退增益重编码
            # （以 −5.5 dBFS 为校准目标，最多 3 轮；达标线 −5.0 与 state 门限一致）
            peak_target = float(10 ** ((voice_post.PEAK_DB - 0.5) / 20))
            ok_line = float(10 ** (voice_post.PEAK_DB / 20))
            for _ in range(3):
                pk = voice_post.decoded_peak(disk)
                if pk <= ok_line:
                    break
                x = x * (peak_target / pk)
                voice_encode.encode(enc, x, voice_post.TARGET_SR, disk, BITRATE[stage], VBR_Q[stage])
            item = {"out": res_path,
                    "decoded_peak_dbfs": voice_post.decoded_peak_dbfs(disk),
                    "limit_db": st_x["limit_db"], "pcm_clamp_ratio": st_x["pcm_clamp_ratio"],
                    "rms_db": st_x.get("rms_db"), "below_target": bool(st_x.get("below_target", False))}
            state.setdefault("items", {})[ckey] = item
            files_map[os.path.basename(disk)] = ckey
            results[ckey] = {"out": res_path}
            reencoded += 1
            if reencoded % 120 == 0:
                print(f"    编码进度 {reencoded}（{time.time() - started:.0f}s）")
    state["encoder"] = enc.name
    state["bitrates"] = _rate_key()
    with open(STATE_PATH, "w", encoding="utf-8") as f:
        json.dump(state, f, ensure_ascii=False)
    # 响度统计按**全部成品**算（增量运行时本轮可能一条都没重编码，只看新编码会失真）
    all_items = [state["items"].get(k, {}) for k in results]
    all_limits = [float(it["limit_db"]) for it in all_items if it.get("limit_db") is not None]
    all_clamp = [float(it.get("pcm_clamp_ratio", 0.0)) for it in all_items]
    loud_stats = {"limit_db_median": round(statistics.median(all_limits), 2) if all_limits else 0.0,
                  "pcm_clamp_ratio": round(sum(all_clamp) / max(1, len(all_clamp)), 8),
                  "limit_at_cap_clips": sum(1 for d in all_limits if d >= 7.9),
                  "below_target_clips": sum(1 for it in all_items if it.get("below_target"))}
    print(f"  编码完成：新编码 {reencoded} 条，复用 {len(items) - reencoded} 条（{time.time() - started:.0f}s）")
    return results, loud_stats


# ---------------------------------------------------------------- 陈旧产物清理
def cleanup_stale(valid: set, folder: str) -> int:
    """删除 folder 下不在 valid 名单里的成品文件（忽略 Godot 的 .import 边车），返回删除数。"""
    removed = 0
    if not os.path.isdir(folder):
        return 0
    for entry in os.listdir(folder):
        if entry.endswith(".import"):
            continue  # Godot 导入边车由引擎自管，不是流水线产物
        path = os.path.join(folder, entry)
        if os.path.isfile(path) and entry not in valid:
            os.remove(path)
            removed += 1
    return removed


# ---------------------------------------------------------------- 主流程
def run() -> None:
    for d in (CACHE_DIR, CHARS_DIR, LINES_DIR, REVIEW_DIR):
        os.makedirs(d, exist_ok=True)
    started = time.time()
    print("== 拼音坦克大战 · 语音流水线 ==")

    texts = load_texts()
    chars_rows = texts.get("chars", [])
    lines_rows = texts.get("lines", [])
    print(f"  输入：单字 {len(chars_rows)} 条，句子 {len(lines_rows)} 条"
          f"（key 共 {sum(len(r.get('keys', [])) for r in lines_rows)} 个）")

    xiaoxiao_vid = voice_tone.VOICE_IDS[voice_tone.DEFAULT_VOICE]

    # ---- 合成任务：句子（Xiaoxiao -5%）+ 字音（Xiaoxiao -15%，基线）----
    tasks = []
    aliases = []  # (新键, 旧键)，用于缓存与 state 迁移
    for row in lines_rows:
        text = str(row.get("text", ""))
        k = voice_tts.cache_key("l", text, xiaoxiao_vid)
        tasks.append((k, text, voice_tts.LINE_RATE, xiaoxiao_vid))
        aliases.append((k, voice_tts.legacy_key("l", text)))
    for row in chars_rows:
        text = str(row.get("text", ""))
        k = voice_tts.cache_key("c", text, xiaoxiao_vid)
        tasks.append((k, text, voice_tts.CHAR_RATE, xiaoxiao_vid))
        aliases.append((k, voice_tts.legacy_key("c", text)))
    _migrate_cache(aliases)
    voice_tts.synth(tasks, CACHE_DIR)
    print(f"  合成完毕（缓存命中即跳过），用时 {time.time() - started:.0f}s")

    # ---- 字音声调质检与择优 ----
    selected = select_char_voices(chars_rows)
    alt_keys = [k for k, s in selected.items() if s["voice"] != voice_tone.DEFAULT_VOICE]
    print(f"  择优：{len(alt_keys)} 个字音改用备选发音人"
          f"（{', '.join(sorted({selected[k]['voice'] for k in alt_keys})) or '无'}）；"
          f"仍不合格 {sum(1 for s in selected.values() if s['verdict'] not in ('ok', 'strong'))} 个")

    # ---- 一声词首救援（能量谷切首音节，判据与交付一致）----
    head_targets = {k: v for k, v in selected.items()
                    if k in RESCUE_HEAD_WORDS and v["verdict"] not in ("ok", "strong")}
    if head_targets:
        tasks = [(voice_tts.cache_key("c", e["word"], xiaoxiao_vid), e["word"],
                  voice_tts.CHAR_RATE, xiaoxiao_vid)
                 for k in head_targets for e in RESCUE_HEAD_WORDS[k]]
        print(f"  词首救援：{len(head_targets)} 个字音（{'、'.join(sorted(head_targets))}），"
              f"合成 {len(tasks)} 个整词 …")
        voice_tts.synth(tasks, CACHE_DIR, raise_on_fail=False)
        for key, info in head_targets.items():
            for e in RESCUE_HEAD_WORDS[key]:
                mp3 = os.path.join(CACHE_DIR, voice_tts.cache_key("c", e["word"], xiaoxiao_vid) + ".mp3")
                rinfo = voice_rescue.try_rescue_head(e["word"], mp3, _char_tone(key))
                if rinfo is None:
                    continue
                rckey = voice_tts.cache_key("c", rinfo["word"], xiaoxiao_vid) + "|" + rinfo["pos"]
                info.update({"voice": voice_tone.DEFAULT_VOICE, "rate": voice_tts.CHAR_RATE,
                             "source": "word_" + rinfo["pos"],
                             "rescue_word": rinfo["word"], "cut_duration_s": rinfo["duration_s"],
                             "ckey": rckey, "verdict": rinfo["verdict"],
                             "margin": rinfo["margin"], "shape": rinfo["shape"],
                             "judge": rinfo["judge"], "wave": rinfo["wave"]})
                print(f"    {key} ← 「{rinfo['word']}」词首 {rinfo['duration_s']:.2f}s，判定 {rinfo['verdict']}")
                break
            else:
                print(f"    {key}：词首救援不合格，保持当前选择（{info['voice']} {info['rate']}）")

    # ---- 三声词尾救援（boundary 切点优先，能量谷兜底；验收见 voice_rescue）----
    # 只用女声做切片（Xiaoxiao → Xiaoyi）：切片本身带一点衔接风险，不值得再为它引入男声。
    # 两批目标：① 择优后仍不合格的三声字；② 单字读音落到了男声 Yunxi 的三声字——
    # 女声切片能过验收就改用切片，避免一句话里男女声混杂。
    tail_targets = sorted(k for k, v in selected.items()
                          if v["tone"] == 3 and v["verdict"] not in ("ok", "strong")
                          and k in RESCUE3_CONTEXTS)
    female_pref = sorted(k for k, v in selected.items()
                         if v["tone"] == 3 and v.get("voice") not in FEMALE_VOICES
                         and k in RESCUE3_CONTEXTS and k not in tail_targets)
    rescued3 = {}
    base_voiced = {}

    def _baseline(key: str) -> float:
        """验收 (b) 的基线：同字 Xiaoxiao −15% 单字候选的发声时长。"""
        if key not in base_voiced:
            base_voiced[key] = 0.0
            mp3 = os.path.join(CACHE_DIR, voice_tts.cache_key("c", selected[key]["text"], xiaoxiao_vid) + ".mp3")
            if os.path.isfile(mp3):
                cont = voice_tone.contour(voice_post.process(mp3), voice_post.TARGET_SR)
                base_voiced[key] = cont["voiced_s"] if cont else 0.0
        return base_voiced[key]

    def _tail_rescue(keys: list) -> None:
        """对 keys 逐个按（女声 × 语速 × 语境）尝试词尾切片：引擎边界切点优先，能量谷兜底。"""
        for vn, rate in _RESCUE_ORDER:
            pending = [k for k in keys if k not in rescued3]
            if not pending:
                return
            vid = voice_tone.VOICE_IDS[vn]
            tasks = [(voice_tts.cache_key("c", w, vid, rate), w, rate, vid)
                     for k in pending for w in RESCUE3_CONTEXTS[k]]
            voice_tts.synth_boundaries(tasks, CACHE_DIR)
            for k in pending:
                char_text = selected[k]["text"]
                base_vd = _baseline(k)
                for w in RESCUE3_CONTEXTS[k]:
                    ckey = voice_tts.cache_key("c", w, vid, rate)
                    mp3 = os.path.join(CACHE_DIR, ckey + ".mp3")
                    bounds = os.path.join(CACHE_DIR, ckey + ".bounds.json")
                    rinfo = voice_rescue.try_rescue_tail_boundary(w, mp3, bounds, char_text, 3, base_vd)
                    if rinfo is None:
                        rinfo = voice_rescue.try_rescue_tail_energy(w, mp3, char_text, 3, base_vd)
                    if rinfo is not None:
                        rescued3[k] = (rinfo, vn, rate)
                        break

    if tail_targets:
        _tail_rescue(tail_targets)
    if female_pref:
        _tail_rescue(female_pref)
    for k, (rinfo, vn, rate) in sorted(rescued3.items()):
        rckey = voice_tts.cache_key("c", rinfo["word"], vn, rate) + "|tail"
        info = selected[k]
        info.update({"voice": vn, "rate": rate, "source": "word_tail",
                     "rescue_word": rinfo["word"], "cut_duration_s": rinfo["duration_s"],
                     "ckey": rckey, "verdict": rinfo["verdict"], "margin": rinfo["margin"],
                     "shape": rinfo["shape"], "judge": rinfo["judge"], "wave": rinfo["wave"]})
        print(f"    {k} ← 「{rinfo['word']}」词尾（{vn} {rate}）{rinfo['duration_s']:.2f}s，判定 {rinfo['verdict']}")
    still3 = [k for k in tail_targets if k not in rescued3]
    if still3:
        print(f"    词尾救援未通过：{' '.join(still3)}（保留 Xiaoxiao 单字读音，计入未解决）")
    still_male = [k for k in female_pref if k not in rescued3]
    if still_male:
        print(f"    女声切片救不回、仍用 Yunxi 单字读音：{' '.join(still_male)}")

    enc = voice_encode.pick_encoder()

    # ---- 后处理：字音用所选音频（普通缓存 MP3 或词首切片波形），句子不变 ----
    items = []
    state_aliases = []
    for row in chars_rows:
        key = str(row.get("key", ""))
        info = selected[key]
        items.append((info["ckey"], key, "chars", info.get("wave")))
        # 只有保持默认发音人 + 默认语速且非救援切片的字音，其内容才与旧 legacy 音频相同；
        # 其余（换发音人/换语速/词首切片）必须重新编码。
        if info["voice"] == voice_tone.DEFAULT_VOICE and info["rate"] == "-15%" and "wave" not in info:
            state_aliases.append((info["ckey"], voice_tts.legacy_key("c", str(row.get("text", "")))))
    for row in lines_rows:
        text = str(row.get("text", ""))
        items.append((voice_tts.cache_key("l", text, xiaoxiao_vid), str(row.get("id", "")), "lines", None))
        state_aliases.append((items[-1][0], voice_tts.legacy_key("l", text)))
    results, loud_stats = post_process(items, enc, state_aliases)

    # ---- manifest（lines 覆盖全部 key）----
    manifest = {"chars": {}, "lines": {}}
    for row in chars_rows:
        key = str(row.get("key", ""))
        manifest["chars"][key] = results[selected[key]["ckey"]]["out"]
    for row in lines_rows:
        text = str(row.get("text", ""))
        out = results[voice_tts.cache_key("l", text, xiaoxiao_vid)]["out"]
        for k in row.get("keys", []):
            manifest["lines"][str(k)] = out
    manifest["chars"] = dict(sorted(manifest["chars"].items()))
    manifest["lines"] = dict(sorted(manifest["lines"].items()))
    with open(MANIFEST_PATH, "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, separators=(",", ":"))
    print(f"  manifest：chars {len(manifest['chars'])}，lines keys {len(manifest['lines'])}")

    # ---- 清理陈旧产物 ----
    valid_chars = {results[selected[str(r.get('key', ''))]["ckey"]]["out"].rsplit("/", 1)[-1]
                   for r in chars_rows}
    valid_lines = {results[voice_tts.cache_key("l", str(r.get("text", '')), xiaoxiao_vid)]["out"].rsplit("/", 1)[-1]
                   for r in lines_rows}
    stale = cleanup_stale(valid_chars, CHARS_DIR) + cleanup_stale(valid_lines, LINES_DIR)
    if stale:
        print(f"  清理陈旧成品 {stale} 个")

    # ---- 质检报告（含声调择优结果）----
    chars_meta = []
    for row in chars_rows:
        key = str(row.get("key", ""))
        info = selected[key]
        j = info.get("judge") or {}
        feat = j.get("feat") or {}
        meta = {"key": key, "file": results[info["ckey"]]["out"],
                "char": str(row.get("text", "")), "audio_key": key,
                "tone": _char_tone(key), "voice": info["voice"],
                "rate": info["rate"], "tone_verdict": info["verdict"],
                "strength": info["margin"], "shape": info.get("shape", "其他"),
                "source": info.get("source", "single"),
                "fall": feat.get("fall"), "rise": feat.get("rise"),
                "pos_lo": feat.get("pos_lo"), "mean_f0": j.get("med_f0")}
        if info.get("rescue_word"):
            meta["rescue_word"] = info["rescue_word"]
            meta["cut_duration_s"] = info["cut_duration_s"]
        chars_meta.append(meta)
    lines_meta = [{"file": results[voice_tts.cache_key("l", str(r.get("text", "")), xiaoxiao_vid)]["out"],
                   "keys": [str(k) for k in r.get("keys", [])]} for r in lines_rows]
    report = voice_report.build_report(
        chars_meta, lines_meta, enc.name,
        {"abr_bitrate": BITRATE, "vbr_quality": VBR_Q,
         "loudness_v": LOUDNESS_V, "loudness_cfg": LOUDNESS_CFG}, manifest,
        loud_stats=loud_stats)
    report_path = os.path.join(REVIEW_DIR, "voice_report.json")
    with open(report_path, "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False)

    # ---- 汇总 ----
    total_mb = report["total_bytes"] / 1024 / 1024
    print(f"  产物：{report['counts']['chars']} 字音 + {report['counts']['lines']} 句音，"
          f"合计 {human(report['total_bytes'])}（目标 ≤ 12MB）")
    print(f"  时长：字均 {report['avg_char_duration_s']}s，句均 {report['avg_line_duration_s']}s，"
          f"总计 {report['total_duration_s']}s")
    stats = report.get("tone_stats", {})
    tone_names = {"1": "一声", "2": "二声", "3": "三声", "4": "四声"}
    print("  声调合格率：" + "，".join(
        f"{tone_names[t]} {s.get('ok', 0) + s.get('strong', 0)}/{s.get('total', 0)}"
        + (f"（strong {s.get('strong', 0)}）" if s.get("strong") else "")
        for t, s in sorted(stats.items(), key=lambda kv: int(kv[0]))))
    t3 = {k: s for k, s in selected.items() if s["tone"] == 3}
    strong3 = sorted(k for k, s in t3.items() if s["verdict"] == "strong")
    ok3 = sorted(k for k, s in t3.items() if s["verdict"] == "ok")
    tail3 = sorted(k for k, s in t3.items() if str(s.get("source", "")).startswith("word_tail"))
    unres3 = sorted(k for k, s in t3.items() if s["verdict"] not in ("ok", "strong"))
    print(f"  三声：strong {len(strong3)}、ok（浅降后升）{len(ok3)}、词尾截取 {len(tail3)}、"
          f"仍未解决 {len(unres3)}")
    print(f"    strong：{' '.join(strong3) or '（无）'}")
    print(f"    ok：{' '.join(ok3) or '（无）'}")
    print(f"    词尾截取：{' '.join(tail3) or '（无）'}")
    print(f"    未解决：{' '.join(unres3) or '（无）'}")
    print(f"  备选发音人字音 {len(report.get('alt_voice_chars', []))} 个，"
          f"未解决 {len(report.get('tone_unresolved', []))} 个")
    loud = report.get("loudness", {})
    if loud:
        print("  响度（loudness_v=%s）：有效发声段 RMS %s ～ %s dBFS（中位 %s，%.1f%% 落在 −19.5…−17.5）；"
              "解码峰值 %s ～ %s dBFS（上限 −5）；限峰量中位 %s dB，PCM 钳命中 %s%%，未到目标的片段 %s 个"
              % (loud.get("version"), loud["gated_rms_dbfs"]["min"], loud["gated_rms_dbfs"]["max"],
                 loud["gated_rms_dbfs"]["median"], float(loud.get("gated_in_range_ratio") or 0.0) * 100.0,
                 loud["peak_dbfs"]["min"], loud["peak_dbfs"]["max"],
                 loud.get("limit_db_median"), round(100.0 * float(loud.get("pcm_clamp_ratio") or 0.0), 4),
                 loud.get("below_target_clips")))
    anom = report["anomalies"]
    print(f"  异常：空 {len(anom['empty'])}，字时长 {len(anom['char_duration'])}，"
          f"句时长 {len(anom['line_duration'])}")
    print("  报告 -> build/asset_review/voice_report.json")
    if total_mb > 12.0:
        print(f"  [!] 语音目录超出 12MB 目标（{total_mb:.2f}MB），可考虑下调 lines 码率")
    print(f"语音阶段完成，用时 {time.time() - started:.0f}s")


if __name__ == "__main__":
    run()
