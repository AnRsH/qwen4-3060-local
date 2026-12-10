# 测试环境（2026-12-08 ～ 12-10）

| 项目 | 值 |
|---|---|
| 系统 | Ubuntu 26.04.1 LTS，Linux 7.0.0-44-generic x86_64 |
| 显卡 | NVIDIA GeForce RTX 3060，12288 MiB，PCIe 3.0 x16 |
| 驱动 | 595.99.02（`nvidia-smi` 显示 CUDA Version 13.2） |
| CPU | Intel Core i5-10400F，6 核 12 线程 |
| 内存 | 32 GB（16 GB × 2）DDR4-2666 双通道，系统显示约 30 GiB |
| 主板 | 华硕 TUF GAMING B560M-PLUS WIFI |
| 硬盘 | 西部数据 SN770 1TB NVMe |
| Strata | 0.2.29（Control 0.1.78），Qwen4 引擎 `strata-q4-lite` 0.1.77 `linux-x86_64-cuda-cuda13` |
| llama.cpp | b13075（commit c0bdc415b），官方 Release `ubuntu-cuda-12.8-x64` 预编译包 |
| 模型 | `unsloth/Qwen4-35B-A3B-GGUF` 的 UD-IQ4_XS 两个分片 + `mmproj-BF16.gguf`，SHA-256 见 `../checksums.sha256`（2026-12-08 下载） |

测试期间这台机器上还运行着一些空闲的常驻服务（显卡上另有约 0.8 GB 显存被桌面远程服务占用），没有其他 GPU 推理任务。
