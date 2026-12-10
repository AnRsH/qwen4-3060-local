#!/usr/bin/env bash
# 用仓库自带的 SHA-256 清单逐个校验模型文件。
set -uo pipefail

dir=${1:-${QWEN4_HOME:-$HOME/qwen4}/models/UD-IQ4_XS}
manifest="$(dirname "$0")/../checksums.sha256"
if [[ ! -s "$manifest" || ! -r "$manifest" ]]; then
  echo "无法读取校验清单 $manifest 或清单为空" >&2
  exit 1
fi

status=0
while read -r want name || [[ -n "$want" ]]; do
  path="$dir/$name"
  if [[ ! -f "$path" ]]; then
    echo "文件不存在 $name"
    status=1
    continue
  fi
  if ! digest=$(dd if="$path" iflag=direct bs=16M status=none 2>/dev/null | sha256sum); then
    echo "直接读盘失败，改用普通 sha256sum 校验 $name" >&2
    if ! digest=$(sha256sum < "$path"); then
      echo "校验失败 ${name}（期望 $want 实际 无法读取摘要）"
      status=1
      continue
    fi
  fi
  got=${digest%% *}
  if [[ "$got" == "$want" ]]; then
    echo "校验通过 $name"
  else
    echo "校验失败 ${name}（期望 $want 实际 ${got}）"
    status=1
  fi
done < "$manifest"
exit "$status"
