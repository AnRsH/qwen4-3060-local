#!/usr/bin/env bash
# 备选方案：用 llama.cpp 启动千问 4（调参后约 40～50 tok/s；Strata + MTP 约 105 tok/s）。上下文固定 128K。
# 需要 llama.cpp b12969 或更新（含 Qwen4 支持）。官方 Release 有编译好的 CUDA 版：
#   llama-<版本>-bin-ubuntu-cuda-12.8-x64.tar.gz 和 cudart-llama-<版本>-bin-ubuntu-cuda-12.8-x64.tar.gz
#   解压到同一个目录，把 cudart 里的库拷到 llama-server 旁边。
#
# 可调环境变量:
#   LLAMA_DIR   llama-server 所在目录（默认 $HOME/llama.cpp）
#   QWEN4_HOME  模型目录（默认 $HOME/qwen4）
#   MOE_CACHE   显卡里缓存常用专家的大小（MiB，默认 4500，12 GB 卡实测上限附近）
#   HOST/PORT   监听地址（默认 127.0.0.1:18900）
set -euo pipefail

LLAMA_DIR="${LLAMA_DIR:-$HOME/llama.cpp}"
QWEN4_HOME="${QWEN4_HOME:-$HOME/qwen4}"
M="$QWEN4_HOME/models/UD-IQ4_XS"

if [[ ! -x "$LLAMA_DIR/llama-server" ]]; then
  echo "在 $LLAMA_DIR 找不到 llama-server。请先按 README「备选：llama.cpp」下载并解压 llama.cpp，"
  echo "或者用 LLAMA_DIR=<llama-server 所在目录> 指定。"
  exit 1
fi
cd "$LLAMA_DIR"
export LD_LIBRARY_PATH="$LLAMA_DIR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# 这是官方推荐的聊天默认值；接 agent / 工具调用可在请求里调低 temperature
sampling=(--jinja --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0)
exec ./llama-server \
  -m "$M/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf" \
  --mmproj "$M/mmproj-BF16.gguf" \
  -ngl 999 \
  --cpu-moe --moe-cache-mib "${MOE_CACHE:-4500}" \
  -ot per_layer_token_embd=CPU --load-mode mmap --lazy-mode on \
  -c 131072 -ctk q4_0 -ctv q4_0 \
  -b 4096 -ub 2048 \
  -fa on -np 1 --fit off -t "$(nproc --all | awk '{print int($1/2)}')" \
  "${sampling[@]}" \
  --metrics \
  --host "${HOST:-127.0.0.1}" --port "${PORT:-18900}" "$@"
