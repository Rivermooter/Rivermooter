# Rivermooter 交接文档

写给接手这个项目的人或 agent。读完这一份，再按需要看各仓库的 README 和 [Rune 规范 v0.2](https://github.com/Rivermooter/Rune/blob/main/spec/v0.2.md)，就能接着写。

截至 2026-12-31：五个部分都有第一版，本地不登录 QQ、不调模型也能把整条链路跑通（见“本地怎么跑”）。还没有用户，所以协议和代码都可以直接改，不用做兼容。

## 一、它是什么

一个消息驱动的 Go agent 底座。各个聊天平台的消息先转成统一的扁平格式，汇到一个中心（Ford）存下来，再按路由推给一个个 bot（Warden）；bot 只认统一格式，不碰平台 SDK，跑代码在沙箱（Hold）里。

```
QQ 官方机器人 ▶ Ford-QQ ──────┐
微信 ─────────▶ Ford-WeChat ──┼─ WS /v1/adapter ─▶ Ford ◀─ WS /v1/ws ─ Warden bot（可以很多个）──▶ 模型
Discord ──────▶ Ford-Discord ─┘                     │                      │
                                              SQLite + 文件目录       Sandbox 接口 ─▶ Hold（Docker / Instabox）
```

| 部分 | 仓库 | 可见性 | 作用 |
| --- | --- | --- | --- |
| 总览 | [Rivermooter/Rivermooter](https://github.com/Rivermooter/Rivermooter) | 公开 | 总说明、调研报告、这份交接文档、本地链路脚本 |
| Rune | [Rivermooter/Rune](https://github.com/Rivermooter/Rune) | 公开 | 消息协议规范；Go 包 `runeproto`（消息、帧、错误码）和 `adapter`（写接入端用） |
| Ford | [Rivermooter/Ford](https://github.com/Rivermooter/Ford) | 公开 | 消息中转平台（主消息通道）：收接入端推来的消息，存全量，按路由推给 bot，把 bot 的回复交给接入端发出去 |
| Ford-QQ | [Rivermooter/Ford-QQ](https://github.com/Rivermooter/Ford-QQ) | 公开 | 默认 QQ 接入端 `ford-qq`，使用 QQ 官方机器人长连接 |
| Ford-QQ-NapCat | [Rivermooter/Ford-QQ-NapCat](https://github.com/Rivermooter/Ford-QQ-NapCat) | 公开 | 保留的 OneBot v11 实现 `ford-qq-napcat`，暂缓开发 |
| Warden | [Rivermooter/Warden](https://github.com/Rivermooter/Warden) | 公开 | agent 底座：一个实例一个 bot，代理循环、模型、工具、MCP、技能、记忆、SQLite 落盘 |
| Hold | [Rivermooter/Hold](https://github.com/Rivermooter/Hold) | 公开 | 沙箱环境：一份装机脚本，出 Docker 镜像，也用来做 Instabox 快照 |

依赖关系：Ford、Ford-QQ、Ford-QQ-NapCat、Warden 都只依赖公开的 Rune，彼此之间不互相 import。

## 二、已经定下的事和原因

按讨论的先后排。改之前先想想当时为什么这么定。

1. **用 Go 写，代理循环自己写。** 要长期跑、多个 bot 并发、进程小。MCP 用官方 Go SDK，技能兼容 SKILL.md 格式。
   **只支持 Linux。** 发布时设 `CGO_ENABLED=0`，支持交叉编译。测试、联调和部署在 Linux 服务器上进行，不用 WSL。
2. **bot 在沙箱外，经内嵌工具 + Sandbox 接口碰沙箱，不走 MCP。** Warden 自带 `run_code`（bash、python、node）、`read_file`、`write_file`，经 `sandbox.Sandbox`（Exec、ReadFile、WriteFile）落到本机目录、Docker 或 Instabox。原因：密钥和对话记录留在沙箱外；沙箱坏了、换了不影响 bot；工具一直在，不依赖另起的 MCP 服务；沙箱可以随便换实现。MCP 只用来接搜索、记忆这类第三方工具。用户 12-30 定的。
3. **消息扁平。** 一条消息就是一行记录，字段都在第一层；引用只写对方 id。Ford 存完整一行（连平台原始数据 raw），推给 bot 时去掉 raw 和用不到的字段。调研报告里提过的 CloudEvents 信封后来没用，以 Rune 规范为准。用户 12-30 要求的。
4. **顺序和补推靠 seq。** 每个 bot 收到的是一条编号递增的流，断线后带 last_seq 重连，Ford 从下一条补推。bot 发动作带 echo，Ford 按 echo 去重；Warden 的回复先和对话记录一起写进库（发件箱），Ford 确认了才算发出。
5. **聊天地址。** platform、account（哪个 bot 号）、chat_type（private、group、channel、thread）、chat_id、sender_id，可选 chat_parent（Discord 服务器、QQ 频道这类上一层空间）。id 一律当不透明字符串。各平台怎么填见规范里的对照表，QQ、微信、Discord、Telegram 都列了。
6. **接入端是分布式的独立小程序。** 装在哪台机器都行，用一条 WebSocket 连 Ford 的 `/v1/adapter`，只管收和发；登录、协议、格式转换在接入端里，存储、路由、补推、权限在 Ford。用户 12-31 提的。
7. **默认接入端按平台命名为 `Ford-<平台>`。** Ford-QQ 专指 QQ 官方机器人，其他实现加后缀，原 OneBot 仓库已更名为 Ford-QQ-NapCat。两者的 `platform` 都是 `qq`，同时使用时必须区分 `account`。接入端用 Rune 的 `adapter` 包，不依赖 Ford。
8. **多媒体不进消息体。** 图片、语音、视频、文件只给 file_id，原件存在 Ford，bot 凭 id 取。Ford 收到图片会读宽高；语音能被 ffmpeg 识别的转成 16k 单声道 wav。
9. **模型层接四种协议。** Anthropic Messages（Claude，用官方 Go SDK）、OpenAI Chat Completions、OpenAI Responses、Gemini；DeepSeek、通义千问、OpenRouter、Ollama、vLLM 等走兼容接口，都有预设（`warden -list-providers`）。密钥只从环境变量读。另有不调模型的 `echo`，用来跑通链路。用户 12-30 要求主流和开源（尤其 DeepSeek）的常见协议都接上。细节见 Warden 的 [docs/models.md](https://github.com/Rivermooter/Warden/blob/main/docs/models.md)。
10. **Hold 一份脚本两种用法。** `install.sh` 既用于 Dockerfile，也直接在 Instabox 机器上跑再拍快照。预装 Python（带常用库和 Playwright）、Rust、Go、Node.js + pnpm、C/C++ 工具链、ffmpeg、无头浏览器、rg、jq 等常用命令和中文字体；不装 Bun、tmux（用户 12-30 说不要）。装完写一份 `/etc/hold/AGENTS.md`，Warden 启动时读进系统提示词，模型就知道沙箱里有什么。
11. **无头浏览器用 chrome-headless-shell + Playwright。** 和 Chrome 同内核、比完整 Chrome 小、各语言的 CDP 库都能驱动。比过 Playwright 默认装法（多一个用不上的完整 Chrome）、Lightpanda（还是 beta，不渲染不能截图）、远程浏览器服务（收费、内容经过别人的服务器）。理由详见 Hold 的 README。
12. **Instabox。** 用户说有一台免费机器的额度。免费账号只能用 `agent-browser` 这类模板（Debian 13，4 核 8 GB）。已在免费机器上装好 Hold 并拍成快照 `hold-2026-12`（在用户的 Instabox 账号里），临时机器已删，没花钱。
13. **命名。** 项目和各部分用托尔金《魔戒》《精灵宝钻》的风格起名，同时带点能看懂的意思。新部分照这个风格起名，先问用户。
14. **其它约定。** MIT 许可证；文档和提交说明用中文；提交作者一律写 elwina（和现有提交相同，邮箱看 `git log`）；不开 PR，直接推 main；仓库可见性不要自己改。

## 三、各仓库现在的状态

**Rune**：规范 v0.2 写完（[spec/v0.2.md](https://github.com/Rivermooter/Rune/blob/main/spec/v0.2.md)），包括消息字段、各平台 id 对照、多媒体、bot 连接和动作、接入端连接、错误码、Go 结构体、还没定的问题。`runeproto` 和 `adapter` 两个包有测试。用户那边还有一份同内容的在线草案文档（Claude Doc“Rivermooter-Rune 草案 v0.2”），以仓库里的规范为准。

**Ford**：bot 和接入端两边的 WebSocket、seq 补推、路由（按平台、号、聊天、chat_parent 过滤）、去重、HTTP 文件接口（上传、下载、按 bot 权限）、SQLite 存储、按天清理都写好了。端到端测试用 Rune 的 `adapter` 包连真的 Ford。单机 SQLite、单进程。

**Ford-QQ**：用 AppID 和 AppSecret 获取访问凭证，主动连接 QQ 官方网关。支持私聊、群 @ 和文字回复。已用模拟网关验证，尚未接真实机器人。

**Ford-QQ-NapCat**（暂缓）：OneBot v11 反向 WebSocket，支持文字、@、回复和部分媒体，保留 `cmd/fakeqq` 做离线联调。原克隆先执行 `git remote set-url origin https://github.com/Rivermooter/Ford-QQ-NapCat.git`，再单独克隆新的 Ford-QQ。

**Warden**：连 Ford（带 last_seq 补推、心跳、重连）、收件先落盘再 ack、每个会话一个 goroutine、崩溃后从 SQLite 记录接着走、工具调用先记一笔再跑、发件箱重发、四种模型协议、MCP（stdio 和 Streamable HTTP）、SKILL.md、可选长期记忆、三种沙箱。各家模型都用本地假服务器测过请求格式，**还没有用真密钥跑过真模型**。

**Hold**：Docker（Ubuntu 24.04）里完整装过，`check.sh` 全过，镜像约 4.8 GB；Instabox 免费机器上也装过并拍了快照。

## 四、本地怎么跑

在 Linux 上用 Go 1.26 以上版本，在各 Go 仓库中运行：

```sh
gofmt -l .        # 应该没有输出
CGO_ENABLED=0 go vet ./...
CGO_ENABLED=0 go test ./...
CGO_ENABLED=1 go test -race ./...  # 竞态检测器需要 C 编译器，发布构建不需要
```

官方机器人：在 Ford-QQ 下运行 `go test ./...`，用模拟 QQ 网关和 Ford 验证收发。旧 OneBot 链路（不登录 QQ、不调模型）：把 Ford、Ford-QQ-NapCat、Warden 克隆到同一个目录，然后在本仓库里运行

```sh
bash scripts/run-chain.sh <放那三个仓库的目录>
```

它会编译四个程序（ford、ford-qq-napcat、fakeqq、warden），在临时目录写好配置，起进程，从假 QQ 群里 @ 机器人说一句话，看到机器人回了就打印“整条链路通了”，最后停掉自己起的进程。手动跑的写法见 [Ford-QQ-NapCat 的“本地试”](https://github.com/Rivermooter/Ford-QQ-NapCat#本地试) 和 [Warden 的“跑起来”](https://github.com/Rivermooter/Warden#跑起来)。

接真 QQ：按 [Ford-QQ 的说明](https://github.com/Rivermooter/Ford-QQ#运行) 配置官方机器人的环境变量和 Ford 路由。使用 OpenID，不用数字群号。接真模型：设好对应的环境变量，Warden 配置里选 provider。

所有 token 和密钥都走环境变量，配置文件里只写变量名。仓库里没有任何密钥，以后也不要提交。

## 五、待办（按先后）

1. **用 QQ 官方机器人和真模型联调**：验证私聊和测试群 @，核对 Ford 的 OpenID 路由与回复。
2. **OneBot 发普通文件（暂缓）**：Ford-QQ-NapCat 里 `file` 现在返回 30003，后续可用 OneBot 的上传接口补上。
3. **QQ 语音**：QQ 语音大多是 SILK，ffmpeg 不认，现在原样保存。要先解码成 wav，再决定转文字放在 Ford 统一做还是放在接入端做（规范里“还没定的问题”之一），然后接一个语音转文字服务。
4. **Warden 的文件和多媒体**：`upload_file`、`get_file` 动作和图片、文件回复；对话太长时的压缩。
5. **Ford-WeChat**：先和用户定接哪种微信（个人号走第三方协议有封号风险、企业微信、公众号），再照 Ford-QQ 的样子新建仓库，用 Rune 的 `adapter` 包写。
6. **Ford-Discord**：同上。Discord 的服务器填 chat_parent，帖子用 thread。
7. **规范里还没定的问题**：编辑、撤回、进出群事件；bot 自己发的消息要不要也推回给它；接入端断线很久时要不要本地攒消息补推。
8. **仓库可见性**：目前均为公开，变更前先征得用户同意。
9. **以后再说**：Ford 现在是单机 SQLite、单进程，用的人多了再考虑换存储、多实例。

## 六、资料在哪

- [调研报告](docs/research.md)：市场上类似项目的调研和最初的方案。
- [Rune 规范 v0.2](https://github.com/Rivermooter/Rune/blob/main/spec/v0.2.md)：协议的唯一准绳。
- 各仓库 README：怎么配置、怎么跑、目录说明、各自没做完的事。
- Warden 的 [docs/models.md](https://github.com/Rivermooter/Warden/blob/main/docs/models.md) 和 [docs/tools.md](https://github.com/Rivermooter/Warden/blob/main/docs/tools.md)：模型接法和工具。
