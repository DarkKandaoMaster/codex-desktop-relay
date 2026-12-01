# codex-desktop-relay

这是一个 Agent Skill（适用于 Claude Code 等），让另一个 AI 在 Mac 上直接给 Codex 桌面端发消息、等它跑完、取回回复，不用人在两个 AI 之间来回复制粘贴。

为什么需要它：有些事只有 Codex 桌面端做得了（浏览器扩展、computer-use、已登录的网页），Codex CLI 有时连不上这些能力。以前只能由人把任务转交给桌面端，有了这个技能，AI 可以自己发。

## 它怎么做

1. 用 `codex://threads/new?prompt=…` 深链接把消息预填进桌面端的输入框（深链接本身不会自动发送）。
2. 把 Codex 窗口切到前台，模拟按一次回车发出去。
3. 读 `~/.codex` 里的会话记录，确认消息发出，等这一轮结束，打印 Codex 的最后一条回复。

## 前提

- macOS，装了 Codex 桌面端（独立的 Codex.app 或 ChatGPT.app 里的 Codex），并且正开着。
- 运行脚本的程序（VS Code、终端等）有「辅助功能」权限，用来模拟回车。
- 系统自带的 `python3`、`sqlite3`、`osascript`（macOS 自带；第一次用 `python3` 可能提示装命令行工具）。

## 安全提示

发出去的消息会由 Codex 桌面端按它**当前的权限设置**执行。如果桌面端开着「完全访问」，等于让调用方 AI 间接拿到了同样的权限：浏览器里已登录的账号、本机文件、终端命令都可能被动到。只在你信任调用方、并且清楚要做什么的时候用。

## skill 目录

```
codex-desktop-relay/
├── SKILL.md              # 给模型的说明：原理、用法、派活写法、排错
└── scripts/
    └── codex_send.sh     # send / wait / last 三个子命令
```

## 安装

```bash
ln -s "$PWD/codex-desktop-relay" ~/.claude/skills/codex-desktop-relay
```

## 局限

- 发送瞬间会抢一下前台焦点。
- 新会话的工作目录跟随桌面端当前选中的项目，深链接不能指定。
- 依赖桌面端未公开的深链接和本地数据库结构，Codex 升级后可能失效。失效时先跑 SKILL.md 末尾的连通测试。
- 输入框里如果已经有没发出去的草稿，深链接的预填可能和草稿混在一起，发之前最好保持输入框为空。
- 只支持 macOS。

已在 ChatGPT.app 内置的 Codex（2026-12）上实测通过。
