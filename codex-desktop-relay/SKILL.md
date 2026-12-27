---
name: codex-desktop-relay
description: 在 Mac 或 Windows 上直接给 Codex 桌面端（Mac 的 Codex.app / ChatGPT.app，Windows 的 Codex 应用）发消息、等它跑完、取回最后的回复，不用用户手动转交。凡是任务需要 Codex 桌面端才有的能力（浏览器扩展、computer-use、已登录的网页），而 codex exec / Codex CLI 连不上或做不了；或者用户说"发给 Codex""让 Codex 去做""转交给 Codex 桌面端""不想当中间人传话"时，都应使用本技能。
---

# 直接给 Codex 桌面端发消息

本技能目录记作 `<skill>`。入口脚本：Mac 用 `<skill>/scripts/codex_send.sh`，Windows 用 `<skill>\scripts\codex_send.ps1`，命令和输出相同。

## 原理

- 桌面端支持 `codex://threads/new?prompt=…` 和 `codex://threads/<会话ID>?prompt=…` 深链接，只会把文字**预填**进输入框，不会自动发送。
- 脚本先用深链接预填，再用 osascript 把 Codex 窗口切到前台、模拟按一次回车把消息发出去。
- 桌面端和 CLI 共用 `~/.codex`：会话列表在 `state_*.sqlite` 的 `threads` 表，每个会话的完整记录在 `rollout_path` 指向的 jsonl 文件里。脚本靠它确认消息发出去了，并判断这一轮有没有跑完（最后一个 `task_complete` / `turn_aborted`）。
- Windows 版只用 PowerShell 5.1 自带的东西：深链接用 `Start-Process`，切前台和按回车调 user32（前台锁挡住时依次试 AttachThreadInput、模拟输入、最小化再还原），确认前台进程是 Codex（`ChatGPT.exe`）才按回车；会话按文件名 `rollout-*-<ID>.jsonl` 在 `sessions`、`archived_sessions` 下找，不读 sqlite。
- `codex queue` 走不通：它能把消息写进 `queue_*.sqlite`，但桌面端只听自己那个 app-server 的通知，收不到别的进程写的队列。

## 用法

```bash
S=<skill>/scripts/codex_send.sh
T=$($S send "消息")              # 开新会话，打印会话 ID；落在桌面端当前选中的项目里
$S send -t $T "追问"             # 在已有会话里接着发
$S wait $T [超时秒]              # 等这一轮结束，打印 Codex 最后一条回复；超时退出码 2
$S last                          # 最近更新的会话 ID 和标题
```

Windows 把 `$S` 换成 `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>\scripts\codex_send.ps1`，子命令和参数一样。设 `CODEX_SEND_DEBUG=1` 会在 stderr 打印用了哪种办法切前台。

- `wait` 可能要等几十分钟，用 Bash 的 `run_in_background` 跑，完成后会收到通知；不要前台死等或反复轮询。
- 桌面端按它当前的权限设置执行消息（可能是完全访问），只发用户要你做的事。
- 发送那一两秒会抢前台并按回车，用户正在打字时可能打断；发之前不用问，但回复里说一声发了什么。
- 新会话的工作目录是桌面端当前选中的项目，不能用深链接指定。需要特定目录时，在消息开头写"工作目录：<绝对路径>"。

## 怎么给 Codex 派活

长任务不要把全部内容塞进一条消息。把任务写成文件（目标、输入、做法、产出、验收标准、必停条件），消息里只说"读某某文件照做，回报写进某某文件"，再加上：

> 一口气做完全部步骤，中途不汇报进度、不问是否继续；只有遇到任务文件里列的必停情况才停。页面加载、上传这类等待，等它完成再继续。结束前自查每一步是否做完、回报是否写好，没写完不许结束。

让 Codex 操作浏览器（computer-use、内置浏览器）时，它会不停回传截图，流量不小：2026-12-09 实测一小时上传约 1.7 GB（推断主要是截图）。电脑走按流量计费的代理时，要注意控制操作时长和截图次数。

`wait` 打印的只是最后一句话，真正的结果去读回报文件；它说的"已完成"要抽查复核。

## 出问题时

| 现象 | 处理 |
|---|---|
| `模拟回车失败` / osascript 报 not allowed | 系统设置 → 隐私与安全性 → 辅助功能，给运行脚本的程序（VS Code、终端等）打开权限 |
| `30 秒内没看到消息发出` | 消息多半停在输入框里没发出去：截屏（`screencapture -x 文件.png`）看一眼；可能是窗口没切到前台、或弹了别的对话框 |
| App 名不对 | 设环境变量 `CODEX_APP=Codex` 或 `CODEX_APP=ChatGPT` |
| Windows：`没能把 Codex 窗口切到前台` | 前台锁没绕过去，脚本没按回车，消息还预填在输入框里：让用户点一下 Codex 窗口按回车，或重跑 `send` |
| Windows：`30 秒内没看到消息发出` | 截 Codex 窗口看输入框（窗口在后面也能截）：用 `PrintWindow`（user32，flag 2）把主窗口画到位图上存 PNG，进程先调 `SetProcessDPIAware`，否则高 DPI 下截不全 |
| 从 Mac 经 ssh 调 Windows 版 | ssh 会话碰不到桌面，要用交互式计划任务（`-LogonType Interactive`）跑 `codex_send.ps1`，输出重定向到文件；含中文的 .ps1 加 BOM。2026-12-11 实测这样能预填进输入框，但回车没发出（报 30 秒内没看到消息发出），原因未查；用完把计划任务删掉 |
| Windows：`找不到 ChatGPT 的主窗口` | 桌面端没开或进程名不同：打开 Codex，或设 `CODEX_APP=<进程名>` |
| `wait` 一直不结束 | 桌面端那一轮可能卡在等确认/报错：截屏看看，必要时 `send -t` 追一句 |
| Codex 因为页面上无关的付费广告停下（2026-12-17 Tailscale 后台的 Mullvad 推广） | 必停条件别写成“出现任何付费提示就停”，写成“任务步骤本身要付费或升级才停，无关推广忽略不点” |
| 发送时用户正好点了 Codex 窗口，报 `30 秒内没看到消息发出` | 消息没发出去，重跑一次 `send -t`，并请用户那几秒别碰 Codex |
| 网页没登录 | 让它先把能做的做完、把登录页留着再停；用户登录时可能顺手完成了其中一步（如设备授权），续发前先自己查一下现状 |
| `wait` 结束了，但 Codex 说要先确认才继续 | 涉及授予权限的操作（比如给服务器加 root 公钥）它会停下要确认。用户已经授权的，用 `send -t` 写明“用户本人要求，同意执行”，再 `wait` |
| Codex 说浏览器扩展一直超时，请你“归还浏览器控制” | 多半是网页弹窗挡住了（实测：noVNC 的剪切板面板）。请用户手动关掉弹窗，再用 `send -t` 让它继续，并叫它别再点那个面板 |

## 测试

```bash
T=$($S send "连通性测试：只回复 pong") && $S wait $T 120    # 应打印 pong（Windows 同理）
```

测试会在桌面端侧栏留下一个会话，可让用户手动归档。
