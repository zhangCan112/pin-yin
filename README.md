# 拼音坦克大战 · Pinyin Tank Battle

给一年级孩子做的 Minecraft 方块像素风拼音练习游戏。孩子看字（或听音）把拼音拼完整——选声母、（三拼选介母、）选韵母、选声调、把调号点到正确的字母上——拼对了才能开炮打怪物。拼错会立刻听到**具体原因**，必须自己改对才能继续。答错的字和弱项会在当天、第二天、第三天反复出现，家长能在"家长报告"里一眼看到：今天练了什么、最弱在哪、明天练什么。

- 引擎：**Godot 4.7.2**（GDScript，GL Compatibility 渲染器）
- 平台：平板横屏优先（网页版），也支持桌面运行；全部触控，不需要键盘
- 设计文档：[`docs/DESIGN.md`](docs/DESIGN.md)（为什么这么设计）、[`docs/TECH_SPEC_A.md`](docs/TECH_SPEC_A.md)（数据/逻辑契约）、[`docs/TECH_SPEC_B.md`](docs/TECH_SPEC_B.md)（界面/资源/验证契约）

## 1. 运行

**用编辑器**：用 Godot 4.7.2 打开本目录的 `project.godot`，按 `F5`。

**用命令行**（Windows）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 run
```

用户参数（写在 `--` 之后）：`--save=NAME` 指定存档文件名（缺省 `pinyin_save`）；`--seed=N` 固定随机种子；`--smoke` 跑冒烟测试。

## 2. 装到平板上（局域网）

端口固定为 **8787**（定义在 `tools/serve.py` 的 `DEFAULT_PORT`，以后不变）。电脑的局域网地址是 `192.168.1.3`。

**日常使用**：双击工程根目录的 **`启动游戏服务.bat`**，保持那个窗口开着（关掉窗口即停止服务）。它会自动检查网页包（没有就导出）→ 放行防火墙 → 启动服务，并打印平板上要打开的地址。

**平板第一次使用（一次性）**：Godot 网页版要求 HTTPS，服务用的是本机自己签发的根证书，所以平板要先信任它。在平板浏览器打开：

```
http://192.168.1.3:8787/setup
```

按页面提示安装信任证书（iPad：设置 → 通用 → VPN 与设备管理 → 安装描述文件，再到 关于本机 → 证书信任设置 打开完全信任；Android：设置 → 安全 → 加密与凭据 → 安装 CA 证书）。不想装也行：打开游戏地址后点"高级 → 继续访问"，只是浏览器隔段时间可能再提醒一次。

**之后孩子直接打开**（建议"添加到主屏幕"，横屏全屏）：

```
https://192.168.1.3:8787/
```

- 想开机自动启动（登录 Windows 后在后台运行，不开窗口）：`powershell -NoProfile -ExecutionPolicy Bypass -File tools\serve.ps1 -InstallAutostart`；取消：把参数换成 `-UninstallAutostart`。
- 改了游戏后：双击 `启动游戏服务.bat -Export`（或先跑 `godot.ps1 export`），平板刷新即可拿到新版本。
- 平板连不上时：确认电脑和平板在同一个 WiFi；电脑上 `ipconfig` 看 IPv4 是否还是 `192.168.1.3`（变了就用启动窗口里打印的新地址，并重跑一次启动器让证书包含新地址）；防火墙规则 `Pinyin Tank Battle (TCP 8787)` 是否存在。
- 进度保存在平板浏览器本地（IndexedDB），换浏览器或清除网站数据会丢；首次需要点一下画面来解锁声音。
- **平板已知问题（iPad）**：下载进度条走完后，浏览器还要把约 23MB 的引擎（WebAssembly）编译几十秒（iPad 每次打开都要重编，请保持本页打开、不要锁屏）。网页端已关闭 HiDPI（1× 渲染）并把引擎最大内存限制到 512MiB，精灵图也按显示尺寸瘦身过——这些是给老 iPad 的 WebGL 上下文丢失（"please reload the page"）减负的。如果某台设备仍然反复被杀回加载页：地址加 `?noaudio=1` 试无声模式（语音改用系统朗读），或 `?nomusic=1`、`?nosave=1` 帮助定位；启动日志会自动回传到服务器 `build\client-log.log`。
- 网页包的启动页是自定义模板 `tools/web_shell.html`（导出预设里指向它），改加载提示/加启动参数就在这个文件里改。
- 网页引擎是**自编译精简模板**（`custom_template/release` 指向 `build/templates/web_nothreads_release.zip`）：按官方"按体积优化"文档砍掉了游戏用不到的 3D/物理/高级 GUI/网络等模块，wasm 从 39.5MB 降到 23.4MB（gzip 后 5.7MB），iPad 首次启动的等待时间大约减半。想重新生成它：用 `E:\godot\emsdk`（Emscripten）+ `E:\godot\src\godot-4.7.2` 源码 + `E:\godot\src\custom.py`（精简配置），跑 `powershell -File E:\godot\src\build-web-template.ps1`，把 `bin\godot.web.template_release.wasm32.nothreads.zip` 复制为 `build\templates\web_nothreads_release.zip` 再导出。改了 `custom.py` 里的保留项（如文本服务器）要重跑冒烟 `python tools\web_smoke.py` 确认中文/音频/战斗正常。

以后要放到外网或别的静态服务器：把 `build/web/` 整个目录上传即可，服务器**必须支持 HTTPS**（Godot 要求安全上下文）；不能直接双击 `index.html` 用 `file://` 打开。

