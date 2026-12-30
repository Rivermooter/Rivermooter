# Rivermooter

消息驱动的 Go agent 底座。各平台的消息先汇到一处，转成统一格式，再按订阅推给各个 bot；每个 bot 只认统一格式，不碰平台 SDK，代码在沙箱里跑。

| 部分 | 作用 | 仓库 |
| --- | --- | --- |
| Rivermooter-Ford | 消息中转平台：接各平台，存全量消息，按路由推给 bot，投递回复 | [Rivermooter/Ford](https://github.com/Rivermooter/Ford)（第一版：OneBot 接 QQ） |
| Rivermooter-Warden | Go agent 底座：一个 bot 一个实例，信箱、代理循环、工具、SQLite 持久化 | [Rivermooter/Warden](https://github.com/Rivermooter/Warden)（接 Claude、OpenAI、Gemini、DeepSeek 等模型，MCP、技能、记忆，Docker 和 Instabox 沙箱） |
| Rivermooter-Rune | 消息协议：扁平消息、WebSocket 帧、动作 | [Rivermooter/Rune](https://github.com/Rivermooter/Rune) |
| Rivermooter-Hold | 沙箱环境：Instabox 快照或 Docker 镜像 | [Rivermooter/Hold](https://github.com/Rivermooter/Hold) |

## 架构

```mermaid
flowchart LR
  P[QQ · Telegram · WhatsApp · 飞书 · 邮件] --> F[Rivermooter-Ford]
  F -- Rune 事件 --> W1[Warden：开会 bot]
  F -- Rune 事件 --> W2[Warden：题目 bot]
  W1 -- Rune 动作 --> F
  W2 -- Rune 动作 --> F
  W1 -- Sandbox 接口 --> H[Rivermooter-Hold]
  W2 -- Sandbox 接口 --> H
```

已定的几件事：

- 消息扁平化：Ford 存完整记录，推给 bot 时只挑它需要的字段，见 [Rune 草案 v0.1](https://github.com/Rivermooter/Rune/blob/main/spec/v0.1.md)。
- bot 在沙箱外：Warden 自带 run_code、read_file、write_file 等内嵌工具，经 Sandbox 接口（Exec、ReadFile、WriteFile）调沙箱；MCP 只接搜索、记忆等第三方工具。
- 用 Go 写，代理循环自己写，MCP 用官方 Go SDK，skill 兼容 SKILL.md。

## 文档

- [调研报告：消息驱动的 Go agent 底座](docs/research.md)

## 开发顺序

五步都已写完第一版。

1. 定好 Rune，先写一个假 Ford 从本地 WebSocket 喂消息，不接真平台。
2. 写 Warden 的最小闭环：信箱 goroutine、代理循环、Provider 接口（先接一家模型）、SQLite 日志和崩溃重放。
3. 接 MCP Go SDK 和 SKILL.md 加载；记忆做成可选的 MCP 服务或 skill。
4. 写装机脚本，在 Instabox 上跑一遍存成快照，同一脚本再出一份 Dockerfile。
5. Ford 第一版用现成的 OneBot 实现（NapCat、Lagrange）接 QQ，再转成 Rune 消息。

调研报告第 1 步里提到的 CloudEvents 信封，后来在 Rune v0.1 里改成了扁平消息，以 Rune 草案为准。

## 许可证

[MIT](LICENSE)
