#!/usr/bin/env bash
# 安装 Strata 终端版（不需要 sudo，装在用户目录）。本脚本校验安装脚本的 SHA-256；
# 发布签名由 Strata 官方 install.sh 自己校验（strata update --check），不通过会拒绝安装。
#
# 用法:
#   ./install-strata.sh                 # 在线安装（服务器能顺畅访问 GitHub 时）
#   FEED_DIR=/path/to/feed ./install-strata.sh
#       # 离线安装：先在别的电脑上把发布文件下载到 FEED_DIR，再拷过来（见 README「离线安装」）
#       # 临时发布源默认监听 127.0.0.1:8099，被占用时用 FEED_PORT=<端口> 换一个
#
# 安装位置: $STRATA_DATA_DIR（默认 $HOME/strata/data），命令在 $STRATA_BIN_DIR（默认 $HOME/strata/bin）
set -euo pipefail

VERSION="${STRATA_VERSION:-v0.2.29}"
export STRATA_DATA_DIR="${STRATA_DATA_DIR:-$HOME/strata/data}"
export STRATA_BIN_DIR="${STRATA_BIN_DIR:-$HOME/strata/bin}"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"; [[ -n "${FEED_PID:-}" ]] && kill "$FEED_PID" 2>/dev/null || true' EXIT

if [[ -n "${FEED_DIR:-}" ]]; then
  # 离线：用本机小 HTTP 服务把 FEED_DIR 当作发布源，只监听 127.0.0.1
  cp "$FEED_DIR/install.sh" "$FEED_DIR/SHA256SUMS.txt" "$WORK/"
  port="${FEED_PORT:-8099}"
  python3 -m http.server "$port" --bind 127.0.0.1 --directory "$FEED_DIR" >/dev/null 2>&1 &
  FEED_PID=$!
  export STRATA_FEED="http://127.0.0.1:$port"
  for _ in $(seq 1 20); do
    curl -fsS -o /dev/null "$STRATA_FEED/install.sh" 2>/dev/null && break
    if ! kill -0 "$FEED_PID" 2>/dev/null; then
      echo "本地发布源起不来（端口 $port 可能被占用），用 FEED_PORT=<别的端口> 重试"; exit 1
    fi
    sleep 0.5
  done
  curl -fsS -o /dev/null "$STRATA_FEED/install.sh" || { echo "本地发布源 $STRATA_FEED 没有响应"; exit 1; }
else
  BASE="https://github.com/Niko1221/Strata/releases/download/$VERSION"
  curl -fsSL --connect-timeout 15 --max-time 600 --retry 3 -o "$WORK/install.sh" "$BASE/install.sh"
  curl -fsSL --connect-timeout 15 --max-time 600 --retry 3 -o "$WORK/SHA256SUMS.txt" "$BASE/SHA256SUMS.txt"
fi

want=$(grep ' install.sh$' "$WORK/SHA256SUMS.txt" | head -1 | cut -d' ' -f1)
got=$(sha256sum "$WORK/install.sh" | cut -d' ' -f1)
[[ "$want" == "$got" ]] || { echo "install.sh 校验失败，停止安装"; exit 1; }
echo "install.sh 校验通过。建议先读一遍它再继续：less $WORK/install.sh（按回车继续）"
if [[ -t 0 ]]; then read -r _; fi

sh "$WORK/install.sh"
"$STRATA_BIN_DIR/strata" --version

if [[ -n "${STRATA_FEED:-}" ]]; then
  # 计算引擎也从同一个本地发布源安装（离线时 FEED_DIR 里要有 strata-q4-lite-*-cuda-*.tar.gz）
  "$STRATA_BIN_DIR/strata" update --feed "$STRATA_FEED" --yes
fi
echo "完成。以后使用前先: export STRATA_DATA_DIR=$STRATA_DATA_DIR"