导出后建议跑一次浏览器冒烟测试，确认网页版能进入战斗画面、控制台没有报错：

```powershell
python tools\web_smoke.py
```

## 3. 玩法与学习机制（给家长）

- 一局 3 关（僵尸王 → TNT 傀儡 → 烈焰人），共 13 炮，约 5 分钟；每天目标 2 局。
- **没有倒计时**。答错一次敌人反击、坦克掉 10 点血；坦克被击坏后一键修好继续（敌人血量与当前题目都保留）。连续 3 个字一次拼对会修复坦克。
- 四种音节结构：两拼（马 mǎ）、三拼（家 j + i + a）、整体认读（诗 shi，不拆开）、零声母（耳 ěr，选"无声母"）。
- 答错后第一次给出**原因**（"s 是平舌音，这个字要翘起舌头读"），第二次直接报答案，孩子必须自己点对。
- 自适应：错字当天隔几题重问、明天到期再问；间隔 1 → 2 → 4 → 7 天拉长；连续答错自动加提示，连续答对自动撤提示；第 3 关起已掌握的字有一半变成听音题（可点"看字"）。
- **家长报告**：标题页"家长（长按）"长按 1.5 秒进入。开头三行就是"今天练了什么 / 最弱在哪 / 明天练什么"，下面有六项能力的一次答对率、最近 7 天、错字明细、复习清单与设置（音量、音乐音量、静音、减少动态效果、清除记录）。
- **声音**：出题时每个字音读两遍（间隔 0.7 秒），气泡上的喇叭可以重听；答错先说原因，声调答错会接着把字再读一遍。音乐默认压得很低，说话时还会再让一让，保证人声清楚——嫌音乐小或大，在家长报告的"音乐音量"里调。

## 4. 题库

`data/characters.json`：235 个字，全部取自统编版一年级上册识字范围，只收单音字。每个字一行：

```json
{"char":"家","initial":"j","medial":"i","final":"a","tone":1,"word":"回家"}
{"char":"诗","type":"whole","whole":"shi","tone":1,"word":"古诗"}
{"char":"耳","type":"zero","final":"er","tone":3,"word":"耳朵"}
```

- 普通字写 `initial` / `medial`（仅三拼）/ `final` / `tone`；`final` 用语音学形式（ü 写 `ü`，j/q/x 后的去点由程序处理）。
- 整体认读音节用 `"type":"whole"` + `whole`；零声母用 `"type":"zero"`。
- 声母/韵母/整体认读表与易混分组在 `data/pinyin_tables.json`；一局规则数值在 `data/config.json`。

**加字/改题/改界面文案后必须做**（字体只打包"会显示的字符"——数据文件与脚本里的字符串字面量，注释里的字不算）：

```powershell
python tools\build_fonts.py                      # 重新子集化字体（新汉字要有字形）
& "E:\godot\4.7.2-stable\Godot_v4.7.2-stable_win64_console.exe" --headless --path . --script res://tools/export_speech_texts.gd -- --save=test
python tools\build_voice.py                      # 为新字/新提示合成语音（需要联网）
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 test
```

测试会校验每个字的分解与标调规则、提示覆盖、字体与语音覆盖；任何一项不通过都会失败并指出是哪个字。**不要加多音字**（的地得了着要还少只长等），否则读音与语音都可能出错。

