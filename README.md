# 单张 RTX 3060 12GB 本地跑千问 4：约 105 tok/s

在一张 RTX 3060 12GB、一颗 i5-10400F、32 GB DDR4-2666 内存的 Linux 服务器上，本地部署 **Qwen4-35B-A3B**（阿里 2026-12 开源的 MoE 模型）：

- **写字约 105 tok/s**（短问题，Strata 引擎 + MTP 草稿层）
- **读提示约 1950 tok/s**，128K 上下文
- 能**看图**、能**调用工具**，提供 OpenAI / Anthropic 两种兼容接口，可以直接接到 agent 上用

这份仓库记录了完整过程：从 llama.cpp 的 36 tok/s 一步步调到 105 tok/s，每一步都有实测数据。脚本都可以直接用。

> 配置偏普通（CPU 和内存都不强），整机配件约 5000 元（多为二手），大多数有 12 GB 显卡的电脑应该都能复现。

## 成绩

| 阶段 | 写字（tok/s） | 读提示（tok/s） |
|---|---|---|
| llama.cpp 默认思路（只调 `--n-cpu-moe`） | 36 | 约 450 |
| llama.cpp 调参（专家缓存 + KV q4_0 + 大批次） | 45～50 | 约 1000 |
| 换成 Strata | 77～81 | 约 2000 |
| **Strata + MTP** | **101～109** | 约 1950 |

详细数据、测法和能力抽测见 [results/benchmarks.md](results/benchmarks.md)。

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

**最低要求（估计）**：12 GB 显存的 NVIDIA 显卡、32 GB 左右内存。Strata 运行时要占约 20 GB 内存，内存紧张时会用到交换空间、变慢。

## 快速开始（推荐：Strata + MTP）

### 1. 下载模型

```bash
./scripts/download-model.sh
```

默认下载到 `~/qwen4/models/UD-IQ4_XS`，走 hf-mirror.com 镜像，三个文件并行下载、断点续传，下完逐个校验 SHA-256。能直连 Hugging Face 的话，加 `HF_ENDPOINT=https://huggingface.co`。

### 2. 安装 Strata

```bash
./scripts/install-strata.sh
```

