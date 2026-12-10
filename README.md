# Pinyin Game — Godot 网页游戏基础工程

已经配好、可以直接开始做游戏的空工程。

## 已配置的内容

- **Godot 4.7.2**，渲染器使用 `GL Compatibility`（Web 端兼容性最好）。
- 设计分辨率 **1280×720**，拉伸模式 `canvas_items` / `expand`，适配不同浏览器窗口。
- **Web 导出预设**（`export_presets.cfg`）：关闭线程支持，导出后放到任意静态服务器即可运行，不需要 COOP/COEP 响应头。
- **Godot AI MCP 插件**已拷入 `addons/godot_ai/` 并在 `project.godot` 中启用；插件本身不参与导出。
- 空入口场景 `scenes/main.tscn`（根节点 `Main`）。

## 使用

1. 用 Godot 4.7.2 打开本目录（`project.godot`）。
2. 在 `scenes/main.tscn` 里搭建你的场景，或新建场景并在
   **项目设置 → 运行 → 主场景** 里改成新场景。
3. 按 **F5** 运行。

## 导出网页版

```powershell
& "E:\godot\4.7.2-stable\Godot_v4.7.2-stable_win64_console.exe" --headless --path . --export-release "Web" build/web/index.html
```

本地预览（浏览器不允许 `file://` 直接跑 wasm）：

```powershell
python -m http.server 8080 --directory build/web
```

打开 <http://localhost:8080>。上线时把 `build/web/` 整个目录上传到任意静态托管即可
（GitHub Pages、Netlify、Vercel、对象存储等）。

## 目录

```
project.godot        工程配置
export_presets.cfg   Web 导出预设
scenes/main.tscn     入口场景（空）
addons/godot_ai/     Godot AI MCP 插件（不导出）
```

## 关于 Godot AI

用编辑器打开本工程后，Godot AI 面板会注册一个新的 MCP 会话，AI 客户端即可通过
场景 / 节点 / 脚本工具继续开发。工程内的 `addons/godot_ai` 版本需与正在运行的
Godot AI 服务端保持一致；插件升级请在编辑器面板里点 **Update**，不要直接覆盖。
