# 拼音坦克大战 · 技术规格 A：数据、逻辑与服务契约

> 所有实现者（含 AI 子 Agent）的技术契约之一。本篇覆盖：分层、规范、数据语义、纯逻辑类、服务（自动加载）。
> UI / 画面 / 资源 / 测试见 [TECH_SPEC_B.md](./TECH_SPEC_B.md)。游戏与教学设计见 [DESIGN.md](./DESIGN.md)。
> 引擎 **Godot 4.7.2**，GDScript 2，GL Compatibility，设计分辨率 1280×720，拉伸 `canvas_items` + `expand`。

---

## 0. 分层原则

| 层 | 位置 | 依赖 | 测试方式 |
|---|---|---|---|
| 纯逻辑（`RefCounted`） | `scripts/data/`、`scripts/learning/`、`scripts/battle/battle_controller.gd`、`scripts/core/save_store.gd` | 只依赖数据文件与彼此；**禁止**引用自动加载单例（`App`/`Audio`/`Speech`）和任何 UI 节点 | 无头单元测试 |
| 服务（自动加载 `Node`） | `scripts/core/audio_manager.gd`、`speech_service.gd`、`app.gd` | 依赖纯逻辑层 | 冒烟测试 |
| UI 组件 | `scripts/ui/` | 主题、图标、纯逻辑层产出的 **Dictionary** | 预览截图 |
| 画面 Screen | `scripts/screens/`、`scripts/battle/` | 粘合 UI + 服务 + 逻辑 | 冒烟测试 + 截图 |

- 逻辑层依赖一律**构造函数注入**，保证可单测。
- 跨层只传 **Dictionary**（格式见 §4），不新建 Resource 类型。
- UI 一律**用代码构建节点树**；唯一的 `.tscn` 是 `scenes/main.tscn`（根 `Control` + `scripts/main.gd`）。

---

## 1. 目录与归属

```
data/                          纯数据（规划者维护；实现者只读）
scripts/data/item_bank.gd              class_name ItemBank
scripts/learning/error_classifier.gd    class_name ErrorClassifier
scripts/learning/hint_builder.gd        class_name HintBuilder
scripts/learning/question_factory.gd    class_name QuestionFactory
scripts/learning/question_flow.gd       class_name QuestionFlow
scripts/learning/learner_model.gd       class_name LearnerModel
scripts/learning/session_scheduler.gd   class_name SessionScheduler
scripts/battle/battle_controller.gd     class_name BattleController
scripts/core/save_store.gd              class_name SaveStore
scripts/core/audio_manager.gd           自动加载 Audio
scripts/core/speech_service.gd          自动加载 Speech
scripts/core/app.gd                     自动加载 App
tests/run_tests.gd                      无头测试运行器
tests/test_*.gd                         测试套件（extends McpTestSuite）
tools/export_speech_texts.gd            导出需要语音合成的全部文本（SceneTree 脚本）
```

自动加载顺序（`project.godot`，规划者维护）：`_mcp_game_helper` → `Audio` → `Speech` → `App`。

---

## 2. 编码规范

- GDScript 2，**静态类型**；缩进 **Tab**；文件 `snake_case`，类 `PascalCase`；信号过去式（`option_pressed`）；常量 `UPPER_SNAKE`；私有成员 `_` 前缀。
- 注释用**中文**、简短；标识符英文。
- 动画用 `create_tween()`；等待用 `await` 信号或 `get_tree().create_timer()`。
- 尊重"减少动态效果"（`App.get_setting("reduced_motion")`）：关掉屏幕震动、待机浮动、呼吸脉冲、视差漂移，粒子降到 1/4。
- 每秒闪烁不超过 3 次；答错音效必须柔和。
- 禁止修改 `project.godot`、`addons/`、`data/*.json`、不属于自己的文件；禁止 `git commit`。
- 新增 `class_name` 后必须先 `--import` 刷新类缓存，否则无头运行找不到类。
- **导出安全**：运行时代码**禁止**用 `FileAccess.file_exists("res://…")` 或 `DirAccess` 判断/枚举 `res://` 下的脚本、图片、音频、字体——导出后它们会被编译或重映射，原路径不存在。一律用 `load(path)` 或 `ResourceLoader.exists(path)`。只有被 `include_filter` 原样打包的 `*.json` 才可以用 `FileAccess` 直接读取（直接尝试打开，不要先判断存在）。`tests/test_export_safety.gd` 会扫描全部运行时脚本。

---

## 3. 数据语义

### 3.1 `data/characters.json`（数组，235 项）

| 字段 | 含义 |
|---|---|
| `char` | 单个汉字 |
| `type` | 缺省 `"normal"`；`"whole"` 整体认读音节；`"zero"` 零声母 |
| `initial` | 声母（`y`/`w` 算声母；零声母为空/缺省） |
| `medial` | 介母 `i`/`u`/`ü`，仅三拼音节有 |
| `final` | 韵母（**语音学形式**：ü 一律写 `ü`，j/q/x 后的去点由程序处理） |
| `whole` | 整体认读音节正文，如 `"shi"`、`"yuan"` |
| `tone` | 1–4 |
| `word` | 双字词（结算页/家长报告的语境） |

### 3.2 `data/pinyin_tables.json`
`initials`、`medials`、`finals`、`whole_syllables`、`drop_dots_initials`、`tones[{tone,name,mark,contour,speech}]`、`skills`、`initial_groups`/`final_groups`/`whole_groups`（每组下有 `mirror`/`retroflex`/`rule` 分组）、`final_traps`、`initial_traps`。

技能 id（固定 7 个，**此顺序即报告顺序**）：

| id | 中文名 |
|---|---|
| `category` | 类别混淆 |
| `mirror` | 形近混淆 |
| `retroflex` | 平翘舌 |
| `rule` | 拼写规则 |
| `tone` | 声调 |
| `mark` | 标调 |
| `other` | 其他 |

步骤 id 与中文名：`initial`=声母、`medial`=介母、`final`=韵母、`whole`=整体认读、`tone`=声调、`mark`=标调。

