# 拼音坦克大战 · 技术规格 B：UI、画面、资源与验证

> 所有实现者（含 AI 子 Agent）的技术契约之二。本篇覆盖：主题与字体、UI 组件、画面切换、四个画面的布局规格、资源清单与流水线、测试与验证、导出。
> 数据/逻辑/服务契约见 [TECH_SPEC_A.md](./TECH_SPEC_A.md)。设计意图见 [DESIGN.md](./DESIGN.md)。
> 引擎 **Godot 4.7.2**，GDScript 2，GL Compatibility，设计分辨率 1280×720，拉伸 `canvas_items` + `expand`（4:3 平板下画面高度变成 960，**所有布局必须能在 1280×720 与 1280×960 下都不重叠、不超出**）。

---

## 1. 文件归属

```
scripts/ui/app_theme.gd        class_name AppTheme        主题与字体（静态）
scripts/ui/ui_icons.gd         class_name UiIcons         像素图标加载（静态）
scripts/ui/sky_background.gd   class_name SkyBackground   天空+远城+地面+云 的通用背景
scripts/ui/icon_button.gd      class_name IconButton      圆形木底图标按钮
scripts/ui/hold_button.gd      class_name HoldButton      长按才生效的按钮（家长入口）
scripts/ui/option_group.gd     class_name OptionGroup     一列"标题 + 2×2 选项"
scripts/ui/tone_mark_card.gd   class_name ToneMarkCard    标调卡片
scripts/ui/feedback_banner.gd  class_name FeedbackBanner  一句话反馈条
scripts/ui/char_bubble.gd      class_name CharBubble      怪物"说"出的汉字气泡
scripts/ui/hp_bar.gd           class_name HpBar           像素风血条
scripts/ui/star_row.gd         class_name StarRow         三颗星
scripts/screens/base_screen.gd class_name BaseScreen      画面基类（带背景）
scripts/screens/title_screen.gd      class_name TitleScreen
scripts/screens/battle_screen.gd     class_name BattleScreen
scripts/screens/results_screen.gd    class_name ResultsScreen
scripts/screens/parent_screen.gd     class_name ParentScreen
scripts/battle/stage.gd        class_name BattleStage     战斗舞台（背景、演员、特效、HUD）
scripts/battle/answer_panel.gd class_name AnswerPanel     下半屏答题面板
scripts/main.gd                                          挂在 scenes/main.tscn 根
scenes/main.tscn                                          根 Control "Main"
tests/ui/kit_preview.gd                                UI 组件预览（截图用）
tests/ui/shell_preview.gd                              炮弹演出预览（普通 / 完美暴击 / 减少动态逐帧分镜截图）
tests/smoke/harness.gd                                 冒烟测试驱动
assets/**                                               资源流水线产物
tools/*.py, tools/build_all.py                         Python 资源流水线
```

---

## 2. 主题与字体（`AppTheme`）

```gdscript
class_name AppTheme extends RefCounted
static func build_theme() -> Theme
static func font_ui() -> Font       # res://assets/fonts/ui_bold.ttf  （拼音字母 + 界面中文，微软雅黑 Bold 子集；Noto Sans SC 为备选）
static func font_kai() -> Font      # res://assets/fonts/kai.ttf      （楷体，只用于"要拼的汉字"和字卡；用 FontVariation 加 0.4 的字重，屏幕上更醒目）
static func font_title() -> Font    # res://assets/fonts/title.ttf    （华文琥珀，只用于大标题和大按钮）
static func color(name: String) -> Color
```
字体文件缺失时回退为 `ThemeDB.fallback_font`，不能崩溃。

**色板**（`C` 常量，键名固定）：

| 键 | 值 | 用途 |
|---|---|---|
| `sky_top` `sky_bottom` | `#4aa3f0` `#9ad4fb` | 天空 |
| `grass` `grass_dark` | `#6fbf44` `#4f9a2e` | 草地 |
| `dirt` `dirt_dark` `#8a5a2b` `#5f3d1c` | 泥土 |
| `cream` `cream_pressed` | `#f7e9c8` `#e9d6ac` | 选项/卡片底色 |
| `brown` | `#6b4423` | 边框 |
| `ink` | `#4a2e14` | 深色文字/调号 |
| `orange` `orange_dark` | `#f5a623` `#c97f0c` | 主按钮、强调 |
| `red` `green` `gold` | `#d9453b` `#4caf50` `#ffc107` | 错/对/星 |
| `white` | `#fffaf0` | 浅色文字 |
| `panel_dark` | `rgba(59,36,18,0.82)` | 半透明深色面板 |
| `blue_hp` `yellow_hp` `red_hp` | `#5ec13a` `#f5c518` `#e53935` | 血条 |

**风格**：厚底圆角矩形（圆角 10，边框 3px `brown`，底部 4px 同色阴影做"方块感"）；按下 = 去阴影、内容下移 4px；禁用 = 透明度 0.55。文字描边用主题的 `font_outline_color` + `outline_size`。

**主题项**（`build_theme()` 必须设置）：

| 类型（均为 variation） | 基类 | 字体/字号 | 样式 |
|---|---|---|---|
| `Button`（基类默认） | Button | ui 28，`ink` | 奶油底 |
| `SecondaryButton` | Button | ui 30，`ink` | 奶油底 |
| `PrimaryButton` | Button | title 40，`white` + 描边 `ink` 6 | 橙底 |
| `AttackButton` | Button | title 48，`white` + 描边 `ink` 8 | 橙底，更大圆角 14 |
| `OptionTile` | Button | **pinyin**（字号由组件按内容设置），`ink` | 奶油底 |
| `IconButton` | Button | — | 圆形木底 `#8a5a2b`，边框 `#4a2e14` |
| `Label`（基类默认） | Label | ui 26，`ink` | — |
| `OutlineLabel` | Label | ui 26，`white` + 描边 `ink` 6 | 用于天空/泥土上的文字 |
| `InkLabel` | Label | ui 26，`ink` | |
| `MutedLabel` | Label | ui 22，`ink` 透明度 0.7 | |
| `TitleLabel` | Label | title，`white` + 描边 `ink` 8 | 大标题 |
| `PinyinLabel` | Label | pinyin 32，`ink` | |
| `HanziLabel` | Label | kai，`ink` | |
| `DarkPanel` | PanelContainer | — | `panel_dark` 底、圆角 14、边框 2px `brown` |

---

## 3. UI 组件契约

通用：全部是**代码建树**的 `Control`；都有 `setup()`（建子节点）且可被 `reset_state()` 复位；尺寸来自 `custom_minimum_size`；**任何资源缺失都要降级显示**（图标缺失画简单形状、字体缺失用默认字体），不得报错中断。

### 3.1 `UiIcons`
```gdscript
class_name UiIcons extends RefCounted
const NAMES := ["speaker_on","speaker_off","home","parent","check","cross","star_on","star_off","ear","eye","cannon","heart","replay","bulb","arrow_back"]
static func get_icon(icon_name: String) -> Texture2D     # res://assets/ui/icons/<name>.png，缺失返回 null
```

### 3.2 `SkyBackground`
```gdscript
class_name SkyBackground extends Control
func setup(ground_height: int, with_city: bool = true, with_trees: bool = true) -> void
func set_reduced_motion(reduced: bool) -> void
func ground_top_y() -> float
```
绘制顺序：天空（`sky_top`→`sky_bottom` 的**分层色带**，每带 24px，像素感）→ 远城剪影 `city.png`（贴在草地上沿）→ 云 `cloud_1/2.png` 缓慢横漂（减少动态时静止）→ 草地/泥土条 `grass_side.png`（高 `ground_height`）→ 方块树（`leaf.png` + `log.png`）与草丛花（`tuft_1/2`、`flower_red/yellow`）。

### 3.3 `IconButton`
```gdscript
class_name IconButton extends Button
func setup(icon_name: String, side: int = 56) -> void
func set_icon_name(icon_name: String) -> void
```

### 3.4 `HoldButton`
```gdscript
class_name HoldButton extends Button
signal hold_completed
var hold_seconds: float = 1.5
func setup(text: String, icon_name: String = "") -> void
```
按下开始计时，按满 `hold_seconds` 发 `hold_completed`（按住期间在按钮上画进度条）；提前松开取消。普通点击**不**触发 `pressed` 的业务（不要连 `pressed`）。

