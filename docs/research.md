# 消息驱动的 Go agent 底座调研

整套系统定名为 Rivermooter：Rivermooter-Ford 是消息中转平台，Rivermooter-Warden 是 agent 底座（每个 bot 是一个 Warden 实例），Rivermooter-Rune 是消息协议，Rivermooter-Hold 是沙箱环境。下文简称 Ford、Warden、Rune、Hold，协议细节见 [Rivermooter-Rune 草案 v0.1](https://github.com/Rivermooter/Rune/blob/main/spec/v0.1.md)。

2026-12-30

## 结论

这件事值得做，而且用 Go 合适：现有 claw 类项目几乎都把平台适配器写进 agent 进程里，"消息源和 agent 分开、agent 只认统一格式"这一层目前没有成熟的开源实现。

- **统一格式**：不用自己发明。外层用 CloudEvents，内层照 Satori 或 OneBot 12 的资源和消息段；国内的 onebots 已经是一个现成的多平台转多协议网关，可以当 Ford 的第一版。
- **持久化**：照 pi-durable 的思路，在 Go 里用 SQLite 写一个小的提交日志，带 requestId 去重、工具调用先记"认领"、崩溃后重放。等需要跨机器时再考虑 Restate 或 DBOS。
- **常备能力**：MCP 用官方 Go SDK，skill 兼容 SKILL.md，记忆做成可选的 MCP 或 skill；代理循环自己写，不建议套 Eino 或 ADK Go。
- **环境**：一份分层装机脚本，同时产出 Docker 镜像和 Instabox 快照；Instabox 标准模板已带 Go、Rust、Python，补上绘图、ffmpeg、Manim 和中文字体即可。computer use 这一步可以不做。
- **最接近的参考**：NanoClaw 的收件箱/发件箱数据库解耦、Hermes 的投递账本、PicoClaw 的 Go 版 MCP 和 skill 实现。

## 名词核实

你提到的几个名字都有对应的真实项目，下面是核实结果。

| 你说的 | 实际指的 | 语言 | 要点 |
| --- | --- | --- | --- |
| claw 系列 | [OpenClaw](https://ossinsight.io/blog/the-openclaw-forks-wave-2026) 及 2026 年初涌现的一批轻量复刻 | TS / Rust / Go / Python / Zig | OpenClaw 约 33.6 万 star，带 50+ channel；复刻里 Rust 有 ZeroClaw，Go 有 PicoClaw，Python 有 nanobot，TS 有 NanoClaw，Zig 有 NullClaw |
| 爱马仕 | [Hermes Agent](https://hermesagent.com/docs/user-guide/messaging)（Nous Research） | Python | 一个 gateway 进程里同时连 30 来个平台（含 QQ 官方机器人插件），agent 以线程跑在同一进程 |
| 派 | [Pi](https://github.com/badlogic/pi-mono)（原 badlogic/pi-mono，现归 earendil-works） | TypeScript | 极简的编码 agent，拆成 pi-ai、pi-agent-core、pi-coding-agent 等包，靠扩展和 skill 定制 |
| 派 Durable | [pi-durable](https://pi.dev/durable)（@earendil-works/pi-durable） | TypeScript | Pi 的持久化运行时：对话、任务、文档全部按提交落盘，崩溃后从检查点续跑 |

你说的"像派 Durable 一样持久"，最贴近的参照就是 pi-durable 的模型：输入走 submit，状态按原子提交写进 SQLite 或 JSONL，任务按步检查点，工具标记是否可重放。

## 现有同类项目怎么接消息

主流 claw 都把平台适配器和 agent 放在同一个进程里，只有 NanoClaw 用数据库把两边隔开，这正好印证了你说的耦合问题。

| 项目 | 语言 | 消息怎么进 agent | 持久化 | MCP / skill | 隔离 |
| --- | --- | --- | --- | --- | --- |
| [Hermes Agent](https://hermesagent.com/docs/user-guide/messaging) | Python | 一个 gateway 进程内置 30 来个平台适配器，按会话路由给同进程里的 agent 线程 | 会话存储；回复写入投递账本 state.db，崩溃后补发 | 有 | 工具子进程 |
| [ZeroClaw](https://github.com/zeroclaw-labs/zeroclaw) | Rust | 30+ 适配器在 crates/zeroclaw-channels，全部汇入同一个 agent 循环；另有 HTTP/WebSocket gateway 和 ACP（stdio JSON-RPC） | SQLite（含向量）、单个 TOML 配置 | 有 | Landlock、Bubblewrap、Seatbelt、Docker 可选 |
| [PicoClaw](https://github.com/sipeed/picoclaw) | Go | 19+ 适配器同进程，webhook 类共用 Gateway HTTP 服务；v0.2.4 加了 EventBus | config.json、JSONL 记忆 | MCP 支持 stdio/SSE/HTTP；SKILL.md | 有执行策略，细节未公开 |
| [NanoClaw](https://github.com/qwibitai/nanoclaw) | TypeScript | 宿主进程收消息后写入每个会话的 inbound.db，唤醒容器；容器回写 outbound.db，宿主再投递 | 每会话两个 SQLite，各只有一个写入方 | 底层用 Claude Agent SDK | 每个 agent 组一个 Docker 容器，凭证不进容器 |

对你最有参考价值的是两点：NanoClaw 用"收件箱数据库 + 发件箱数据库"把消息和 agent 解开，Hermes 用投递账本保证回复不丢。PicoClaw 是 Go 里最成熟的同类，约 3 万 star，最新 v0.2.9（2026-05-28），可以直接读它的 MCP 和 skill 实现。

## 统一消息格式的已有做法

统一格式不用从零设计：外层信封用 CloudEvents，内层消息体参照 Satori 或 OneBot 12 的资源和消息段，就能覆盖 QQ、Telegram、WhatsApp 等平台。

| 方案 | 定位 | 可借鉴的地方 |
| --- | --- | --- |
| [OneBot 12](https://onebots.pages.dev/en/protocol/onebot-v12) | 国内 QQ 机器人生态的事实标准，V12 改为跨平台 | 消息是消息段数组，每段 {type, data}；传输有 HTTP、正向和反向 WebSocket |
| [Satori](https://satori.js.org/en-US/protocol/) | Koishi 社区的跨平台协议 | 资源模型清楚（平台、频道、群组、用户、消息）；每个事件带递增 sn，断线 10 秒内按 sn 补推，见[事件说明](https://satori.js.org/en-US/protocol/events.html) |
| [onebots](https://onebots.pages.dev/en/protocol/onebot-v12) | 现成的多平台到多协议网关 | 把 QQ、微信、Telegram、Discord 等账号统一转成 OneBot 11/12、Satori、Milky、MCP 输出，和你设想的 Ford 最接近 |
| [CloudEvents 1.0](https://github.com/cloudevents/spec/blob/main/cloudevents/spec.md) | CNCF 的通用事件信封 | 只规定 id、source、specversion、type 四个必填字段，id + source 用来去重；有 Go SDK |
| [Chat SDK](https://vercel.com/docs/chat-sdk/adapters) | Vercel 的 TS 统一聊天层 | 平台适配器和状态适配器分开；文档明确说状态适配器只管协调，持久执行要另接 Workflows |
| [mautrix bridgev2](https://mau.fi/blog/2026-04-mautrix-release/) | Matrix 桥接框架（Go） | WhatsApp、Telegram、Signal、Slack 等桥都用 Go 写，可当作 Go 写平台适配器的参考 |

建议信封长这样：CloudEvents 的 id、source（平台/账号）、type（如 message.created）、time，加上扩展字段 conversation、sender、sn；data 里放 Satori 风格的消息对象和消息段数组。agent 只认这个结构，不认任何平台 SDK。

## 持久化怎么做

建议先在 Go 里自己实现一套小的"pi-durable 式"日志：SQLite 一个库，所有状态按原子提交写入，崩溃后重放；外部引擎等规模上来再接。

| 方案 | 部署 | 适合你的程度 |
| --- | --- | --- |
| [pi-durable](https://raw.githubusercontent.com/earendil-works/pi/main/packages/durable/README.md) 的模型（照着重写） | 嵌入式，SQLite WAL 或 JSONL | 最高：就是为 agent 设计的 |
| [DBOS Transact Go](https://docs.dbos.dev/golang/programming-guide) | 库，但必须有 Postgres | 中：步骤级检查点和队列现成，多一个数据库 |
| [Restate](https://www.restate.dev/vs/temporal) | 单个二进制，自带存储，有 Go SDK | 中：按 key 的 Virtual Object 正好对应"一个对话一个状态"，但要多跑一个服务 |
| [Temporal](https://temporal.io/blog/the-immortal-life-of-pi-running-the-pi-coding-agent-on-temporal) | 四个服务加外部数据库 | 低：太重，但它给 Pi 做的改造值得抄思路 |

pi-durable 和 pi-temporal 里有几条设计可以直接照搬：

1. 输入都带 requestId，同一条消息重复投递只算一次；会话忙时新消息排队、插话或拒收。
2. 对话是不可变条目的转录，状态由转录推出来；模型已返回的答案先落盘，重试时不再付费调一次。
3. 工具运行前先写"认领"记录，结果写在旁边；只有标了可重放的工具才在崩溃后重跑，其余返回"结果未知"，让模型先查现状。
4. 等待、重试和定时器存成截止时间，进程重启后照样触发。
5. 回复写进发件箱或投递账本，由 Ford 确认送达后才标记完成。

## Go 生态里能用的东西

Go 已经有官方 MCP SDK 和主流模型厂商的官方 SDK，但 agent 框架都偏重，建议代理循环自己写，只引用这几个底层库。

| 库 | 维护方 | 现状 | 建议 |
| --- | --- | --- | --- |
| [MCP Go SDK](https://github.com/modelcontextprotocol/go-sdk) | MCP 官方，与 Google 合作维护 | v1.7.0 起支持 2026-07-28 版规范，客户端和服务端都有 | 直接用 |
| [anthropic-sdk-go](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/go.md)、openai-go | 厂商官方 | 流式、工具调用齐全 | 自己包一层统一的 Provider 接口，类似 pi-ai |
| [Eino](https://github.com/cloudwego/eino) | 字节 CloudWeGo | 1.37 万 star；ChatModelAgent 内置 ReAct 循环，支持中断后从检查点恢复 | 可参考或借用组件，概念较多 |
| [ADK Go](https://developers.googleblog.com/en/adk-go-10-arrives/) | Google | 1.0 于 2026-03-31 发布；顺序、并行、循环 agent，工具可要求人工确认，A2A | 偏 Google 生态，参考其事件模型 |
| [Genkit Go、LangChainGo](https://encore.dev/articles/best-go-framework-for-building-ai-agents) | Google；社区 | 都不自带检查点，后台运行要自己加队列 | 不建议作底座 |

skill 部分只要兼容 SKILL.md 格式（YAML frontmatter 里写 name 和 description），就能复用 Claude Code、Pi、PicoClaw 的现成 skill。

## 沙箱与预装环境

建议把"装机顺序"写成一份脚本加一份清单，同一份脚本既能打成 Docker 镜像，也能在 Instabox 上跑一遍再存成快照；这是市面上各家沙箱的通用做法。

| 方案 | 预装方式 | 隔离 | 备注 |
| --- | --- | --- | --- |
| [Instabox](https://blog.51sec.org/2026/12/instabox-free-linux-machine-in-cloud.html) | 配好一台机器后存快照，再从快照开新机器 | 完整 Linux 虚拟机，有 root 和 Docker | 标准模板已带 Go、Rust、Python、Node、Chromium；免费档 4 核 8 GiB、5 个快照，空闲 30 分钟自动暂停。你已经连了它的 MCP |
| [E2B](https://e2b.dev/docs/template/quickstart.md) | 用代码定义模板，启动命令在构建时跑完并存进快照 | 微虚拟机 | 新沙箱打开时进程已在运行 |
| [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/templates) | Dockerfile，或把配好的沙箱 save 成模板 | 跑在虚拟机里 | 仍是实验功能，需 Docker Desktop 4.58+ |
| 自建：容器 + gVisor 或 Firecracker | Dockerfile | [见 Fly.io 对比](https://fly.io/learn/firecracker-vs-gvisor/) | 普通容器共享宿主内核，边界最弱；gVisor 用 Go 写、启动快但系统调用有损耗；Firecracker 边界最强，需要 KVM |

镜像里建议分层装，每层可单独开关：

1. 基础层：Debian、git、curl、ripgrep、jq、中文字体（画图和渲染中文必备）。
2. 语言层：Go、Rust、Python（uv）、Node。
3. 能力层：matplotlib 等绘图库、ffmpeg、[Manim](https://hub.docker.com/r/manimcommunity/manim) 做简单动画、无头 Chromium 做网页抓取。
4. agent 层：你的 Go 二进制、skill 目录、默认 MCP 配置。

凭证不要放进镜像或沙箱。NanoClaw 的做法值得照做：沙箱对外请求经过一个凭证网关，由网关注入密钥并限流。

## Go、Rust、C 怎么选

选 Go 是对的：agent 大部分时间在等模型和工具返回，是典型的 IO 密集型工作，goroutine 加 channel 正好对应"一个对话一个信箱"。

| 维度 | Go | Rust | C |
| --- | --- | --- | --- |
| 并发模型 | goroutine + channel，context 做取消和超时 | async/await + tokio，写法更繁 | 自己写事件循环或线程池 |
| MCP 与模型 SDK | 官方 MCP SDK、Anthropic 和 OpenAI 官方 SDK 都有 | 有，生态略小 | 基本没有，要自己解析 JSON-RPC |
| 内存与体积 | PicoClaw 实测约 10–20 MB | ZeroClaw 单二进制 | 最小；作参考，Zig 写的 [NullClaw](https://www.marktechpost.com/2026/03/02/meet-nullclaw-the-678-kb-zig-ai-agent-framework-running-on-1-mb-ram-and-booting-in-two-milliseconds/) 只有 678 KB、约 1 MB 内存 |
| 处理不可信输入的安全性 | 内存安全，有 GC | 内存安全，无 GC | 容易出越界，消息和工具输出都是不可信数据 |
| 周边生态 | mautrix 桥、gVisor、Restate/DBOS/Temporal 的 Go SDK | 沙箱类库丰富 | 少 |
| 开发速度 | 快，交叉编译简单 | 慢 | 最慢 |

Go 的代价是体积和内存比 Rust/Zig 大一个数量级，但你的 bot 跑在沙箱或服务器上，不是 10 美元的开发板，这个差距不影响使用。并发上建议每个对话一个 goroutine，用带缓冲的 channel 当信箱，同一对话内严格串行、不同对话并行，和 Restate 的按 key 串行是一个思路。

## 建议架构与第一步

建议分三层：Ford 管各个平台，Warden 管思考和落盘，Hold 管执行；各个 bot 不共享进程，只共享底座代码和镜像。

```mermaid
flowchart LR
  subgraph P[各平台]
    QQ[QQ]
    TG[Telegram]
    WA[WhatsApp]
    FS[飞书 / 钉钉]
    WEB[邮件 · 网页]
  end
  FORD["Rivermooter-Ford<br/>消息中转平台<br/>适配器把消息转成 Rune 扁平消息<br/>存全量，按路由裁剪后推送<br/>投递账本：送达后确认"]
  subgraph W["Rivermooter-Warden（Go 单二进制，一个 bot 一件事）"]
    IN[信箱 · 每对话串行]
    LOOP[代理循环 · 模型与工具往返]
    TOOLS[工具层 · MCP · skill · 记忆]
    LOG[SQLite 持久化日志<br/>转录 · 检查点 · 定时器 · 发件箱]
  end
  OTHER["其它 bot<br/>开会 bot：只订阅会议群<br/>题目 bot：只订阅题目频道<br/>同一底座，换配置和 skill"]
  HOLD["Rivermooter-Hold 沙箱快照（Instabox 或 Docker）<br/>Go · Rust · Python · Node · 中文字体<br/>matplotlib · ffmpeg · Manim · 无头 Chromium"]
  GW[凭证网关 · 注入密钥、限流]
  QQ & TG & WA & FS & WEB --> FORD
  FORD -- Rune 消息 --> IN
  IN --> LOOP --> TOOLS
  LOOP --> LOG
  LOG -- 回复 --> FORD
  FORD -- 按订阅路由 --> OTHER
  TOOLS -- 执行代码、画图、搜索 --> HOLD
  HOLD --> GW
```

bot 只订阅自己关心的会话，回复写进发件箱，由 Ford 送达后确认；代码和画图都在沙箱里跑，密钥只在凭证网关。

### bot 在沙箱外怎么连沙箱

已定（12 月 30 日）：bot 放在沙箱外，用内嵌工具连沙箱。bot 自带 run\_code、read\_file、write\_file 这类工具，工具内部调用沙箱的执行和文件接口；MCP 只用来接搜索、记忆等第三方工具。

| 做法 | 怎么连 | 好处 | 代价 |
| --- | --- | --- | --- |
| 内嵌工具 + 沙箱接口（推荐） | 底座里定义一个 Sandbox 接口（Exec、ReadFile、WriteFile），后端分别走 Docker Engine API 的 exec 和归档接口，或 Instabox 的 exec 和文件接口 | 工具定义、超时、"认领"记录都在 bot 进程里，崩溃重放好控制；换沙箱只换后端 | 每种沙箱写一个后端，代码量不大 |
| 沙箱里跑 MCP server | 沙箱里常驻一个小 Go 服务，用 streamable HTTP 暴露执行和文件工具，bot 作为 MCP 客户端去连 | 标准协议，别的 agent 也能直接用 | 多一个常驻进程和对外端口，要做鉴权；调用断在半路时 bot 不知道命令跑没跑，持久化更难做 |
| 沙箱里跑自定义守护进程 | 类似 E2B 的 envd，沙箱内一个进程收 HTTP 或 gRPC 命令 | 能流式回传输出、管理长时间运行的进程 | 等于把 Instabox、E2B 已有的东西再写一遍 |

放在沙箱外的主要原因是密钥和对话日志：bot 在沙箱里时，模型写的代码能读到 bot 的 API 密钥和 SQLite 日志；放在外面，沙箱空闲时还能暂停或按会话新开，bot 本身照常在线。画好的图和动画由 ReadFile 取回 bot，再经 Ford 发出去。以后想让别的 agent 共用沙箱，把同一个 Sandbox 接口包一层 MCP server 即可，两种做法不冲突。

建议的开发顺序：

1. 定 Rune 的 JSON Schema（id、source、type、conversation、sender、sn、消息段数组），先写一个假 Ford 从本地 WebSocket 喂消息，不接真平台。
2. 写 Warden 的最小闭环：信箱 goroutine、代理循环、Provider 接口（先接一家模型）、SQLite 日志和崩溃重放。
3. 接 MCP Go SDK 和 SKILL.md 加载；记忆做成一个可选的 MCP 服务或 skill。
4. 写装机脚本，在 Instabox 上跑一遍存成快照，同一脚本再出一份 Dockerfile。
5. Ford 第一版用 onebots 或现成的 OneBot/Satori 实现接 QQ，再转成 Rune 消息。

## 来源

- [OpenClaw 分叉潮（OSS Insight）](https://ossinsight.io/blog/the-openclaw-forks-wave-2026)
- [Hermes Agent 消息网关文档](https://hermesagent.com/docs/user-guide/messaging)
- [Pi 仓库（pi-mono）](https://github.com/badlogic/pi-mono)
- [Pi Durable 介绍](https://pi.dev/durable)
- [pi-durable README](https://raw.githubusercontent.com/earendil-works/pi/main/packages/durable/README.md)
- [Temporal：在 Temporal 上跑 Pi（2026-10-08）](https://temporal.io/blog/the-immortal-life-of-pi-running-the-pi-coding-agent-on-temporal)
- [PicoClaw](https://github.com/sipeed/picoclaw)
- [ZeroClaw](https://github.com/zeroclaw-labs/zeroclaw)
- [NanoClaw](https://github.com/qwibitai/nanoclaw)
- [NullClaw 介绍（MarkTechPost）](https://www.marktechpost.com/2026/03/02/meet-nullclaw-the-678-kb-zig-ai-agent-framework-running-on-1-mb-ram-and-booting-in-two-milliseconds/)
- [Satori 协议](https://satori.js.org/en-US/protocol/)、[Satori 事件](https://satori.js.org/en-US/protocol/events.html)
- [OneBot V12 与 onebots](https://onebots.pages.dev/en/protocol/onebot-v12)
- [CloudEvents 规范](https://github.com/cloudevents/spec/blob/main/cloudevents/spec.md)
- [Vercel Chat SDK 适配器](https://vercel.com/docs/chat-sdk/adapters)
- [mautrix 2026 年 4 月发布说明](https://mau.fi/blog/2026-04-mautrix-release/)
- [MCP Go SDK](https://github.com/modelcontextprotocol/go-sdk)
- [Claude Go SDK 文档](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/go.md)
- [Eino](https://github.com/cloudwego/eino)
- [ADK Go 1.0 发布](https://developers.googleblog.com/en/adk-go-10-arrives/)
- [Go agent 框架对比（Encore）](https://encore.dev/articles/best-go-framework-for-building-ai-agents)
- [DBOS Go 编程指南](https://docs.dbos.dev/golang/programming-guide)
- [Restate 与 Temporal 对比](https://www.restate.dev/vs/temporal)
- [Instabox 介绍（51sec）](https://blog.51sec.org/2026/12/instabox-free-linux-machine-in-cloud.html)
- [E2B 模板](https://e2b.dev/docs/template/quickstart.md)
- [Docker Sandboxes 模板](https://docs.docker.com/ai/sandboxes/templates)
- [Firecracker 与 gVisor 对比（Fly.io）](https://fly.io/learn/firecracker-vs-gvisor/)
- [Manim 官方镜像](https://hub.docker.com/r/manimcommunity/manim)
