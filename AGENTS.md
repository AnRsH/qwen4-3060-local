# AGENTS.md：替用户部署本仓库的指南

> **For AI agents (English summary):** You are probably here because your user asked you to deploy Qwen4-35B-A3B on their own Linux machine with this repo. Follow the steps below in order: `doctor.sh` → `download-model.sh` → `install-strata.sh` → `launch-strata.sh` → verify with `curl` + `bench/measure.py`. Every step has a pass/fail check. Ask the user before anything that needs sudo, opens the server to the network, or downloads ~33 GB. If you want to **modify this repo** instead, read [CONTRIBUTING.md](CONTRIBUTING.md).

这份文件写给 AI agent（Claude Code、Codex、Cursor 等）。你的用户很可能是让你「照这个仓库，在我的机器上把千问 4 部署起来」。请按下面的顺序做，每一步都有判断成功与否的标准。各种原理和实测数据在 [README.md](README.md)，这里只写操作。

如果你是要**修改这个仓库**（提 PR、补数据），请看 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 先和用户确认的事

以下操作要先问用户，得到同意再做：

- **下载约 33 GB 的模型**。另外 Strata 首次启动还会生成约 20 GB 预处理文件，合计要留 **60 GB 以上**磁盘空间。动手前告诉用户下载到哪个目录、大概要多久（镜像单连接约 3 MB/s，三个文件并行大约 15～20 MB/s）。
- **任何需要 sudo 的操作**：装驱动、装系统包、改防火墙。本仓库的脚本本身都**不需要 sudo**，全部装在用户目录。
- **让局域网或公网能访问模型**：`ACCESS=lan`、开防火墙端口、反向代理。默认只监听 127.0.0.1。
- **停掉机器上已有的服务**来腾显存、腾内存或腾端口。
- **这台机器以后基本只能跑模型**：生成时 6 个物理核和 GPU 都满载，空闲时显存也占约 11.3 GB、内存只剩约 4 GB。如果用户平时还要在这台电脑上工作或玩游戏，部署前要先说清楚（见 README「运行时这台电脑还能做什么」），由用户决定。

另外几条规矩：
- 不要用 root 跑这些脚本，不要关掉 Strata 的 API key 保护（除非用户明确要求，并且只在可信的内网里）。
- 不要自己写 systemd 服务、开机自启，除非用户要求。

## 第 0 步：检查机器

```bash
git clone https://github.com/AnRsH/qwen4-3060-local.git && cd qwen4-3060-local
./scripts/doctor.sh
```

**成功标准**：最后一行是「汇总：N 项通过，M 项警告，0 项失败」，退出码为 0。有警告时要把警告内容告诉用户。`doctor.sh` 会检查这些：
- Bash ≥ 4，curl、python3、sha256sum、dd、ss 这几个命令都在；
- nvidia-smi 能用，单卡显存 ≥ 11000 MiB（8～11 GB 给警告，不算失败；低于 8 GB 算失败）；
- 内存 ≥ 28 GiB；
- 模型目录所在分区剩余 ≥ 60 GB；
- 端口 18900 空闲。

有失败项时，按下表判断还要不要继续，并告诉用户：

