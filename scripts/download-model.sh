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

get() {  # 断点续传，失败自动重试
  local remote=$1 out="$DIR/$(basename "$1")"
  until curl -fL -C - --retry 20 --retry-delay 5 -s -o "$out" "$HF_ENDPOINT/$REPO/resolve/main/$remote"; do
    echo "重试 $(basename "$remote")"; sleep 5
  done
  echo "下载完成 $(basename "$remote")"
}
for f in "${FILES[@]}"; do get "$f" & done
wait

echo "读取官方 SHA-256…"
TREES=$(mktemp -d)
trap 'rm -rf "$TREES"' EXIT
curl -fsSL -o "$TREES/main.json" "$HF_ENDPOINT/api/models/$REPO/tree/main"
curl -fsSL -o "$TREES/quant.json" "$HF_ENDPOINT/api/models/$REPO/tree/main/UD-IQ4_XS"
ok=1
for f in "${FILES[@]}"; do
  name=$(basename "$f")
  want=$(python3 - "$TREES/main.json" "$TREES/quant.json" "$name" <<'PY'
import json, sys
name = sys.argv[3]
for path in sys.argv[1:3]:
    for item in json.load(open(path)):
        if item['path'] == name or item['path'].endswith('/' + name):
            print((item.get('lfs') or {}).get('oid', '')); raise SystemExit
PY
)
  got=$(dd if="$DIR/$name" iflag=direct bs=16M status=none | sha256sum | cut -d' ' -f1)
  if [[ -n "$want" && "$got" == "$want" ]]; then
    echo "校验通过 $name"
  else
    echo "校验失败 $name（期望 $want，实际 $got）"; ok=0
  fi
done
[[ $ok == 1 ]] && echo "全部文件校验通过。" || { echo "有文件校验失败，请重新下载（重跑本脚本会续传，必要时先删掉坏文件）。"; exit 1; }
