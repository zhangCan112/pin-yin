# -*- coding: utf-8 -*-
"""拼音坦克大战 · 语音合成阶段（edge-tts，TECH_SPEC_B §6.5）。

以"文本 md5 + 语速档"为缓存键，把原始合成 MP3 缓存在 build/voice_cache/，
重跑时跳过已有项（增量）。asyncio 并发 5 路；单条失败按指数退避重试，
最多 5 次；全部成功才算完成。
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
import random
import time

import edge_tts

VOICE = "zh-CN-XiaoxiaoNeural"
CHAR_RATE = "-15%"   # 单字放慢，孩子听得清
LINE_RATE = "-5%"    # 句子略放慢
CONCURRENCY = 5      # 并发路数（与规格一致）
MAX_ATTEMPTS = 5     # 单条最多重试次数（edge_tts 自带 60s 收流超时）


def cache_key(kind: str, text: str, voice: str = VOICE, rate: str = "") -> str:
    """缓存键 = md5(发音人|档位|文本)；rate 缺省由 kind 决定（c=-15%，l=-5%）。"""
    if not rate:
        rate = CHAR_RATE if kind == "c" else LINE_RATE
    return hashlib.md5(f"{voice}|{rate}|{text}".encode("utf-8")).hexdigest()


def legacy_key(kind: str, text: str) -> str:
    """旧版缓存键 md5(档位|文本)（无发音人段）；仅用于一次性迁移，避免重合成。"""
    return hashlib.md5((kind + "|" + text).encode("utf-8")).hexdigest()


async def _synth_one(sem: asyncio.Semaphore, text: str, voice: str, rate: str,
                     mp3_path: str, bounds_path: str | None = None) -> bool:
    """合成一条（bounds_path 非 None 时走流式并捕获 WordBoundary 事件）；
    失败退避重试，最多 MAX_ATTEMPTS 次。"""
    async with sem:
        delay = 1.0
        for attempt in range(1, MAX_ATTEMPTS + 1):
            try:
                buf = bytearray()
                events = []
                com = edge_tts.Communicate(
                    text, voice, rate=rate,
                    boundary="WordBoundary" if bounds_path else "SentenceBoundary")
                async for chunk in com.stream():
                    if chunk["type"] == "audio":
                        buf += chunk["data"]
                    elif bounds_path is not None and chunk["type"] == "WordBoundary":
                        events.append({"text": str(chunk.get("text", "")),
                                       "offset_s": chunk["offset"] / 1e7,
                                       "duration_s": chunk["duration"] / 1e7})
                if len(buf) < 200:
                    raise RuntimeError("合成结果为空或过小")
                with open(mp3_path, "wb") as f:
                    f.write(bytes(buf))
                if bounds_path is not None:
                    with open(bounds_path, "w", encoding="utf-8") as f:
                        json.dump(events, f, ensure_ascii=False)
                return True
            except Exception:
                # 清掉半成品再退避
                for p in (mp3_path, bounds_path):
                    try:
                        if p and os.path.isfile(p):
                            os.remove(p)
                    except OSError:
                        pass
                if attempt >= MAX_ATTEMPTS:
                    return False
                await asyncio.sleep(delay + random.uniform(0, 0.5))
                delay *= 2
        return False


async def _synth_bounds_all(tasks: list, cache_dir: str) -> list:
    """tasks: [(key, text, rate, voice)] → 写 <key>.mp3 + <key>.bounds.json（事件流）；
    mp3 与 bounds.json 都存在才跳过。返回失败列表 [(key, text)]。"""
    sem = asyncio.Semaphore(CONCURRENCY)
    failures: list = []
    pending = []
    loop = asyncio.get_event_loop()
    for key, text, rate, voice in tasks:
        mp3 = os.path.join(cache_dir, key + ".mp3")
        bounds = os.path.join(cache_dir, key + ".bounds.json")
        if os.path.isfile(mp3) and os.path.isfile(bounds):
            continue  # 增量
        pending.append((key, text, loop.create_task(_synth_one(sem, text, voice, rate, mp3, bounds))))
    if pending:
        print(f"    带边界合成 {len(pending)} 条 …")
        for key, text, task in pending:
            if not await task:
                failures.append((key, text))
    return failures


def synth_boundaries(tasks: list, cache_dir: str, rounds: int = 2,
                     raise_on_fail: bool = False) -> list:
    """带 WordBoundary 事件的合成（音频与普通档一致，多存事件 json 供词尾截取）。

    tasks: [(key, text, rate, voice)]。"""
    os.makedirs(cache_dir, exist_ok=True)
    texts = {t[0]: t[1] for t in tasks}
    rates = {t[0]: t[2] for t in tasks}
    voices = {t[0]: t[3] for t in tasks}
    todo = list(tasks)
    failures: list = []
    for _ in range(rounds):
        if not todo:
            return []
        failures = asyncio.run(_synth_bounds_all(todo, cache_dir))
        todo = [(k, texts[k], rates[k], voices[k]) for k, _t in failures]
    if todo:
        if raise_on_fail:
            raise SystemExit(f"带边界合成失败 {len(todo)} 条")
        print(f"  [!] {len(todo)} 条带边界合成失败（已跳过）")
    return failures


async def _synth_all(tasks: list, cache_dir: str) -> list:
    """tasks: [(key, text, rate, voice)]；返回失败列表 [(key, text)]。"""
    sem = asyncio.Semaphore(CONCURRENCY)
    failures: list = []
    done = 0
    total = len(tasks)
    started = time.time()
    pending = []
    loop = asyncio.get_event_loop()

    for key, text, rate, voice in tasks:
        out = os.path.join(cache_dir, key + ".mp3")
        if os.path.isfile(out) and os.path.getsize(out) >= 200:
            done += 1  # 增量：缓存命中直接跳过
            continue
        pending.append((key, text, loop.create_task(_synth_one(sem, text, voice, rate, out))))

    if pending:
        print(f"  需新合成 {len(pending)} 条（缓存命中 {done} 条），并发 {CONCURRENCY} …")
        for key, text, task in pending:
            ok = await task
            done += 1
            if not ok:
                failures.append((key, text))
            if done % 60 == 0 or done == total:
                speed = done / max(1e-6, time.time() - started)
                print(f"    进度 {done}/{total}（{speed:.1f} 条/秒，失败 {len(failures)}）")
    return failures


def synth(tasks: list, cache_dir: str, rounds: int = 3,
          raise_on_fail: bool = True) -> list:
    """合成全部任务；失败项再补跑最多 rounds 轮。

    tasks: [(key, text, rate, voice)]，key 为缓存键（不含扩展名）。
    raise_on_fail=False 时仅返回仍未完成的 [(key, text)]（择优候选用：
    某个候选发音人失败不应中断整个流水线）。
    """
    os.makedirs(cache_dir, exist_ok=True)
    texts = {t[0]: t[1] for t in tasks}
    rates = {t[0]: t[2] for t in tasks}
    voices = {t[0]: t[3] for t in tasks}
    todo = list(tasks)
    failures: list = []
    for round_i in range(1, rounds + 1):
        if not todo:
            return []
        if round_i > 1:
            print(f"  [!] 补跑第 {round_i - 1} 轮：{len(todo)} 条 …")
        failures = asyncio.run(_synth_all(todo, cache_dir))
        todo = [(k, texts[k], rates[k], voices[k]) for k, _t in failures]
    if todo:
        sample = [texts[k] for k, _t in todo[:5]]
        if raise_on_fail:
            raise SystemExit(f"语音合成彻底失败 {len(todo)} 条（已达最大重试轮数），例如：{sample}")
        print(f"  [!] {len(todo)} 条候选合成失败（已跳过），例如：{sample}")
    return failures
