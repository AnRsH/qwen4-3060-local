#!/usr/bin/env bash
# 下载 Qwen4-35B-A3B 的 Unsloth UD-IQ4_XS GGUF（两个分片）和看图模块，并逐个校验 SHA-256。
#
# 用法:
#   ./download-model.sh                       # 默认下到 $HOME/qwen4/models
#   QWEN4_HOME=/data/qwen4 ./download-model.sh
#   HF_ENDPOINT=https://huggingface.co ./download-model.sh   # 能直连 Hugging Face 时
#   SEGMENTS=4 ./download-model.sh            # 大文件分几段同时下（默认 8，1 = 不分段）
#
# 说明:
#   - 默认走镜像 hf-mirror.com（国内直连 Hugging Face 常常不通）。
#   - 镜像对单个连接限速：三个文件同时下，大于 1 GB 的文件再切成 SEGMENTS 段同时下，
#     下完按顺序拼接（拼接时边拼边删分段，只多占一个分段大小的空间）。
#     作者实测：单连接约 3 MB/s，两条连接约 16～18 MB/s，13 条连接约 85 MB/s。
#   - 中断后重跑会接着下：每一段从已下载的位置续传，已完整的文件直接跳过。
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

SEGMENTS="${SEGMENTS:-8}"
[[ $SEGMENTS =~ ^[1-9][0-9]*$ ]] || { echo "SEGMENTS 必须是正整数" >&2; exit 2; }

remote_size() { # 跟随重定向，取最后一个响应的 Content-Length
  curl -sIL -f "${curl_options[@]}" "$1" | awk '
    /^HTTP\// { size = "" }
    tolower($0) ~ /^content-length:/ { size = $0; sub(/^[^:]*:[[:space:]]*/, "", size); sub(/[[:space:]]*$/, "", size) }
    END { print size }'
}

# 下载 [first, last] 这一段，直接续写到 part 末尾：被打断时已下的字节都还在，重跑从断点接着下。
# 调用前已确认服务器支持分段（返回 206）；万一中途出错，最后的 SHA-256 校验会发现。
fetch_range() {
  local url=$1 part=$2 first=$3 last=$4 want=$(( $4 - $3 + 1 )) have attempt
  for ((attempt=1; attempt<=30; attempt++)); do
    have=0; [[ -f $part ]] && have=$(wc -c < "$part")
    (( have == want )) && return 0
    if (( have > want )); then rm -f "$part"; have=0; fi
    curl -fsSL "${curl_options[@]}" -r "$(( first + have ))-$last" "$url" >> "$part" 2>/dev/null || true
    have=$(wc -c < "$part")
    (( have == want )) && return 0
    sleep 5
  done
  echo "分段下载失败（已重试 30 次）$part" >&2
  return 1
}

range_ok() { # 服务器对分段请求返回 206 才分段下载
  [[ $(curl -sSL "${curl_options[@]}" -r 0-0 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null) == 206 ]]
}

get() {
  local remote=$1 name=${1##*/} url="$HF_ENDPOINT/$REPO/resolve/main/$1"
  local out="$DIR/$name" size attempt n chunk i first last pids=() ok=1
  size=$(remote_size "$url") || size=""
  if [[ $size =~ ^[0-9]+$ && -f "$out" ]] && (( $(wc -c < "$out") == 10#$size )); then
    echo "已存在且大小一致，跳过 $name"
    return 0
  fi

  # 拿不到大小、文件不到 1 GB、或者服务器不支持分段：不分段，单连接续传。
  local why=""
  if [[ ! $size =~ ^[0-9]+$ ]]; then why="没拿到文件大小"
  elif (( SEGMENTS > 1 && 10#$size >= 1073741824 )) && ! range_ok "$url"; then why="服务器这次没有返回分段响应"; fi
  [[ -n $why ]] && echo "$why，$name 改用单连接下载（会慢一些，结果一样会校验）"
  if [[ -n $why ]] || (( SEGMENTS == 1 || 10#$size < 1073741824 )); then
    for ((attempt=1; attempt<=30; attempt++)); do
      if curl -fsSL -C - "${curl_options[@]}" -o "$out" "$url"; then
        echo "下载完成 $name"
        return 0
      fi
      if (( attempt < 30 )); then echo "下载失败，第 $attempt 次尝试，5 秒后重试 $remote" >&2; sleep 5; fi
    done
    echo "下载失败，已尝试 30 次 $name" >&2
    return 1
  fi

  size=$(( 10#$size )); n=$SEGMENTS; chunk=$(( (size + n - 1) / n ))
  echo "分 $n 段下载 $name（$(( size / 1048576 )) MiB）"
  rm -f "$out" "$out".part*.chunk   # 大小不对的旧文件（比如旧版脚本没下完的）不能拿来拼
  for ((i=0; i<n; i++)); do
    first=$(( i * chunk )); last=$(( first + chunk - 1 )); (( last > size - 1 )) && last=$(( size - 1 ))
    fetch_range "$url" "$out.part$i" "$first" "$last" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do wait "$pid" || ok=0; done
  (( ok )) || { echo "下载失败 $name（重跑脚本会从断点继续）" >&2; return 1; }

  mv "$out.part0" "$out.joining"
  for ((i=1; i<n; i++)); do cat "$out.part$i" >> "$out.joining" && rm -f "$out.part$i"; done
  if (( $(wc -c < "$out.joining") != size )); then echo "拼接后大小不对 $name" >&2; return 1; fi
  mv "$out.joining" "$out"
  echo "下载完成 $name"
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
