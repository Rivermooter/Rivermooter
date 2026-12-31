# Rivermooter

消息驱动的 Go agent 底座。各平台的消息由接入端转成统一格式，汇到 Ford 存起来，再按路由推给各个 bot；每个 bot 只认统一格式，不碰平台 SDK，代码在沙箱里跑。接入端按平台分开，每个平台一个独立的小程序、一个仓库，命名为 Ford-<平台>（Ford-QQ、以后的 Ford-WeChat、Ford-Discord），可以装在任何机器上，连到 Ford 就能收能发。

| 部分 | 作用 | 仓库 |
| --- | --- | --- |
| Rivermooter-Ford | 消息中转平台：收接入端推来的消息，存全量，按路由推给 bot，把回复交给接入端发出去 | [Rivermooter/Ford](https://github.com/Rivermooter/Ford) |
| Rivermooter-Ford-QQ | QQ 接入端（程序 ford-qq）：对接 NapCat 等 OneBot 实现，把 QQ 消息转成 Rune 推给 Ford，按 Ford 的要求发回 QQ | [Rivermooter/Ford-QQ](https://github.com/Rivermooter/Ford-QQ) |
| Rivermooter-Warden | Go agent 底座：一个 bot 一个实例，信箱、代理循环、工具、SQLite 持久化 | [Rivermooter/Warden](https://github.com/Rivermooter/Warden)（接 Claude、OpenAI、Gemini、DeepSeek 等模型，MCP、技能、记忆，Docker 和 Instabox 沙箱） |
| Rivermooter-Rune | 消息协议：扁平消息、bot 和接入端两边的 WebSocket 帧、动作、错误码；还有写接入端用的 Go 包 adapter | [Rivermooter/Rune](https://github.com/Rivermooter/Rune) |
| Rivermooter-Hold | 沙箱环境：Instabox 快照或 Docker 镜像 | [Rivermooter/Hold](https://github.com/Rivermooter/Hold) |

## 架构

```mermaid
flowchart LR
  Q[QQ] --- A1[Ford-QQ]
  X[微信] --- A2[Ford-WeChat（待写）]
  D[Discord · Telegram · ……] --- A3[Ford-Discord 等（待写）]
  A1 -- Rune 接入端接口 --> F[Rivermooter-Ford]
  A2 -- Rune 接入端接口 --> F
  A3 -- Rune 接入端接口 --> F
  F -- Rune 事件 --> W1[Warden：开会 bot]
  F -- Rune 事件 --> W2[Warden：题目 bot]
  W1 -- Rune 动作 --> F
  W2 -- Rune 动作 --> F
  W1 -- Sandbox 接口 --> H[Rivermooter-Hold]
  W2 -- Sandbox 接口 --> H
```

已定的几件事：

- 消息扁平化：Ford 存完整记录，推给 bot 时只挑它需要的字段，见 [Rune 草案 v0.2](https://github.com/Rivermooter/Rune/blob/main/spec/v0.2.md)。
- 接入端和 Ford 分开：每个平台一个接入端，各自一个仓库，按平台命名为 Ford-<平台>，用 WebSocket 连 Ford 的 /v1/adapter，只管收和发；存储、路由、补推都在 Ford。写接入端用 Rune 仓库的 adapter 包。
- 聊天地址：platform、account、chat_type（private、group、channel、thread）、chat_id，加一个可选的 chat_parent 表示上一层空间（Discord 服务器、QQ 频道等），id 一律当字符串，不去解析。
- bot 在沙箱外：Warden 自带 run_code、read_file、write_file 等内嵌工具，经 Sandbox 接口（Exec、ReadFile、WriteFile）调沙箱；MCP 只接搜索、记忆等第三方工具。
- 用 Go 写，代理循环自己写，MCP 用官方 Go SDK，skill 兼容 SKILL.md。

## 文档

- [交接文档](HANDOFF.md)：接手这个项目先看这一份：架构、已定的事和原因、各仓库状态、怎么跑、待办
- [本地链路脚本](scripts/run-chain.sh)：不登录 QQ、不调模型，把 QQ → Ford-QQ → Ford → Warden → QQ 跑一遍
- [调研报告：消息驱动的 Go agent 底座](docs/research.md)

## 开发顺序

五步都已写完第一版。

1. 定好 Rune，先写一个假 Ford 从本地 WebSocket 喂消息，不接真平台。
2. 写 Warden 的最小闭环：信箱 goroutine、代理循环、Provider 接口（先接一家模型）、SQLite 日志和崩溃重放。
3. 接 MCP Go SDK 和 SKILL.md 加载；记忆做成可选的 MCP 服务或 skill。
4. 写装机脚本，在 Instabox 上跑一遍存成快照，同一脚本再出一份 Dockerfile。
5. Ford 第一版用现成的 OneBot 实现（NapCat、Lagrange）接 QQ，再转成 Rune 消息。后来（Rune v0.2）把 QQ 这部分拆成独立的接入端，放进单独的仓库 Ford-QQ（程序 ford-qq）。

下一步：照 Ford-QQ 写 Ford-WeChat、Ford-Discord 等接入端。

调研报告第 1 步里提到的 CloudEvents 信封，后来在 Rune 里改成了扁平消息，以 Rune 草案为准。

## 许可证

[MIT](LICENSE)
