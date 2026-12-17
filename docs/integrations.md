# Agent 任务接入

核对日期：2026-09-08。以下适配已完成官方协议核对、隔离配置测试和事件归一化测试，尚未通过各应用中的真实 Agent 请求完成端到端验收。安装测试只使用临时 HOME，没有改动本机真实应用配置，也没有发起付费模型请求。

## 支持范围

| 来源 / appId | 安装位置，相对于用户目录 | 任务信号与边界 |
| --- | --- | --- |
| Codex / `codex` | `.codex/hooks.json` | UserPromptSubmit、PreToolUse、PostToolUse、PermissionRequest、Stop、SessionEnd。session_id 与 turn_id；安装后仍需在 Codex `/hooks` 审阅并信任 |
| Cursor / `cursor` | `.cursor/hooks.json` | beforeSubmitPrompt、preToolUse、postToolUse、postToolUseFailure、preCompact、stop、sessionEnd。conversation_id 与 generation_id；stop 明确区分 completed、aborted、error |
| Claude Code / `claude` | `.claude/settings.json` | UserPromptSubmit、PreToolUse、PostToolUse、PostToolUseFailure、PermissionRequest、PreCompact、Stop、StopFailure、SessionEnd。StopFailure 表示整轮 API 错误；普通工具失败不等于任务失败 |
| Gemini CLI / `gemini` | `.gemini/settings.json` | BeforeAgent、BeforeTool、AfterTool、BeforeModel、Notification、PreCompress、AfterAgent、SessionEnd。只有 ToolPermission 通知表示等待审批 |
| Windsurf Cascade / `windsurf` | `.codeium/windsurf/hooks.json` | pre_user_prompt、读取/写入/命令/MCP 的 pre/post 事件、post_cascade_response。trajectory_id 与 execution_id；Devin Desktop 现行文档仍使用该路径 |
| OpenCode / `opencode` | `.config/opencode/plugins/hidden-island.js` | JS 加载器引用随应用打包的 `.mjs` 插件。chat.message 开始轮次，messageID 作为可选 turnId；session.status、session.idle、session.error、session.deleted、permission 与 question 事件、工具执行回调 |
| VS Code Copilot / `copilot` | `.copilot/hooks/hidden-island.json` | UserPromptSubmit、PreToolUse、PostToolUse、PreCompact、Stop。当前官方文档支持该用户目录；需相应 VS Code 预览功能，企业策略或项目配置可能影响加载 |
| 通用命令 / `terminal` | 无 Hook 配置 | 使用 `run` 包装一个真实进程；开始、退出和取消依据实际进程状态 |

这里使用默认用户目录。自定义 `CODEX_HOME`、`XDG_CONFIG_HOME`、远程开发主机、容器和云端任务不自动映射成本机任务。VS Code 文档明确说明项目 Hooks 按事件覆盖用户 Hooks；未收到事件时不能推断应用空闲。

Claude 配置可能被 Cursor 的第三方兼容功能和 VS Code 自动读取。Claude 适配要求官方 Claude 公共字段 `transcript_path`，并忽略带 `cursor_version` 的输入，避免已知兼容载荷被误标为 Claude；若第三方今后改变载荷格式，需要重新验收。不会读取该 transcript 文件。

## 桥接器命令

标准库 Python 3，无额外 Python 包。打包后的 Swift 应用通过 `/usr/bin/python3` 和 `.app/Contents/Resources/bridge/island_bridge.py` 的绝对路径调用。安装命令使用 `shlex.quote`，支持应用路径中的空格、中文和单引号。

```sh
python3 bridge/island_bridge.py install --app codex
python3 bridge/island_bridge.py status --app codex
python3 bridge/island_bridge.py uninstall --app codex
python3 bridge/island_bridge.py status
python3 bridge/island_bridge.py run --title "构建" -- swift build
python3 bridge/island_bridge.py run --title "报告" --result /absolute/path/report.pdf -- your-command
```

`hook --app ID --event EventName` 从标准输入读取官方 JSON。它不输出审批决定、提示词、自动续跑内容或其他控制 JSON；无论输入损坏、参数错误、来源未知或磁盘写入失败，都静默以 0 退出。最多读取 1 MiB 输入，超限忽略。Hooks 由来源应用调用，不需要用户手工运行。

`run` 保留子进程的标准输入和输出，不保存命令参数或输出；正常退出码透传。收到 SIGINT、SIGTERM、SIGHUP 时转发给直接子进程，记录取消；信号导致的退出使用常规 `128 + signal` 退出码。不能启动命令时返回 127 或 126。桥接存储失败不会阻止原命令运行。

