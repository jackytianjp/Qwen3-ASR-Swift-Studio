# Qwen3-ASR Studio for Apple Silicon

[互动产品页](https://jackytianjp.github.io/Qwen3-ASR-Swift-Studio/) · [源码仓库](https://github.com/jackytianjp/Qwen3-ASR-Swift-Studio) · [MIT License](LICENSE)

原生 macOS 多功能语音转写桌面应用，面向 Apple M 系列芯片。支持导入音频/视频、麦克风录音、语言选择、提示词、分段时间轴、历史记录，以及 TXT/SRT/JSON 导出。

“实时转写”支持麦克风和系统音频两种来源：应用以 4 秒 PCM 声学窗口持续喂入 Qwen3-ASR 的 MLX Streaming API，保留 60 秒上下文并复用模型与 KV Cache。已确认文本和正在等待上下文修正的临时尾句会分开显示，accuracy 收尾会在停止时重新确认最后一句和标点。系统音频使用 ScreenCaptureKit，首次使用需在系统设置中允许屏幕与系统音频录制权限；所有音频仍只在本机处理。

已稳定的流式文本会交给本机 `MiniCPM5-1B-Claude-Opus-Fable5-Thinking-Q8_0.gguf` 做第二阶段上下文修补（F16 仅作回退）。应用自动发现 LM Studio 的 Apple Silicon llama.cpp 后端，在 `127.0.0.1:35674` 启动独立服务；提示词严格限制为标点、断句、同音错字、重复和断裂修复，不允许总结或扩写。若模型或后端不可用，会保留 Qwen3-ASR 原文。

停止实时采集后不会立即关闭任务：尾部不足 4 秒的 PCM 会先同步入队，随后依次运行 MLX `finish_streaming` accuracy 收尾和 MiniCPM5 强制最终修补。界面在全过程显示“正在收尾”，完成前不能关闭工作区，以免丢失最后一句。

转写期间底部显示线性进度条和一位小数百分比（例如 `42.7%`）。百分比来自 MLX 引擎按已处理音频分块上报的真实进度；短音频可能从 `0.0%` 很快跳到 `100.0%`。

## 构建与运行

要求 macOS 14+、Apple Silicon、Swift 6.2+（或 Xcode 26+）。

实时文本的 MiniCPM5 上下文修补需要安装 [LM Studio](https://lmstudio.ai/)，应用会复用其 Apple Silicon `llama-server`。Q8_0 模型若未在本机找到，会在首次使用修补功能时从 Hugging Face 下载到应用支持目录；Qwen3-ASR 转写本身不依赖 LM Studio。

```bash
swift run Qwen3ASRStudio
```

生成可双击的应用（输出到 `dist/Qwen3-ASR Studio.app`）：

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh
```

完整执行 Debug/Release 编译、arm64 架构、Info.plist 和签名检查：

```bash
chmod +x scripts/check.sh
./scripts/check.sh
```

也可以用 Xcode 打开 `Package.swift`，选择 My Mac 后运行。首次录音时系统会请求麦克风权限。

## 连接 Qwen3-ASR

应用自带本地服务管理器，启动后自动初始化 Apple Silicon MLX 推理环境，并调用 OpenAI 兼容的 `POST /v1/audio/transcriptions`：

- 固定地址：`http://127.0.0.1:35673/v1/audio/transcriptions`
- 模型：`mlx-community/Qwen3-ASR-0.6B-4bit`（Apple Silicon 速度优先）

首次启动会在 `~/Library/Application Support/Qwen3ASRStudio` 创建隔离运行环境并安装经过验证的锁定版本 `mlx-qwen3-asr 0.3.5 + MLX 0.30.3`，同时配置内置 arm64 ffmpeg；无需用户准备 Python、Homebrew 或 ffmpeg。首次转写会下载所选模型（0.6B 约需 1.2GB 运行内存），后续从本机缓存加载。初始化和模型下载需要网络，界面底部会持续显示服务状态；日志位于上述目录的 `service.log`。服务仅监听 `127.0.0.1`，随应用启动和退出。

默认使用 4-bit MLX 模型和快速 JSON。设置中的“精确时间轴”会额外加载 Forced Aligner 模型并显著增加首次等待时间，仅在确实需要精确 SRT 时间点时开启。

## 隐私与数据

历史和设置保存在本机 UserDefaults。音频只发送到应用自带的 `127.0.0.1:35673` 服务，录音暂存在用户缓存目录。
