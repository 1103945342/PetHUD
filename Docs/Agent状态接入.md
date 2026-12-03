# PetHUD 本机 Agent 状态接口

PetHUD 是显示端。先在面板里启动 0.0.6 或更新的浮窗，再由同一台设备、同一用户下有权限运行该程序的 Agent 在**生命周期事件**里上报。PetHUD 不读取模型消息、工具名、参数或结果，不执行工具，也不会因为上报而启动浮窗。

## 命令

以下路径用于 roothide 的终端；rootless 下把第一行换成 `HUD=/var/jb/Applications/PetHUD.app/PetHUD`。从原生代码启动子进程时，请按自身 bootstrap 解析该程序的真实路径，并传参数数组。普通沙盒 App 不一定能运行这个入口。

```sh
HUD=/Applications/PetHUD.app/PetHUD
"$HUD" --agent-states             # 列出本版本支持的固定键，无须启动浮窗
"$HUD" --agent-state tool_use    # 工具正在执行
"$HUD" --hud-status              # 当前实际动作、Agent 状态、默认动作及现有诊断
"$HUD" --agent-state clear       # 交还给面板；不是强制改成待机
```

| 键 | 建议的上报时机 | 表现 |
| --- | --- | --- |
| `idle` | Agent 在线、暂时没有工作 | 待机 |
| `thinking` | 开始思考、规划或整理工具结果 | 思考 |
| `tool_use` | 已发起工具调用，或本地工具仍在执行 | 角色摆动扳手 |
| `waiting_tool` | 已派发请求，正在等外部结果 | 沙漏落沙，不需要人操作 |
| `needs_input` | 需要用户补充信息、选择或授权 | 问号气泡，回到 Agent 回应 |
| `retrying` | 可恢复错误后的退避或重试 | 回转箭头 |
| `responding` | 开始向用户输出回复 | 敲键盘 |
| `completed` | 整个任务成功结束，不是单个工具返回 | 高兴 |
| `failed` | 整个任务失败且不再自动重试 | 难过 |
| `sleeping` | Agent 进入休眠或手动暂停 | 睡觉 |

## 映射建议

只在状态变化时发事件，不要为每个输出 token 启动一次进程。同步工具如果没有单独的等待事件，保持 `tool_use` 直到回调结束即可。工具成功返回后通常接 `thinking` 或 `responding`，不要直接当作整轮 `completed`。工具调用需要授权时，先报 `needs_input`，收到授权后再报 `tool_use`；点击宠物不会批准任何操作。

浮窗显示最后一次收到的状态；重复上报相同状态不会重新起播。每个上报都等待 HUD 的回执。一次只展示一个任务；有多个并行工具或会话时，在 Agent 端汇总当前前台任务，串行上报，例如有待用户处理的请求时优先 `needs_input`。不要让后台旧任务的迟到回调清除新任务的显示。

完成或失败动画可保留到下一条事件。需要结束接管时，在取消/退出的清理回调中上报 `clear`，或在动作菜单点「恢复手动动作」。上报只影响运行中 HUD 的内存；不会写用户偏好、改角色、移动宠物或重启浮窗。面板可以在接管期间修改接管结束后的默认动作。没有超时猜测：Agent 异常退出且未发送 `clear` 时，可手动恢复。

## 回执

所有 `--agent-state` 调用在 stdout 输出一行 JSON。退出码 `0` 表示运行中的 HUD 已确认。`agent_state` 是实际接管的键，未接管时是 `null`；`action` 是当前绘制的动作编号，`manual_action` 是面板选定的编号。集成请用字符串键，不要依赖数字。

无效键或参数数量不对返回 `64`，不改现有状态。无法送达时返回 `69`，`error` 为 `hud_not_running`、`restart_hud`（旧浮窗不支持此接口）、`hud_unavailable` 或 `state_not_applied`。上报失败不应让 Agent 的实际工作失败。此接口没有网络监听，也不自带或假设特定 Agent SDK。
