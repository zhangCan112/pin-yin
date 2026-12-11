# 拼音坦克大战 · Pinyin Tank Battle

看字拼拼音，开炮打怪物 —— 给一年级孩子做的 Minecraft 方块像素风拼音练习游戏。

孩子看字（或听音）把拼音拼完整：选声母、（三拼选介母、）选韵母、选声调、把调号点到正确的字母上 —— **拼对了才能开炮打怪物**。拼错会立刻听到**具体原因**（比如"s 是平舌音，这个字要翘起舌头读"），必须自己改对才能继续。答错的字和弱项会在当天、第二天、第三天反复出现，家长在"家长报告"里一眼看到：今天练了什么、最弱在哪、明天练什么。

## 玩法与学习机制

| 设计 | 说明 |
| --- | --- |
| 一局节奏 | 3 关（僵尸王 → TNT 傀儡 → 烈焰人），13 炮，约 5 分钟；每天目标 2 局 |
| 没有倒计时 | 答错一次敌人反击、坦克掉 10 点血；被击坏后一键修好继续，孩子永远有出路 |
| 纠错即教学 | 第一次答错说原因，第二次报答案；声调答错会把字再读一遍 |
| 自适应复习 | 错字当天隔几题重问、次日到期再问；间隔 1→2→4→7 天拉长 |
| 听音题 | 第 3 关起，掌握过的字有一半变成"听音拼"，可点"看字"找回 |
| 家长报告 | 标题页"家长（长按）"进入：今日练习、最弱项、明日复习清单、音量与存档管理 |
| 声音 | 出题读字两遍（间隔 0.7 秒）；背景音乐默认压得很低，说话时自动让路 |

题库 235 个字，全部取自统编版一年级上册识字范围，只收单音字，**不含多音字**（的地得了着要还少只长等）。

## 家里怎么用（家长看这里）

1. **电脑**：双击工程根目录的 **`启动游戏服务.bat`**，保持窗口开着。它会自动导出网页包 → 放行防火墙 → 启动服务，并打印平板要打开的地址。
2. **平板第一次（一次性）**：在平板浏览器打开 `http://192.168.1.3:8787/setup`，按页面提示安装信任证书（iPad：设置 → 通用 → VPN 与设备管理 → 安装描述文件，再到 关于本机 → 证书信任设置 打开完全信任）。
3. **之后孩子玩**：打开 `https://192.168.1.3:8787/`，建议"添加到主屏幕"横屏全屏。

注意：

- 电脑和平板要在同一个 WiFi；换网络后 IP 变了就按启动窗口里打印的新地址访问。
- 进度存在平板浏览器本地（IndexedDB），清除浏览器网站数据会丢。
- 老 iPad 上网页版首次启动要等浏览器编译引擎（约 1 分钟，每次打开都要等）。为老设备做的减负：网页端 1× 渲染、引擎内存上限 512MiB、精灵按显示尺寸瘦身。某台设备若反复被踢回加载页，可在地址后加 `?noaudio=1`（无声 + 系统朗读）、`?nomusic=1`、`?nosave=1` 逐一排查，启动日志会自动回传到服务器 `build/client-log.log`。

## 技术一览

| 项 | 值 |
| --- | --- |
| 引擎 | Godot 4.7.2（GDScript，GL Compatibility 渲染器） |
| 平台 | 网页（平板横屏优先）+ Windows 桌面 |
| 画面 | 1280×720 设计分辨率，全部触控，无键盘 |
| 题库 | `data/characters.json`，235 字，带声母/韵母/声调/词例 |
| 语音 | `assets/audio/voice/`，208 个字音逐个做基频声调质检，不合格重合成 |
| 字体 | 楷体（汉字）+ 粗黑体（拼音）+ 华文琥珀（标题），按用到的字符子集化 |
| Web 引擎 | 自编译精简模板（`build/templates/web_nothreads_release.zip`），wasm 23.4MB（官方模板 39.5MB），按官方"按体积优化"文档裁掉未用的 3D/物理/网络等模块 |

## 开发

```powershell
# 运行 / 测试 / 导出 / 局域网服务
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 run
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 test        # 无头单元测试（124 项）
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 export      # 导出 Web 包到 build/web
python tools\web_smoke.py                                                       # Playwright 浏览器冒烟（真实点击一局）
```

- 测试覆盖：题库校验、错因分类、提示文案、出题、学习模型、战斗流程、炮弹弹道、存档、字体与语音覆盖、设置迁移等；退出码 0 = 全过。
- 改了游戏后：`godot.ps1 export` 重新导出，平板刷新即可拿到新版本。

目录结构：

```
data/                 题库与规则数据（characters / pinyin_tables / config）
scenes/main.tscn      唯一场景：根 Control + 画面切换
scripts/core/         自动加载服务：Audio、Speech、App、SaveStore
scripts/learning/     错因分类、提示文案、出题、学习模型、会话调度
scripts/battle/       战斗控制（纯逻辑）、舞台、答题面板
scripts/screens/      标题、战斗、结算、家长报告
scripts/ui/           主题、组件（选项组、标调卡、气泡、血条…）
assets/               资源流水线产物（sprites / textures / fonts / audio）
tools/                资源流水线、godot.ps1、局域网服务（serve.py / serve.ps1）、Web 冒烟
tests/                无头单元测试与冒烟驱动
docs/                 需求、设计、技术契约、原始美术素材
```

### 加字 / 改题之后必须做

字体只打包"会显示的字符"，语音按字生成，所以改完数据要重建：

```powershell
python tools\build_fonts.py                      # 重新子集化字体（新汉字要有字形）
python tools\build_voice.py                      # 为新字/新提示合成语音（需联网）
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 test
```

任何一项不通过都会失败并指出是哪个字。**不要加多音字**，否则读音与语音都可能出错。

### 题库格式

```json
{"char":"家","initial":"j","medial":"i","final":"a","tone":1,"word":"回家"}
{"char":"诗","type":"whole","whole":"shi","tone":1,"word":"古诗"}
{"char":"耳","type":"zero","final":"er","tone":3,"word":"耳朵"}
```

声母/韵母表与易混分组在 `data/pinyin_tables.json`，一局规则数值在 `data/config.json`。

## 设计文档

- [`docs/DESIGN.md`](docs/DESIGN.md) —— 为什么这么设计
- [`docs/TECH_SPEC_A.md`](docs/TECH_SPEC_A.md) —— 数据 / 逻辑契约
- [`docs/TECH_SPEC_B.md`](docs/TECH_SPEC_B.md) —— 界面 / 资源 / 验证契约
- [`docs/REQUIREMENTS.md`](docs/REQUIREMENTS.md) —— 需求背景

## 备注

- `addons/godot_ai/` 是编辑器内的 MCP 插件，不参与导出；其测试基类被 `tests/` 复用。
- 网页包的启动页是自定义模板 `tools/web_shell.html`（加载提示、`?noaudio` 等开关都在里面）。
- 资源全部可由 `tools/` 重建（原始美术在 `docs/UI素材/`，不要手改 `assets/`）。