### 3.3 `data/config.json`
`enemy_tiers[{name, enemies[{id,name,hp,height,throw}]}]`（按弱→强分档，每档一个怪物池；一局的第 N 关从第 N 档取，取第「累计局号 mod 池大小」只，见 `EnemyRoster.build`；`height` 显示高、`throw` 投掷物贴图名）、`player_hp`、`damage_per_error`、`repair_every_clean_streak`、`repair_amount`、`daily_session_target`、`listen_wave`（敌人下标，从该关起可出听音题）、`listen_chance`、`retry_delay`、`max_reasks_per_session`、`max_retry_share`。没有 `enemy_tiers` 时退回 `enemies[{id,name,hp}]`（固定出场顺序）。

---

## 4. 纯逻辑层契约

### 4.1 Item（题库条目 Dictionary）

`ItemBank` 加载时为每项补齐：

| 键 | 类型 | 说明 | 例 |
|---|---|---|---|
| `char` `type` `initial` `medial` `final` `whole` `word` | String | 来自 JSON；缺省补 `""`；`type` 缺省 `"normal"` | |
| `tone` | int | 1–4 | |
| `base` | String | 不带调号的**书面**音节 | `ma` `jia` `qu` `shi` `er` |
| `mark_index` | int | 调号所在字母在 `base` 中的下标 | 马=1，家=2，去=1，诗=2，月=2 |
| `pinyin` | String | 带调拼音 | `mǎ` `jiā` `qù` `shī` `yuè` |
| `tags` | Array[String] | 能考查的技能 id | |
| `vowel_count` | int | `base` 中元音字母数（a o e i u；书面 `u` 也算） | |

**书面规则**：`normal` 的 `base = initial + medial + final`，若 `initial ∈ drop_dots_initials` 则把 `ü` 换成 `u`；`whole` 的 `base = whole`；`zero` 的 `base = final`。

**标调规则**（在 `final` 内找，再加介母偏移；`whole` 直接在自身字母里找）：
1. 有 `a` 标 `a`；
2. 没 `a` 有 `o`/`e`，标先出现的那个；
3. 只剩 `i`/`u`/`ü`：并列标**后**一个（`ui`→i，`iu`→u），单个标它。

带调字母：`a→āáǎà o→ōóǒò e→ēéěè i→īíǐì u→ūúǔù ü→ǖǘǚǜ`。

**tags 推导**：
- 恒有 `tone`、`category`；
- `initial ∈ {z,c,s,zh,ch,sh,r}` → `retroflex`；`initial ∈ {b,d,p,q,f,t,m,n,h}` → `mirror`；
- `final ∈ {ui,iu,an,ang,en,eng,in,ing,ie,ei,üe}` → `mirror`；
- `final`/`medial` 含 `ü`、或 `type ∈ {whole, zero}`、或有 `medial` → `rule`；
- `whole ∈ {zhi,chi,shi,ri,zi,ci,si}` → `retroflex`；
- `vowel_count ≥ 2` → `mark`。
- `tags` 内不重复。

### 4.2 `ItemBank`

```gdscript
class_name ItemBank extends RefCounted
var items: Array[Dictionary]      # 含派生字段，按 char 排序
var tables: Dictionary
func _init(data_dir: String = "res://data") -> void
func size() -> int
func get_item(char: String) -> Dictionary            # 找不到返回 {}
func find_by_tag(skill: String) -> Array[Dictionary]
func validate_all() -> Dictionary                    # {"ok": bool, "errors": Array[String]}
static func compute_base(item: Dictionary, tables: Dictionary) -> String
static func compute_mark_index(item: Dictionary, tables: Dictionary) -> int
static func make_pinyin(base: String, mark_index: int, tone: int) -> String
static func audio_key(item: Dictionary) -> String    # base + tone："ma3" "shi2" "yu3"
static func step_names() -> Dictionary               # 步骤 id → 中文名
```

`validate_all` 至少检查：`char` 唯一且为单个汉字；`tone ∈ 1..4`；`normal` 的 `initial`/`medial`/`final` 在表内，且介母+韵母组合合法（`i`:{a,ao,an,ang}、`u`:{a,o,ai,an,ang}、`ü`:{an}）；j/q/x 后 `base` 不含 `ü`；`whole` 在表内；`zero` 的 `final` 在表内；`mark_index` 指向元音字母；`pinyin` 恰含一个带调字母且去调后等于 `base`。

### 4.3 `ErrorClassifier`

```gdscript
class_name ErrorClassifier extends RefCounted
func _init(tables: Dictionary) -> void
func is_initial(v: String) -> bool
func is_final(v: String) -> bool
func is_whole(v: String) -> bool
func classify(step: String, item: Dictionary, correct: Variant, chosen: Variant) -> String
```

判定顺序（命中即返回）：

| step | 规则 |
|---|---|
| `initial` | `chosen == ""`（有声母却选了"无声母"）→ `category`；`chosen` 是韵母 → `category`；`correct == ""`（零声母却选了声母）→ `rule`；同属 `initial_groups.mirror` → `mirror`；同属 `initial_groups.retroflex` → `retroflex`；否则 `other` |
| `medial` | 一律 `rule` |
| `final` | `chosen` 是声母 → `category`；同属 `final_groups.rule` → `rule`；同属 `final_groups.mirror` → `mirror`；否则 `other` |
| `whole` | `chosen` 是声母 → `category`；同属 `whole_groups.retroflex` → `retroflex`；同属 `whole_groups.mirror` → `mirror`；两者是否以 y/w 开头不一致 → `rule`；同属 `whole_groups.rule` → `rule`；否则 `other` |
| `tone` | 一律 `tone` |
| `mark` | `chosen`（字母下标）指向非元音字母 → `category`；否则 `mark` |

### 4.4 `HintBuilder`

```gdscript
class_name HintBuilder extends RefCounted
func _init(tables: Dictionary) -> void
func error_hint(step: String, item: Dictionary, correct: Variant, chosen: Variant, level: int, skill: String) -> Dictionary
func proactive_tip(skill: String, step: String, level: int) -> Dictionary   # 无对应提示返回 {}
func ui_line(key: String) -> Dictionary
func praise(kind: String) -> Dictionary
func to_speech(text: String) -> String
```