[Strata](https://github.com/Niko1221/Strata) 是一个 MIT 开源的本地推理引擎，对「MoE 模型 + 显存放不下」这种情况做了专门优化。脚本会先校验官方安装脚本的 SHA-256，装在用户目录，不需要 sudo。

服务器访问 GitHub 很慢的话，见下面的[离线安装](#离线安装-strata)。

### 3. 启动

```bash
./scripts/launch-strata.sh
```

第一次启动会根据模型生成约 20 GB 的预处理文件和 MTP 草稿文件（要从 Qwen 官方仓库按范围下载一小部分数据，默认走镜像），需要几分钟。之后每次启动约 30 秒。

启动后：

- 聊天网页：`http://127.0.0.1:18900/`
- OpenAI 兼容接口：`http://127.0.0.1:18900/v1`
- Anthropic 兼容接口（Claude Code 等）：`http://127.0.0.1:18900`

停止：`./scripts/launch-strata.sh stop`

### 4. 测速

```bash
python3 bench/measure.py http://127.0.0.1:18900/v1     # 写字 / 读提示速度
python3 bench/needle_test.py http://127.0.0.1:18900/v1 # 工具调用 + 8 万 token 长文找暗号
```

## 关键参数和原理

**为什么 12 GB 显卡能跑 35B 的模型**
- Qwen4-35B-A3B 是混合专家（MoE）模型：总共 350 亿参数，每个 token 只激活约 30 亿。
- 所以可以把**全部专家放在内存**，显卡里只**缓存最常用的专家**，命中率高时速度接近全放显卡。
- 它还带一张约 200 亿参数的 PLE n-gram 表（engram，第二个分片），每个 token 只查几行，放内存甚至硬盘都可以。
- 只有 1/4 的层需要保存 KV 缓存（其余是线性注意力），所以 128K 上下文也只多占两三 GB 显存。

**Strata 的启动参数**（`strata launch` 自动生成，可在 `~/.local/state/strata/launch/qwen4-mtp.json` 查看）主要是：
`--expert-cache auto --kv int8 --max-context 131072 --vision --mtp <草稿文件> --spec 3 --spec-min-p 0.5`

**建议明确加 `--mtp on`**：我们第一次用默认参数启动时，生成的运行配置里 MTP 是关着的（`"drafting": "off"`）。加 `--mtp on` 后写字从约 80 提到约 105 tok/s，草稿接受率约 63%。可以用 `curl -s http://127.0.0.1:18900/metrics` 看 `engine.drafting` 是不是 `mtp` 来确认。MTP 是「先猜后验证」，不影响回答内容。

## 备选：llama.cpp

不想装 Strata，可以用 llama.cpp（b12969 或更新），调参后约 45～50 tok/s：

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

## 离线安装 Strata

服务器访问 GitHub 慢的时候，可以在能上网的电脑上下载这几个文件（[Strata 发布页](https://github.com/Niko1221/Strata/releases)，版本 v0.2.29），放进同一个文件夹拷到服务器：

```
install-manifest.txt   install.sh   SHA256SUMS.txt   latest.json
strata-feed.json       strata-feed.json.sig
strata-control-0.1.78-linux-x86_64.tar.gz
strata-q4-lite-0.1.77-linux-x86_64-cuda-cuda13.tar.gz   # 驱动 580 以下用 cuda12 版
```

然后：

```bash
FEED_DIR=/path/to/feed ./scripts/install-strata.sh
```

脚本会在本机起一个只监听 127.0.0.1 的小 HTTP 服务当发布源。安装过程照样校验 SHA-256 和发布签名。

## 踩过的坑

- **国内连不上 Hugging Face**：模型下载和 Strata 生成 MTP 草稿层都支持 `HF_ENDPOINT=https://hf-mirror.com`。镜像对单个连接限速，多个文件并行下载能快好几倍。
- **校验要绕过页缓存**：我们遇到过 20 GB 的文件刚下完时校验正确，几分钟后变错，最后查到只有**一个比特**翻转，疑似内存不稳定。所以 `download-model.sh` 用 `dd iflag=direct` 直接读盘校验。遇到类似情况，建议跑一下 memtest86+。
- **Strata 吃内存**：运行时约 20 GB，和其他服务一起跑时要留意内存余量。
- **Strata 的进程结构**：服务层下面有文字引擎和看图引擎两个子进程，各自在独立的进程组里，但同属一个会话。要用脚本管理它（比如空闲自动退出），停止时给服务层发 SIGTERM，它会把两个引擎一起关掉；清理残留进程要按会话（session id）找，不能只按进程组。
- **局域网访问**：`ACCESS=lan` 时 Strata 默认要求设置 API key，这是好事。只在可信的局域网里用、并且防火墙只放行内网网段，才考虑 `--no-api-key`。

## 致谢

- [Qwen](https://huggingface.co/Qwen) 团队开源 Qwen4-35B-A3B（Apache 2.0）
- [Unsloth](https://huggingface.co/unsloth) 提供 GGUF 量化
- [Strata](https://github.com/Niko1221/Strata)（MIT）
- [llama.cpp](https://github.com/ggml-org/llama.cpp)（MIT）
- [wiseaser/qwen4-35b-on-8gb-vram-80toks](https://github.com/wiseaser/qwen4-35b-on-8gb-vram-80toks)：8 GB 显卡 + Windows 的参数记录，给了我们换 Strata 的思路

## 许可

本仓库的脚本和文档使用 [MIT](LICENSE) 许可。模型权重、Strata、llama.cpp 等遵循各自的许可证，本仓库不分发模型文件。