### 3.5 `OptionGroup`
```gdscript
class_name OptionGroup extends VBoxContainer
signal option_pressed(value: Variant)
func setup(title: String, options: Array = [], tone_mode: bool = false) -> void
func set_title(title: String) -> void
func set_options(options: Array) -> void        # 重建 2×2 瓦片；不足 4 个留空格
func set_step_number(n: int) -> void            # 0 = 不显示；≥1 在标题左侧画带数字的圆圈
func set_active(active: bool) -> void           # 当前步骤：外框高亮（橙）+ 标题变亮；非当前步骤整体 modulate 0.70
func mark_wrong(value: Variant) -> void         # 显示 ✗（cross 图标）、底色偏红、禁用
func mark_correct(value: Variant) -> void       # 显示 ✓（check 图标）、底色偏绿
func pulse_correct(value: Variant) -> void      # level 2 提示后：正确项放大 1.0↔1.08 轻跳 3 次（减少动态时只加一圈金边）
func set_interactive(on: bool) -> void          # 关闭时全部瓦片禁用
func reset_state() -> void
```
- 选项文字字号：1 字符 64，2 字符 56，3 字符 46，4 字符 40（按显示字符串长度）。
- `value == ""` 显示为"无声母"（ui 字体 30）。
- `tone_mode`：选项为 `1..4`，每格上部画**大调号**、下部写"一声/二声/三声/四声"（ui 22）。调号用 `draw_line`/`draw_polyline` 画粗线（宽 7，圆头，颜色 `ink`）：一声横线；二声左下→右上；三声 V 形（下→上）；四声左上→右下。**不要**依赖字体的调号字形。
- 瓦片最小尺寸 142×70。

### 3.6 `ToneMarkCard`
```gdscript
class_name ToneMarkCard extends Control
signal letter_tapped(letter_index: int)
func setup() -> void
func set_letters(letters: Array[String], placeholders: int) -> void   # 已确定的字母 + 还没选的占位下划线个数
func set_tone(tone: int) -> void            # 0 = 无；调号浮动显示在音节上方居中，缓慢上下浮动
func show_placed(marked_text: String) -> void   # 调号落到正确字母上：显示带调拼音（字体字形，如 mǎ）并弹一下
func reject_placement() -> void             # 放错：调号抖动后回位
func set_active(active: bool) -> void
func set_interactive(on: bool) -> void
func reset_state() -> void
```
- 卡片 296×148：奶油底、棕边、圆角 12；内部画**四线格**（三条虚线：顶线 y=48、中线 y=82、基线 y=116，浅棕）。浮动调号小圆片的中心 y=33（缓慢上下浮动 ±4），完整落在卡片内。
- 字母用 pinyin 字体 84px、`ink` 色，逐字母测宽居中排列；每个字母的横向范围就是一个触控区（整卡高度都可点）。
- **点选优先**：点到某字母就发 `letter_tapped(index)`。**同时支持拖拽**：按在浮动的调号上可拖动，松手时落在哪个字母上就发哪个 `letter_tapped`；松手在字母之外则回位。手指/鼠标按下都要立即响应，不依赖悬停。
- 调号图形同 3.5 的画法（宽 9）。放好后显示的带调字母**用字体字形**（`set_letters` 里的字母换成带调字母后整串重绘）。

### 3.7 `FeedbackBanner`
```gdscript
class_name FeedbackBanner extends PanelContainer
signal replay_pressed
func setup() -> void
func show_message(text: String, kind: String) -> void     # kind: "info"|"hint"|"wrong"|"correct"|"praise"
func set_replay_visible(visible: bool) -> void
```
高 50：左侧图标（info=bulb、hint=bulb、wrong=cross、correct=check、praise=star_on）+ 一行文字（最多两行，自动换行，ui 26，白字）。`kind` 决定底色：info=`panel_dark`，hint=深棕偏蓝，wrong=暗红，correct/praise=暗绿。右侧有"重听"小喇叭（`IconButton` 44px，`speaker_on`）。

### 3.8 `CharBubble`
```gdscript
class_name CharBubble extends Control
signal replay_pressed
signal reveal_pressed
func setup() -> void
func show_char(char: String) -> void
func set_hidden_char(hidden: bool) -> void      # 听音题：显示大"？"和耳朵图标，右下角出现「看字」小按钮
func show_pinyin(pinyin: String) -> void        # 在汉字下方显示拼音（答对开炮后短暂出现）
func reset_state() -> void
```
- 168×168 的奶油色对话气泡 + 指向右下（敌人）的小尾巴，棕边圆角 14。
- 汉字用 **kai 字体 120px**、`ink`。左下角 48px 喇叭按钮（`IconButton`），**永远可见**（听音题时更大更醒目）。

### 3.9 `HpBar`
```gdscript
class_name HpBar extends Control
func setup(label: String = "") -> void
func set_value(value: int, max_value: int) -> void     # 带补间动画；颜色：>50% 绿，>25% 黄，否则红
func set_label(label: String) -> void                  # 画在血条左侧/上方
```
高 28：深色底 + 3px 边框 + 分段刻度（每 20%）+ 右侧 "80/100" 小字（OutlineLabel 18）。

### 3.10 `StarRow`
```gdscript
class_name StarRow extends Control
func setup(count: int = 3) -> void
func set_filled(n: int) -> void            # 点亮的星依次弹出（减少动态时直接显示）
```
星星用 `draw_polygon` 画五角星，单颗 56px，亮=`gold` + `ink` 描边，暗=灰棕。

### 3.11 `BaseScreen`
```gdscript
class_name BaseScreen extends Control
var background: SkyBackground
func _ready() -> void                                   # 全屏锚点、建背景、淡入 0.25s
func make_background(ground_height: int, with_city: bool, with_trees: bool) -> SkyBackground
func open(payload: Dictionary) -> void                  # 由 Main 在 add_child 后调用；子类覆盖
func reduced_motion() -> bool                           # App.get_setting("reduced_motion")
```

---

## 4. `Main` 与画面切换（`scripts/main.gd` + `scenes/main.tscn`）

```gdscript
extends Control   # 挂在 scenes/main.tscn 的根节点 "Main"（全屏锚点）
const SCREENS := {
    "title": "res://scripts/screens/title_screen.gd",
    "battle": "res://scripts/screens/battle_screen.gd",
    "results": "res://scripts/screens/results_screen.gd",
    "parent": "res://scripts/screens/parent_screen.gd",
}
var current: Control
func _ready() -> void       # get_window().theme = AppTheme.build_theme(); 连接 App.screen_requested; _show("title", {})
func _show(screen: String, payload: Dictionary) -> void
    # 旧画面 queue_free（立即 remove_child）；load(SCREENS[screen]).new()；add_child；有 open() 就调用
```
`scenes/main.tscn` 只需要根节点 `Control`（`anchor_right = 1`，`anchor_bottom = 1`）并挂上脚本。

画面名：`title`、`battle`、`results`、`parent`。

---

## 5. 画面规格

### 5.1 标题画面 `TitleScreen`

- 背景：`SkyBackground`，地面高 120，有远城和树。
- 角色装饰（精灵存在才画；全部以**底边中点**站在地面上）：坦克 `tank_idle` 在 x=190，宽 250；英雄 `hero_idle` 在 x=345，高 190；右侧怪物群共 8 只（`TitleScreen.MONSTER_CROWD`，从左到右：幽灵小剑客、骷髅弓箭手、史莱姆、洞穴蜘蛛、僵尸王、溺尸、小蝠龙、烈焰人），从 x≈530 到右缘错落排开，后排/悬浮的怪抬高并缩小；最左几只头顶保持 y ≥ 412，不压今日进度文字；并按实际宽高比保证**最右边缘 ≤ 1272**（超出则等比缩小/左移）。坦克不做上下浮动，底边中点在草地上沿 + 4px，履带下方画一个柔和的椭圆接触阴影（宽约为坦克显示宽度的 72%、高 12–14px、深色半透明、跟随坦克位移、绘制在坦克之下）。**角色循环"打个小回合"**（不出声、不分胜负；减少动态时全部静止）：标题淡入 1s 后开始，每 1.9s 一回合，按步长 5 轮流打 8 只怪（相邻回合不相邻），不出声、不分胜负；坦克换 `tank_fire` + 像素炮口焰 + 后坐 10px，炮弹（带火花尾焰）0.35s 飞到怪物身上；怪物换 `_hurt` + 亮闪 + 后退 14px 回位；0.65s 后它换 `_attack`、前扑 40px 并投掷物（石块 / TNT / 火球）飞向坦克，坦克红闪，双方回 `_idle`。弹道在 y≈490，低于今日进度文字。
- 标题："拼音坦克大战"（`TitleLabel` 104px，`gold`，描边 `ink` 10），居中，y=70。
- 副标题："看字拼拼音，开炮打怪物！"（`OutlineLabel` 30），y=190。
- **开始战斗** 按钮（`AttackButton`，400×92），居中，y=270 → `App.start_session()`。
- 今日进度（`OutlineLabel` 26），居中，y=380：`今日 第 1/2 局 · 已练 3 分钟`；已完成时 `今日目标完成！可以再练一局，也可以休息啦`。
- 底部一行（距底边 ≥ 24px，居中）：喇叭开关（`IconButton` 64，`speaker_on/speaker_off`）+ **家长**（`HoldButton`，文字"家长（长按）"，220×60）→ `App.request_screen("parent", {"back": "title"})`。
- 第一次进入时自动播放一句语音 `ui|listen_prompt`？**不**——标题页不自动说话，保持安静。