返回值统一为 `{"key": String, "text": String, "speech": String}`：
- `key` 是稳定键：`err|步骤|技能|所选|正确|等级`（如 `err|initial|mirror|b|d|1`；标调步骤用字母而不是下标；level 2 且文案嵌入了该字派生值——整体认读/声调/标调的 level 2、j/q/x + ü 的韵母 level 2——时再追加 `|汉字`，如 `err|tone|tone|2|3|2|两`，保证同音字不会读错）、`tip|技能|步骤|等级`、`ui|名称`、`praise|种类`，运行时用它查**预生成语音**；
- `text` 是界面展示文本；
- `speech` 是语音合成/Web Speech 兜底时朗读的文本（由 `to_speech(text)` 得到，或专门改写）。

**字母口诀** `song`：b=右下半圆 b、p=右上半圆 p、d=左下半圆 d、q=左上半圆 q、f=一根拐杖 f、t=一把雨伞 t、m=两个门洞 m、n=一个门洞 n、h=一把椅子 h。其余声母没有口诀。

**level 1（本步骤第 1 次错）** —— `{c}`=所选，`{x}`=正确，`{py}`=`item.pinyin`：

| step / skill | 文案 |
|---|---|
| initial / mirror | 不对哦。{c} 是{song_c}，再看一看方向。 |
| initial / retroflex（一平一翘） | {c} 是{平/翘}舌音，这个字{要翘起舌头/不翘舌}读。再听一听。 |
| initial / retroflex（都翘舌） | {c} 和 {x} 都是翘舌音，长得不一样。再听一听。 |
| initial / category（选了韵母） | {c} 是韵母，不能放在最前面当声母。 |
| initial / category（选了无声母） | 这个字一开头就有声母，再听听开头。 |
| initial / rule（零声母字选了声母） | 这个字没有声母，一开口就是韵母。 |
| initial / other | 不对哦。再听一听，这个字的开头是什么？ |
| medial / rule | 中间的介母不对。三拼音节：声母、介母、韵母，再读一读。 |
| final / mirror | {c} 和 {x} 长得像，读音不一样。再读一读后半截。 |
| final / rule | {c} 和 {x} 不一样：读 ü 的时候嘴巴是扁扁的。 |
| final / category | {c} 是声母，不能当韵母。韵母在声母后面。 |
| final / other | 不对哦。再听一听，这个字的后半截是什么？ |
| whole / retroflex | 同 initial / retroflex |
| whole / rule | {c} 不能自己给字注音，整体认读音节有固定写法。再想一想。 |
| whole / mirror | {c} 和 {x} 就差一个长尾巴，再读一读。 |
| whole / category | {c} 是声母，不是完整的音节。 |
| whole / other | 不对哦。再听一听这个字的读音。 |
| tone / tone | {c} 是{name_c}，{contour_c}。这个字不是{name_c}，再听一听。（界面同时自动重播字音） |
| mark / category | {c} 是声母。调号只能戴在韵母的元音字母上。 |
| mark / mark（final 含 a） | 有 a 不放过：a 在，调号就标在 a 上。 |
| mark / mark（final 无 a，有 o/e） | 没 a 找 o、e：调号标在 {x} 上。 |
| mark / mark（final 为 iu 或 ui） | i、u 并列标在后：调号标在 {x} 上。 |
| mark / mark（点在介母上） | 介母不戴调号，调号标在韵母上。 |
| mark / mark（其他） | 调号标在韵母的元音上。 |

`{name_c}` 取 `tones[c].name`（如"二声"），`{contour_c}` 取 `tones[c].contour`（如"往上扬"）。`mark` 步骤里 `{c}`/`{x}` 是单个字母。

**level 2（本步骤第 2 次及以后错；必须报出答案，孩子仍要自己点对）**：

| step | 文案 |
|---|---|
| initial（有声母，有口诀） | 声母是 {x}。{song_x}。 |
| initial（有声母，无口诀） | 声母是 {x}。 |
| initial（零声母） | 这个字没有声母，点「无声母」。 |
| medial | 介母是 {x}。 |
| final（普通） | 韵母是 {x}。 |
| final（n/l + ü） | 韵母是 ü，两点不能丢。 |
| final（j/q/x + ü） | 韵母是 ü。ü 见了 {initial} 要脱帽，写成 {base}。 |
| whole | 这个字读 {py}，是整体认读音节 {x}。 |
| tone | 这个字读 {py}，是{name_x}，{contour_x}。 |
| mark | 调号标在 {x} 上：{py}。 |

**主动提示** `proactive_tip(skill, step, level)`（技能脚手架 ≥1 时在该步骤开始就显示在反馈条）：

| skill | step | level 1 | level 2 |
|---|---|---|---|
| category | 任意 | 想一想：音节最前面是声母，后面是韵母。 | 声母在前，韵母在后，别把韵母当成声母。 |
| mirror | initial / whole | 看清楚字母的方向，b、d、p、q 长得很像。 | 右下半圆 b b b，左下半圆 d d d，右上半圆 p p p，左上半圆 q q q。 |
| mirror | final | 看清楚字母的顺序和尾巴。 | ui 和 iu 顺序相反；ang 的尾巴比 an 长。 |
| retroflex | 任意 | 想一想：舌头要放平，还是翘起来？ | z、c、s 舌尖放平；zh、ch、sh 舌尖翘起。 |
| rule | initial | 这个字可能没有声母。 | 没有声母的字，一开口就是韵母。 |
| rule | medial | 这是三拼音节：声母、介母、韵母。 | 中间的介母读得快，别漏掉。 |
| rule | final | ü 见了 j、q、x 要脱帽（去掉两点）。 | 小 ü 见了 j、q、x，去掉两点还读 ü。 |
| rule | whole | 整体认读音节不用拼，看到 y、w 开头要整体记。 | 整体认读音节有 16 个，整体记住，不用拼。 |
| tone | tone | 听一听：声音是平的、往上、先降后升，还是往下降？ | 一声平，二声扬，三声弯，四声降。 |
| mark | mark | 调号只戴在韵母的元音字母上。 | 有 a 不放过，没 a 找 o、e，i、u 并列标在后。 |

不在表内的组合返回 `{}`（界面就不显示主动提示）。

**UI 语音** `ui_line(key)`（key 固定，text = speech）：