## 5. 测试与验证

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 test        # 无头单元测试（题库/分类/提示/出题/流程/学习模型/调度/战斗/存档/资源与语音覆盖/导出安全/设置迁移/语音播放队列/朗读计划）
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 check res://scripts/x.gd   # 单个脚本语法检查
powershell -NoProfile -ExecutionPolicy Bypass -Command "& '.\tools\godot.ps1' run @('--','--smoke','--out=E:/pinyin-game/build/smoke')"   # 带窗口冒烟：自动走完一局并截图
```

`test` 的退出码即结果（0 = 全过）。冒烟测试会真实点击"开始战斗"与选项，产出标题、答题、答错、攻击就绪、开炮、换关、修坦克、4:3、结算、家长报告等截图到 `build/smoke/`，并写 `report.json`。

## 6. 目录结构

```
data/                 题库与规则数据（characters / pinyin_tables / config）
scenes/main.tscn      唯一必需的场景：根 Control + 画面切换
scripts/data/         题库加载与校验（ItemBank）
scripts/learning/     错因分类、提示文案、出题、题流程、学习模型、会话调度
scripts/battle/       战斗控制（纯逻辑）、战斗舞台、答题面板
scripts/core/         自动加载服务：Audio、Speech、App；存档 SaveStore
scripts/ui/           主题、字体、图标与通用组件（选项组、标调卡、气泡、血条…）
scripts/screens/      标题、战斗、结算、家长报告
assets/               资源流水线产物：sprites / textures / ui / fonts / audio（sfx、music、voice）
tests/                无头单元测试、UI 预览、冒烟驱动
tools/                Python 资源流水线、godot.ps1 辅助命令、局域网服务（serve.py / serve.ps1）
docs/                 需求、设计、技术契约、原始美术素材（被 Godot 忽略）
```

## 7. 资源流水线

`assets/` 全部可以由 `tools/` 重建（原始美术在 `docs/UI素材/`，不要改动）：

```powershell
python tools\build_all.py                 # 精灵抠图、贴图、图标、字体子集、音效与音乐
python tools\build_all.py --only sprites  # 只跑某一阶段：sprites / textures / icons / fonts / audio
python tools\build_voice.py               # 普通话语音（edge-tts，需要联网）；字音带声调质检择优，见下
```

精灵输出上限按"最大显示尺寸 + 余量"取：敌人高 360px（战斗里最高显示 310px）、坦克宽 340px（显示 280px）。再放宽会把 GPU 纹理内存和 pck 体积一起抬高——老 iPad 的 WebGL 上下文丢失与它直接相关，改上限前先想清楚。

**字音的声调质检**：神经语音把单个汉字当"句尾"读时，有的字调形不对（三声尤其常见：有的发音人会读成"先升后降"，有的字只剩低平、没有回升）。流水线对 208 个字音逐个做基频分析，按"事件先后"判调形——三声必须先降到谷底、之后明显回升并保持到结尾，"先升后降"直接算不合格，只有结尾两三帧的"回升"也不算；优先在默认女声的各档语速里选合格的；都不合格就把字放进短语末尾重新合成（短语末尾的三声会读完整），按引擎给出的字边界截出来并重新验收（只用女声）；还不行才换备选发音人（只限标准普通话音色，男声是最后备选）。结果写在 `build/asset_review/voice_report.json`，`tone_unresolved` 列出仍未解决的字。自动分析不能替代人耳，建议家长把 `assets/audio/voice/chars/` 里的字音听一遍抽查，尤其是三声。

依赖：Python 3.10+、Pillow、numpy、fontTools、soundfile；语音另需 edge-tts（联网）与 imageio-ffmpeg（OGG 编码；缺失时自动降级）；网页冒烟需要 playwright。字体子集化读取本机 `C:\Windows\Fonts`（微软雅黑 Bold、楷体、华文琥珀）。汉字用楷体、拼音字母用粗黑体、大标题用华文琥珀——这是"接近教材 + b/d/p/q 与调号最清晰"的取舍。

## 8. 关于 Godot AI 插件

`addons/godot_ai/` 是编辑器内的 MCP 插件（已启用），**不参与导出**。它自带的测试基类被 `tests/` 复用，所以测试也能在编辑器的 Godot AI 面板里运行。插件升级请在编辑器面板里点 Update。
#   p i n - y i n  
 