# -*- coding: utf-8 -*-
"""拼音坦克大战 · 资源流水线总入口。

用法：
    python tools/build_all.py                 # 全部阶段
    python tools/build_all.py --only sprites  # 只跑某一阶段
    python tools/build_all.py --only textures icons fonts audio
"""
from __future__ import annotations

import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

STAGES = ["sprites", "textures", "icons", "fonts", "audio", "voice"]


def main() -> int:
    ap = argparse.ArgumentParser(description="重建 assets/ 下的全部流水线产物")
    ap.add_argument("--only", nargs="*", choices=STAGES, default=STAGES,
                    help="只运行指定阶段（默认全部）")
    args = ap.parse_args()

    from _common import ROOT, ensure_dirs
    ensure_dirs()

    started = time.time()
    print(f"== 拼音坦克大战 · 资源流水线（{','.join(args.only)}）==")
    for stage in args.only:
        mod = __import__(f"build_{stage}")
        mod.run()
    print(f"\n全部完成，用时 {time.time() - started:.1f}s")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