| key | text |
|---|---|
| `step_initial` | 先选声母 |
| `step_medial` | 再选介母 |
| `step_final` | 再选韵母 |
| `step_whole` | 选出整体认读音节 |
| `step_tone` | 选声调 |
| `step_mark` | 把声调符号，点在字母上 |
| `ready_to_fire` | 拼对啦，点攻击开炮 |
| `listen_prompt` | 仔细听，这个字读什么 |
| `repaired` | 坦克修好啦 |
| `daily_done` | 今天的练习完成啦 |

**称赞语** `praise(kind)`：`step_ok`→"对了"、`question_clean`→"太棒了"、`hit`→"命中"、`combo`→"连击"、`repair`→"修好了"。

**`to_speech(text)`**：把文本里的拼音拉丁字母串换成读音相近的汉字，让语音合成读出拼音读音而不是英文字母名。
- 声母：b 玻 p 坡 m 摸 f 佛 d 得 t 特 n 讷 l 勒 g 哥 k 科 h 喝 j 基 q 欺 x 希 zh 知 ch 吃 sh 诗 r 日 z 资 c 疵 s 思 y 衣 w 屋
- 韵母：a 啊 o 喔 e 鹅 i 衣 u 乌 ü 迂 ai 挨 ei 诶 ui 威 ao 熬 ou 欧 iu 优 ie 耶 üe 约 er 儿 an 安 en 恩 in 因 un 温 ün 晕 ang 昂 eng 鞥 ing 英 ong 翁
- 整体认读：zhi 知 chi 吃 shi 诗 ri 日 zi 资 ci 疵 si 思 yi 衣 wu 屋 yu 迂 ye 耶 yue 约 yuan 冤 yin 因 yun 晕 ying 英
- 在连续的拉丁字母串内部做**最长匹配**（`zh` 先于 `z`/`h`，`ang` 先于 `an`/`a`）；`ng` 单独出现读"恩"；`TNT` 等非拼音词保持原样。
- 调号字形 `ˉˊˇˋ` 与「」直接去掉。
- `{py}` 这种"带调拼音"在 speech 里一律用**汉字本身**（"这个字读 mǎ"→"这个字读马"）——由 `error_hint` 在生成 speech 时直接用 `item.char` 替换 `{py}` 实现。

### 4.5 `QuestionFactory`

```gdscript
class_name QuestionFactory extends RefCounted
func _init(bank: ItemBank, rng: RandomNumberGenerator)
func build(item: Dictionary, needs: Dictionary, listen: bool = false) -> Dictionary
func possible_wrong_values(step: String, item: Dictionary) -> Array
```

`needs`：`{skill_id: 0.0..1.0}`。

**Question 字典**：

| 键 | 说明 |
|---|---|
| `item` | Item |
| `listen` | bool，true 时界面隐藏汉字（听音题） |
| `steps` | Array[String]，顺序见下 |
| `options` | `{step: Array}`，已洗牌；`tone` 固定 `[1,2,3,4]` |
| `correct` | `{step: 正确值}`；`mark` 的正确值 = `item.mark_index`；零声母的 `initial` 正确值 = `""` |
| `trap_skills` | `{step: Array[String]}`：该步骤所有错误选项命中的技能（经 `ErrorClassifier.classify`，去掉 `other`、去重） |

步骤顺序：有介母 `[initial, medial, final, tone, mark]`；普通 `[initial, final, tone, mark]`；整体认读 `[whole, tone, mark]`；零声母 `[initial, final, tone, mark]`。

**选项生成**（每个错误选项只出现一次；`p_cat = 0.15 + 0.55 * need("category")`）：

- `initial`（4 个）：
  - 零声母字：正确 `""` + 3 个互不相同的随机声母。
  - 普通字：陷阱 1 = 固有易混（声母在平翘舌组取组内一个；在形近组取组内一个；都不在则随机声母）；陷阱 2 = 以 `p_cat` 概率取 `final_traps` 里的韵母，否则再取一个组内成员，没有则随机声母；陷阱 3 = 不重复的随机声母。
  - 普通字的选项里**不出现**"无声母"。
- `medial`：`["i","u","ü"]` 洗牌。
- `final`（4 个）：陷阱 1 = final 含 `ü` → `u`；否则在形近组取组内一个；否则随机韵母。陷阱 2 = 以 `p_cat` 概率取 `initial_traps` 里的声母，否则再取一个组内成员，没有则随机韵母。陷阱 3 = 不重复的随机韵母。
- `whole`（4 个）：候选来自包含它的分组（先 `retroflex`，再 `mirror`，再 `rule`），洗牌后依次取；陷阱 2 以 `p_cat` 概率换成声母陷阱；不足时用随机整体认读音节补。
- `tone`：`[1,2,3,4]`。

`possible_wrong_values(step, item)`：返回该步骤**所有可能出现的错误选项**（并入全部陷阱来源：固有易混组、类别陷阱、其余同类字母）。它用于"提示文案覆盖率"测试与语音导出，必须与 `build` 实际能产出的选项一致（是超集即可）。

### 4.6 `QuestionFlow`（一题的状态机）

```gdscript
class_name QuestionFlow extends RefCounted
var question: Dictionary
var step_index: int = 0
var step_errors: int = 0          # 当前步骤已错次数
var total_errors: int = 0
var done: bool = false            # 标调完成
var ready_to_fire: bool = false   # 与 done 同步
func start(q: Dictionary) -> void
func current_step() -> String     # done 时返回 ""
func steps() -> Array
func choose(value: Variant) -> Dictionary      # 用于 initial/medial/final/whole/tone
func place_mark(letter_index: int) -> Dictionary
func snapshot() -> Dictionary
func result() -> Dictionary
var revealed: bool = false         # 听音题是否点过"看字"（由界面设置）
func _init(hints: HintBuilder, classifier: ErrorClassifier) -> void   # 依赖注入
```

`choose`/`place_mark` 返回：

| 键 | 说明 |
|---|---|
| `ok` | 这次是否点对 |
| `ignored` | true 表示这次输入无效（已完成的步骤 / 不是当前步骤 / 已点错过的选项 / 已 done），**不计错、不推进** |
| `step` `correct` `chosen` | |
| `level` | 本次是本步骤第 1 次错 → 1；第 2 次及以后 → 2；答对 → 0 |
| `skill` | 答错时的技能 id（`ErrorClassifier.classify`），答对为 `""` |
| `hint` | 答错时 `HintBuilder.error_hint(...)` 的结果；答对为 `{}` |
| `advanced` | 本次答对并推进到下一步 |
| `finished` | 本次导致 `done` |