每个命令支持 `--home DIR` 和 `--data-dir DIR`。`--home` 只替换本工具使用的默认用户目录，便于隔离测试；不会修改进程的 HOME 环境变量。`--data-dir` 指向事件目录本身，安装时会写入生成的 Hook 命令。对 `run`，这些选项必须放在 `--` 与真实命令之前。

状态示例：

```json
{
  "installed": true,
  "appId": "codex",
  "configPath": "/Users/example/.codex/hooks.json",
  "needsTrust": true,
  "message": "Hook configuration installed. Review and trust it with /hooks in Codex; awaiting a real event.",
  "verification": "protocol-tested"
}
```

`installed` 只说明本工具添加的配置存在。`needsTrust` 对已安装的 Codex 返回 true，因为本工具不读取或改写 Codex 的信任记录，不能自动确认用户是否已完成审阅。应用应结合本次真实事件单独展示“已接通”。无参数 `status` 返回八个来源的 JSON 数组。安装或卸载失败返回非零退出码和相同结构的 JSON，额外包含 `error`，说明保存在 `message`。

## 配置保护

- 在既有 JSON 中合并本产品条目，保留其他设置、Hook 及同一组中的其他命令。
- 修改前在原目录保留 `原文件名.hidden-island-随机标识.bak`，备份权限为 0600。不会把原配置内容写入日志。
- 使用原子替换，保留现有配置文件权限；安装进程之间使用文件锁，并在修改前检查原文件内容是否发生变化。
- 重复安装不增加条目，也不因格式差异反复改写文件。卸载仅删除带本产品所有权标识的命令，不删除整个来源配置目录。
- 拒绝无效 JSON、重复字段、非标准数值、错误的 hooks/数组/命令类型、未知 Cursor 配置版本及冲突的 OpenCode 插件；不会用默认配置覆盖它们。JSONC 等非标准 JSON 需手工处理。
- OpenCode 自动加载目录使用 `.js` 加载器；它引用 `.app` 内的 `.mjs` 实现，通过 `child_process.spawn` 参数数组调用 Python，没有 shell 拼接。
- 移动或替换应用包后重新执行安装，更新 Hook 中的绝对路径。卸载前的备份留给用户恢复，不自动清理。

## 标准事件

事件目录为 `~/Library/Application Support/HiddenIsland/events/`。每个事件使用独立随机文件名，经临时文件和原子重命名写入；事件文件权限为 0600。Swift 读取器消费完成后负责清理。

```json
{
  "schemaVersion": 1,
  "eventId": "2f79a9bb-9c06-4d75-adc1-352297cc9d11",
  "appId": "codex",
  "sessionId": "session-1",
  "turnId": "turn-1",
  "kind": "activity",
  "phase": "writing",
  "timestamp": 1788861600.0,
  "project": "project",
  "progress": null
}
```

只保存版本、事件标识、来源、会话、可选轮次、状态、阶段、时间、项目目录名。0.3.0 在 schemaVersion 1 中增加可选的 `workingDirectory` 与 `resultPaths`：工作目录只取明确 cwd，结果仅取显式 `result_paths` / `resultPaths` 或可重复的 `run --result PATH` 参数。只接受规范化的绝对本地路径，每条最多 4096 字符，结果最多 20 条并去重。Windsurf 缺少 cwd 时仅使用 Hook 工作目录名作显示标题；`run` 标题由用户给定。不会保存提示词、消息、代码、命令参数、工具输出、原始错误或思考。当前适配没有可靠总工作量，所以 `progress` 始终为 null。

最近任务元数据保存在本机 `history.json`，最多 100 条、7 天。新轮次与同会话旧轮次分开，重启后的运行/等待记录显示未知。关闭记录开关后停止新增，移除历史不取消实际任务。Codex 的 UUID 会话使用已核对的 `codex://threads/<sessionId>`；其他来源提供返回 App、明确项目/结果路径和复制会话 ID，不猜测私有会话 URL。Finder 和打开文件前会再次检查路径存在性。

未知来源、未知事件或没有有效会话标识的输入被忽略，不生成占位会话。明确的子 Agent 事件不覆盖主 Agent 的状态。OpenCode 对观察到 `parentID` 的子会话进行过滤；插件启动前已有的子会话可能无法识别其父级，但它们的 sessionID 与主会话独立，不会覆盖主任务。