### 5.2 战斗画面 `BattleScreen`

```gdscript
class_name BattleScreen extends Control
var stage: BattleStage
var panel: AnswerPanel
var flow: QuestionFlow
var battle: BattleController
func open(payload: Dictionary) -> void
# —— 自动化/冒烟测试用 ——
func current_question() -> Dictionary
func current_step() -> String
func act_choose(value: Variant) -> Dictionary     # 等同点选项
func act_place_mark(letter_index: int) -> Dictionary
func act_attack() -> void
func act_replay() -> void
func act_reveal() -> void
func is_busy() -> bool
```

**布局（设计像素，以 1280×720 为基准）**

| 区域 | 位置 |
|---|---|
| 舞台 `BattleStage` | 顶到 `屏幕高 − 330`，全宽；地面条高 46 贴在舞台底部 |
| 坦克 | 底边中点 (290, 地面上沿 + 6)，显示宽 280，**朝右** |
| 敌人 | 底边中点 (990, 地面上沿 + 6)，显示高 290（blaze 310） |
| 敌人血条 | (490, 14, 300, 28)；左侧 `OutlineLabel` 右对齐："第 1/3 关 · 僵尸王" |
| 玩家血条 | (88, 44, 220, 28)，标签"坦克"（与"第 N/M 关"标签分两行，避免相撞） |
| 主页按钮 | `IconButton("home")` (20, 14, 56) |
| 静音按钮 | `IconButton("speaker_on"/"speaker_off")` (1204, 14, 56) |
| 汉字气泡 `CharBubble` | 居中 x=640，y=58，168×168 |
| 浮动文字 | 敌人头顶上方 |

**答题面板 `AnswerPanel`**（底部 330px，泥土贴图 `dirt.png` 平铺、整体 modulate 0.9，顶部 4px 亮棕描边）

| 元素 | 位置（相对面板左上角） |
|---|---|
| `FeedbackBanner` | (24, 8, 1232, 50) |
| 四列 `OptionGroup`/`ToneMarkCard` | y=66 起；每列宽 296，间距 16，整体水平居中（宽屏时四列等分多余宽度）；标题行高 36，瓦片 142×70，行距 8 |
| 攻击按钮 | 居中，280×60，底边距 14 |

四列内容随题型变化（列 3 恒为"选声调"，列 4 恒为 `ToneMarkCard`）：

| 题型 | 列 1 | 列 2 |
|---|---|---|
| 普通两拼 | 选声母 | 选韵母 |
| 三拼 | 选声母 | 先"选介母"（3 格 i/u/ü），选对后**同列**切换为"选韵母"（4 格） |
| 整体认读 | 整体认读（整体音节选项） | 静态说明卡："整体认读 · 不用拼"（非交互） |
| 零声母 | 选声母（含"无声母"） | 选韵母 |

```gdscript
class_name AnswerPanel extends Control
signal option_pressed(step: String, value: Variant)
signal letter_tapped(letter_index: int)
signal attack_pressed
signal replay_pressed
const PANEL_HEIGHT := 330
func setup() -> void
func setup_question(question: Dictionary) -> void
func apply_snapshot(snapshot: Dictionary, hint_text: String = "", hint_kind: String = "info") -> void
func show_feedback(text: String, kind: String) -> void
func set_replay_visible(show: bool) -> void
func set_busy(busy: bool) -> void            # 开炮/换怪期间整面板不可点
func set_reduced_motion(reduced: bool) -> void
```
- 当前步骤所在的列高亮（`set_active(true)` + 步骤序号圆圈），之后的列 `modulate 0.70` 且不可点，已完成的列显示 ✓。
- 反馈条默认文案随步骤：`选出声母` / `选出介母` / `选出韵母` / `选出整体认读音节` / `选出声调` / `把调号点到字母上`；标调完成后：`拼对啦！点「攻击」开炮`。
- 攻击按钮：`ready_to_fire` 之前禁用；之后启用并**缓慢**脉动（1.0↔1.04，减少动态时静止 + 金边）。
- 面板里的"重听"喇叭重播本题最近一次提示类朗读（整段序列，见下文"重播规则"）。

**交互流程（每次只做一个判断）**

1. 出题：`q = App.next_question()`；`flow.start(q)`；舞台显示汉字（听音题隐藏）并自动读字音（两遍）；面板 `setup_question`。普通题 `Speech.speak_item(item)`；听音题 `Speech.speak_sequence([{line: ui|listen_prompt}, {item ×2}])`——提示句播完自动接字音。
2. 点选项 → `flow.choose(v)`：
   - `ignored` → 无反应；
   - 答对：瓦片 ✓、播放 `correct`、面板推进到下一步；最后一步（标调）完成 → `ready_to_fire`；
   - 答错：瓦片 ✗ 禁用；反馈条显示 `hint.text`（kind=hint）；朗读提示——声调步骤答错用 `Speech.speak_sequence([{line: hint}, {item ×2}])`（提示句播完自动重读字音），其他步骤用 `Speech.speak_line(hint.key, hint.speech)`；`battle.on_error()` 的事件交给舞台播放（敌人反击 → 坦克掉血）；若出现 `player_defeated` → 弹出**修坦克**覆盖层（见下）。
3. 点"攻击" → `battle.fire()` 的事件交给舞台：`stage.play_fire()`；**命中瞬间**（`fire_impacted`）就把下一题准备好并显示（不等待爆炸结束），浮出该字拼音（`mǎ!`）。
4. `enemy_defeated` → `stage.play_enemy_defeated()` → 完成后 `play_enemy_enter()`（关卡横幅"第 2 关 · TNT 傀儡"）；`session_won` → `App.end_session("victory", extra)`。
5. 每题结束都 `App.submit_result(q, flow.result())`。

**修坦克覆盖层**（`player_defeated`）：半透明深色遮罩 + 文案"坦克被击坏了！修一修，再来一次。"（不责备）+ 一个大按钮"修好坦克，继续"（`PrimaryButton` 360×88）。点击 → `battle.retry()`、`stage.play_repair()`、继续当前这道题（当前步骤不变，提示仍在）。

**主页按钮**：弹出确认层"要结束这一局吗？"（`继续战斗` / `回家`）。"回家" → `App.end_session("quit", extra)`（照常进入结算页，记录已完成的题）。

**自动化 API**：`act_choose` / `act_place_mark` / `act_attack` / `act_replay` / `act_reveal` 必须与真实点击走**同一个**内部函数，供冒烟测试驱动；`is_busy()` 在开炮/换怪动画/修坦克层期间为 true。测试钩子：`debug_set_player_hp(hp)`、`debug_set_enemy_hp(hp)`、`debug_load_question(char, listen=false)`（用 `QuestionFactory` 给指定字出题并走与真实出题相同的展示路径）；成员 `repair_overlay`、`repair_button` 供冒烟真实点击；`AnswerPanel.debug_tap_point(step, value)` 返回瓦片（标调步骤为字母）的全局坐标中心；`BattleStage.reveal_button()` 暴露"看字"按钮。

**重播规则**：汉字气泡上的喇叭**永远重播这个字的读音**（听音可重播、不扣分）；反馈条上的"重听"喇叭重播**本题最近一次提示类朗读的整段序列**（记录的是 `speech_plan` 给出的 entries：听音题 = 听题提示 + 字音两遍，声调答错后 = 提示句 + 字音两遍，引导步骤 = 步骤提示；气泡喇叭重读字音不改变这份记录），本题还没有提示类朗读时重播字音；换题时清空记录。