`snapshot()`：

```gdscript
{
  "step": String, "step_index": int, "total_steps": int,
  "picked": {step: value},           # 已选对的值（mark 步骤用 "placed": true 表示）
  "wrong": {step: Array},            # 本题各步骤已点错的值
  "tone": int,                       # 0 = 未选
  "placed": bool, "done": bool, "ready_to_fire": bool
}
```

`result()`（`done` 后有效）：

```gdscript
{
  "char": String, "item": Dictionary, "listen": bool, "revealed": bool,
  "clean": bool,                     # 全程零错误
  "errors": int,
  "steps": [ {"step": String, "ok": bool, "errors": int, "skills": Array[String], "correct": Variant, "first_wrong": Variant} ],
  "skills_ok": Array[String],        # 一次答对（ok）的步骤所考查的技能，去重
  "error_log": [ {"step": String, "correct": Variant, "chosen": Variant, "skill": String} ]
}
```
`steps[i].skills` = `question.trap_skills[step]`（`tone` 步骤恒为 `["tone"]`；`mark` 步骤恒为 `["mark"]`）。

### 4.7 `LearnerModel`

```gdscript
class_name LearnerModel extends RefCounted
var data: Dictionary
const SKILLS := ["category", "mirror", "retroflex", "rule", "tone", "mark", "other"]
func _init() -> void                                  # 全新状态
func load_from_dict(d: Dictionary) -> void            # 容错 + 缺键补默认
func to_dict() -> Dictionary
func set_today(day: String) -> void
func record_question(result: Dictionary, day: String) -> void
func record_session_end(day: String, seconds: int, counted: bool = true) -> void   # counted=false：弃局（题数<3），只记时长不计局数
func need(skill: String) -> float                     # 0..1
func scaffold(skill: String) -> int                   # 0..2
func item_state(char: String) -> Dictionary
func due_chars(day: String) -> Array[String]
func skill_report() -> Array[Dictionary]
func daily_stats(day: String) -> Dictionary
func daily_progress(day: String, target: int) -> Dictionary
func parent_summary(day: String) -> Dictionary
func total_questions() -> int
func reset_progress() -> void
```

**存储结构**（`data`，`version = 1`，日期用本地日期字符串 `YYYY-MM-DD`）：

```gdscript
{
  "items": {
    "马": {"seen": 3, "clean": 2, "errors": 1, "streak": 1, "mastery": 1, "interval": 1,
           "last_day": "2026-12-10", "due_day": "2026-12-11"}
  },
  "skills": {
    "retroflex": {"attempts": 10, "ok": 6, "scaffold": 1, "recent": [1, 0, 1, 1],
                  "days": {"2026-12-10": {"attempts": 5, "ok": 3}}}
  },
  "days": {
    "2026-12-10": {"sessions": 2, "questions": 26, "judgments": 100, "clean": 18, "errors": 12, "seconds": 300,
                   "asked": {"马": 1}, "error_chars": {"马": 2}, "mistakes": {"诗|whole|si": 2}}
  },
  "last_day": "2026-12-10", "streak_days": 3
}
```
`recent` 最多保留 20 个（新的在末尾，1=一次答对，0=答错）；`skills[x].days` 最多保留最近 14 天。

**record_question 的效果**：
- 逐步骤更新技能：步骤 `ok` → 该步骤 `skills` 每个技能 `attempts+1, ok+1, recent+1`，`scaffold = max(0, scaffold-1)`；步骤不 ok → 对 `error_log` 里每条错误：其 `skill` 的 `attempts+1, recent+0`，`scaffold = min(2, scaffold+1)`；最后点对那一下按 `skills` 各 `attempts+1, ok+1, recent+1` 记（即错误不吞掉最终的成功）。
- 当天聚合：`questions+1`；`judgments += steps.size() + errors`；`clean`/`errors` 累加；`asked[char]+1`；有错则 `error_chars[char] += errors`，并对每条错误 `mistakes["char|step|chosen"] += 1`。
- 条目：`clean` → `streak+1`、`mastery = min(5, mastery+1)`、`interval = [1,2,4,7,7,7][clamp(streak-1, 0, 5)]`（错后第 1 次答对隔 1 天，第 2 次 2 天，第 3 次 4 天，以后 7 天）、`due_day = day + interval 天`；不 clean → `streak=0`、`mastery = max(0, mastery-1)`、`interval=1`、`due_day = day + 1 天`；两种情况都 `seen+1`、`last_day=day`。
- 当天的错误明细元数据（供家长页展示）：`tone` 步骤的 `correct/chosen` 存声调名（"一声".."四声"）；`mark` 步骤存 `item.base` 中对应下标的**字母**；其余原样。

**set_today**：`last_day` 不是 `day` 时——若 `last_day` 是 `day` 的昨天则 `streak_days+1`，否则 `streak_days=1`；然后 `last_day=day`。

**need(skill)**：`attempts < 3` → 0.4；否则 `error_rate = recent 末 12 个里 0 的占比`；若存在带该技能 tag 且 `due_day <= 今天`、`mastery < 3` 的字，`+0.3`；结果 `clamp(0, 1)`。`other` 不做到期加成。

**scaffold(skill)**：`clamp(skills[skill].scaffold, 0, 2)`，缺省 0。

**skill_report()**：按 `SKILLS` 顺序返回 7 行：`{"id","name","attempts","ok","errors"(=attempts-ok),"accuracy"(ok/attempts，无数据为 -1),"scaffold","mastered","tip"}`。`mastered`：最近两个有 ≥3 次作答的**不同日期**里一次答对率都 ≥ 0.8。`tip` 是给家长的一句话建议（常量表）：