`completed` 表示来源的一次轮次结束回调。Codex、Claude、Gemini、Cursor、VS Code 的其他 Hooks 仍可能继续任务；不能据此声称整个项目目标完成。工具失败返回 activity；失联、长时间无事件和退出应用本身不由桥接器伪造成功。OpenCode 的 retry 保持活动状态，明确审批或提问才显示 waiting；session.error 后同轮次的 idle 不覆盖失败或取消，新 chat.message 才解除该保护。OpenCode 在回调时采集高精度时间，避免独立 Python 进程的启动次序改变事件顺序。

## 官方依据

| 官方资料 | 本次核对的约定 |
| --- | --- |
| [Codex Hooks](https://developers.openai.com/codex/hooks) | `~/.codex/hooks.json`；嵌套 `hooks.Event[].hooks[]`；session_id / turn_id；新 Hook 的信任审阅；PostToolUse 不等于成功的工具退出码 |
| [Claude Code Hooks](https://code.claude.com/docs/en/hooks.md) | `~/.claude/settings.json`；嵌套分组；公共字段包含 transcript_path；PermissionRequest、StopFailure 和子 Agent 字段 |
| [Cursor Hooks](https://cursor.com/docs/hooks.md) | `version: 1`；直接命令数组；conversation_id / generation_id；stop.status 三种枚举 |
| [Cursor Third Party Hooks](https://cursor.com/docs/reference/third-party-hooks.md) | 兼容功能可能同时加载 Claude 用户配置；所有匹配来源都可运行 |
| [Gemini CLI Hook Reference](https://geminicli.com/docs/hooks/reference/) | 嵌套 hooks 分组；timeout 单位毫秒；BeforeAgent/AfterAgent；ToolPermission；AfterTool 的错误不会自动结束整轮 |
| [Windsurf / Devin Cascade Hooks](https://docs.devin.ai/desktop/cascade/hooks.md) | 用户路径 `.codeium/windsurf/hooks.json`；command/show_output；trajectory_id / execution_id；restricted mode 不加载 Hook |
| [OpenCode Plugins](https://opencode.ai/docs/plugins/) | 全局 plugins 目录；插件函数与 event 回调；工具执行回调 |
| [OpenCode SDK 1.18.29](https://registry.npmjs.org/@opencode-ai/sdk/1.18.29) | 官方 npm 包 `dist/v2/gen/types.gen.d.ts` 中 EventSessionStatus、SessionStatus、EventSessionError、EventPermissionAsked、EventQuestionAsked 等字段 |
| [OpenCode Plugin 1.18.29](https://registry.npmjs.org/@opencode-ai/plugin/1.18.29) | 官方 npm 包 `dist/index.d.ts` 中 chat.message 的 sessionID/messageID 与 `tool.execute.before/after` 的 sessionID、tool 字段；不读取 args/output |
| [VS Code Agent Hooks](https://code.visualstudio.com/docs/agent-customization/hooks) | 当前页面日期 2026-09-02；用户位置 `~/.copilot/hooks`；直接命令数组；项目优先级 |
| [VS Code Hooks Reference](https://code.visualstudio.com/docs/agents/reference/hooks-reference) | 八个生命周期事件；Stop 是轮次回调，不保证整个会话变为 inactive；子 Agent 有 agent_id |

## 已执行验证

运行 `python3 -m unittest discover -s bridge -p 'test_*.py'`。0.3.0 当前 32 项测试通过，内容包括：

- 七种应用的官方载荷映射、权限等待、状态结束与敏感内容排除。
- 缺失字段、异常 JSON、未知事件、工具失败、子 Agent 和第三方 Claude 配置兼容来源校验。
- 80 个并发事件完整、独立且具有私有文件权限。
- 临时 HOME 中七种接入安装/状态/卸载，幂等、备份、原设置保留、同组其他命令保留、并发安装及冲突拒绝。
- Node 实际导入生成的 OpenCode JS 加载器，调用插件回调，再由 Python 写入事件；验证过滤子会话、私密载荷不落盘、error 后 idle 不覆盖失败、新轮次重新开始与事件时间顺序。
- 真实通用命令的 0/7 退出码、SIGTERM 取消及事件目录不可写时继续执行。
- 可选绝对工作目录、显式结果路径的净化、去重和边界，以及包装器重复 `--result` 参数。

测试先于实现执行：初始 17 项用例因桥接器尚不存在产生预期失败；实现后通过。后续命令类型保护与兼容来源校验也先记录失败再修复。以上不代表已经在各应用中执行真实新建、已有、并发会话、审批与取消场景；真实联调状态由主应用验收记录维护。