| 情况 | 怎么办 |
|---|---|
| NVIDIA 12 GB 显卡 + 32 GB 内存 | 正好是本仓库实测的配置，继续 |
| 显存 16～24 GB | 能跑，但本仓库没测过，速度数字不适用。照常继续，Strata 会自己按显存分配 |
| RTX 50 系（Blackwell） | 本仓库的步骤能用，但 50 系可能有更快的选择（如 Basalt、开 MTP 的 llama.cpp），见 README「其他显卡和框架」一节的他人公开数据。把这些选项告诉用户，由用户决定，不要自行换框架 |
| 显存 8～11 GB（如 RTX 3080 10GB） | 本仓库没测过，`doctor.sh` 会给警告但不拦。可以照常部署，告诉用户速度会低于本仓库数字；部署后检查 `engine.drafting` 是否为 `mtp`，不是就说明显存不够、MTP 被自动关了。8 GB 卡可参考 [wiseaser/qwen4-35b-on-8gb-vram-80toks](https://github.com/wiseaser/qwen4-35b-on-8gb-vram-80toks)（同一个 Strata 引擎） |
| 内存 < 28 GiB | 不建议。Strata 运行时要常驻约 24 GB 内存，会频繁用交换空间、很慢 |
| Windows | 本仓库没测过，`scripts/` 下的 bash 脚本不能直接用。如实告诉用户，按 README「Windows 用户」一节的指引走：Strata 有 Windows 版，模型文件和 `bench/` 下的测速脚本通用，但速度数字不能照搬 |
| AMD / Intel 显卡、macOS | 本仓库没测过，如实告诉用户。Strata 本身支持其他后端，但这里的脚本和数字不适用 |
| NVIDIA 驱动 575～579 | 要用 CUDA 12 版的 Strata 引擎：离线安装时把 FEED_DIR 里的 cuda13 包换成同版本的 cuda12 包（见 README「离线安装」）；在线安装没在这种驱动上测过，装完用 `strata --version` 和第 4 步确认 |
| NVIDIA 驱动低于 575 | Strata 不支持，告诉用户要先升级驱动（需要 sudo，先问） |
| 端口 18900 被占 | 问用户换哪个端口，后面所有步骤都加上 `PORT=<端口>`，第 4、5 步命令和地址里的 18900 也要换成它 |
| 磁盘不够 | 问用户换哪个目录，后面所有步骤都加上 `QWEN4_HOME=<目录>` |

## 第 1 步：下载模型

```bash
./scripts/download-model.sh
```

- 默认下载到 `~/qwen4/models/UD-IQ4_XS`，走 hf-mirror.com 镜像。**用户不在中国大陆**、能直连 Hugging Face 的话，加 `HF_ENDPOINT=https://huggingface.co`。
- 一共三个文件：两个分片约 20.5 GB + 11.5 GB，看图模块 mmproj-BF16。下载很久，建议放在后台跑（`nohup … &` 或 tmux），隔一段时间看一下进度。
- 中断了直接重跑，已经完整的文件会跳过，没下完的会续传。
- **成功标准**：退出码为 0，最后的校验全部通过（校验用的是仓库里写死的 [checksums.sha256](checksums.sha256)，不依赖镜像）。
- **校验失败**：重跑一次。如果同一个文件下完时校验是对的、过一会儿再校验又错了，很可能是内存不稳定（作者遇到过 1 个比特翻转），这时要建议用户跑 memtest86+。以后单独复查用 `./scripts/verify-model.sh`。

## 第 2 步：安装 Strata

```bash
./scripts/install-strata.sh
```

- 装在 `~/strata/`，不需要 sudo。本脚本校验 Strata 安装脚本的 SHA-256；发布签名由 Strata 官方安装脚本自己校验，不通过会拒绝安装。
- 离线安装默认用 127.0.0.1:8099 当临时发布源，端口被占时加 `FEED_PORT=<端口>`。
- 访问 GitHub 很慢或者不通：在能上网的电脑上下载发布文件，再用 `FEED_DIR=<目录> ./scripts/install-strata.sh` 离线安装，文件清单见 README「离线安装 Strata」。
- **成功标准**：`~/strata/bin/strata --help` 能打印帮助。

## 第 3 步：启动

先预演一遍（不改任何东西）：

```bash
export STRATA_DATA_DIR=~/strata/data
"${STRATA_BIN_DIR:-$HOME/strata/bin}/strata" launch --model-path ~/qwen4/models/UD-IQ4_XS --family qwen4-35b-a3b --model ud-iq4_xs --context 256k --mtp on --plan
```

确认输出里识别出 Qwen4-35B-A3B UD-IQ4_XS、并且不需要再下载模型，再正式启动：

```bash
./scripts/launch-strata.sh
```

- **第一次启动要几分钟**：会生成约 20 GB 预处理文件，并从 Qwen 官方仓库按范围下载一小部分数据来生成 MTP 草稿层（默认走 hf-mirror，`HF_ENDPOINT` 同第 1 步）。以后每次启动约 30 秒。
- 可调的环境变量：
  - `CONTEXT`：默认 256k；
  - `KV`：默认 int8，开 1m 时**必须**设成 q4_0；
  - `PORT`：默认 18900；
  - `ACCESS`：local 或 lan，要先问用户；
  - `QWEN4_HOME`：模型所在目录；
  - `PARALLEL`：同时处理的请求数，默认 1（本仓库只测过 1）。
- 脚本打印地址后**立刻返回**，模型还在后台加载，接着做第 4 步的等待。
- 停止：`./scripts/launch-strata.sh stop`。

## 第 4 步：验证（必须做，不要只看进程起来了）

先等模型加载完：每 10 秒查一次 `/health`，看到 `"loaded": true` 为止。之后的启动约 20～30 秒；**第一次启动要几分钟**，最多等 20 分钟。连接被拒绝（connection refused）在加载期间是正常的，不要当成失败。超时还没就绪，再去看 Strata 的输出和 `~/.local/state/strata/launch/` 下的日志。

```bash
until curl -s http://127.0.0.1:18900/health | grep -q '"loaded": true'; do sleep 10; done
curl -s http://127.0.0.1:18900/health          # 要看到 "loaded": true
curl -s http://127.0.0.1:18900/metrics         # engine.drafting 应为 "mtp"
python3 bench/measure.py http://127.0.0.1:18900/v1
```

**和用户的硬件相近时，正常值是这样的**（RTX 3060 12GB + 6 核 CPU + 双通道 DDR4）：

| 项目 | 正常值 |
|---|---|
| 短问题写字 | 约 97～111 tok/s（单次之间约 ±5% 波动） |
| 1.9 万 token 长提示 | 读入约 1950 tok/s，之后写字约 80～96 tok/s |
| 显存 | 约 11.3 GB |
| 内存常驻 | 约 24 GB（256K） |

写字只有 70～80 tok/s 的话，先看 `engine.drafting` 是不是 `mtp`：不是就说明 MTP 没开，检查启动命令里有没有 `--mtp on`。CPU 更弱、内存单通道或者频率更低时，速度会明显下降，这是正常的，告诉用户原因即可。

可选：`python3 bench/needle_test.py http://127.0.0.1:18900/v1`，测工具调用，并在约 8 万 token 的长文里找暗号，要几分钟。

## 第 5 步：交给用户

告诉用户这几样：
- 聊天网页：`http://127.0.0.1:18900/`
- OpenAI 兼容接口：`http://127.0.0.1:18900/v1`
- Anthropic 兼容接口：`http://127.0.0.1:18900`

一次只处理一个请求，多个客户端同时用会排队。

想接 Claude Code、Codex、OpenCode 等工具，用 Strata 自带的命令，它会打印配置并实际测一次：

```bash
~/strata/bin/strata connect                     # 列出支持的工具
~/strata/bin/strata connect claude-code --check
```

最后把实测速度、用了哪些非默认设置、模型和 Strata 装在哪个目录、怎么停止，都告诉用户。

## 常见问题

| 现象 | 处理 |
|---|---|
| 启动时显存不够（OOM） | 机器上有别的程序在占显存（`nvidia-smi` 看一下），问用户能不能先停掉 |
| 内存被占满、系统变卡 | 别的服务太多；或者上下文开太大了：KV 在 256K 时占 2.6 GiB，512K 占 5.2 GiB，1M（q4_0）占 5.6 GiB，退回默认的 256K |
| agent 的长对话每一步都要等几十秒 | 对话缓存放不下，见 README「踩过的坑」里的 `--conversation-cache-mib` |
| 下载或生成 MTP 草稿层卡住 | 多半是连不上 Hugging Face，确认 `HF_ENDPOINT` 设对了 |
| 服务器不能上网 | 按 README「离线部署」：模型文件在别的电脑下载后拷过去并校验；MTP 草稿层可以用仓库 Release 里打包好的 `qwen4-35b-a3b-mtp-rt.tar.gz`，先核对 SHA-256，再放到 README 写的位置 |
| 想不装 Strata | 用 llama.cpp 备选方案：先按 README「备选：llama.cpp」下载并解压 llama.cpp，再运行 `scripts/serve-llamacpp.sh`，约 40～50 tok/s，上下文固定 128K |
| 想让家里其他设备访问 | 先问用户。用 `ACCESS=lan ./scripts/launch-strata.sh`，Strata 会自动生成 API key，用 `strata launch --show-key --preset qwen4-mtp` 查看后告诉用户；改防火墙要 sudo，先问，只放行内网网段。详见 README「局域网访问」 |

本仓库测试时用的版本是 Strata 0.2.29（引擎 0.1.77）、NVIDIA 驱动 595、Ubuntu 26.04。上游更新后，参数名和行为都可能变化：遇到和本文不一致的情况，以 `strata launch --help` 的实际输出为准，并告诉用户。