| skill | tip |
|---|---|
| category | 提醒孩子：音节开头是声母，后面是韵母。让他把字拆成"声母 + 韵母"说给你听。 |
| mirror | 用儿歌记方向：右下半圆 b b b，左下半圆 d d d，右上半圆 p p p，左上半圆 q q q。ui 和 iu 顺序相反。 |
| retroflex | z、c、s 舌尖放平，zh、ch、sh 舌尖翘起。把孩子常错的字放在一起对比着读。 |
| rule | ü 见 j、q、x 去两点；i、ü 单独成音节请 y 帮忙（yi、yu）；整体认读音节不用拼，整体记。 |
| tone | 一声平，二声扬，三声弯，四声降。用手势比划调形，让孩子跟读。 |
| mark | 口诀：有 a 不放过，没 a 找 o、e，i、u 并列标在后。 |
| other | 这些是零散的小错，多读几遍就好。 |

**daily_stats(day)**：`{"sessions","questions","judgments","clean","errors","first_try_rate"(= 1 - errors/judgments，无数据 -1),"seconds"}`。
**daily_progress(day, target)**：`{"sessions","target","done"(sessions >= target),"minutes"}`。
**due_chars(day)**：`due_day <= day` 且 `mastery < 4` 的字。
**item_state(char)**：该字的条目（缺省全 0，`due_day=""`）。

**parent_summary(day)**：

```gdscript
{
  "lines": {"today": String, "weakest": String, "tomorrow": String},   # 家长三行总结，见下
  "skills": skill_report(),
  "today": daily_stats(day),
  "yesterday": daily_stats(day 的昨天),
  "mistakes": [ {"char","pinyin","step","step_name","correct","chosen","skill","skill_name","count"} ],  # 今天 + 昨天，按 count 降序，最多 30
  "review_chars": ["诗", ...],        # 明天要复习：due_day <= 明天 且 mastery < 4，按 mastery 升序、再按 error 数降序，最多 12
  "week": [ {"day": "12-04", "questions": int, "seconds": int}, ... ]   # 最近 7 天（含今天），旧的在前
}
```

三行总结的写法（必须具体，不要笼统打分）：
- `today`：`今天：N 局，拼读 X 个字，共 Y 次判断，一次答对率 Z%。`（无数据：`今天还没有练习。`）
- `weakest`：取今天+昨天有作答且一次答对率最低的技能（`other` 仅当它比其余都低时才入选，此时技能名写作"零散的小错"）：`最弱：{name} —— 一次答对率 Z%（N 次里错 M 次）。常错：诗→si、四→shi。`（常错取该技能下 mistake 最多的 2 个字；无数据：`还没有足够的记录，先练一局看看。`）
- `tomorrow`：`明天：先复习 N 个字（诗、四、去…），重点练 {name1} 和 {name2}。`（重点 = 最近两天**至少错过 1 次**的技能，排除 `other`，按错误次数降序、再按 need 降序取前两个；没有这样的技能时结尾写"继续保持，暂时没有明显的弱项。"；无复习字时写"暂无待复习的字"）

### 4.8 `SessionScheduler`

```gdscript
class_name SessionScheduler extends RefCounted
var asked: Array[String]              # 本局已问的字（按顺序，可含重复）
var history: Array[Dictionary]        # [{"question": Question, "result": 结果}]
var wave: int = 0                     # 当前敌人下标（由画面设置）
var day: String
func _init(bank: RefCounted, learner: LearnerModel, rng: RandomNumberGenerator, day: String, config: Dictionary, factory: RefCounted = null) -> void
func next_question() -> Dictionary
func submit_result(question: Dictionary, result: Dictionary) -> void
func question_count() -> int
func summary(extra: Dictionary = {}) -> Dictionary
```

- `bank` **鸭子类型**：只用 `bank.items`（Array[Dictionary]）、`bank.get_item(char)`、`bank.find_by_tag(skill)`。`factory` 只用 `factory.build(item, needs, listen)`；传 `null` 时用 `load("res://scripts/learning/question_factory.gd").new(bank, rng)` 创建。这样本类可以用测试替身单测。

**next_question()**：
1. `needs = {skill: learner.need(skill)}`。
2. **当天重问**：重问队列里 `not_before <= asked.size()` 且不是上一个字的项优先；但"重问题数 < max_retry_share * max(asked.size()+1, 12)"才允许。
3. 否则**选目标技能**：权重 = `need`；若该技能是最近两次目标技能之一 → 权重 ×0.15；没有对应 tag 的技能（如 `other`）权重 0；按权重随机。
4. **候选项**：`bank.find_by_tag(skill)`（空则全部），逐个打分取最高：
   - 到期（`due_day <= day` 且 `mastery < 4`）**+3.0**
   - 今天错过（`error_chars > 0`）且重问次数未达上限 **+2.0**
   - 本局没问过 **+0.8**；问过每次 **−1.2**
   - 是上一个字 **−100**
   - 主 tag 与最近两题相同 **−0.5**（主 tag = tags 中第一个属于 `{retroflex, mirror, rule, mark}` 的，否则 `"plain"`）
   - `+ rng.randf() * 0.6`
5. 听音题：`wave >= listen_wave` 且 `item.mastery >= 1` 且不是重问 且 `rng.randf() < listen_chance`。
6. `q = factory.build(item, needs, listen)`，附 `q.target_skill`、`q.is_retry`，返回。

**submit_result(question, result)**：`learner.record_question(result, day)`；`history.append(...)`；`asked.append(result.char)`；若不 clean 且该字重问次数 `< max_reasks_per_session`，入重问队列 `{"char": c, "not_before": asked.size() + retry_delay}`。

**summary(extra)**：

```gdscript
{
  "won": bool, "reason": String,                 # 来自 extra（"victory" / "quit"）
  "questions": int, "clean": int, "errors": int, "judgments": int,
  "first_try_rate": float,                       # 1 - errors/judgments（无题为 -1）
  "stars": int,                                  # ≥0.9→3，≥0.6→2，否则 1
  "best_streak": int, "shots": int, "defeats": int, "seconds": int,   # 来自 extra（缺省 0）
  "chars": [ {"char","pinyin","word","errors": int, "clean": bool} ],  # 本局按首次出现顺序聚合
  "weak_skills": Array[String],                  # 本局出过错的技能，按错误数降序，最多 3
  "day": String, "sessions_today": int, "daily_target": int, "daily_done": bool   # sessions_today = 今天已记局数 + (extra.counts_as_session 为真 ? 1 : 0)
}
```
**弃局规则**：一局题数 < 3 就结束（`reason="quit"`）视为弃局：`summary.extra.counts_as_session = false`，`App.end_session` 调 `learner.record_session_end(day, seconds, false)`——只累计时长，不计入"今天第几局"。

