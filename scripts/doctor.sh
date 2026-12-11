#!/usr/bin/env bash
# 检查本机是否满足模型部署条件，并在最后报告所有失败项。
set -o pipefail

passed=0
failed=0
warned=0
ok() { echo "✅ $*"; passed=$((passed + 1)); }
fail() { echo "❌ $*"; failed=$((failed + 1)); }
warn() { echo "⚠️  $*"; warned=$((warned + 1)); }

if (( BASH_VERSINFO[0] >= 4 )); then
  ok "Bash $BASH_VERSION"
else
  fail "Bash ${BASH_VERSION}，需要 4 或更高版本"
fi
for cmd in curl python3 sha256sum dd; do
  if command -v "$cmd" >/dev/null 2>&1; then
    ok "$cmd 已安装"
  else
    fail "找不到 $cmd"
  fi
done

max_vram=0
if ! command -v nvidia-smi >/dev/null 2>&1; then
  fail "找不到 nvidia-smi"
elif gpus=$(nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader,nounits) && [[ -n "$gpus" ]]; then
  while IFS=, read -r name vram driver; do
    vram=${vram//[[:space:]]/}
    driver=${driver//[[:space:]]/}
    major=${driver%%.*}
    hint=''
    if [[ $major =~ ^[0-9]+$ ]] && (( major < 575 )); then
      hint='，低于 575：Strata 不支持，需要先升级驱动'
    elif [[ $major =~ ^[0-9]+$ ]] && (( major < 580 )); then
      hint='，Strata 要用 cuda12 版引擎（见 README「离线安装」）'
    fi
    ok "${name}，显存 $vram MiB，驱动 $driver$hint"
    if [[ $vram =~ ^[0-9]+$ ]] && (( vram > max_vram )); then
      max_vram=$vram
    fi
  done <<< "$gpus"
else
  fail "nvidia-smi 无法查询显卡"
fi
# 12 GB 卡是本仓库实测的配置；8～11 GB 能跑（有 8 GB 卡用同一引擎跑通的公开记录），但专家缓存更小、更慢，
# MTP 草稿层（约 0.9 GB 显存）可能放不下而被自动关掉；8 GB 以下不建议。
if (( max_vram >= 11000 )); then
  ok "单卡显存 $max_vram MiB，达到 11000 MiB（本仓库实测为 12 GB）"
elif (( max_vram >= 7600 )); then
  warn "单卡显存 $max_vram MiB，低于本仓库实测的 12 GB：能跑，但能缓存的专家更少、速度更慢，MTP 可能被自动关掉（见 README「最低要求」）"
elif (( max_vram > 0 )); then
  fail "单卡最大显存 $max_vram MiB，低于 8 GB，不建议部署"
else
  fail "无法取得显存总量"
fi

if [[ -r /proc/meminfo ]] && mem_kib=$(awk '$1 == "MemTotal:" { print $2 }' /proc/meminfo) && [[ $mem_kib =~ ^[0-9]+$ ]]; then
  if (( mem_kib >= 28 * 1024 * 1024 )); then
    ok "内存 ${mem_kib} KiB，达到 28 GiB"
  else
    fail "内存 ${mem_kib} KiB，低于 28 GiB"
  fi
else
  fail "无法从 /proc/meminfo 取得 MemTotal"
fi

dir=${QWEN4_HOME:-$HOME/qwen4}
while [[ ! -e "$dir" ]]; do
  dir=$(dirname -- "$dir")
done
if free_kib=$(LC_ALL=C df -Pk -- "$dir" | awk 'NR == 2 {print $4}') && [[ $free_kib =~ ^[0-9]+$ ]]; then
  if (( free_kib * 1024 >= 60000000000 )); then
    ok "$dir 所在分区剩余 $free_kib KiB，达到 60 GB"
  else
    fail "$dir 所在分区剩余 $free_kib KiB，低于 60 GB"
  fi
else
  fail "无法取得 $dir 所在分区的剩余空间"
fi

port=${PORT:-18900}
if [[ ! $port =~ ^[0-9]{1,5}$ ]] || (( 10#$port < 1 || 10#$port > 65535 )); then
  fail "无效的 TCP 端口 $port"
elif ! command -v ss >/dev/null 2>&1; then
  fail "找不到 ss，无法检查 TCP 端口 $port"
elif ! listeners=$(ss -H -ltn "sport = :$((10#$port))"); then
  fail "ss 无法检查 TCP 端口 $port"
elif [[ -n "$listeners" ]]; then
  fail "TCP 端口 $port 已被占用"
else
  ok "TCP 端口 $port 空闲"
fi

echo "汇总：$passed 项通过，$warned 项警告，$failed 项失败"
(( failed == 0 ))
