# SlizmPet Preview 4.9.0

预览版是独立的 Tauri 桌宠，保留 Swift 版作为回退。安装程序只安装桌宠，不修改客户端或安装 Hook。两版共用本地状态文件，设置独立。已装新版 Swift Hook 可以直接试用，无需重复配置。试用时建议从菜单退出另一版，以免出现两个角色。

## 安装桌宠

- macOS 14+：打开对应架构的 DMG，将 `SlizmPet Preview.app` 拖入「应用程序」。当前为开发用 ad hoc 签名，没有 Apple 公证；若系统阻止运行，请审核源码并本地构建，不要关闭系统安全功能。
- Windows：从 Windows 构建产物中选择 MSI 或 NSIS EXE 之一。需要 WebView2 Runtime。Windows 安装程序尚待实机验收，没有商业签名。不要添加 Defender 排除项。
- 桌宠默认在右下角，托盘可打开任务面板、切换角色、调整大小、重置位置或退出。CLI 任务在原终端操作。桌面任务仅在对应应用运行时尝试跳转。

## 可选 Hook

下面以解压后的预览包为根目录。用户目录指 macOS 的 `$HOME` 或 Windows 的 `%USERPROFILE%`。先备份原命令、二进制和配置，保留其他 Hook 设置。**不要同时注册新旧两套命令。** 安装前检查生成的 JSON 和可执行文件，仅在客户端支持对应事件时启用。Windows 模板为待验证示例。

1. Codex 与 Codex CLI：将 `hooks/santa-codex-hook`（Windows 为 `.exe`）放入用户目录的 `.codex/santa-pet/`。将 `hooks/codex-hooks.example.json` 的各事件条目合并到已有 `.codex/hooks.json` 的 `hooks` 中，保留原数组。Windows 将 `C:/Users/YOUR_NAME` 换为实际绝对路径；自定义 `CODEX_HOME` 时按实际位置调整配置文件和命令。
2. Antigravity 与 agy CLI 无需插件，默认从本地 transcript 识别基础状态。需要更完整的事件时，先将旧 `.gemini/config/plugins/santa-pet/` 移到插件目录外备份，再选择「桌宠设置 → 安装或更新 Antigravity Hook」。安装器将程序写入 `.gemini/santa-pet/slizmpet-hook`（Windows 为 `.exe`），只管理 `.gemini/config/hooks.json` 的 `slizmpet-native` 条目。菜单可卸载，也可运行 `hooks/santa-hook --install` 或 `--uninstall`。两种方式都需要重启客户端。`PreToolUse` 返回 `allow`、`Stop` 返回 `stop`，若本机策略不允许请只用日志监听。
3. macOS 从压缩包解压后检查执行位；必要时执行 `chmod 700 ~/.codex/santa-pet/santa-codex-hook hooks/santa-hook`。Windows 保持文件在本用户私有目录，不要开放共享写权限。按客户端要求审核配置变更。
4. 分别在桌面和终端发起普通任务，确认 `Codex`、`Codex CLI`、`Antigravity`、`agy CLI` 的计数。自动识别不明确时只给对应命令单独设置 `SLIZMPET_CLIENT=desktop` 或 `cli`，不要对两个客户端共用的 Hook 全局强制指定。

## 数据与回退

「桌宠设置 → 声音通知」默认开启，可随时关闭。在「桌宠设置 → 音效与音量」可选择轻柔钢琴（默认）、月光竖琴、木琴双音或花园合奏，时长为 1.26 至 1.60 秒。音量有四档，默认 50%，点「试听」可预听。等待授权或回复、完成和任务失败时提醒，4 秒内最多一次。「Antigravity 本地日志兜底」可独立关闭，仅读取近期会话的状态、时间和工具名，不保存对话。

Hook 只写用户目录 `.gemini/santa-pet/` 下的 `codex.json`、`state.json`、对应的 `.events` 及锁和轮转文件。只含状态、预设标签、时间、会话与轮次 ID、项目末级名称、客户端类型，不保存提示、工具参数和输出。已有 Hook 的历史文件不由应用清理。

「桌宠设置 → Codex 本地日志兜底」默认开启。在本地解析最近日志的生命周期元数据，不将日志内容传给页面。可在启动预览版的进程环境中指定 `SLIZMPET_SESSIONS`，指向包含 `年/月/日` 子目录的 `sessions` 目录；其次使用 `$CODEX_HOME/sessions`，默认 `~/.codex/sessions`。自定义目录不等于已验证 WSL 集成。

退出预览版，移除本次新增的 Hook 条目或还原之前的备份，再启动旧版即可回退。不要删除共用的 `.gemini/santa-pet/`。预览版设置保存在 macOS `~/Library/Application Support/local.slizmpet.preview/settings.json` 或 Windows `%APPDATA%\local.slizmpet.preview\settings.json`。
