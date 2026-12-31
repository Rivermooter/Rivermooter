# Rivermooter

消息驱动的 Go agent 底座。接入端把不同平台的消息转成 Rune，Ford 负责存储和路由，Warden 负责处理和回复。默认接入端按平台命名为 `Ford-<平台>`，同一平台的其他实现另加后缀。

| 部分 | 作用 | 仓库 |
| --- | --- | --- |
| Rivermooter-Ford | 消息中转平台：收接入端推来的消息，存全量，按路由推给 bot，把回复交给接入端发出去 | [Rivermooter/Ford](https://github.com/Rivermooter/Ford) |
| Rivermooter-Ford-QQ | 默认 QQ 接入端 `ford-qq`：QQ 官方机器人长连接，支持私聊和群 @ 文字消息 | [Rivermooter/Ford-QQ](https://github.com/Rivermooter/Ford-QQ) |
| Rivermooter-Ford-QQ-NapCat | 暂缓开发的 OneBot v11 接入端 `ford-qq-napcat`，保留 `fakeqq` 模拟工具 | [Rivermooter/Ford-QQ-NapCat](https://github.com/Rivermooter/Ford-QQ-NapCat) |
| Rivermooter-Warden | Go agent 底座：一个 bot 一个实例，信箱、代理循环、工具、SQLite 持久化 | [Rivermooter/Warden](https://github.com/Rivermooter/Warden)（接 Claude、OpenAI、Gemini、DeepSeek 等模型，MCP、技能、记忆，Docker 和 Instabox 沙箱） |
| Rivermooter-Rune | 消息协议：扁平消息、bot 和接入端两边的 WebSocket 帧、动作、错误码；还有写接入端用的 Go 包 adapter | [Rivermooter/Rune](https://github.com/Rivermooter/Rune) |
| Rivermooter-Hold | 沙箱环境：Instabox 快照或 Docker 镜像 | [Rivermooter/Hold](https://github.com/Rivermooter/Hold) |

## 架构

```mermaid
flowchart LR
  Q[QQ 官方机器人] --- A1[Ford-QQ]
  N[NapCat · 暂缓] --- A4[Ford-QQ-NapCat]
  A4 -- Rune 接入端接口 --> F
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
- 接入端和 Ford 分开：每个接入端各自一个仓库，用 WebSocket 连 Ford 的 /v1/adapter，只管收和发；存储、路由、补推都在 Ford。写接入端用 Rune 仓库的 adapter 包。
- 聊天地址：platform、account、chat_type（private、group、channel、thread）、chat_id，加一个可选的 chat_parent 表示上一层空间（Discord 服务器、QQ 频道等），id 一律当字符串，不去解析。
- bot 在沙箱外：Warden 自带 run_code、read_file、write_file 等内嵌工具，经 Sandbox 接口（Exec、ReadFile、WriteFile）调沙箱；MCP 只接搜索、记忆等第三方工具。
- 只面向 Linux，构建时设 `CGO_ENABLED=0`，支持交叉编译。用 Go 写代理循环，MCP 用官方 Go SDK，skill 兼容 SKILL.md。

## 文档

- [交接文档](HANDOFF.md)：接手这个项目先看这一份：架构、已定的事和原因、各仓库状态、怎么跑、待办
- [本地链路脚本](scripts/run-chain.sh)：用 `fakeqq` 验证 Ford-QQ-NapCat → Ford → Warden 的收发，不登录 QQ、不调模型。官方机器人链路的离线测试见 [Ford-QQ](https://github.com/Rivermooter/Ford-QQ#验证)。
- [调研报告：消息驱动的 Go agent 底座](docs/research.md)

## 开发顺序

五步都已写完第一版。

1. 定好 Rune，先写一个假 Ford 从本地 WebSocket 喂消息，不接真平台。
2. 写 Warden 的最小闭环：信箱 goroutine、代理循环、Provider 接口（先接一家模型）、SQLite 日志和崩溃重放。
3. 接 MCP Go SDK 和 SKILL.md 加载；记忆做成可选的 MCP 服务或 skill。
4. 写装机脚本，在 Instabox 上跑一遍存成快照，同一脚本再出一份 Dockerfile。
5. Ford 第一版用 OneBot 接 QQ。Rune v0.2 将它拆成独立接入端，现更名为 Ford-QQ-NapCat。旧克隆请把 origin 改为 `https://github.com/Rivermooter/Ford-QQ-NapCat.git`；Ford-QQ 已改用官方机器人。

下一步：照 Ford-QQ 写 Ford-WeChat、Ford-Discord 等接入端。

调研报告第 1 步里提到的 CloudEvents 信封，后来在 Rune 里改成了扁平消息，以 Rune 草案为准。

## 许可证

[MIT](LICENSE)