**首次引导**：只对"第一次玩的第 1 题"生效（`App.is_tutorial()` 在该题开始时为真；该题提交后关闭）。每个新步骤朗读 `ui|step_<step>`；本题**第一个步骤**的提示排在字音之后：`Speech.speak_sequence([{item ×2}, {line: ui|step_<step>}])`。

**朗读时序规则**：`BattleScreen` **禁止**用 `get_tree().create_timer()` 延迟或排队朗读（听题提示、教程步骤提示、声调答错重读都曾靠定时器猜时长，提示会被下一句切断或盖掉字音）。语音的先后顺序一律用 `Speech.speak_sequence` 表达；只换单句时才用 `speak_line` / `speak_item`。孩子的操作（点喇叭、作答）会直接发起新的 `speak_*`，按 §5.2-A 契约清空未播队列。

### 5.3 舞台 `BattleStage`

```gdscript
class_name BattleStage extends Control
signal fire_impacted
signal attack_anim_done
signal defeat_anim_done
signal enter_anim_done
signal home_pressed
signal mute_pressed
func setup() -> void
func set_reduced_motion(reduced: bool) -> void
func set_wave(index: int, total: int, enemy_name: String) -> void
func set_enemy_hp(hp: int, max_hp: int) -> void
func set_player_hp(hp: int, max_hp: int) -> void
func show_question(item: Dictionary, listen: bool) -> void
func set_char_hidden(hidden: bool) -> void
func show_pinyin(pinyin: String) -> void
func play_fire(clean := false, finisher := false) -> void   # 普通 / 完美暴击 / 终结技，见下文"炮弹演出"
func play_enemy_attack() -> void
func play_enemy_defeated() -> void
func play_enemy_enter() -> void
func play_player_defeated() -> void
func play_repair() -> void
func show_float_text(text: String, kind: String) -> void     # kind: "combo"|"perfect"|"repair"|"pinyin"|"wave"
```
内部持有 `CharBubble`（转发 `replay_pressed`/`reveal_pressed`）、`HpBar`×2、主页/静音按钮。

**弹道规则**：炮弹与敌人投掷物**不得穿过汉字气泡**——不做上拱弧线。

- **炮弹**（按弹体中心锚定，`ActorView.set_center_anchored`）：命中点取敌人身体朝坦克一侧约 1/5 身宽处（碰到身体就炸，不穿到正中）；个子高的敌人不瞄正中——命中点最多低于炮口水平线 14px，弹道走平。没被气泡挡住时走直线或轻微下坠（6px）。直线弹道被气泡挡住时，压到"弹体中心 ≥ 气泡底边线（`气泡.y + 气泡高度 + 6`）+ 余量（10px，弹体越大余量越大）"再从下方通过：下坠量乘一个平滑窗口（出膛后约 150px 内压下去、气泡横向范围两端各让出半个弹长并保持、临靶前回平），**全程连续、不跳变**。逐帧推进是出膛快、临靶略减速（1.3 → 0.7 倍平均速度），弹体朝向弹道切线。见 `test_shell_trajectory`。
- **敌人投掷物**：直线，并在气泡的横向范围内强制压到气泡底边以下。

**炮弹演出**（`play_fire(clean, finisher)`，三档）：

| 档位 | 出膛 | 飞行 | 命中 |
|---|---|---|---|
| 普通 | 像素炮口焰（白核 + 金十字 + 橙斜刺，朝炮管方向更长）+ 硝烟 + 后坐 10px + 车体后仰 ≤1.3° + 轻震 2px | 出膛瞬间沿弹道拉长再回弹；火花尾焰（亮黄→橙的方块，按走过的距离等距落点，画在炮弹之下）+ 少量烟团 | 闪光星 + 回溅火花（朝回程方向）+ 方块碎屑（敌人调色板颜色）；敌人闪白后仰 |
| 完美暴击 | 蓄力 0.16s → 更大更金的炮口焰 + 硝烟 + 后坐 16px + 轻震 3px | 金色炮弹 ×1.45 + 更粗的金色尾焰 | **顿帧 0.07s**（闪光星 + 敌人亮白定格）→ 冲击波环 + 碎屑 + 火花 + 强震屏 10px |
| 终结技 | 不飞炮弹（蓄力光球 + 光束 / 流星 / 天雷 / 光柱 + 大爆炸） | — | — |

尾焰 / 火花 / 硝烟都是手写管理的方块（`BattleStage.PixelBits` / `ShellTrail`，一个节点一次 `_draw`），不用 `CPUParticles2D`。**减少动态**时：无硝烟、无震屏、无后仰、无顿帧，尾焰只留稀疏亮焰，火花减半。

**动画时长预算**（"动画不能挤占答题时间"）：

| 动画 | 时长 | 备注 |
|---|---|---|
| 开炮到命中 | 0.35s | 炮口焰 + 硝烟 + 炮弹（尾焰、朝向弹道）+ 命中（闪光星 + 回溅火花 + 方块碎屑，敌人调色板颜色）；完美暴击另有 0.16s 蓄力前摇与 0.07s 命中顿帧 |
| 敌人受击 | 0.25s | 闪白 + 后仰 + 轻微屏幕震动（≤6px，减少动态时无） |
| 敌人反击 | 0.55s | 扑击 + 投掷物（僵尸：石块 `rock`；TNT：`tnt_block`；烈焰人：`fireball`）→ 坦克受击抖动 |
| 敌人倒地 | 1.1s | 碎块爆散 + 倒地贴图 |
| 新敌人入场 | 0.7s | 从右侧滑入 + 关卡横幅停留 1.2s |
| 坦克被毁/修复 | 0.6s | 冒烟 / 金色闪光 |

所有特效都在舞台区域内，**不得覆盖答题面板**；不使用每秒 3 次以上的闪烁。

### 5.4 结算画面 `ResultsScreen`

`open(payload)` 的 `payload` 即 `SessionScheduler.summary()`。竖向 `VBoxContainer`（全屏，左右边距 48，上 24 下 24）：

1. 标题：`won` → "胜利！"，否则 "本局结束"（`TitleLabel` 84，`gold`）。
2. `StarRow`（居中）。
3. 统计面板（`DarkPanel`，900×96 居中）：四格——`拼读 N 字`、`一次答对率 X%`（无数据时 `--`）、`最高连击 N`、`用时 M:SS`（数字 title 40 金色，说明 ui 22 白色）。
4. "今天的字"小标题（`OutlineLabel` 30）+ 提示"点一点，再读一读"（`OutlineLabel` 22）。
5. 字卡网格（`ScrollContainer` 占满剩余高度；`GridContainer` 每行 10 列）：每张 96×96 奶油圆角卡——汉字（kai 52）+ 拼音（pinyin 22）；本题有错的字用橙色边框并在右上角画 `✗N`。点卡片 → `Speech.speak_item()`。
6. 若 `daily_done`：金色缎带文字"今日目标完成！"(OutlineLabel 30)。
7. 底部按钮行：`再来一局`（`PrimaryButton` 280×72 → `App.start_session()`）、`回家`（`SecondaryButton` 280×72 → `App.request_screen("title")`）、`家长报告`（`SecondaryButton` 220×72 → `App.request_screen("parent", {"back": "results"})`）。

### 5.5 家长画面 `ParentScreen`

`open({"back": "title"|"results"})`。深色半透明遮罩盖在背景上；`ScrollContainer` 全屏（边距 24），内容宽 = 屏宽 − 48：

1. 顶栏：`家长报告`（TitleLabel 56）+ 右侧 `返回`（SecondaryButton 160×60）→ 回到 `back`（results 时带 `App.last_summary`）。
2. **三行总结**（DarkPanel）：三组"小标题（ui 24 金色）+ 正文（ui 26 白色，自动换行）"：
   - 今天练了什么 → `lines.today`
   - 最弱在哪 → `lines.weakest`
   - 明天练什么 → `lines.tomorrow`
3. **六项能力**（DarkPanel，只列六个目标技能，`other` 不单列）：每技能一行——中文名（ui 26）| 一次答对率条（自绘，宽 ≥ 屏宽 25%）| `Z% · N 次`（ui 22）| 状态：`已掌握` / `要加强`（<60%）/ `练习中` / `还没练`。
4. **最近 7 天**（DarkPanel）：7 根竖条（题数）+ 日期（`MM-DD`）。
5. **最近错字**（DarkPanel，今天+昨天）：每行——汉字（kai 44）拼音（pinyin 24）| 说明 `声母：选了 s，应为 sh · 平翘舌 ×3` | 喇叭按钮。
6. **明天的复习清单**（DarkPanel）：汉字+拼音字卡横排。
7. **设置**（DarkPanel）：
   - 音量（`HSlider` 0..1 步长 0.05）→ `App.set_setting("master_volume", v)`
   - 音乐音量（`HSlider` 0..1 步长 0.01，默认 0.12 不在 0.05 刻度上）→ `music_volume`
   - 静音（切换按钮，文字"静音：关/开"）→ `muted`
   - 减少动态效果（切换按钮）→ `reduced_motion`
   - `清除学习记录`（SecondaryButton，红字）→ 二次确认层"确定清除全部学习记录吗？"（`取消` / `确定清除`）→ `App.reset_progress()`。

