# 原始测速记录

这里是测速脚本直接写出的文件，没有手工修改；`../benchmarks.md` 里的表格从这些记录整理而来。

| 文件 | 内容 | 测法 |
|---|---|---|
| `llamacpp-ncmoe-sweep-128k-20261208.csv` | llama.cpp，128K，`--n-cpu-moe` 26～34 五档 | 早期 `bench.sh`：`/completion` 原始提示，取第 2 次的 `timings` |
| `llamacpp-combos-round1-20261210.jsonl` | 第一轮 7 组参数组合 | **注意**：预热和测量用了同一个问题，专家缓存命中偏高，写字速度偏乐观，仅作参考 |
| `llamacpp-combos-round2-20261210.jsonl` | 第二轮 7 组，改为预热后用两个不同问题测写字 | `benchmarks.md` 第三节的数据来自这一轮 |
| `llamacpp-combos-round3-20261210.jsonl` | 组合 N（KV q4_0 + 缓存 5000 + `-b 4096 -ub 2048`） | 同第二轮 |
| `llamacpp-longctx-untuned-20261208.jsonl` | llama.cpp **调参前**（`--n-cpu-moe 28`，KV q8_0），3.5 万 / 6.4 万 / 10 万 token 长文找暗号 | 旧版 `longctx.py`。原文件名误写成 20261210、说明误写成「调参后」，已更正 |
| `llamacpp-longctx-tuned-20261210.txt` | llama.cpp **调参后**，3.5 万 / 10 万 token 长文找暗号 | 同一个 `longctx.py`。当时没存文件，从运行它的终端会话记录里原样找回，见文件头说明 |
| `strata-convcache-floor1536-20261210.txt` | 对话缓存 3072 MiB + 保底 1536 MiB：第 4 步因可用内存不够没存上，主对话重新从头读 | `bench/cache_sim.py` 4 轮，测试端口，已脱敏 |
| `strata-convcache-floor1024-20261210.txt` | 对话缓存 3072 MiB + 保底 1024 MiB：6 轮主对话每步都复用缓存，可用内存最低 1777 MiB | `bench/cache_sim.py` 6 轮，测试端口，已脱敏 |
| `strata-lookup-copy-20261210.txt` | 照抄 / 改代码类任务的写字速度，以及 `--lookup-max-t` 12 与 16 的对比（结果一致，默认 12 即可） | 约 2540 token 输出，各两轮，测试端口 |
| `download-segmented-20261211.txt` | 新版 `download-model.sh`（大文件分 8 段）完整下载三个模型文件的输出：用时与校验结果 | 服务器直连 hf-mirror，下到临时目录，测完已删除 |
| `strata-compact-20261211.txt` | Strata Compact 包的就绪用时、显存、`measure.py`、`needle_test.py` 和引擎日志摘录（专家上卡比例、KV 挤占） | 同一台机器，测试端口，临时预设，测完已删除 |
| `strata-engine-stats-20261211.txt` | 正式配置引擎日志统计：专家缓存槽位、CPU 工作线程、PCIe 实测带宽、272 次请求的专家缓存命中率分布、MTP 草稿接受率 | 从 12-10～11 的真实使用日志汇总，已脱敏 |
| `strata-host-load-20261211.txt` | 模型空闲 / 生成时的各核 CPU 占用、可用内存、显存与 GPU 利用率，以及同一个单线程小计算的用时 | 正式配置，各状态采样 5 秒，小计算各测 3 次 |
| `strata-lan-access-20261211.txt` | Strata `--access lan`：监听地址、自动 API key、不带 key / 带 key 的返回码（OpenAI 与 Anthropic 接口） | 测试端口 18911、临时预设，已脱敏（IP、key、用户目录） |
| `strata-256k-measure-20261210.txt` | 正式配置（256K、MTP、对话缓存 3072 MiB）的冷启动用时、进程内存、`measure.py` 输出 | 服务刚启动后第一次运行，`cached_tokens` 为 0 |
| `measure-outputs-20261210-v2.txt` | 新版 `measure.py`（防缓存）在 Strata + MTP 上连续跑两次，以及 `needle_test.py` | 长提示 `cached_tokens` 两次都是 0 |
| `strata-longctx-20261210.txt` | Strata + MTP，256K / 512K / 1M 三档：`needle_test.py` 输出和引擎日志里对应的几行 | 每档服务刚启动后第一次运行，`cached_tokens` 都是 0 |
| `measure-outputs-20261210.txt` | llama.cpp 与 Strata（MTP 关 / 开）用同一个 `measure.py` 的输出，以及看图、工具调用、8 万 token 长文 | 每组都是服务刚启动后第一次运行，没有命中前缀缓存 |

每组只测了 1～2 次，没有统计波动范围；单次之间写字速度大约有 ±5% 的差异（例如 MTP 开时两次测量分别是 101～109 和 105～108）。
