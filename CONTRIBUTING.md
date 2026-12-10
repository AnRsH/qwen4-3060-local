# 贡献与维护规则

这一页给**修改本仓库**的人和 AI agent 看（提 PR、补测速数据、改脚本）。只想把模型部署到自己机器上的，看 [AGENTS.md](AGENTS.md) 或 README。

这个仓库记录「单张 RTX 3060 12GB 本地跑 Qwen4-35B-A3B」的部署方法和实测数据。改动之前请先读完这一页。

## 仓库结构

| 路径 | 内容 |
|---|---|
| `README.md` | 主文档：中文正文，开头附英文 TL;DR |
| `scripts/` | 下载并校验模型（`download-model.sh`、`verify-model.sh`）、环境自检（`doctor.sh`）、安装与启动 Strata（`install-strata.sh`、`launch-strata.sh`）、llama.cpp 备选方案（`serve-llamacpp.sh`） |
| `bench/` | 测速（`measure.py`）、工具调用 + 长文找暗号（`needle_test.py`）、llama.cpp 参数组合测速（`bench_llamacpp.py`）、模拟 agent 长对话测对话缓存（`cache_sim.py`） |
| `results/benchmarks.md` | 整理后的实测表格 |
| `results/raw/` | 测速脚本直接输出的原始记录，登记在 `results/raw/README.md` |
| `results/env.md` | 硬件、驱动、软件版本 |
| `checksums.sha256` | 模型文件的 sha256，`verify-model.sh` 会读取它 |

## 规则

1. **数字必须有出处**。README 和 `results/benchmarks.md` 里的每个速度、内存、用时，都要能在 `results/raw/` 找到对应的原始输出，并在 `results/raw/README.md` 的表里登记测法。没实测过的写「没测过」，不要外推，也不要照搬别人的数字。只测了一两次、样本很少的数字，要写明是粗略值。
   引用**别人**的数据只能放在 README「其他显卡和框架」这类单独的小节里：每条附原文链接、写明截止日期，读过原文的标「已核对原文」，只看到转述的不收录，不和本仓库的实测混在同一张表里。
2. **原始记录不改内容，只做脱敏**。放进 `results/raw/` 之前，把绝对路径里的用户目录换成 `~`（例如 `sed "s#/home/[^/]*/#~/#g"`）。
3. **不要提交任何个人或内网信息**：内网 IP、主机名、系统用户名、真实姓名、域名、聊天账号、带个人信息的文件路径、API key 或 token。推送前至少跑一次下面的命令，应该没有任何输出：
   ```bash
   grep -rnE "192\.168\.|10\.[0-9]+\.[0-9]+\.[0-9]+|/home/[a-z]|/Users/[A-Za-z]|[A-Za-z]:\\\\Users" . --exclude-dir=.git
   ```
4. **提交信息里不要加 AI 工具的署名行**（例如 `Co-Authored-By: <某 AI>`）。维护者提交时使用 GitHub 的 noreply 邮箱。
5. **改脚本前后都要过 CI 的检查**（`.github/workflows/lint.yml`），本地可以这样跑：
   ```bash
   for s in scripts/*.sh; do bash -n "$s"; done
   shellcheck -S warning scripts/*.sh
   python3 -m py_compile bench/*.py
   ```
   脚本在任何改动后都应该能重复运行：已经下载好的文件跳过，失败就以非 0 退出。
6. **换了模型文件，就同步改 `checksums.sha256`**。校验值取 Hugging Face API 返回的 `lfs.oid`，不要用 ETag。
7. **版本要写清楚**。上游 Strata、llama.cpp 和驱动更新后，行为和速度都可能变化。新的实测要在 README 的「测试版本」和 `results/env.md` 里写明版本号和日期，旧数据保留，不要覆盖。
8. **文档风格**：中文，先写结论；表格里的单位写清楚（tok/s、GiB、秒）；命令能直接复制运行。改了中文正文里的关键数字，英文 TL;DR 也要一起改。

## 当前默认配置（改动时注意保持一致）

- 引擎：Strata + MTP 草稿层（`--mtp on`），看图开启，单并发（`launch-strata.sh` 默认 `--parallel 1`）。
- 上下文：256K，KV int8。1M 需要 `KV=q4_0`，否则 32 GB 内存装不下。
- 以下几处要保持一致：README 的「成绩」「长上下文」两节、`results/benchmarks.md`、`scripts/launch-strata.sh` 的默认值。
