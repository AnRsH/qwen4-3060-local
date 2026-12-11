# 单张 RTX 3060 12GB 本地跑千问 4：约 105 tok/s

在一张 RTX 3060 12GB、一颗 i5-10400F、32 GB DDR4-2666 内存的 Linux 服务器上，本地部署 **Qwen4-35B-A3B**（阿里 2026-12 开源的 MoE 模型）：

- **写字约 105 tok/s**（短问题，Strata 引擎 + MTP 草稿层）；**读了 1.9 万 token 的长提示之后约 80～96 tok/s**
- **读提示约 1950 tok/s**，默认 256K 上下文；**实测可开到 1M**（KV 改 q4_0，塞进 94.7 万 token 仍能找到暗号，之后写字约 56 tok/s），见[长上下文](#长上下文256k--512k--1m)
- 能**看图**、能**调用工具**，提供 OpenAI / Anthropic 两种兼容接口，可以直接接到 agent 上用（一次处理一个请求）

> ⚠️ **模型运行时，这台电脑基本只能干这一件事**：生成文字时 6 个物理核全部 100%、GPU 100%；就算没有请求，显存也占了 11.3 / 12 GB，内存只剩约 4 GB。它适合当一台专用的「模型服务器」，从别的电脑上调用，不适合一边跑模型一边在同一台电脑上工作或玩游戏。详见[运行时这台电脑还能做什么](#运行时这台电脑还能做什么)。

这份仓库记录了完整过程：从 llama.cpp 的 36 tok/s 一步步调到 105 tok/s，每一步都有实测数据，原始记录在 [results/raw/](results/raw/)。

> 配置偏普通（CPU 和内存都不强），整机配件约 5000 元（多为二手）。专家放在内存里由 CPU 计算，速度对 CPU 和内存带宽很敏感：同为 3060 12GB + 32 GB 双通道内存 + 6 核以上 CPU 的机器，大致在同一档；内存更快（如 DDR4-3200）的可能更快，单通道或更慢的 CPU 会明显变慢。

**TL;DR (English)**: Qwen4-35B-A3B (UD-IQ4_XS GGUF) on a single RTX 3060 12GB + i5-10400F + 32 GB DDR4-2666, Ubuntu. ~105 tok/s decode on short prompts (~80–96 after a 19K-token prompt) and ~1950 tok/s prefill with the Strata engine + MTP draft layer, 256K context by default (tested up to 1M with q4_0 KV: needle found in a 947K-token prompt, ~56 tok/s decode afterwards), vision and tool calling. llama.cpp tuned: ~45–50 tok/s. Note: while it runs, the machine is effectively dedicated to the model (during generation all 6 physical cores and the GPU sit at 100%; even when idle it holds 11.3 GB of VRAM and ~24 GB of RAM), so serve it from a separate box and call it over the LAN. Scripts, raw logs and the full tuning path are in this repo.

## 成绩

| 阶段 | 写字（tok/s） | 读提示（tok/s） |
|---|---|---|
| llama.cpp 默认思路（只调 `--n-cpu-moe`） | 36 | 440～510 |
| llama.cpp 调参（专家缓存 + KV q4_0 + 大批次） | 40～50 | 950～1120 |
| 换成 Strata | 77～81 | 约 2000 |
| **Strata + MTP** | **97～111** | 约 1950 |

读提示速度都是在约 1.7～1.9 万 token 的长提示上测的；写字速度单次之间有约 ±5% 的波动。

详细数据、测法和能力抽测见 [results/benchmarks.md](results/benchmarks.md)，原始记录见 [results/raw/](results/raw/)，软件版本和硬件见 [results/env.md](results/env.md)。

**测试版本**：Strata 0.2.29（Qwen4 引擎 0.1.77）、llama.cpp b13075、驱动 595.99，2026-12-08～10 实测。上游更新后行为和速度可能变化。

## 测试环境

| 项目 | 配置 | 购入价 |
|---|---|---|
| 显卡 | 影驰 RTX 3060 12GB 金属大师 MAX OC（驱动 595，支持 CUDA 13） | ¥2208（二手） |
| CPU | Intel i5-10400F，6 核 12 线程 | ¥530 |
| 散热器 | Intel 原装散热器 | 买 CPU 时赠送 |
| 主板 | 华硕 TUF GAMING B560M-PLUS WIFI（LGA1200，支持 10/11 代酷睿） | 自有库存；二手行情约 ¥300～400 |
| 内存 | 32 GB（16 GB × 2）DDR4-2666（系统显示可用约 30 GiB） | ¥820（二手，两条合计） |
| 硬盘 | 西部数据 SN770 1TB NVMe（模型约 33 GB，Strata 另需约 20 GB 预处理文件） | ¥955（二手） |
| 电源 | 利民 TR-KG650（额定 650W） | ¥279（全新） |
| 机箱 | 普通 ATX 机箱 | ¥9 |
| **合计** | | **¥4801**（实际花费，不含主板）；按二手行情补上主板约 **¥5150** |
| 系统 | Ubuntu 26.04 | |
| 模型 | [unsloth/Qwen4-35B-A3B-GGUF](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF) 的 UD-IQ4_XS + mmproj-BF16 | 免费 |

> 价格是作者实际购入价，多为二手，仅供参考；主板是自有库存，价格按 2026 年底二手行情估算。配件价格变化快，以你购买时的行情为准。

**最低要求（估计）**：NVIDIA 显卡、32 GB 左右内存。本仓库实测的是 12 GB 显存；8～11 GB 的卡（如 RTX 3080 10GB、8 GB 卡）也能跑，有 8 GB 卡用同一引擎跑通的[公开记录](https://github.com/wiseaser/qwen4-35b-on-8gb-vram-80toks)，但显存里能缓存的专家更少（Strata 源码估算 12 GB 约 3800 个、10 GB 约 2700 个、8 GB 约 1500～2000 个），速度会低于本仓库的数字；MTP 草稿层约占 0.9 GB 显存，放不下时 Strata 会自动关掉它，可用 `/metrics` 的 `engine.drafting` 确认。`doctor.sh` 对 8～11 GB 只给警告，低于 8 GB 判为不通过。Strata 运行时常驻约 24 GB 内存（256K 上下文实测：引擎 23.1 GB + 读图 1.0 GB），内存紧张时会用到交换空间、变慢。

## 快速开始（推荐：Strata + MTP）

> **让 AI agent 帮你部署**：把仓库地址发给你的 agent（Claude Code、Codex、Cursor 等），让它先读 [AGENTS.md](AGENTS.md)。那里写了每一步怎么判断成功、按硬件怎么取舍，以及哪些操作要先问你。想修改本仓库的，看 [CONTRIBUTING.md](CONTRIBUTING.md)。

### 0. 检查这台机器

```bash
./scripts/doctor.sh
```

逐项检查显卡、驱动、显存、内存、磁盘空间、依赖工具和端口，告诉你缺什么。

### 1. 下载模型

```bash
./scripts/download-model.sh
```

默认下载到 `~/qwen4/models/UD-IQ4_XS`，走 hf-mirror.com 镜像。镜像对每条连接限速，所以三个文件同时下，大文件再切成 8 段同时下（`SEGMENTS=<段数>` 可改，`1` 为不分段），下完自动拼接；中断后重跑会从断点接着下，已下完的文件会跳过。作者实测：单连接约 3 MB/s，两条连接约 16～18 MB/s，分段后 33 GB 约 12 分钟下完（[原始记录](results/raw/download-segmented-20261211.txt)）。下完用仓库里写死的官方 SHA-256（[checksums.sha256](checksums.sha256)）校验，不依赖镜像提供的校验值。能直连 Hugging Face 的话，加 `HF_ENDPOINT=https://huggingface.co`。

以后想单独复查文件有没有损坏：`./scripts/verify-model.sh`。

### 2. 安装 Strata

```bash
./scripts/install-strata.sh
```

[Strata](https://github.com/Niko1221/Strata) 是一个 MIT 开源的本地推理引擎，对「MoE 模型 + 显存放不下」这种情况做了专门优化。脚本会先校验官方安装脚本的 SHA-256，装在用户目录，不需要 sudo。

服务器访问 GitHub 很慢的话，见下面的[离线安装](#离线安装-strata)。

### 3. 启动

可以先预览一下 Strata 会怎么启动（不改任何东西）：

```bash
export STRATA_DATA_DIR=~/strata/data
~/strata/bin/strata launch --model-path ~/qwen4/models/UD-IQ4_XS --family qwen4-35b-a3b --model ud-iq4_xs --context 256k --mtp on --plan
```

确认识别出「Qwen4-35B-A3B UD-IQ4_XS」、不需要下载模型后，正式启动：

```bash
./scripts/launch-strata.sh
```

第一次启动会根据模型生成约 20 GB 的预处理文件和 MTP 草稿文件（要从 Qwen 官方仓库按范围下载一小部分数据，默认走镜像），需要几分钟。之后每次启动约 20～30 秒（实测 20.3 秒，模型文件已在系统缓存里时；刚开机时会更久）。

脚本启动后会立刻返回，模型还在后台加载。用 `curl -s http://127.0.0.1:18900/health` 检查，看到 `"loaded": true` 才算就绪；第一次启动要等几分钟。

启动后：

- 聊天网页：`http://127.0.0.1:18900/`
- OpenAI 兼容接口：`http://127.0.0.1:18900/v1`
- Anthropic 兼容接口（Claude Code 等）：`http://127.0.0.1:18900`

停止：`./scripts/launch-strata.sh stop`

接 Claude Code、Codex、OpenCode 等工具，可以用 Strata 自带的命令打印配置，并实际发一次提问和一次工具调用来验证：

```bash
~/strata/bin/strata connect               # 列出支持的工具
~/strata/bin/strata connect claude-code --check
```

**一次只处理一个请求**：12 GB 显卡上按单并发运行（`launch-strata.sh` 默认传 `--parallel 1`，llama.cpp `-np 1`），多个客户端同时请求会排队。所有实测数据都是单并发下测的。

### 4. 测速

```bash
python3 bench/measure.py http://127.0.0.1:18900/v1     # 写字 / 读提示速度
python3 bench/needle_test.py http://127.0.0.1:18900/v1 # 工具调用 + 8 万 token 长文找暗号
```

## 关键参数和原理

### 为什么 12 GB 显卡能跑到约 105 tok/s

核心思路：**MoE 的稀疏激活 + 按热度分层存放专家 + CPU/GPU 协同计算 + 投机解码**。下面的统计来自正式配置的引擎日志（272 次真实请求，[原始记录](results/raw/strata-engine-stats-20261211.txt)）。

**1. 稀疏激活：每个 token 只用约 1/12 的参数**

Qwen4-35B-A3B 每层有 256 个路由专家，每个 token 由路由器选出其中 8 个（top-8），实际参与计算的约 30 亿参数（A3B）。按 UD-IQ4_XS 约 4.25 bit/权重估算，生成一个 token 需要读取的权重约 1.6 GB，而不是全部 20.5 GB。解码阶段是**访存受限**的，读得越少就越快，这是 MoE 能在小显存上跑快的前提。

**2. 专家按热度分层：热专家常驻显存**

专家的调用分布高度不均匀。Strata 启动时读取预先统计的专家热度表（`expert-profile`），把最常用的专家放进显存缓存，其余留在主机内存：

| 层级 | 放什么 | 本机配置 |
|---|---|---|
| 显存（GDDR6，约 360 GB/s） | 稠密层、注意力、热专家缓存、MTP 草稿层、最近 16K 的 KV | 专家缓存 3509 个槽位，占 5.57 GiB；显存合计约 11.3 GB |
| 主机内存（锁页） | 全部专家、其余 KV、对话缓存 | 常驻约 24 GB |
| NVMe / 内存 | PLE n-gram 表（约 200 亿参数），每个 token 只查少量行 | 11.5 GB |

实测解码阶段的专家缓存**命中率中位数 82.6%**（P10 73.1%，P90 91.0%）。

**3. 未命中的专家：在 CPU 上就地计算，而不是搬到显卡**

传统做法是把未命中的专家权重经 PCIe 拷进显存再算。PCIe 3.0 x16 实测只有 11.9 GB/s，每个 token 搬几百 MB 会成为瓶颈。Strata 的做法是：
- 命中的专家在 GPU 上计算；
- 未命中的专家由 CPU 直接在内存里计算（每个物理核一个工作线程，本机 5 个 + 1 个主线程），只把很小的激活结果传回 GPU；
- 只有少量「被频繁选中但不在缓存里」的专家，才按 PCIe 带宽配额拷到显卡（实测通常只占全部路由的 0～3%）。

GPU 和 CPU 并行工作，PCIe 上只走激活值而不是权重。这也是生成时 6 个物理核会满载的原因（见[运行时这台电脑还能做什么](#运行时这台电脑还能做什么)）。

**4. MTP 投机解码：一次验证多个 token**

模型自带一层多 token 预测（MTP）草稿层（约 0.9 GB 显存）。草稿层每次先猜接下来最多 3 个 token，主模型一次前向就验证完，猜中几个就接受几个。验证只是确认，输出与不开时一致。
- 测速脚本上草稿接受率约 63%，写字从约 80 提到约 105 tok/s；
- 真实使用中（131 次生成 ≥ 200 token 的请求），连同前文照抄类草稿在内的接受率为 79.8%。照抄、改代码这类输出大量复用前文的任务，实测约 154～157 tok/s（[原始记录](results/raw/strata-lookup-copy-20261210.txt)）。

**5. 混合注意力：长上下文的代价小**

40 层中 30 层是 Gated DeltaNet 线性注意力，只维护**固定大小的状态**，不随上下文增长；只有 10 层全注意力（QSA）需要保存 KV。因此：
- KV 缓存约为同规模全注意力模型的 1/4，256K 上下文的 KV（int8）只有 2.58 GiB；
- Strata 只把最近 16K token 的 KV 放显存，其余放锁页内存，按需读取（长文找暗号时实测 79%～84% 的 KV 块读取命中显存，见[原始记录](results/raw/strata-longctx-20261210.txt)）；
- 上下文变长后速度下降较缓：23.9 万 token 后约 74 tok/s，94.7 万 token 后约 56 tok/s（见[长上下文](#长上下文256k--512k--1m)）。

**对比**：同一台机器上，llama.cpp 也支持「专家放内存 + 显存缓存」，但未命中的专家走的是另一条路径，且在这台机器上 MTP 没有效果（接受率 38%～49%），调参后的上限约 45～50 tok/s。

**这套思路对硬件的要求**：速度主要取决于专家缓存命中率（显存越大越好）、CPU 物理核数和内存带宽（决定未命中部分算多快）、显存带宽（决定命中部分算多快）。PCIe 带宽的影响反而较小。

**Strata 的启动参数**（`strata launch` 自动生成，可在 `~/.local/state/strata/launch/qwen4-mtp.json` 查看）主要是：
`--expert-cache auto --kv int8 --max-context 262144 --kv-resident 16384 --vision --mtp <草稿文件> --spec 3 --spec-min-p 0.5`

**建议明确加 `--mtp on`**：在 Strata 0.2.29 / 引擎 0.1.77 上，我们第一次不加 `--mtp` 启动时，`--plan` 显示 MTP 会开，但最终生成的运行配置里 MTP 是关着的（`"drafting": "off"`），原因没有深究，新版本可能已经不同。加 `--mtp on` 后写字从约 80 提到约 105 tok/s，草稿接受率约 63%。可以用 `curl -s http://127.0.0.1:18900/metrics` 看 `engine.drafting` 是不是 `mtp` 来确认。MTP 是「先猜后验证」，不影响回答内容。

**为什么用 Unsloth UD-IQ4_XS，而不是 Strata 推荐的 ISTA-DASLab 包或专为 12 GB 卡做的 Strata Compact（11.49 GB）？** 老实说：因为我们一开始用的是 llama.cpp，先下了这个通用 GGUF；后来换 Strata 时，它能直接用同一个文件，就没有再下别的版本。**2026-12-11 实测了 Strata Compact，在这台机器上明显更慢**（[原始记录](results/raw/strata-compact-20261211.txt)），所以继续用 UD-IQ4_XS：

| 包 | 短问题写字 | 1.9 万 token 长提示 | 显存 |
|---|---|---|---|
| UD-IQ4_XS（本仓库默认） | 97～111 tok/s | 读入约 1950 tok/s，之后写字 80～96 | 约 11.3 GB |
| Strata Compact | 33～43 tok/s | 读入约 660 tok/s，之后写字 34 | 约 11.6 GB |

原因：Compact 把 75.8% 的专家放显存，其余放内存，需要时**经 PCIe 搬到显卡**再算；上下文变长后，KV 还会挤占专家的显存。这台机器是 PCIe 3.0（实测 11.9 GB/s），搬运成了瓶颈。UD-IQ4_XS 这条路是让 CPU 就地计算未命中的专家，绕开了 PCIe。PCIe 4.0/5.0 或显存更大的卡上，Compact 的结果可能不同，我们没测。

**ISTA-DASLab 的包没有测**：Strata 提供的 ISTA 版本都是 2.75～3.5 bit 的低位量化，比 UD-IQ4_XS（约 4.25 bit）压得更狠，速度可能更快，但回答质量大概率会下降。如果你测了，欢迎提 issue 补充对比。

## 长上下文：256K / 512K / 1M

千问 4 原生支持 1M 上下文。Strata 只把最近 16K 的 KV 放显存，其余放锁页内存，所以开多大**显存都是约 11.3 GB**，差别在内存和读入时间。每档都用 `needle_test.py` 生成一篇长笔记、正中间藏一句暗号，问模型暗号是什么：

| 上下文 | KV 格式 | KV 占内存 | 实际塞入 | 读完用时 | 读入速度 | 读完后写字 | 剩余可用内存 | 找到暗号 |
|---|---|---|---|---|---|---|---|---|
| 256K（默认） | int8 | 2.58 GiB | 23.9 万 token | 2 分 35 秒 | 1545 tok/s | 约 74 tok/s | 约 4.5 GB | 是 |
| 512K | int8 | 5.16 GiB | 49.3 万 token | 6 分 40 秒 | 1236 tok/s | 约 64 tok/s | 约 3 GB | 是 |
| 1M | **q4_0** | 5.63 GiB | 94.7 万 token | 17 分 24 秒 | 909 tok/s | 约 56 tok/s | 约 2 GB | 是 |

- 读完后的写字速度只生成了 40～50 个 token，是粗略数字。
- 1M 用默认的 int8 要约 10 GiB 内存，32 GB 的机器装不下，必须改 q4_0（记忆精度更低；找暗号没问题，对复杂长文理解的影响没测）。
- 开大上下文**不影响平时短对话的速度**：改成 256K 后重测，短问题 100.6～109.1 tok/s（[原始记录](results/raw/strata-256k-measure-20261210.txt)）。只有真的塞满时才变慢。
- KV 内存是启动时就锁住的，不管用没用到都占着。512K 和 1M 下可用内存只剩 2～3 GB，机器上还跑别的服务的话要小心。
- 测试时为了省事是直接改运行配置的 `--max-context`/`--kv` 起的服务；用启动脚本的话是 `CONTEXT=512k ./scripts/launch-strata.sh`、`CONTEXT=1m KV=q4_0 ./scripts/launch-strata.sh`（`--plan` 预演确认能识别，正式启动没用脚本测过）。

原始记录见 [results/raw/strata-longctx-20261210.txt](results/raw/strata-longctx-20261210.txt)。

## 局域网访问（让家里其他电脑、手机也能用）

默认只监听 127.0.0.1，只有服务器自己能用。想让家里其他设备调用，有两种做法。

### 做法一（推荐）：Strata 自带的局域网模式，带 API key

```bash
ACCESS=lan ./scripts/launch-strata.sh
~/strata/bin/strata launch --show-key --preset qwen4-mtp     # 查看自动生成的 API key
```

- 服务改为监听 `0.0.0.0:18900`，Strata 会**自动生成一个 API key**（`sk-strata-` 开头），和预设一起保存，以后用同一个预设启动还是这个 key。
- 不带 key 的请求一律被拒（HTTP 401）。
- 2026-12-11 实测：不带 key 返回 401；带 key 时 OpenAI 接口和 Anthropic 接口都正常回答，原始记录见 [results/raw/strata-lan-access-20261211.txt](results/raw/strata-lan-access-20261211.txt)。

### 防火墙：只放行家里的网段

服务器开了防火墙的话，要放行这个端口，**只放行内网网段，不要对所有地址开放**（需要 sudo）：

```bash
ip -4 addr                    # 看服务器的局域网 IP，例如 inet <服务器IP>/24，网段就是把最后一段换成 0 的 <网段>/24
sudo ufw allow from <网段>/24 to any port 18900 proto tcp
```

回退：`sudo ufw delete allow from <网段>/24 to any port 18900 proto tcp`

**不要在路由器上做端口转发把它暴露到公网。** 要在外面用，Strata 还有 `--access tailscale` 等方式，本仓库没测过。

### 客户端怎么填

| 用途 | 地址 | 认证 |
|---|---|---|
| OpenAI 兼容（大多数聊天软件、agent 工具） | `http://<服务器IP>:18900/v1` | `Authorization: Bearer <key>`（软件里填 API key 即可） |
| Anthropic 兼容（Claude Code 等） | `http://<服务器IP>:18900`（末尾不加 `/v1`） | `x-api-key: <key>` |
| 模型名 | `qwen4-35b-a3b-ud-iq4_xs`（`/v1/models` 返回的 id） | |

一条命令自测（在局域网里另一台电脑上运行）：

```bash
curl http://<服务器IP>:18900/v1/chat/completions \
  -H "Content-Type: application/json" -H "Authorization: Bearer <key>" \
  -d '{"messages":[{"role":"user","content":"你好"}],"max_tokens":50}'
```

接 Claude Code、Codex、OpenCode 等工具，可以用 `~/strata/bin/strata connect <工具名>` 打印现成的配置。

**一次只处理一个请求**：家里几台设备同时问，会排队依次回答。

### 做法二（作者家里的做法）：不设 key，只靠防火墙

作者的服务器只在家里用，而且要和别的显卡程序轮流用，所以没有用 `launch`，而是直接让 Strata 按保存好的运行配置启动：

```bash
export STRATA_DATA_DIR=~/strata/data
cp ~/.local/state/strata/launch/qwen4-mtp.json ~/qwen4/strata-qwen4.json   # 先用 launch-strata.sh 启动过一次才有这个文件；拷出来，免得以后 launch 时被改写
~/strata/bin/strata serve --profile ~/qwen4/strata-qwen4.json --host 0.0.0.0 --port 18900 --parallel 1
```

- `strata serve` **没有设置 API key 的参数**，这样启动后，局域网里任何设备都能直接调用。只适合家里这种可信的网络，而且**一定要**配上上面的防火墙规则。
- 好处是可以直接改这份运行配置里的引擎参数（比如上下文、对话缓存），作者的正式配置就是这样改出来的。
- 作者另有一个启停脚本，负责和其他显卡程序抢锁、空闲 30 分钟自动退出，和自己家的其他服务绑得太紧，没有放进仓库。

## 备选：llama.cpp

不想装 Strata，可以用 llama.cpp（b12969 或更新），调参后约 40～50 tok/s。

先装 llama.cpp：在 [llama.cpp 发布页](https://github.com/ggml-org/llama.cpp/releases) 下载同一版本的 `llama-<版本>-bin-ubuntu-cuda-12.8-x64.tar.gz` 和 `cudart-llama-<版本>-bin-ubuntu-cuda-12.8-x64.tar.gz`，解压到同一个目录（比如 `~/llama.cpp`），把 cudart 包里的库文件拷到 `llama-server` 旁边。然后：

```bash
LLAMA_DIR=~/llama.cpp ./scripts/serve-llamacpp.sh
```

几个关键点（都在这台机器上实测过）：

| 参数 | 作用 |
|---|---|
| `--cpu-moe --moe-cache-mib 4500` | 专家全放内存，显卡里缓存常用专家。**提速最大的一项** |
| `-ctk q4_0 -ctv q4_0` | KV 缓存压到 4 位，省出显存给专家缓存；10 万 token 找暗号仍然正确 |
| `-b 4096 -ub 2048` | 读提示速度从约 500 提到约 1100 |
| `-ot per_layer_token_embd=CPU --load-mode mmap --lazy-mode on` | PLE 表不进显存，按需从硬盘读 |
| `-np 1` | 必须加，默认多槽位会把小显存挤爆 |
| `--fit off` | 必须加，否则自动分配会和手动指定的放置方式冲突 |

在这台机器上，llama.cpp 的 MTP 没有提速（接受率 38%～49%），所以没开。想自己找最优组合可以跑 `bench/bench_llamacpp.py`。

## 离线部署（服务器不能上网）

整套都可以在别的电脑上下载好再拷过去：

1. **模型文件**：在能上网的电脑上下载 [checksums.sha256](checksums.sha256) 里列的三个文件（地址格式 `https://hf-mirror.com/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/<文件路径>`，能直连 Hugging Face 的把域名换成 `huggingface.co`），放进服务器的 `~/qwen4/models/UD-IQ4_XS/`，再运行 `./scripts/verify-model.sh` 校验。拷贝也可能出错，这一步别省。
2. **Strata**：见下面的[离线安装 Strata](#离线安装-strata)。
3. **MTP 草稿层**：Strata 第一次启动时，要从 Qwen 官方仓库下载一小部分权重来生成草稿层；断网时它不会报错，而是**先不带 MTP 运行**（约 80 tok/s），等有网再补。想断网也用上 MTP，下载我们打包好的草稿层：

   - 文件：[`qwen4-35b-a3b-mtp-rt.tar.gz`](https://github.com/AnRsH/qwen4-3060-local/releases/tag/mtp-rt-e45bb95)（约 880 MB，GitHub Release）
   - SHA-256：`cbff3eecc5d87e41474baa8b33a2d3197831919b788853998d8d49f0fb4a16c8`
   - 内容：由 Qwen 官方 2026-12-07 版 MTP 权重（修订 `e45bb95`）经 Strata 0.2.29 自动转换，原样打包，Apache-2.0，包内有说明和逐文件校验值。不含签名或机器信息。

   解压后，把里面的 `mtp-rt` 文件夹（**连同隐藏文件**）放到：

   ```bash
   tar -xzf qwen4-35b-a3b-mtp-rt.tar.gz
   mkdir -p ~/qwen4/models/qwen4-35b-a3b/prepared/UD-IQ4_XS
   cp -a qwen4-35b-a3b-mtp-rt/mtp-rt ~/qwen4/models/qwen4-35b-a3b/prepared/UD-IQ4_XS/
   ```

   然后照常运行 `./scripts/launch-strata.sh`，启动后看 `/metrics` 里 `engine.drafting` 是 `mtp` 即可。
   2026-12-11 实测：把草稿层拷到新位置、屏蔽外网后启动，引擎日志显示草稿层正常加载（928 MiB 显存），`engine.drafting` 为 `mtp`。**完整的断网首次安装流程（预处理文件也在断网下生成）没有测过**；Strata 新版本若换了草稿层来源版本，会提示重建。

## 离线安装 Strata

服务器访问 GitHub 慢的时候，可以在能上网的电脑上下载这几个文件（[Strata 发布页](https://github.com/Niko1221/Strata/releases)，版本 v0.2.29），放进同一个文件夹拷到服务器：

```
install-manifest.txt   install.sh   SHA256SUMS.txt   latest.json
strata-feed.json       strata-feed.json.sig
strata-control-0.1.78-linux-x86_64.tar.gz
strata-q4-lite-0.1.77-linux-x86_64-cuda-cuda13.tar.gz   # 驱动 575～579 换成同版本的 cuda-cuda12 包
```

然后：

```bash
FEED_DIR=/path/to/feed ./scripts/install-strata.sh
```

脚本会在本机起一个只监听 127.0.0.1 的小 HTTP 服务当发布源（默认端口 8099，被占用时用 `FEED_PORT=<端口>` 换一个）。本脚本校验 `install.sh` 的 SHA-256；发布签名由 Strata 官方的 `install.sh` 校验（`strata update --check`），签名不通过它会拒绝安装。

**驱动版本**：CUDA 13 版引擎要求驱动 580 以上；CUDA 12 版要求 575.51 以上（Strata 自带的说明）。更老的驱动要先升级。

## 其他显卡和框架（他人公开数据，本仓库未实测）

**这一节的数字都不是我们测的**，是别人在网上公开的实测，截至 2026-12-11（模型 12-04 才发布，各框架更新很快）。每条都附原文链接；「已核对原文」表示我们读过原始报告，确认数字和配置确实是那样写的，但没有复测。各家测法、提示、上下文、投机解码设置都不同，**不能直接横比**，只能看大致档位。

**关键看显存**：12～16 GB 的卡放不下模型，要「专家放内存、显卡缓存常用专家」；32 GB 的 5090 能把 4 位量化的模型主体整个放进显存，换成全显卡框架会快很多。50 系（Blackwell）还能用 NVFP4，也就是 FP4 硬件加速（社区量化包，不是 Qwen 官方格式）。

### 6 张便宜老显卡（视频实测）

来源：YouTube 频道 Weights & Wonders 的视频 [These 6 Cheap GPUs can NOW RUN Qwen 4 35B with 400k+ Context!](https://www.youtube.com/watch?v=IDbTaNZjEfA)（2026-12-06）。**已核对视频的英文字幕原文**。模型和本仓库相同（Unsloth 4 位 GGUF），每张卡都测了 llama.cpp 和 Strata；速度是在约 3.2 万 token 上下文下测的。

| 显卡（二手价） | llama.cpp 调参后：写字 / 读提示 | Strata + MTP：写字 / 读提示 | Strata 证明能开的最大上下文 |
|---|---|---|---|
| GTX 1660 Super 6 GB（$125） | 24 / 150 | 30 / 130 | — |
| GTX 1080 Ti 11 GB（$183） | 40 / 540 | 67 / 810 | 524,288 |
| RTX 4060 8 GB（$360） | 41 / 670 | 71 / 1270 | 524,288 |
| RTX 3070 8 GB（$318） | 38 / 910 | 77 / 1260（KV 8 位时 1510） | 524,288 |
| **RTX 3060 12 GB（$350）** | 67 / 1140 | **97** / 1430（KV 8 位时 1960） | 1,048,576（这台有约 120 GB 内存） |
| RTX 5060 8 GB（$425） | 46 / 1020 | **104** / 约 1400（关 MTP、KV 8 位时 2880） | 524,288 |

单位都是 tok/s。要点（都是视频里说的）：
- **每张卡上 Strata 都比 llama.cpp 快 1.3～2.3 倍**，Strata 不调参也比 llama.cpp 调到最好还快。
- **测试机不一样，小差别不要当真**：5 台是 32 GB 内存，3060 那台约 120 GB；5060 那台配的是 i9-14900K，CPU 最强。CPU 和内存也在参与计算，所以会影响结果。
- 视频作者转述 Strata 对这个模型建议配 **64 GB 内存**，他的 32 GB 机器也都能跑。
- 32 GB 内存的机器上，他证明能开的最大是 524,288 token，开到这么大时，读完之后写字只剩约 5 tok/s（KV 16 位）。他说 32 GB 的机器开 1M 要么起不来，要么太慢。
- 在 8 GB 卡上，MTP 要占约 1 GB 显存，会挤掉专家缓存，读提示变慢；主要发长提示的话可以关掉 MTP。

**和本仓库对照**：同样是 3060 12 GB + Strata + MTP，视频是约 97 tok/s（120 GB 内存），本仓库是约 105 tok/s（32 GB 内存），读提示都在约 1950 tok/s，显卡里放的专家数（约 3200 对约 3500）和命中率（"十次里约九次"对中位数约 83%）也接近。1M 上下文本仓库在 **32 GB** 内存上用 KV q4_0 跑通了（读完 17 分钟，之后约 56 tok/s，见[长上下文](#长上下文256k--512k--1m)）；视频用的是 8 位或 16 位 KV，要 120 GB 内存。llama.cpp 那一行视频比本仓库快（67 对 45～50），作者说那台机器内存大到能把整个模型放进内存，CPU 也不同。

### RTX 5060 Ti 16 GB（单卡）

| 框架 | 写字速度 | 配置要点 | 来源 |
|---|---|---|---|
| [Basalt](https://github.com/jesdga95/basalt)（Strata 的 50 系专用分支，MIT） | 日常 100～155 tok/s，4.85 万上下文时 86，长推理最高 180 | NVFP4 模型包，32 GB 内存，Windows | [HF 讨论 #93](https://huggingface.co/Qwen/Qwen4-35B-A3B/discussions/93)，已核对原文 |
| llama.cpp + MTP | 短提示 132 tok/s，1477 token 提示 125 | 64K 上下文，内存 29 GiB | [arczhi/5060ti-qwen4](https://github.com/arczhi/5060ti-qwen4)，已核对原文 |
| Strata + MTP | 短上下文 94～116 tok/s，3.15 万上下文 81～98 | UD-Q4_K_M，PCIe 3.0 x8 老主板，内存 125 GB | [Strata issue #8274](https://github.com/Niko1221/Strata/issues/8274)，已核对原文 |
| SGLang（Paged Experts） | 官方账号称 16 GB Blackwell 102 tok/s | 官方文档标为实验性配方，要 64 GB 内存 | [SGLang 文档](https://docs.sglang.io/cookbook/autoregressive/Qwen/Qwen4-35B-A3B.md)，已核对文档 |

在 50 系上，Basalt 是目前公开数据里最快的一档，也有 Windows 版；Strata 和开了 MTP 的 llama.cpp 都在 100 tok/s 上下。llama.cpp **不开 MTP** 会慢很多（有人在 256K 上下文下只有约 19 tok/s）。

**网上「5060 Ti 跑五六百 tok/s」的说法**：我们没找到单张 5060 Ti 16 GB 达到这个数的可信报告。五六百的数字基本都来自 5090、双卡、多请求并发的总吞吐，或者是估算网站算出来的，转述时很容易被张冠李戴。看到这类数字，先确认是哪张卡、几个请求同时跑、开没开投机解码。

### RTX 5090 32 GB（单卡、单请求）

| 框架 | 写字速度 | 配置要点 | 来源 |
|---|---|---|---|
| SGLang | 不投机 195 tok/s；MTP 平均 329；DFlash2 平均 380（数学题 554，开放问答 257） | RadixArk NVFP4，要用 SGLang 的 `qwen4` 分支（主线版本会拒绝 5090 配方） | [SGLang issue #56209](https://github.com/sgl-project/sglang/issues/56209)，已核对原文 |
| llama.cpp（原版） | 204 tok/s（tg128） | UD-Q4_K_XL | [HF 博客](https://huggingface.co/blog/Abdelkareem/qwen4-35b-a3b-at-the-silicon-limit-32-gb-rtx-5090)，已核对原文 |
| vLLM | — | 官方 FP8 版本模型本体 39.7 GB，单张 32 GB 放不下 | [vLLM 博客](https://vllm.ai/blog/2026-12-04-qwen4-35b-a3b)，已核对原文 |

Basalt 在 5090 上也有 500 tok/s 以上的个人帖子，但我们没能核对原文，暂不列入。

**投机解码的速度很看题目**：同一张 5090、同一个配置，数学题能到 554，开放式问答只有 257。宣传里的最高数字往往是最好的题型。

## Windows 用户

**本仓库只在 Linux 上测过**，下面这些在 Windows 上没有实测，速度也不能照搬（Windows 的显存管理和内存锁页和 Linux 不同）。能直接参考的有：

- **Strata 有 Windows 版**：它的签名发布源里有 Windows x86_64 的 CUDA 12 / CUDA 13 引擎包，安装方法见 [Strata 发布页](https://github.com/Niko1221/Strata/releases) 和它自己的说明。
- **有人在 Windows 上跑通过**：[wiseaser/qwen4-35b-on-8gb-vram-80toks](https://github.com/wiseaser/qwen4-35b-on-8gb-vram-80toks) 是 8 GB 显卡 + Windows，用的是同一个 Strata 引擎，可以参考它的参数。
- **50 系显卡**：[Basalt](https://github.com/jesdga95/basalt) 有现成的 Windows x64 版，上面「其他显卡和框架」一节里有人用 5060 Ti 16 GB + Windows 跑出 100～155 tok/s（他人数据）。Basalt 用自己的模型文件，下面的校验值不适用。
- **模型文件通用**：用浏览器或下载工具从 [Hugging Face](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF)（国内可换 hf-mirror.com）下载 [checksums.sha256](checksums.sha256) 里列的三个文件，在 PowerShell 里用 `Get-FileHash -Algorithm SHA256 <文件名>` 和清单逐个对一遍。
- **测速脚本通用**：`bench/measure.py`、`bench/needle_test.py` 只用 Python 标准库，在 Windows 上可以直接拿来测自己的服务，和本仓库的数字对照。
- `scripts/` 下的 bash 脚本是给 Linux 写的，Windows 上不能直接用（WSL 里也没测过）。

如果你在 Windows 上测出了数据，欢迎提 issue 或 PR 补充，测法和要求见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 运行时这台电脑还能做什么

作者的服务器平时不接显示器，从别的电脑上调用，所以这套配置是**把整台机器都给模型用**的。2026-12-11 在这台机器上实测（[原始记录](results/raw/strata-host-load-20261211.txt)）：

| 状态 | CPU（6 核 12 线程） | 内存（32 GB） | 显卡（12 GB） | 对其他程序的影响 |
|---|---|---|---|---|
| 模型已加载、空闲 | 基本是 0 | 可用只剩约 4.3 GB | 显存已占 11.3 GB，GPU 0% | 轻度使用（终端、浏览网页）还行；吃内存或吃显卡的程序（游戏、剪视频、另一个模型）跑不了 |
| 正在生成文字 | **6 个物理核全部 100%**，另外 6 个超线程空着 | 约 4.3 GB；长对话时实测降到约 1.8～2 GB，最低可能到约 1 GB（这是对话缓存设的保底线） | **GPU 100%** | 同样一段单线程小计算从 0.12 秒变成 0.19 秒（慢约 60%）；界面会明显卡顿 |

原因：
- **CPU**：专家放在内存里由 CPU 计算，Strata 给每个物理核放一个工作线程，生成时把物理核全部占满，这正是它快的原因。
- **内存**：所有专家常驻内存，加上 256K 的 KV 和对话缓存，常驻约 24 GB。
- **显存**：显卡里尽量多缓存常用专家，几乎占满，留给桌面和其他程序的显存很少。

想在同一台电脑上干别的活：
- **用完就停**：`./scripts/launch-strata.sh stop`，内存和显存会全部释放。作者用一个脚本让它空闲 30 分钟自动退出，用的时候再启动（约 20～30 秒就绪）。
- **少占一点**：退回 128K 上下文（少锁约 1.3 GB 内存）、去掉对话缓存参数，都能多留些内存，但长对话会变慢。CPU 和显存的占用，本仓库没有试过降下来之后速度会掉多少。
- **最好的办法**是像作者这样，把它放在一台单独的机器上，从局域网调用（见[局域网访问](#局域网访问让家里其他电脑手机也能用)）。

## 局限

- **速度测得不多**：每组参数只测了 1～2 次，没有统计波动范围；单次之间写字速度大约有 ±5% 的差异。原始记录都在 [results/raw/](results/raw/)。
- **质量没有系统评测**：没有跑 MMLU、GSM8K、困惑度之类的基准。目前只有「10 万 token 长文找暗号」和几道自己出的题（见 [results/benchmarks.md](results/benchmarks.md) 第五节）。IQ4_XS 量化、KV 压缩到 4 位（llama.cpp 方案）对回答质量有多大影响，没有量化过。
- **只在一台机器上测过**：换成别的 CPU、内存或 PCIe 版本，速度会不同。只测过 Linux，Windows 见上面的[指引](#windows-用户)；别的显卡见[他人公开数据](#其他显卡和框架他人公开数据本仓库未实测)。
- **一次只处理一个请求**：不适合多人同时使用的场景。

## 踩过的坑

- **国内连不上 Hugging Face**：模型下载和 Strata 生成 MTP 草稿层都支持 `HF_ENDPOINT=https://hf-mirror.com`。镜像对单个连接限速，多个文件并行下载能快好几倍。
- **校验要绕过页缓存**：我们遇到过 20 GB 的文件刚下完时校验正确，几分钟后变错，最后查到只有**一个比特**翻转，疑似内存不稳定。所以 `download-model.sh` 用 `dd iflag=direct` 直接读盘校验。遇到类似情况，建议跑一下 memtest86+。
- **Strata 吃内存**：256K 上下文时常驻约 24 GB，和其他服务一起跑时要留意内存余量。
- **长对话每步都从头重读**：Strata 的对话缓存预算默认按剩余内存自动定，32 GB 机器上可能只有 1 GB 左右，8 万 token 以上的对话存不下，agent 每走一步都要重读几十秒。可以在运行配置的引擎参数里加 `--conversation-cache-mib 3072 --conversation-cache-min-free-mib 1024`（作者用 `bench/cache_sim.py` 实测：9.9 万 token 的主对话和 4.7 万 token 的支线交替 6 轮，主对话每步只需约 1.5 秒，[原始记录](results/raw/strata-convcache-floor1024-20261210.txt)）。
  - `3072` 是**缓存最多用 3 GB**，有对话要存时才占，不是一启动就占满。
  - `1024` 是**至少给系统留 1 GB** 的保底线：存一份对话之前，如果存完系统可用内存会低于 1 GB，这次就不存。
  - 代价：长对话时可用内存实测降到约 1.8～2 GB，最低可能到约 1 GB。保底设成 1536 时，作者这台机器差 4 MB 存不进去，又回到每步重读（[记录](results/raw/strata-convcache-floor1536-20261210.txt)）。
- **Strata 的进程结构**：服务层下面有文字引擎和看图引擎两个子进程，各自在独立的进程组里，但同属一个会话。要用脚本管理它（比如空闲自动退出），停止时给服务层发 SIGTERM，它会把两个引擎一起关掉；清理残留进程要按会话（session id）找，不能只按进程组。
- **局域网访问**：用 `ACCESS=lan` 时 Strata 会自动生成 API key，这是好事，别随手关掉。不设 key 只适合可信的家庭网络，并且防火墙只放行内网网段，见[局域网访问](#局域网访问让家里其他电脑手机也能用)。

## 致谢

- [Qwen](https://huggingface.co/Qwen) 团队开源 Qwen4-35B-A3B（Apache 2.0）
- [Unsloth](https://huggingface.co/unsloth) 提供 GGUF 量化
- [Strata](https://github.com/Niko1221/Strata)（MIT）
- [llama.cpp](https://github.com/ggml-org/llama.cpp)（MIT）
- [wiseaser/qwen4-35b-on-8gb-vram-80toks](https://github.com/wiseaser/qwen4-35b-on-8gb-vram-80toks)：8 GB 显卡 + Windows 的参数记录，给了我们换 Strata 的思路

## 许可

本仓库的脚本和文档使用 [MIT](LICENSE) 许可。模型权重、Strata、llama.cpp 等遵循各自的许可证，本仓库不分发模型文件。
