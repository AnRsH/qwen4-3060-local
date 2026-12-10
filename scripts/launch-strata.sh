#!/usr/bin/env bash
# 用 Strata 启动千问 4：Unsloth UD-IQ4_XS、256K 上下文、看图、MTP 草稿层。
# 第一次启动会生成约 20 GB 的预处理文件和 MTP 草稿文件，需要几分钟；之后约 20～30 秒就绪。
# 脚本打印地址后立刻返回，模型在后台加载：用 curl -s http://127.0.0.1:18900/health 看到 "loaded": true 才算就绪。
#
# 用法:
#   ./launch-strata.sh            # 启动（后台运行），打印地址后返回
#   ./launch-strata.sh stop       # 停止
#
# 可调环境变量:
#   QWEN4_HOME   模型所在目录（默认 $HOME/qwen4），模型在 $QWEN4_HOME/models/UD-IQ4_XS
#   PORT         端口（默认 18900）
#   ACCESS       local=只本机访问（默认）；lan=局域网可访问（Strata 自动生成 API key，
#                用 strata launch --show-key --preset qwen4-mtp 查看；见 README「局域网访问」）
#   CONTEXT      上下文长度（默认 256k；可用 512k、1m）
#   KV           KV 缓存格式（默认 int8；开 1m 时用 q4_0，内存减半）
#   PARALLEL     同时处理的请求数（默认 1；本仓库的实测都是 1，12 GB 显卡建议保持 1）
#   HF_ENDPOINT  生成 MTP 草稿层时要从 Qwen 官方仓库按范围下载一小部分数据，默认用镜像
set -euo pipefail

export STRATA_DATA_DIR="${STRATA_DATA_DIR:-$HOME/strata/data}"
export HF_ENDPOINT="${HF_ENDPOINT:-https://hf-mirror.com}"
STRATA="${STRATA_BIN_DIR:-$HOME/strata/bin}/strata"
QWEN4_HOME="${QWEN4_HOME:-$HOME/qwen4}"
PRESET="qwen4-mtp"

if [[ "${1:-}" == "stop" ]]; then
  if [[ ! -f "${XDG_STATE_HOME:-$HOME/.local/state}/strata/launch/$PRESET.json" ]]; then
    echo "还没有用本脚本启动过（找不到预设 $PRESET），不需要停止。"
    exit 0
  fi
  exec "$STRATA" launch --stop --preset "$PRESET"
fi

exec "$STRATA" launch \
  --model-path "$QWEN4_HOME/models/UD-IQ4_XS" \
  --family qwen4-35b-a3b --model ud-iq4_xs \
  --context "${CONTEXT:-256k}" \
  --kv "${KV:-int8}" \
  --parallel "${PARALLEL:-1}" \
  --vision on \
  --mtp on \
  --tune skip \
  --access "${ACCESS:-local}" --port "${PORT:-18900}" \
  --save-preset "$PRESET" \
  --yes --no-tui