### 4.9 `BattleController`

```gdscript
class_name BattleController extends RefCounted
var enemies: Array
var enemy_index: int = 0
var enemy_hp: int
var player_hp: int
var player_max_hp: int
var clean_streak: int = 0
var best_streak: int = 0
var shots: int = 0
var defeats: int = 0
var won: bool = false
var defeated: bool = false            # 坦克被打坏，等待修好
func _init(config: Dictionary) -> void
func current_enemy() -> Dictionary
func on_error() -> Array[Dictionary]          # 每答错一次调用
func on_question_result(result: Dictionary) -> Array[Dictionary]
func fire() -> Array[Dictionary]              # 孩子点"攻击"时调用
func retry() -> void                          # 修好坦克继续（敌人血量不变）
func is_defeated() -> bool
```

事件（返回数组，按顺序）：

| type | 字段 | 触发 |
|---|---|---|
| `player_damaged` | `amount, hp` | `on_error()`：`player_hp -= damage_per_error`（已 `defeated` 时不扣） |
| `player_defeated` | — | 扣血后 `player_hp <= 0`：置 `defeated=true`、`defeats+1` |
| `repair` | `amount, hp` | `on_question_result`：本题 clean → `clean_streak+1`；达到 `repair_every_clean_streak` 的倍数 → 回 `repair_amount`（不超过上限）并把 `clean_streak` 清零；不 clean → `clean_streak=0` |
| `enemy_hit` | `damage(=1), hp` | `fire()`：`shots+1`、`enemy_hp-1` |
| `enemy_defeated` | `enemy, last` | `enemy_hp <= 0`：`enemy_index+1` |
| `session_won` | — | 最后一个敌人被击败：`won=true` |

`best_streak` 记录 `clean_streak` 的峰值（清零前的值）。`fire()` 在 `defeated` 或 `won` 时返回 `[]`。

### 4.10 `SaveStore`

```gdscript
class_name SaveStore extends RefCounted
var path: String
func _init(path: String = "user://pinyin_save.json") -> void
func load() -> Dictionary          # 文件不存在/损坏 → {}
func save(data: Dictionary) -> bool    # 原子写：先写 path + ".tmp"，再 rename 覆盖
func erase() -> void
```

---

## 5. 服务层（自动加载）

### 5.1 `Audio`（`scripts/core/audio_manager.gd`，`extends Node`）

```gdscript
func play_sfx(sfx_name: String, volume_db: float = 0.0, pitch_jitter: float = 0.0) -> void
func play_music() -> void
func stop_music() -> void
func apply_settings(settings: Dictionary) -> void    # {"master_volume": 0..1, "music_volume": 0..1, "muted": bool}
func set_ducked(on: bool) -> void                   # 语音播放期间把音乐再压低 8 dB（见下方"闪避"）
func is_muted() -> bool                             # 供 Speech 查询
func get_master_volume() -> float                   # 供 Speech 计算语音增益
func sfx_names() -> Array[String]
```
- `_ready` 创建 6 个音效播放器（轮转复用）、1 个音乐播放器（`res://assets/audio/music/battle.ogg`，循环）；音效在 `res://assets/audio/sfx/<name>.wav`，缺失则静默跳过。
- 不建自定义总线，直接设播放器的 `volume_db`（`muted` 时音乐静音且不播语音与音效）。
- 循环音乐：若流是 `AudioStreamOggVorbis` 设 `loop = true`（import 默认即可），`AudioStreamWAV` 设 `loop_mode`。
- **混音目标**（以 RMS 近似计，必须让语音明显盖过音乐）：

| 通道 | 片段本身的电平（流水线保证） | 播放器增益 | 默认设置下的输出 |
|---|---|---|---|
| 语音（读字/提示） | **有效发声段** RMS −18 dBFS（整段约 −20，差的是首尾保留的静音），**解码后峰值 ≤ −5 dBFS** | `+2.5 dB` 再乘 `master_volume` | 有效段 RMS ≈ −16.4 dBFS，峰值 ≈ −3.4 dBFS |
| 音乐 | 峰值 −3.4 dBFS，RMS −9.6 dBFS（`battle.ogg` 实测，峰均比很小） | `linear_to_db(master_volume × music_volume)` | `music_volume` 默认 **0.12** → RMS ≈ −29 dBFS（旧默认 0.35 时是 −19.6，与旧语音一样响） |
| 音效 | 峰值 −3 dBFS | 固定 `−5 dB` 再乘 `master_volume` | 峰值 ≈ −8.9 dBFS，短促，不压语音 |

- **峰值余量怎么放**：语音的峰值上限留在文件里（−5 dBFS），播放端只加 2.5 dB，输出峰值 ≈ −3.4 dBFS。早先的方案是"文件峰值 −8 + 播放 +4 dB"（输出峰值 −4.9）：TTS 语音峰均比约 15 dB，文件要压到 −8 就得重度限峰，实测结果是多数片段 RMS 只有 −21 … −24、彼此相差 5–10 dB（一句响一句轻）。新契约下"归一到目标 → 限峰"交替迭代，实测 937 条：限峰量中位约 2 dB、95 分位约 5 dB，有效段 RMS 全部落在 −19.5 … −17.5，片段间极差 1.6 dB（字音与句子一致）；代价是输出峰值高 1.5 dB，所以音效增益从 −4 dB 降到 −5 dB。
- **峰值叠加**：最坏情况（语音峰值采样点与音效峰值采样点重合）线性相加 1.033，超出 0.3 dB；再叠上音乐峰值是 1.106，超出 0.9 dB。这只在三者峰值落在同一采样点的瞬间发生，实际几乎不会出现且听不出来，因此不建总线限幅器。若要严格不超 0 dBFS，把 `SFX_GAIN_DB` 调到 −6 以下即可（代价是音效再轻 1 dB）。

