#!/usr/bin/env bash
# 下载 Qwen4-35B-A3B 的 Unsloth UD-IQ4_XS GGUF（两个分片）和看图模块，并逐个校验 SHA-256。
#
# 用法:
#   ./download-model.sh                       # 默认下到 $HOME/qwen4/models
#   QWEN4_HOME=/data/qwen4 ./download-model.sh
#   HF_ENDPOINT=https://huggingface.co ./download-model.sh   # 能直连 Hugging Face 时
#
# 说明:
#   - 默认走镜像 hf-mirror.com（国内直连 Hugging Face 常常不通）。
#   - 镜像对单个连接限速，所以三个文件并行下载；中断后重跑会续传。
#   - 校验时用 O_DIRECT 绕过页缓存直接读盘：我们遇到过文件刚下完时校验正确、
#     几分钟后变错的情况（20 GB 里 1 个比特翻转，疑似内存不稳）。只读缓存会漏掉这种问题。
set -euo pipefail

QWEN4_HOME="${QWEN4_HOME:-$HOME/qwen4}"
HF_ENDPOINT="${HF_ENDPOINT:-https://hf-mirror.com}"
REPO="unsloth/Qwen4-35B-A3B-GGUF"
DIR="$QWEN4_HOME/models/UD-IQ4_XS"
FILES=(
  "UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"   # 权重，约 20.5 GB
  "UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf"   # PLE n-gram 表（engram），约 11.5 GB
  "mmproj-BF16.gguf"                                         # 看图模块，约 0.9 GB（Strata 用 BF16 版）
)

mkdir -p "$DIR"
echo "下载目录: $DIR"
echo "下载源:   $HF_ENDPOINT"

curl_options=(--connect-timeout 15 --speed-limit 102400 --speed-time 60)

get() {
  local remote=$1 name=${1##*/} url="$HF_ENDPOINT/$REPO/resolve/main/$1"
  local out="$DIR/$name" size attempt
  # 每遇到新的 HTTP 响应就清空长度，避免误用重定向响应的 Content-Length。
  if size=$(curl -sIL -f "${curl_options[@]}" "$url" | awk '
    /^HTTP\// { size = "" }
    tolower($0) ~ /^content-length:/ {
      size = $0
      sub(/^[^:]*:[[:space:]]*/, "", size)
      sub(/[[:space:]]*$/, "", size)
    }
    END { print size }
  ') && [[ $size =~ ^[0-9]+$ && -f "$out" ]] && [[ $(wc -c < "$out") -eq 10#$size ]]; then
    echo "已存在且大小一致，跳过 $name"
    return 0
  fi

  for ((attempt=1; attempt<=30; attempt++)); do
    if curl -fsSL -C - "${curl_options[@]}" -o "$out" "$url"; then
      echo "下载完成 $name"
      return 0
    fi
    if (( attempt < 30 )); then
      echo "下载失败，第 $attempt 次尝试，5 秒后重试 $remote" >&2
      sleep 5
    fi
  done
  echo "下载失败，已尝试 30 次 $name" >&2
  return 1
}

pids=()
for f in "${FILES[@]}"; do
  get "$f" &
  pids+=("$!")
done
status=0
for pid in "${pids[@]}"; do
  wait "$pid" || status=1
done
if (( status != 0 )); then exit 1; fi

exec "$(dirname "$0")/verify-model.sh" "$DIR"