---

## 6. 资源清单与流水线

原始素材在 `docs/UI素材/`（**不要修改、不要移入 `assets/`**；该目录被 Godot 忽略）。流水线脚本放 `tools/`，产物放 `assets/`，入口 `python tools/build_all.py`（可加 `--only sprites|textures|icons|fonts|audio|voice`）。

### 6.1 精灵 `assets/sprites/`（全部透明 PNG，裁掉多余透明边）

| 输出 | 源文件（相对 `docs/UI素材/`） | 说明 |
|---|---|---|
| `tank_idle.png` | `受击动画/图片(3).png` | 朝右、炮管水平。**去掉炮口火焰和星星**（只保留车体连通域；擦除炮口右侧 `x > 炮口绿色方块右缘` 的全部像素） |
| `tank_fire.png` | `受击动画/图片(3).png` | 同一姿势，保留炮口火焰，去掉星星 |
| `tank_dead.png` | `受击动画/图片(4).png` | 报废坦克（朝右） |
| `zombie_king_idle.png` | `图片(41).jpg` | 红眼站立 |
| `zombie_king_attack.png` | `受击动画/图片(8).jpg` | 前扑挥臂（朝左，面向玩家） |
| `zombie_king_hurt.png` | `受击动画/图片(9).jpg` | 王冠飞起 |
| `zombie_king_dead.png` | `图片(48).jpg` | 倒地 |
| `tnt_golem_idle.png` | `图片(39).jpg` | 站立 |
| `tnt_golem_attack.png` | `受击动画/图片(12).jpg` | 出拳（拳朝左） |
| `tnt_golem_hurt.png` | `受击动画/图片(11).jpg` | 后仰 |
| `tnt_golem_dead.png` | `图片(8).jpg` | 碎成方块 |
| `<id>_idle/attack/hurt/power/dead.png`（18 只新怪） | `新增怪物动画图.jpg` | 20 行 × 7 列动画总表，一行一只怪；取第 1/3/4/5/7 列。同一只怪各帧共用一个裁剪窗口（同尺度、同底边、同左右位置）。朝右的 6 只（骷髅弓箭手、史莱姆、蜗牛、唤魔师、冰霜祭司、僵尸兵）整行镜像。只重建这部分：`python tools/build_sprites.py --sheet-only` |
| `arrow/bone/web/ice_shard/axe/magic_orb/slime_ball/water_ball.png` | 程序生成 | 新怪的投掷物（48×48） |
| `blaze_idle.png` | `图片(21).jpg` | 站立 |
| `blaze_attack.png` | `受击动画/图片(7).jpg` | 出拳 |
| `blaze_hurt.png` | `图片(46).jpg` | 张臂后仰 |
| `blaze_dead.png` | `受击动画/图片(10).jpg` | 崩解 |
| `blaze_power.png` | `图片(14).jpg` | 火球环绕（Boss 登场用） |
| `hero_idle.png` | `图片(16).jpg` | 钻石甲战士 |
| `hero_hurt.png` | `受击动画/图片(6).jpg` | 受击 |
| `zombie_kid_cheer.png` | `受击动画/图片.png` | 小僵尸欢呼 |
| `zombie_kid_hurt.png` | `受击动画/图片.jpg` | 小僵尸受挫 |

- 尺寸：敌人高度上限 600px；坦克宽度上限 720px；用 LANCZOS 缩小。
- 另外程序生成：`shell.png`（炮弹，朝右，68×32：尖锥金弹头 + 铜弹带 + 钢弹体 + 收口弹尾，1 格深色描边；运行时显示 68 宽、按中心锚定、最近邻过滤）、`tnt_block.png`（64×64）、`fireball.png`（48×48）、`rock.png`（48×48）、`particle_square.png`（8×8 白色，运行时染色）。
- 同时输出 `assets/sprites/sprites.json`：每个精灵 `{ "w", "h", "anchors": { "muzzle": [0.93, 0.42], "hand": [0.2, 0.45], "body": [0.5, 0.5] } }`（归一化坐标；坦克给 `muzzle`，敌人给 `hand`，全部给 `body`）。

**抠图规则**：
1. **白底 JPG**：从四边泛洪，先把接近纯白（min(R,G,B) ≥ 225）的像素置透明；再把**与背景相连、位于图像下部 35%** 的浅灰阴影（饱和度 < 0.10 且 170 ≤ 亮度 < 225）置透明。字内白色被深色描边包住，不会漏。
2. **真透明 PNG**（`受击动画` 里的单张）：直接用 alpha；左上角 `AI生成` 水印要清掉（清除 `x < 7% 宽 且 y < 7% 高` 区域内的像素）。
3. 清理：只保留与主体连通域**有重叠或在其外接矩形内**的成分；远离主体的小碎片（水印、噪点）删除。
4. 边缘：对 alpha 做 1px 收缩，避免白边/黑边。
5. 输出前自检：每个精灵的透明像素占比、包围盒；生成一张 `build/asset_review/sprites.png` 拼版（放在草地色背景上）供人工目检。
6. **不得残留烘焙阴影**：素材里角色脚下烘焙的浅灰地面阴影会让角色显得悬空（接触阴影由程序绘制，见 §5.1 / §5.3）。坦克两帧（`tank_idle` / `tank_fire`）在组件清理、收缩后调用 `remove_connected_shadow()`：① 从透明像素泛洪，清除浅色低饱和段（v ≥ 0.62、饱和度 ≤ 0.14）；② 中灰段（0.40 ≤ v < 0.62）只沿第①段清除区相邻处扩散；两段都仅限图像下部 45%、只进 alpha ≥ 200 的像素（半透明烟尘特效不受影响），本体深色描边（v < 0.40）是屏障；③ 缩放到终图尺寸后补扫"小片中灰孤岛"——下部 45% 内 v 0.35–0.62、饱和度 ≤ 0.14 的连通块，**面积 < 600px、外接矩形填充率 < 0.62、2–3px 内贴着透明区或已清除区、块内无亮像素（v ≥ 0.70）四条全满足才清**（阴影楔形贴履带处颜色偏深、被描边包住，①② 进不去；履带轮盘面积 ≥ 1500px、轮缘高光填充率 ≥ 0.74，靠这些条件区分）。JPG 路径的通用抠图同样调用 ①②（`keep_shadow=True` 豁免，如 `blaze_power` 的登场烟团底座）。两帧必须共用裁剪窗口、车体区域 alpha 掩码逐像素一致、`muzzle` 锚点不变。自检图：`sprites.png`（全精灵）、`sprite_feet.png`（底部 22% 放大，草绿底）、`sprite_feet_dark.png`（坦克右下 3×，深色底）——接地位置不得有浅灰残影，履带轮缘与车体贴花不得被咬。

### 6.2 贴图 `assets/textures/`（程序生成，像素风，可平铺）

| 文件 | 尺寸 | 内容 |
|---|---|---|
| `dirt.png` | 32×32 | 泥土：底 `#8a5a2b`，杂色 `#6b4423` `#9b6b3c` `#a8774a`，四角对齐可无缝平铺 |
| `grass_side.png` | 32×32 | 上 6px 草（`#6fbf44`/`#4f9a2e` 锯齿），下面泥土 |
| `leaf.png` `log.png` | 32×32 | 树叶 / 树皮 |
| `cloud_1.png` `cloud_2.png` | 96×40 / 128×44 | 白色像素云带浅蓝阴影，透明底 |
| `city.png` | 512×96 | 蓝灰远城剪影（`#6f9fd8` 系），透明底，可横向平铺 |
| `tuft_1.png` `tuft_2.png` `flower_red.png` `flower_yellow.png` | 16×16 | 草丛与小花，透明底 |

像素贴图（dirt/grass_side/leaf/log/cloud/city/tuft/flower/icons 及程序生成的小精灵）在使用它们的 CanvasItem 上设 `texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST`（这是节点属性，不是导入选项）；角色精灵用默认线性过滤。