- **闪避**：`func set_ducked(on: bool) -> void`——语音播放期间音乐在原有基础上再降 8 dB（0.2 秒补间），语音结束后恢复。`Speech` 负责调用。
- **静音立即生效**：`muted` 时音乐、音效、语音三类都不出声。`App.set_setting` 在 `Audio.apply_settings` 之后调用 `Speech.on_audio_settings_changed()`；`muted` → 正在播的语音按 `stop()` 收尾，否则语音音量立即跟随新主音量。
- 设置默认值改为 `{"master_volume": 0.9, "music_volume": 0.12, "muted": false, "reduced_motion": false}`；旧存档里的 `music_volume: 0.35`（等于旧默认值）在加载时迁移为 0.12，并在存档里写 `settings_version: 2`（已带 `settings_version ≥ 2` 的不再迁移）。

### 5.2 `Speech`（`scripts/core/speech_service.gd`，`extends Node`）

```gdscript
signal finished                                   # 一段播放序列全部播完（或被 stop）时发出；被新序列顶替时旧序列不发
func has_voice() -> bool
func speak_item(item: Dictionary) -> void         # 读这个字：间隔 0.7 秒读两遍
func speak_line(key: String, fallback_text: String = "") -> void   # 读一句提示 / UI 语音
func speak_sequence(entries: Array) -> void       # 依次播放一组语音（见下）
func stop() -> void
func is_speaking() -> bool                        # 序列仍在播放（含间隔等待）时为 true
func on_audio_settings_changed() -> void          # App.set_setting 后调用：muted→按 stop() 收尾；否则音量立即跟随
```
- 语音清单 `res://assets/audio/voice/manifest.json`：`{"chars": {"ma3": "res://.../ma3.ogg"}, "lines": {"<key>": "res://.../xxx.ogg"}}`（键即 `HintBuilder` 给的 key）。
- 单个专用 `AudioStreamPlayer`。**任何新的 `speak_*` 调用都会清空尚未播放的队列并立即开始播新内容**（孩子的操作优先）。
- **读字读两遍**：`speak_item(item)` = 播字音 → 静默 0.7 秒 → 再播一遍。用"代数（generation）计数"保证旧序列的等待回调失效。
- `speak_sequence(entries)` 的每个元素：
  - `{"type": "line", "key": String, "text": String}`：一句提示；
  - `{"type": "item", "item": Dictionary, "repeat": 2, "gap": 0.7}`：字音，默认读两遍。
  典型用法：听音题 `[listen_prompt, item×2]`；声调答错 `[提示句, item×2]`；首次引导第一题 `[item×2, step_initial]`。
- **闪避**：序列开始时 `Audio.set_ducked(true)`；序列播完、被 `stop()` 或被新序列替换的间隙都要保证最终恢复 `set_ducked(false)`（新序列开始时保持 ducked）。
- **静音立即生效**：见 §5.1——`App.set_setting` 调用 `on_audio_settings_changed()`；播放中静音时语音立即按 `stop()` 收尾，未静音时正在播的语音音量立即跟随主音量。
- **播放看门狗**：进入"等 player 完成"时同时起一次性定时器 `maxf(片段时长 + 0.6, 1.0)` 秒；到点若仍是同一代的 player 等待 → 强制 `stop()` 并推进队列（防坏流 / Web 音频上下文挂起导致卡死）；`finished` 正常先到则取消看门狗。
- 播放器增益固定 `+2.5 dB`（见 §5.1 混音目标），再乘 `master_volume`。
- 找不到文件时：Web 平台用 `JavaScriptBridge` 调 `speechSynthesis`（`lang='zh-CN'`，朗读 `fallback_text`）；其他平台静默。非 Web 平台不要调用 `JavaScriptBridge`。Web 兜底时字音同样读两遍（两次 `speechSynthesis.speak()` 之间用 `setTimeout` 间隔 700ms）。

### 5.3 `App`（`scripts/core/app.gd`，`extends Node`）

```gdscript
var learner: LearnerModel
var bank: ItemBank
var save: SaveStore
var rng: RandomNumberGenerator
var config: Dictionary
var settings: Dictionary          # {"master_volume": 0.9, "music_volume": 0.12, "muted": false, "reduced_motion": false}
var session: SessionScheduler     # 不在一局中为 null
var last_summary: Dictionary
var smoke: bool
signal screen_requested(screen: String, payload: Dictionary)
func _ready() -> void
func today() -> String
func get_setting(key: String) -> Variant
func set_setting(key: String, value: Variant) -> void      # 落盘 + Audio.apply_settings + Speech.on_audio_settings_changed
func reset_progress() -> void                              # 清学习记录，保留设置
func start_session() -> void                               # 建一局，request_screen("battle")
func next_question() -> Dictionary                         # session.next_question()
func submit_result(question: Dictionary, result: Dictionary) -> void   # 记录 + 立即保存
func end_session(reason: String, extra: Dictionary = {}) -> Dictionary # 汇总、记时长、保存、跳结算页；返回 summary
func daily_progress() -> Dictionary
func request_screen(screen: String, payload: Dictionary = {}) -> void
func is_tutorial() -> bool                                 # learner.total_questions() == 0
static func load_json(path: String) -> Dictionary          # 直接尝试 FileAccess.open + JSON 解析，失败返回 {}
```
- `_ready`：解析用户参数（`--` 之后）：`--save=NAME`（存档文件 `user://NAME.json`，缺省 `pinyin_save`）、`--seed=N`、`--smoke`（隐含 `--save=smoke`、固定种子 12345、启动时清空该存档）。加载存档（`{"learner": {...}, "settings": {...}}`），把设置应用到 `Audio`。`--smoke` 时在 `_ready` 末尾 `call_deferred` 加载 `res://tests/smoke/harness.gd` 并 `add_child` 到根（文件不存在则跳过）。
- 题库用 `load("res://scripts/data/item_bank.gd")` 创建（**不要**用 `FileAccess.file_exists` 探测 `res://` 路径，见 §2 导出安全）。
- `start_session`：`learner.set_today(today)`；`session = SessionScheduler.new(bank, learner, rng, today, config)`。
- `end_session`：`extra` 合并进 `session.summary(extra)`（带上 `seconds` 与 `counts_as_session = session.question_count() >= 3`），`learner.record_session_end(today, seconds, counts_as_session)`，保存，`last_summary = summary`，`request_screen("results", summary)`。
- `daily_progress()`：`learner.daily_progress(today, config.daily_session_target)`。
