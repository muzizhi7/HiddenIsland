# 隐岛 Hidden Island

macOS 原生菜单栏应用。音乐与任务 App 直接贴着物理刘海两侧显示；没有活动时不增加岛面。物理刘海不能缩小或转为显示像素。

0.3.0 新增文件暂存架、最近任务与倒计时。文件保存本机引用，最多 20 项，支持预览、Finder 定位、分享和拖放；最近任务保留 7 天、最多 100 条，支持搜索、筛选、Codex 会话及明确结果文件入口；倒计时支持预设、自定义、暂停、继续和加时。三个模块可分别关闭，紧凑岛面仍为 32pt，最多同时显示三个入口。

0.3.1 修复暂存文件拖出后的自动清理：外部应用成功接收后移除对应引用，取消或未接收时保留，原文件不受影响；Quick Look 关闭后按实际窗口状态恢复点击外部收起。

0.3.2 修复页签切换后自动跳回：普通点击不再受旧拖放数据影响，延迟的文件拖放回调不会覆盖新选择的页签或重新展开已收起的岛面。

产品定义见 [0.3.0 Spec](docs/superpowers/specs/2026-09-09-productivity-island-design.md)。原生验收与兼容边界见 [验收记录](docs/verification.md)。

0.2.2 修复点击展开、收起时最上沿的细线闪动：背景跟随原生窗口实际尺寸绘制，避免动画小数尺寸与窗口取整产生透明像素。

0.2.1 修复顶部封面切歌后滞留上一首的问题：封面直接取当前媒体快照，按图片内容缓存解码结果，不再维护滞后一轮的视图状态副本。

0.2.0 新增自动识别系统当前媒体、专辑封面、播放/暂停、上一首/下一首与进度跳转。音乐和任务使用独立入口，详情在同一个黑色窗口内平滑展开，任务更新不会切走音乐页。紧凑高度保持屏幕安全区高度，本机为 32pt。

0.1.1 已移除旧版全宽黑色遮罩和刘海下方常驻任务条。收起时不增加高度，点击岛面才展开任务详情。

0.1.2 将左右分离窗口合并为连续黑色岛面，统一底部外侧圆角，填满刘海保留区域的背景，消除露出壁纸的接缝。图标位置与紧凑高度不变。

## 启动

打开 `~/Applications/HiddenIsland.app`。应用常驻菜单栏，关闭设置窗口不会退出。右键菜单栏图标可切换最小岛面、App 上岛或退出。

`dist/HiddenIsland-macOS.zip` 是本地分发压缩包。项目位于文件同步目录，直接运行 `dist/HiddenIsland.app` 可能被文件提供程序追加 FinderInfo 属性，影响严格签名检查；安装脚本将无附加属性的应用复制到个人 Applications 目录。

在“外观与显示”中切换 App 上岛、岛面大小、完成提示和全屏显示。外观预览使用明确标记的演示数据，不会把任何来源标成已接通。

在“音乐”中开启自动显示与可选的悬停切歌。点击岛上的封面展开音乐控制，点击任务 App 图标查看任务；Escape 或点击外部收起。预览独立于真实播放器，不发送真实播放命令。

音乐接入遵循 macOS 当前媒体来源。Apple Music 已在本机验证封面、播放/暂停、上一首/下一首和进度跳转；Spotify、网易云音乐、QQ 音乐已有常见控制兼容规则，但尚未逐个完成本机播放联调。网页和其他播放器只有在向系统提供可用媒体状态时才会显示，不能保证所有 App、网页或多播放器组合均可接入。具体边界见 [媒体接入](docs/media-integration.md)。

在“应用接入”中选择来源，点击“接入”安装本地 hooks。展示开关只控制界面显示；“移除”负责撤销隐岛添加的 hooks。安装时保留其他配置并生成备份。Codex 还需在其 hooks 页面审阅并信任新 hook。来源收到首个有效任务事件后才显示“已收到真实事件”。

## 接入范围

