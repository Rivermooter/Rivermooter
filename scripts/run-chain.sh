#!/usr/bin/env bash
# 本地把整条链路跑一遍，不登录 QQ、不调模型：
#   fakeqq（假 QQ）→ ford-qq-napcat → ford → warden（echo）→ ford → ford-qq-napcat → fakeqq
#
# 用法：把 Ford、Ford-QQ-NapCat、Warden 克隆到同一个目录下（目录名 Ford、Ford-QQ-NapCat、Warden，大小写不限），然后
#   bash scripts/run-chain.sh <放这些仓库的目录>
# 需要 Go 1.26 以上。脚本只停它自己起的进程。
set -euo pipefail

SRC=${1:?用法：bash scripts/run-chain.sh <放 Ford、Ford-QQ-NapCat、Warden 的目录>}
find_repo() { find -L "$SRC" -mindepth 1 -maxdepth 1 -type d -iname "$1" | head -1; }
FORD=$(find_repo ford); FORDQQ=$(find_repo ford-qq-napcat); WARDEN=$(find_repo warden)
for d in "$FORD" "$FORDQQ" "$WARDEN"; do [ -n "$d" ] || { echo "在 $SRC 下没找到 Ford、Ford-QQ-NapCat、Warden 三个仓库"; exit 1; }; done

W=$(mktemp -d)
echo "工作目录：$W"
mkdir -p "$W/bin" "$W/workdir"
(cd "$FORD" && go build -o "$W/bin/ford" ./cmd/ford)
(cd "$FORDQQ" && go build -o "$W/bin/ford-qq-napcat" ./cmd/ford-qq-napcat && go build -o "$W/bin/fakeqq" ./cmd/fakeqq)
(cd "$WARDEN" && go build -o "$W/bin/warden" ./cmd/warden)

cat > "$W/ford.yaml" <<'YAML'
listen: 127.0.0.1:8765
db: ford.db
files: files
adapters:
  - name: qq
    token_env: QQ_ADAPTER_TOKEN
    platform: qq
    accounts: [main]
bots:
  - name: helper
    token_env: HELPER_TOKEN
    routes:
      - platform: qq
        accounts: [main]
        chats: ["group:100", "private:*"]
YAML

cat > "$W/ford-qq-napcat.yaml" <<'YAML'
ford:
  url: ws://127.0.0.1:8765/v1/adapter
  token_env: QQ_ADAPTER_TOKEN
listen: 127.0.0.1:8766
accounts:
  - account: main
    self_id: "20000"
YAML

cat > "$W/bot.yaml" <<'YAML'
name: helper
ford:
  url: ws://127.0.0.1:8765/v1/ws
  token_env: HELPER_TOKEN
db: helper.db
trigger: mention
model:
  provider: echo
sandbox:
  kind: local
  workdir: ./workdir
YAML

# 只在本机用的测试 token，Ford 要求至少 8 个字符
export QQ_ADAPTER_TOKEN=local-qq-token-1 HELPER_TOKEN=local-helper-token-1

PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; }
trap cleanup EXIT

cd "$W"
./bin/ford -config ford.yaml > ford.log 2>&1 & PIDS+=($!)
sleep 1
./bin/ford-qq-napcat -config ford-qq-napcat.yaml > ford-qq-napcat.log 2>&1 & PIDS+=($!)
./bin/warden -config bot.yaml > warden.log 2>&1 & PIDS+=($!)
sleep 2

# fakeqq 读到 EOF 后仍会等回复，用普通文件避开 Git Bash 和 Windows 程序之间的命名管道问题。
echo "@ 你好，这是一条测试消息" > qqin   # 行首的 @ 表示 @ 了机器人
./bin/fakeqq -url ws://127.0.0.1:8766/onebot/main -self 20000 -group 100 < qqin > fakeqq.log 2>&1 & PIDS+=($!)
sleep 4

echo "--- fakeqq（假 QQ 群里看到的）"; cat fakeqq.log
if grep -q "send_group_msg" fakeqq.log; then echo "整条链路通了"; else
  echo "没收到回复，看日志："; tail -n 20 ford.log ford-qq-napcat.log warden.log; exit 1; fi