### 6.3 图标 `assets/ui/icons/`（64×64 透明 PNG，16×16 像素稿放大 4 倍）

`speaker_on` `speaker_off` `home` `parent`（家长：两个大人小孩的简化头像或"家+盾"）`check` `cross` `star_on` `star_off` `ear` `eye` `cannon` `heart` `replay` `bulb` `arrow_back`。风格：深棕描边 + 明快填充。

### 6.4 字体 `assets/fonts/`

| 输出 | 源 | 处理 |
|---|---|---|
| `ui_bold.ttf` | `C:\Windows\Fonts\msyhbd.ttc`（font-number 0，微软雅黑 Bold，TrueType） | 直接 `pyftsubset` 子集化。若失败再回退 `NotoSansSC-VF.ttf`（`varLib.instancer` 固定 `wght=700` 后子集化，CFF 风味则存为 `ui_bold.otf` 并汇报） |
| `kai.ttf` | `C:\Windows\Fonts\simkai.ttf` | 子集化 |
| `title.ttf` | `C:\Windows\Fonts\STHUPO.TTF` | 子集化 |

子集字符集 = 扫描 `data/*.json`、`scripts/**/*.gd` 中出现的全部 CJK 字符（`.gd` 先去掉注释，只统计字符串字面量里的字；规则与 `test_assets` 一致）∪ 题库全部汉字 ∪ 常用标点（`，。！？、：；「」（）《》…—·`）∪ ASCII（含数字与标点）∪ 拼音带调字母 `āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜü` 与 `ˉˊˇˋ`。字体流水线必须**可重复执行**：后续新增文案后重跑即可。`title.ttf` 只需覆盖标题文案用到的字，但子集脚本的扫描范围相同也无妨。子集化后输出 `assets/fonts/coverage.json`（`{"ui_missing","kai_missing","title_missing"}`：源码需要、但该**源字体本身没有**的字；前两者应为空），`test_assets` 对 `title_missing` 里的字豁免标题字体。

### 6.5 音频 `assets/audio/`

**音效** `sfx/*.wav`（22050Hz，16-bit，单声道，Python+numpy 合成，总时长见括号）：`tap`(0.05) `correct`(0.25) `wrong`(0.30，柔和的"噗"，不是蜂鸣) `mark_place`(0.18) `attack_ready`(0.35) `fire`(0.40) `hit`(0.30) `explode`(0.90) `enemy_hit`(0.25) `tank_hit`(0.45) `combo`(0.35) `repair`(0.50) `victory`(1.6) `defeat`(1.2，温和下行) `enemy_enter`(0.60) `block_break`(0.70) `ui_page`(0.20) `enemy_throw`(0.25)。

**音乐** `music/battle.ogg`：~112 BPM、C 大调五声音阶的 8-bit 风格循环（方波/三角波旋律 + 低音 + 轻噪声打点），A 段 8 小节 + B 段 8 小节无缝循环；若无法编码 OGG 则输出 `battle.wav` 并在说明里注明。

**语音** `voice/`（第二阶段）：
- 输入文本由 `& "E:\godot\4.7.2-stable\Godot_v4.7.2-stable_win64_console.exe" --headless --path . --script res://tools/export_speech_texts.gd -- --save=test --out=res://build/gen/speech_texts.json` 导出，格式：
  `{"chars": [{"key": "ma3", "text": "马"}, ...], "lines": [{"id": "<speech 的 md5>", "text": "<speech>", "keys": ["err|…", "tip|…", …]}, ...]}`
  —— `lines` **按文本去重**（多个 key 共享同一段语音），`id = text.md5_text()`。
- `manifest.json`：`{"chars": {"ma3": "res://assets/audio/voice/chars/ma3.ogg"}, "lines": {"<key>": "res://assets/audio/voice/lines/<id>.ogg"}}`（`lines` 里每个 key 都指向其文本对应的文件）。
- 用 **edge-tts**（已装 7.4.2）`zh-CN-XiaoxiaoNeural`，单字 `rate="-15%"`，句子 `rate="-5%"`；合成后用 `soundfile` **裁掉首尾静音**（保留约 60ms 头、150ms 尾）再写 OGG（装不上就保留 MP3 并把 manifest 指向 `.mp3`）。
- **语音片段的响度**（给 §A-5.1 的混音目标用，loudness_v5）：目标是**有效发声段 RMS −18 dBFS**——20ms 帧，取"不低于第 95 百分位帧 −30dB、且不低于 −50dBFS"的帧；不用整段 RMS，因为首尾保留的静音和句间停顿会把整段 RMS 拉低 1–3dB，同一个整段目标下短字音会比长句子响（v4 实测：字音有效段中位 −17.5、句子 −20.0，相差 2.5dB）。做法是"归一到目标 → 限峰"**交替迭代**（通常 2–3 轮）：限峰削掉的能量由下一轮归一补回，直到峰值不超上限且有效段 RMS 到达目标。限峰器：增益曲线按 min(1, 上限/包络) 足额计算 → 前视最小值滤波 ~3ms（衰减先于峰值到位）→ 释放平滑 30ms（攻击瞬时；远大于基音周期，增益不会在一个周期内起伏）。累计限峰量 ≤8 dB；预算用完仍到不了目标的片段整体降增益（有效段 RMS 略低，计入报告）。禁止硬削波：仍有个别样点超上限时整体微降增益，PCM 钳只作保险（命中样点比例计入报告，目标 <0.01%）。交付 ogg 解码后峰值 ≤ **−5 dBFS**（PCM 上限 −6.5 dBFS，含 1.5 dB 编码余量 + 解码复核等比回退；宁可略轻，不可削波）。验收口径：有效段 RMS 落在 −19.5…−17.5 的片段 ≥95%。
- 质检：统计每条时长（单字 0.2–1.6s，句子 0.5–8s），空文件或超时长的列出；输出 `build/asset_review/voice_report.json`。
- **字音声调质检与择优**（只针对 208 个字音）：基频跟踪用归一化互相关（40ms 帧 / 8ms 步进、90–520Hz、能量门 0.008、相关峰门限 0.5、与上一帧 ±12 半音校正需相关峰 ≥0.9），轨迹做两步倍频校正——先按**整段中位数折叠**（偏差 ≥9.5 半音就 ±12，循环到落进 ±9.5；真实调形最大起伏约 16 半音，高起深降的三声离中位可以有 8–9 半音，阈值定在 7 会把深 V 形的两端折回来，既可能造出假的"回升"，也会毁掉真的回升），再按 ±4 帧邻域中位数修正（阈值 7，迭代）——然后 5 帧滑动中值平滑；尾、谷、峰等量值相对"头 30% 中位数"，**谷前峰相对起音电平**（第 1–3 帧中位数，且第 0 帧不参与——第 0 帧没有被平滑，可能是前字残留；若相对头 30% 中位数，"起步后一路下降"的正常三声会被误判成先升后降）。按事件先后评分：一声 全程起伏 ≤ 3.5 且 |尾| ≤ 3.0；二声 尾 − 谷 ≥ 3.0 且 尾 ≥ 1.5、最高点在后半段、合理性 3.0 ≤ 全程起伏 ≤ 9.0；三声 谷位 pos_lo ∈ [0.12, 0.90]、谷前不先升（pre_peak ≤ 1.2）、**回升峰取谷底之后的最高点**（不是全局最大值），rise = 峰 − 谷 ≥ 2.5、回升峰位 ≥ 0.65、末 12% 中位数 ≥ 峰 − 1.5（升完保持到结尾）；**回升只认没有被倍频校正改过的帧，且离峰 1.5 半音以内的连续可信帧 ≥ 3**——气泡音尾常被跟成低八度，折回来后像是在结尾突然"升上去"，只有结尾两三帧的不算（"水果→果"曾被这样误判成 strong，实际是一路下降、没有回升）（fall = −谷 ≥ 1.5 记 strong，否则 ok），合理性 2.5 ≤ rise ≤ 8.0 且 fall ≤ 10；四声 −尾 ≥ 3.5、最高点在前半段、合理性 fall ≤ 14。相邻帧跳变 > 5 半音的候选判 **unreliable**，超合理性上界同样 unreliable，均不参与择优。评分一律作用在"与交付一致的处理后信号"（裁静音 + 响度归一之后）；救援切片评分丢弃切点后 25ms 的帧。候选范围 = 发音人 × 语速（−15%/−25%/−35%/−5%），优先保持默认发音人 Xiaoxiao：扫完其全部语速，有合格候选取评分余量最大（并列优先 −15%）；全语速不合格才换备选（三声 Xiaoyi → Yunxi，其余 Xiaoyi → Yunxi）。三声合格候选里优先排序分 min(rise,5) + 0.5·min(fall,4) − pre_peak − max(0, end_hi−tail) 更大者。只用标准普通话音色（不用方言发音人，Yunyang/Yunjian 对单字不稳定也不用）。报告记录每字最终发音人、语速、形态类别、评分，四个声调合格数，alt_voice_chars 与 tone_unresolved。
- 择优后仍不合格的字用"词内截取"救援，切点与验收如下：一声用词**首**（黑→"黑板"、蛙→"蛙跳"），能量谷切首音节（首个有声帧到首个 ≥60ms 低能量间隙，前后各留约 30ms）；三声用词**尾**（你→"给你"、短→"太短"，短语末尾的三声读完整"降—低—升"），切点优先用引擎 WordBoundary 事件（`boundary="WordBoundary"` 流式收事件；token 起点 −10ms；只有起点之后是**真正的塞音闭塞**——谷底比之前平台低 ≥20dB、谷底 ≤ −45dBFS、低能量段 ≥40ms——才把切点挪到闭塞段里、爆破之前，避免带进前一个字的元音尾；擦音/塞擦音的噪声段属于目标字，不切）。引擎没有把目标字单独切成 token 时，退回纯能量谷词尾切片。切点 10ms 淡入、末尾照常裁尾静音。两种切法都要过验收：归一后的切片过三声判据、切片发声时长在同字 Xiaoxiao −15% 单字的 0.6–1.9 倍之间；**"短语最响的元音核落在切片内"只对能量谷切点生效**——引擎给了 token 起点时切点可信，而短语末尾的三声常比前一个字轻（给你、太短），再用这一条会把正确的切片错杀。切片时长（含 150ms 尾部保留）须在 0.15–0.80s（能量谷切点 0.15–0.60s）；发声时长须在同字 Xiaoxiao −15% 单字的 0.6–1.6 倍之间（能量谷切点 0.6–1.5 倍，把两个音节一起切出来的情况挡在外面——短语末尾的三声带一长段低音，−25%/−35% 语速下切片 0.55–0.7s 是正常的，上限不能定在 0.5s）。**只用女声做切片**（Xiaoxiao 四档语速 → Xiaoyi 四档）；男声 Yunxi 只作为单字读音的最后备选。两批目标：① 择优后仍不合格的三声字；② 单字读音落到 Yunxi 的三声字——女声切片能过验收就改用切片，避免男女声混杂。词表在 `tools/build_voice.py` 的 `RESCUE_HEAD_WORDS`（一声）与 `RESCUE3_CONTEXTS`（三声；语境里目标字必须保持上声，不能是轻声，如"这里/那里"的"里"不能用）。
- **不要用 `CPUParticles2D`**：其颜色在 Web (WebGL) 导出版会错乱成纯色块；碎屑一律用手写管理的方块精灵（`BlockBurst`）。