| 来源 | 接入方式 | 当前验证 |
| --- | --- | --- |
| Codex | 官方生命周期 hooks | 协议与配置测试通过，本机已收到真实任务事件，完整生命周期联调待补 |
| Cursor | Agent hooks | 协议与配置测试通过，本机 Agent 联调待进行 |
| Claude Code | settings hooks | 协议与配置测试通过，非普通 Claude 聊天进度 |
| Gemini CLI | CLI hooks | 协议与配置测试通过 |
| Windsurf | Cascade hooks | 协议与配置测试通过 |
| OpenCode | 事件插件 | SDK 事件、实际插件加载与桥接测试通过 |
| VS Code GitHub Copilot | 用户级 hooks，需支持此接口的版本 | 协议与配置测试通过，接口仍为预览 |
| 终端命令 | 进程包装器 | 已在本机验证开始、计时、完成；失败/取消由自动测试验证 |

应用存在不代表正在工作；云端任务、其他插件的任务、普通聊天和没有公开进度接口的应用不会自动接入。扩展来源的字段、官方链接和限制见 [接入文档](docs/integrations.md)。

## 通用命令

```bash
/usr/bin/python3 bridge/island_bridge.py run --title '项目构建' -- npm run build
/usr/bin/python3 bridge/island_bridge.py run --title '生成报告' --result /absolute/path/report.pdf -- your-command
```

命令输出直接保留在终端，隐岛只记录状态和耗时。命令失败时保留原退出码，不从调用次数推算百分比。

## 构建与测试

本机开发环境：Apple Silicon、macOS 26.6.2、Command Line Tools / Swift 5.8.1、CMake。应用最低 macOS 13；接入桥接器需要 `/usr/bin/python3`（本机由 Command Line Tools 提供）。当前构建不包含 Python 运行时，不是任意 Mac 的免依赖发行包。音乐组件从随附的 BSD-3-Clause 源码构建，通过系统 `/usr/bin/perl` 运行，依赖 macOS 私有 MediaRemote 接口。

```bash
bash scripts/test-core.sh
bash scripts/test-media.sh
bash scripts/test-artwork.sh
bash scripts/test-surface.sh
bash scripts/test-shelf.sh
bash scripts/test-countdown.sh
bash scripts/test-history.sh
bash scripts/test-navigation.sh
bash scripts/test-integration.sh
/usr/bin/python3 -m unittest discover -s bridge -p 'test_*.py'
bash scripts/build-app.sh
bash scripts/install-local.sh
open ~/Applications/HiddenIsland.app
```

`scripts/test-core.sh` 在仅安装 Command Line Tools 的机器上运行同一组核心断言。完整 Xcode 环境可使用 Package.swift 的 XCTest target；本机 `swift test` 的 Xcode 平台发现失败，因此本次未将其记为通过。

`scripts/test-surface.sh` 需要 macOS 图形会话及窗口图像捕获权限，用离屏窗口的合成图检查展开、收起时最上沿的像素；不连接实际播放器或任务事件目录。

`scripts/make-icon.sh` 可重新生成原生图标。构建脚本在临时目录完成嵌套组件和应用的 ad-hoc 签名及严格验证，再复制到 dist，避免同步目录属性干扰。未进行 Apple 公证或分发签名。

## 数据与移除

数据目录为本机 `~/Library/Application Support/HiddenIsland/`。事件在 `events/` 短暂落盘，消费后删除；`history.json` 保留最近任务元数据与明确提供的项目/结果绝对路径，`shelf.json` 保存文件书签与引用，`countdown.json` 保存计时状态。不会复制或上传暂存文件，不保存完整提示词、代码、模型思考或工具输出。关闭历史记录会停止新增，已有记录可主动移除。重启后的历史活动状态显示未知，不当作正在运行的任务。

退出会移除软件岛面。彻底移除前，在“应用接入”逐个移除已安装的接入，再删除应用。备份不会自动删除。不要在安装接入后直接移动应用包，hooks 中使用绝对路径；移动后从新位置重新点击“接入”更新路径。

详细验证边界见 [验收记录](docs/verification.md)。
