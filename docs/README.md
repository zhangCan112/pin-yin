# 设计需求索引

本目录只保留**需求与约束**。具体 UI、游戏场景、角色、Boss、美术、动画、数值、题库和算法，交给后续设计 Agent。

| 文件 | 用途 |
|---|---|
| [REQUIREMENTS.md](./REQUIREMENTS.md) | 产品与学习需求，唯一的权威需求文档 |
| [UI_REQUIREMENTS.md](./UI_REQUIREMENTS.md) | UI 与交互必须满足的约束 |
| [CONTENT_REQUIREMENTS.md](./CONTENT_REQUIREMENTS.md) | 内容、错因、语音和审核要求 |

## 阅读顺序

1. 先看 **REQUIREMENTS.md**；
2. 设计 UI 的 Agent 看 **UI_REQUIREMENTS.md**；
3. 设计题库和自适应逻辑的 Agent 看 **CONTENT_REQUIREMENTS.md**。

如果只读一个文件，读 `REQUIREMENTS.md`。

## 旧版概念稿

`archive/concept-v1/` 里保留了之前的 GDD、UI 规范、HTML 示例和预览图。

这些内容只作参考，不是约束，也不是最终设计。具体游戏长什么样，由后续设计 Agent 重新决定。

## 设计目标提醒

> 每天约 10 分钟，让孩子做出足够多、足够有针对性的拼音判断，并且愿意第二天回来。

## 实现文档（首版已实现）

| 文件 | 用途 |
|---|---|
| [DESIGN.md](./DESIGN.md) | 游戏设计：核心循环、一道题长什么样、答错怎么提示、自适应复习、画面与声音 |
| [TECH_SPEC_A.md](./TECH_SPEC_A.md) | 技术契约 A：数据语义、纯逻辑类（题库/错因分类/提示/出题/题流程/学习模型/调度/战斗控制/存档）、服务层 |
| [TECH_SPEC_B.md](./TECH_SPEC_B.md) | 技术契约 B：主题与组件、四个画面的布局规格、资源清单与流水线、测试与验证、导出 |

`UI素材/` 是原始美术素材（概念图 `图片(29).jpg` 即战斗画面的目标风格），被 Godot 忽略；游戏用到的精灵由 `tools/build_sprites.py` 抠图生成到 `assets/sprites/`。