---

## 7. 测试与验证

统一入口（自动加锁，避免并发导入冲突）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 import    # 导入资源 + 刷新 class_name 缓存
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 test      # import + 无头单元测试
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 check res://scripts/x.gd
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 run -- --smoke --out=user://smoke   # 带窗口跑冒烟
powershell -NoProfile -ExecutionPolicy Bypass -File tools\godot.ps1 export    # Web 导出
```

**测试命令的退出码即结果**：0 = 全过。输出里的 `SCRIPT ERROR`、`ERROR:`（来自本项目脚本）一律视为失败，必须修到干净。

### 7.1 无头单元测试

- 运行器 `tests/run_tests.gd`（`extends SceneTree`）：递归发现 `res://tests/` 下的 `test_*.gd`（跳过 `tests/smoke/` 与 `tests/ui/`），实例化（必须 `extends McpTestSuite`，即 `addons/godot_ai/testing/test_suite.gd`），对每个 `test_*` 方法依次 `_reset()` → `setup()` → 调用 → `teardown()`，收集 `_failed`/`_message`/`_assertion_count`；每个套件调用 `suite_setup({})`/`suite_teardown()`。打印每个用例一行、失败详情、最后一行 `TESTS <passed> passed, <failed> failed`，`quit(0/1)`。测试方法必须同步完成。全部用例跑完后运行器**先等 400ms 再退出**：让音频线程回收已停止的播放对象，否则单帧退出会报 `ObjectDB instances were leaked`（`--verbose` 下 `Leaked instance: AudioStreamPlaybackWAV`）。
- 断言用 `McpTestSuite` 自带的 `assert_true/assert_eq/assert_ne/assert_gt/assert_contains/assert_has_key`。
- 测试里**不要**依赖自动加载单例；需要的对象直接 `new`。涉及存盘的用 `user://test_<随机>.json` 并在 `teardown` 删除。唯一例外是 `test_speech_playback.gd`：它要验证与真实 `Audio` 单例的联动（静音、主音量、闪避），`teardown` 里必须恢复 `Audio` 的设置并解除闪避。

必须存在的套件与最少用例：

| 套件 | 覆盖 |
|---|---|
| `test_item_bank.gd` | 题库 235 项且 `validate_all().ok`；马→`ma`/1/`mǎ`，家→`jia`/2/`jiā`，去→`qu`/1/`qù`，全→`quan`/2/`quán`，诗→`shi`/2/`shī`，月→`yue`/2/`yuè`，耳→`er`/0/`ěr`，水→`shui`/3/`shuǐ`，牛→`niu`/2/`niú`，绿→`lü`/1/`lǜ`；tags 推导各规则；故意构造坏条目时 `validate_all` 能报错 |
| `test_error_classifier.gd` | §A-4.3 每条规则各至少 1 例 |
| `test_hint_builder.gd` | 对**每个字 × 每个步骤 × `possible_wrong_values` × level 1/2**：有非空 `text`/`key`；level 2 的文本包含正确答案；`to_speech` 结果不含残留的拼音拉丁字母；`key` 与 `text` 一一对应（同 key 必同文本）；主动提示表、UI 语音表齐全 |
| `test_question_factory.gd` | 每个字用不同随机种子 `build` ≥ 30 次：选项数正确、含且仅含一个正确项、无重复、`correct` 正确、`trap_skills` 与分类器一致、`possible_wrong_values` 是实际出现过的错误选项的超集 |
| `test_question_flow.gd` | 全对路径 `clean`；错 1 次再对（level 1）；错 2 次（level 1、2）；无效输入 `ignored` 不计错；`snapshot`/`result` 结构；标调点在声母上=category、点错元音=mark |
| `test_learner_model.gd` | 记录效果、间隔与到期日、脚手架升降、`need`、掌握判定、`parent_summary` 三行文本、每日进度、存取往返、坏数据容错 |
| `test_session_scheduler.gd` | 用测试替身：重问队列；200 次抽样里不出现连续同一字；弱技能出题更多；听音题只出现在后期；`summary` 结构 |
| `test_battle_controller.gd` | 扣血/击败/修复/通关事件序列；`defeated` 后不再扣血；`retry` 恢复 |
| `test_shell_trajectory.gd` | 炮弹弹道（§5.3）：每只怪的命中点都在身体上；每只怪 × 普通/暴击两种弹体大小，弹体扫过气泡的范围内中心始终在气泡底边线 + 余量以下；60fps 逐帧推进无跳变、出膛快临靶慢、终点 = 命中点、弹体朝向贴着弹道；气泡不在弹道上时下坠 = 6px 且不上拱；`ActorView` 中心锚定与最近邻过滤 |
| `test_save_store.gd` | 往返、损坏文件返回 `{}`、`erase` |
| `test_assets.gd` | 三套字体对数据与脚本中所有**会显示的** CJK 字符都有字形（扫描 `.gd` 时忽略注释——`#` 之后的内容，`#` 在字符串内的情况除外；`ui_bold`/`kai` 必须全覆盖；`title` 允许缺 `assets/fonts/coverage.json` 里 `title_missing` 列出的、源字体本身没有的字）；`ui_bold` 覆盖全部拼音带调字母与 ASCII；所有贴图/图标/精灵/音效/音乐文件存在且能 `load`；**语音覆盖**：题库每个字的 `audio_key` 都在 `manifest.chars` 里，全部提示 key（每字 × 每步骤 × 错误选项 × level 1/2 + 主动提示 + UI 语音 + 称赞语）都在 `manifest.lines` 里且文件存在 |
| `test_export_safety.gd` | 运行时脚本（`scripts/` 下，`save_store.gd` 除外）不得出现 `FileAccess.file_exists` 或 `DirAccess.open("res://`（导出后脚本/图片/音频/字体会被编译或重映射，原路径不存在）；`load()` 能解析题库与出题脚本 |
| `test_app_settings.gd` | `App.migrate_settings`：空设置补新默认 `music_volume=0.12` 并写 `settings_version=2`；旧默认 0.35 → 0.12；家长手动调过的值保持；已是 v2 的不再迁移；其他键原样保留；不修改入参 |
| `test_speech_playback.gd` | `Speech`：静音时序列立即 `finished` 且不闪避；播放中静音立即收尾；未静音时主音量变化立即反映到语音增益；正常 `finished` 取消看门狗；看门狗到点强制推进并解除闪避；非 player 等待 / 代数不匹配时看门狗不推进 |
| `test_battle_speech_plan.gd` | `BattleScreen.speech_plan`：普通开场 `[item×2]`、听音开场 `[listen_prompt, item×2]`、引导第一题 `[item×2, step_*]`、引导 + 听音三条、声调答错 `[提示句, item×2]`、其他答错单句、兜底文本优先 `speech`；并扫描源码断言 `battle_screen.gd` 不含 `create_timer(` |

### 7.2 冒烟测试 `tests/smoke/harness.gd`

由 `App` 在 `--smoke` 时加载。它**用 `await` 驱动真实画面**（走 `BattleScreen.act_*`），每一步后截图到 `--out` 指定目录，并记录所有脚本错误：

| 步骤 | 截图 |
|---|---|
| 启动 → 标题 | `01_title.png` |
| 4:3 窗口（1024×768）下的标题 | `02_title_4x3.png` |
| 开始战斗 → 第 1 题 | `03_battle_initial.png` |
| 故意点错声母（提示 + 敌人反击） | `04_battle_wrong.png` |
| 依次答对到标调完成（攻击就绪） | `05_battle_ready.png` |
| 开炮命中 | `06_battle_fire.png` |
| 打完第 1 关 → 新敌人入场 | `07_wave2.png` |
| 故意连错到坦克被毁 → 修坦克层 | `08_defeat_overlay.png` |
| 4:3 下的战斗画面 | `09_battle_4x3.png` |
| 快速通关整局 → 结算 | `10_results.png` |
| 家长报告 | `11_parent.png` |
| 回标题 | `12_title_again.png` |
| （以下在 4:3 截图之后、快速通关之前，用 `debug_load_question` 强制出题）三拼题"家"的介母步骤（3 个瓦片 i/u/ü） | `13_three_part_medial.png` |
| 真实点击介母 i 后，同一列切换为"选韵母"（4 个瓦片） | `14_three_part_final.png` |
| 整体认读题"诗"（整体音节选项 + 静态说明卡） | `15_whole.png` |
| 零声母题"耳"（含"无声母"瓦片） | `16_zero.png` |
| 听音题（气泡显示"？"、耳朵图标、"看字"按钮） | `17_listen.png` |
| 真实点击"看字"后汉字出现 | `18_listen_revealed.png` |

其中"开始战斗"、第一题的一个声母瓦片、介母 i、"修好坦克，继续"、"看字"这五处必须是**真实鼠标事件点击**（合成 `InputEventMouseButton` 后 `push_input`），用来验证 UI 接线；其余步骤走 `act_*` API。

18 步之后另有一条**不计步数**的回归：`debug_load_question("草", true)` 装填听音题后立即断言 `Speech.is_speaking()` 为真，2 秒后仍为真（证明"听题提示 → 字音"在队列里排队，而不是被定时器切断）；失败计入 `failed_steps`。

结束写 `report.json`：`{"steps": n, "errors": [..], "questions": n, "elapsed_s": x}`，`quit(0/1)`（有任何脚本错误或步骤失败即 1）。为缩短时长，冒烟模式允许调用 `BattleScreen` 的测试钩子（例如直接把敌人血量设为 1）。

### 7.3 Web 冒烟

`python tools/web_smoke.py`（可加 `--skip-export` 跳过重新导出；`python tools/web_smoke_report.py` 生成 `build/web_report.md`）：在本地起静态服务器服务 `build/web/`，用已安装的 **Playwright**（无头 Chromium + SwiftShader）打开页面，收集 console/页面错误/请求失败，截图 `build/smoke/web_title.png`；真实点击"开始战斗"后截图 `web_battle.png` 并用像素探针确认进入战斗画面（深棕反馈条、奶油色瓦片——注意奶油色 `#f7e9c8` 的 B 通道是 200，判据要带容差；按钮中心落在文字描边上，要用邻域多点采样）；再真实点击一个选项瓦片，确认瓦片变绿或变红（点击生效，用区域投票判定）；最后在 1024×768 视口截 `web_battle_4x3.png`。写 `build/smoke/web_report.json`；有任何报错或探针不符即退出码 1，WebGL2 不可用退出码 2 并如实报告。

---

## 8. 导出配置（规划者维护 `export_presets.cfg`）

- `include_filter="*.json"`；`exclude_filter="addons/godot_ai/*, tests/*, tools/*, docs/*, build/*, .gitignore"`。
- 线程支持保持关闭。

## 8.1 局域网服务（平板访问）

- **固定端口 8787**（`tools/serve.py` 的 `DEFAULT_PORT`，全工程唯一定义）；`tools/web_smoke.py` 的 8765 只是测试端口，与此无关。
- 组成：`启动游戏服务.bat`（双击入口）→ `tools/serve.ps1`（防火墙规则 `Pinyin Tank Battle (TCP 8787)`：入站 TCP 8787、所有配置文件；缺网页包时自动导出；可选 `-InstallAutostart / -UninstallAutostart` 注册或注销登录自启的计划任务 `PinyinTankBattleServe`；生成/续期证书）→ `tools/serve.py`（纯标准库静态服务）。
- **必须 HTTPS**：Godot 网页版要求安全上下文（`window.isSecureContext`），局域网 IP 只有走 `https://` 才满足（`127.0.0.1`/`localhost` 除外）。同一端口同时讲 HTTP 与 HTTPS（按连接首字节 `0x16` 分流）；非回环主机的明文 HTTP 请求（白名单 `/__ping`、`/ca.cer`、`/ca.crt`、`/setup` 除外）`301` 跳到同主机同端口的 `https://`。
- 证书：本地根 CA（`build/ca-cert.pem`，10 年）签发服务器证书（`build/serve-cert.pem`，790 天，SAN 含本机全部局域网 IPv4 与 localhost），启动器在缺失、IP 变化或 30 天内到期时自动重新签发；根证书的 DER 副本 `build/ca-cert.cer` 通过 `/ca.cer` 提供给平板安装（一次性），`/setup` 是给家长看的图文步骤页。
- 静态服务行为：显式 MIME（`.wasm` → `application/wasm` 等）；gzip 预压缩（`index.html/js/wasm/*.worklet.js`，`index.pck` 节省 > 10% 才保留），`.gz` **比源文件旧时不得发送**并在后台重压；所有响应 `Cache-Control: no-cache`，支持 `If-Modified-Since → 304`；`/__ping` 返回 `{"server":"pinyin-game","port":…}` 用于"已在运行"识别。

---

## 9. 工作包

| 包 | 内容 | 依赖 |
|---|---|---|
| L1 数据与题逻辑 | `ItemBank`、`ErrorClassifier`、`HintBuilder`、`QuestionFactory`、`QuestionFlow`、测试运行器、对应测试、`tools/export_speech_texts.gd` | 无 |
| L2 学习模型与会话 | `LearnerModel`、`SessionScheduler`、`BattleController`、`SaveStore`、`Audio`、`Speech`、`App`、对应测试 | 契约 A（L1 的类用鸭子类型/动态 load） |
| A 资源流水线 | 精灵、贴图、图标、字体、音效、音乐（语音在第二阶段） | 无 |
| U UI 套件 | 主题、图标加载、全部 `scripts/ui/*`、`kit_preview` 截图 | A 的产物（缺失时降级） |
| B 战斗画面 | `Main`、`BattleStage`、`AnswerPanel`、`BattleScreen`、`TitleScreen` | L1、L2、U |
| R 结算与家长 | `ResultsScreen`、`ParentScreen` | L2、U |
| V 语音、冒烟、导出、文档 | 语音流水线、`test_assets`、冒烟 harness、Web 冒烟、README | B、R |
