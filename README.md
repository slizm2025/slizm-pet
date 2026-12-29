# SlizmPet 4.9.0 · 锦福与绘本圣诞

macOS 和 Windows 共用锦福应用图标，切换角色不会更改菜单栏或托盘图标。更新模型后，在 macOS 上执行 `npm run scene`、`node Art/icon.mjs`，然后重新构建即可同步 PNG、ICNS、ICO 和网页预览图标。

锦福的颈部连续绑定头部和上身，抬头时绕衣领上方转动。两个 3D 角色共用 `Scene/motion.js`，切换动作时保留原动作的速度和节奏。跑步时双脚交替支撑，打字时会停下来看屏幕，核对时逐行落笔，完成后只起跳一次。

锦福的双髻、垂珠、毛领、披肩、袖口和卷轴由 Blender 生成，花钿和梅花刺绣绘制在 `Art/Fortune.png` 上。漆木小桌、青玉色电脑和梅花底座由 `Scene/props.js` 在运行时创建，不在 GLB 中。仅更新锦福时可运行 `blender -b --factory-startup --python-exit-code 1 -P Art/fortune.py`，再按下文构建并刷新贴边素材。

打开 `SlizmPet.app`。本机 ad hoc 签名，独立应用 ID 与位置设置。单击挥手，拖动移动。右键桌宠、贴边小人或点击菜单栏头像，可打开任务面板、切换角色、预览动作和调整大小。「桌宠设置」集中管理贴边、花瓣或飘雪、减少动态效果、气泡和日志兜底。隐藏后从菜单栏选择「显示」即可恢复。

主菜单只列出有活动的 Agent，等待授权和回复优先。单击一项可跳转到对应应用；多会话或应用已退出时打开任务面板。角色列表提供全身缩略图；动作按日常、工作、等待与结果分组，预览期间可在主菜单选择「结束预览，恢复实时」。收到新的任务事件也会自动退出预览。

AppKit 负责窗口和气泡，透明 WebKit 中的 Three.js 渲染本地 GLB。状态和指针通过原生桥传入，不发送提示词或命令。窗口隐藏或贴边时立即停绘；持续 12 秒后释放 3D 视图。自动休眠持续 12 秒后改用同一角色的全身睡姿与轻微呼吸，收到任务或单击时恢复 3D。手动预览休眠仍保持实时动画。场景加载期间或加载失败时显示当前角色的全身图。

## 多会话与任务面板

桌面端 **Codex**、**Antigravity** 和终端中的 **Codex CLI**、**agy CLI** 分别计数。气泡与菜单中的 CLI 项打开任务面板，不会把终端会话误跳到桌面端。需要在原终端继续操作。

两个产品各有一套可选 Hook。新事件可带 `client: "desktop" | "cli"`；只在对应的 Hook 命令中设置 `SLIZMPET_CLIENT=desktop` 或 `SLIZMPET_CLIENT=cli` 可强制指定（不要给桌面和 CLI 共用的 Hook 全局指定）。自动识别会检查上级可执行文件路径，不记录路径或参数。Antigravity 优先按会话 ID 匹配 `~/.gemini/{antigravity-cli,antigravity,antigravity-ide}` 中的 `conversations/<id>.db` 或 `brain/<id>`，仅检查存在性，旧 Hook 记录也可识别。Codex 日志首次打开或轮转时还会检查前 64 KiB 中的 `session_meta`。无法确定来源时沿用已知会话的客户端，首次出现则沿用旧版桌面端分类。

「任务期间显示气泡」默认开启，替代旧的「常显状态气泡」。空闲和悬停都不会列出待机 Agent。活动期间只显示有任务的 Agent，包括等待授权或回复的会话；有其他任务时，完成的行直接收起。最后一项完成或中断会提示约 2.5 秒，随后淡出，不打断角色动画。手动预览不会覆盖活动提示。气泡、任务面板和菜单从已安装的应用读取图标，缺失时使用系统符号。

右键桌宠或点击菜单栏头像，选择「任务面板」。会话按授权、回复、错误、工作、完成、待机和更新时间排序。气泡每个客户端最多一行；多会话显示数量，点击进入列表。面板显示项目目录名、会话尾号、状态、从本轮开始或首次观测起的时长和来源。点击有效 UUID 的 Codex 桌面会话会尝试用 `codex://threads/<id>` 打开；Antigravity 桌面端或缺少可用 ID 的桌面会话只激活对应应用。客户端须已运行。授权、回复仍在原应用操作。

两个独立的 Hook 桥接器在 `~/.gemini/santa-pet/` 原子更新 `state.json` 和 `codex.json`，分别追加 `.events` 文件，每份约 256 KiB 后轮转，仅保留当前与上一份。文件仅本人可读写，包含会话和轮次标识、项目末级目录名、时间与预设事件状态，不记录提示、工具参数、命令或输出。桌宠监听目录变更，约 3 秒补扫一次，兼容旧快照。轮转时按文件身份继续读取未消费的完整行。未提供会话标识的事件按 Agent 合并。无后续事件时思考 360 秒、工作与待处理 300 秒后过期，任务错误保留 20 秒，完成保留 8 秒。

读取、编辑、执行等短动作遇到紧随其后的成功回调时，从工具开始计时最多保留 0.8 秒，再显示整理结果。新的工具、授权、回复、错误、完成和中断不排队。Codex 日志兜底也识别 `item_completed` 中的文件变更和命令失败；单次工具失败不当作整轮任务失败。开启「减少动态效果」后，3D 姿势稳定时停止连续绘制，状态或窗口尺寸变化时恢复绘制。

新请求尚未携带轮次编号时，不沿用上一轮已结束任务的编号。等待授权或回复期间以 Hook 为准；等待满 300 秒后，新的日志活动可恢复任务显示。3D 视图从贴边或隐藏状态恢复时立即绘制最新姿势；WebGL 上下文丢失时显示当前角色的静图，恢复后自动重绘。

「桌宠设置 → 声音通知」默认开启。macOS 和 Windows 均可在「音效与音量」选择轻柔钢琴（默认）、月光竖琴、木琴双音或花园合奏，时长为 1.26 至 1.60 秒。音量有 25%、50%（默认）、75%、100% 四档，不改变系统音量。调整设置时不会自动播放，点「试听」可预听。选择会自动保存。等待授权、等待回复、任务完成或以错误结束时提醒，4 秒内最多一次。启动前的旧事件、动作预览和普通工具步骤不响。[音效来源](Art/Sounds/README.md)

「Codex 本地日志兜底」和「Antigravity 本地日志兜底」默认开启，可独立停用。每 2 秒检查 `$CODEX_HOME/sessions`（默认 `~/.codex/sessions`）今天和昨天的 rollout，以及 `~/.gemini/{antigravity,antigravity-cli,antigravity-ide}/brain/<id>/.system_generated/logs/transcript.jsonl`。每个产品最多读取最近 5 分钟更新的 24 份日志，每份每次最多读取尾部 256 KiB，只在内存保留状态。Antigravity 不需要插件；日志缺失、延迟或超大行会影响识别，工具调用之外的完成状态由模型回复推断，授权等阶段可能缺失。

可选增强监听：在「桌宠设置」中安装或卸载 Antigravity 原生 Hook。安装时合并 `~/.gemini/config/hooks.json` 的 `slizmpet-native` 条目，不覆盖同名自定义配置。旧用户先将 `~/.gemini/config/plugins/santa-pet` 移出插件目录备份，操作后重启客户端。详见 [安装说明](INSTALL.md)。

`build/Fortune.html`（锦福）和 `build/SlizmPet.html`（绘本圣诞）是单文件离线动作预览，不监听真实事件。自动轮播；单击下一动作，左右拖动查看不同角度，双击恢复轮播。模型为桌面正面视角设计，采用有深度的曲面贴图和立体衣裙、手臂等，不适合 360 度近距离展示。

角色有锦福和绘本圣诞，首次使用或原角色不可用时默认选择锦福。两个 3D 角色支持 16 种阶段：待机、收到请求、思考、查阅文件、检索资料、编辑代码、绘制插画、执行命令、分派任务、整理结果、等待授权、等待回复、中断、出错、完成、休眠。右键「预览动作」可逐个查看。

实时模式按两边 Hook 已提供的事件和标签区分阶段。收到请求后 1.7 秒转入思考，工具正常返回后先核对清单，3 秒后转入思考，遇到新事件随时更新。只有整轮完成才会庆祝。绘制插画依赖 Antigravity 的对应标签。

交互参考了 Clawd on Desk。气泡中的待授权和待回复行会置顶并以琥珀色标出。两个 3D 角色空闲时会看向桌面上的鼠标指针，眼睛先动，头部随后轻微转动。开启「减少动态效果」可关闭跟随。空闲约 90 秒后会原地闭眼小憩，不会自动贴边。

「桌宠设置 → 拖到左右边缘收起」默认开启。实时模式下，手动将角色拖到屏幕左侧或右侧松手，才会缩成迷你全身像并暂停实时渲染。拖动经过边缘后移回、启动和结束任务均不会触发收起。工作期间手动贴边仍显示当前任务气泡。单击迷你角色或收到新任务时展开，右键可直接打开菜单。

`Sources/Resources/Edge` 中的全身像随应用打包。更换模型后，可先运行 `npm test`，再运行 `node Art/edge.mjs` 从透明截图和原有皮肤生成贴边素材，最后执行 `./build.sh`。

## 构建

在项目根目录执行 `./build.sh`，需要 Node.js、npm、Rust 稳定版和 Xcode 命令行工具。第一次会安装锁定的依赖。应用运行时不需要这些工具或 Blender。

构建不会自动改动任何客户端。更新已有 Codex Hook 时将 `build/santa-codex-hook` 安装到 `~/.codex/santa-pet/santa-codex-hook`，保留原配置与权限。两版桌宠均内置 `crates/pet-hooks` 的 `santa-hook`，通过设置菜单更新。

`Art/Story.blend` 是可编辑的带骨骼文件，`Art/Story.glb` 是场景使用的模型，`Art/Story.usdz` 用于交换；道具、表情和动作由 `Scene` 运行时驱动，不是烘焙到模型里的动画片段。用 `./build.sh --model` 重新生成时会覆盖这三份文件，手工编辑前请另存。生成器在 Blender 5.3.1 上测试。

锦福使用 `Art/Fortune.blend`（23 骨骼，持卷姿势）、`Art/Fortune.glb`（绑定姿势）和 `Art/Fortune.png`（纹理图集）。`--model` 同样会覆盖这两个模型文件。图集已包含在项目中，需要重新分离原始参考图时运行 `uv run --python 3.12 --with pillow --with numpy --with opencv-python-headless python Art/paint.py`。参考图仅用于本地制作，公开发布前请确认素材授权。

## Tauri 2 跨平台正式版

`SlizmPet`（`local.slizmpet`）与 Swift 版并存。两者都能读取四种客户端的任务，事件格式相同，已有 Swift Hook 无需替换。不要同时注册两套 Hook。详见 [双端安装、Hook 配置与回退](INSTALL.md)。

- `crates/pet-core`：事件协议、会话分组与优先级、过期、增量日志、旧事件来源纠正。`crates/pet-hooks`：两个独立命令，生产构建不接受测试输出路径。Windows 快照替换使用 `MoveFileExW`，共享冲突短暂重试；文件权限继承用户目录 ACL。
- `crates/pet-app`：Tauri 托盘、设置和三窗口编排，监听 Hook 目录并每约 3 秒补扫，Codex 日志在后台每约 2 秒扫描。通过 `SLIZMPET_SESSIONS` 指定自定义目录。只将状态、项目末级名称及标识传入本地 UI，不把命令或日志原文传入页面。
- `ui/`：角色、气泡和任务面板共用状态，气泡淡出及面板关闭后销毁。角色隐藏销毁 WebView；空闲 90 秒后 macOS 换用原生静图窗口，Windows 和贴边状态释放 WebGL 后保留静图页面。手动预览休眠仍保留动画。拖放使用所在显示器工作区，透明度命中通过 64×64 采样和光标轮询实现，快速点击可能有延迟。

需要 Rust 稳定版、Node.js 24、Chrome 和目标系统原生构建工具。macOS 使用 Xcode 命令行工具，Windows 使用 MSVC、Windows SDK 与 WebView2。macOS 如找不到 Cargo，先运行 `source "$HOME/.cargo/env"`。CI 在三平台运行前端和 Hook 测试，桌面应用仅构建 macOS 和 Windows。Linux 仅运行 `cargo test --locked -p pet-core -p pet-hooks --features pet-core/monitor`。

```sh
npm ci
npm run scene  # 生成离线 HTML、build/tauri/ 前端与 Windows 图标
npm test
npm run test:hooks  # 隔离目录，20 路并发、权限、轮转、客户端、Windows 路径
cargo test --workspace --locked
cargo test --release --locked -p pet-core --features monitor --test rotation -- --ignored --nocapture  # 101 次轮转，输出首轮轮询 p50/p95
cargo clippy --workspace --all-targets --locked --features probe -- -D warnings
cargo run --locked -p pet-app --features probe -- --probe-panels
swift Tests/SpikeMemory.swift  # macOS，单独运行，不要同时启动其他 WebKit 应用
npm run preview  # 正常启动，读取本机真实事件；托盘退出
npm run package  # 当前平台的安装包、Hook 和模板写入 build/SlizmPet/
```

`probe` 仅在启用功能且传入测试参数时隔离真实事件与设置。`--probe-panels` 用临时事件文件验证休眠唤醒、四端并发、CLI 点击、完成与窗口释放；`--probe` 检查运行、休眠、隐藏、恢复和切换角色，两者结束自动退出。`Tests/SpikeMemory.swift` 统计调试进程和测试期间新出现的 WebKit 子进程，其他 WebKit 活动会干扰结果。macOS ARM64 短测：修改前深睡 109 MiB，原生静图两次约 47、52 MiB；最后一轮运行 / 深睡 / 隐藏 / 恢复 / 切换绘本圣诞分别为 185 / 52 / 47 / 181 / 191 MiB。不是 20 分钟常驻结果。

发布说明：切换正式版时建议完成 Windows 原生 CI、安装器与 Defender 扫描实测、双端冷启动与 20 分钟常驻、混合 DPI 跨屏拖拽、透明边缘快速点击穿透、焦点和全屏空间验收。Codex CLI 使用模拟数据测试，不能据此推断本机使用过该 CLI。

## 测试（zsh）

```zsh
./build.sh
npm test  # 动作曲线、颈部逐帧透明度和场景测试；Playwright 使用本机 Chrome
node Tests/draws.mjs  # 单独复测两款角色待机时的绘制调用和三角形数量，需先运行 npm run scene
swiftc -parse-as-library Sources/{Santa*,Studio*}.swift Tests/BubbleGallery.swift -o build/gallery
build/gallery  # 使用 npm test 生成的角色截图渲染四档气泡对照图
swiftc -parse-as-library Sources/{Santa*,Studio*}.swift Tests/Smoke.swift -o build/smoke
build/smoke
swiftc -parse-as-library Sources/{Santa*,Studio*}.swift Tests/BubbleTest.swift -o build/bubble-test
build/bubble-test
swiftc -parse-as-library Sources/{Santa*,Studio*}.swift Tests/Memory.swift -o build/memory
build/memory  # 单独运行，期间不要启动其他 WebKit 应用；对比三轮动作、隐藏、恢复与深度休眠
swiftc -parse-as-library Sources/{Santa*,Studio*}.swift Tests/Sessions.swift -o build/sessions
build/sessions
swiftc -D HOOK_TEST Sources/SantaEvent.swift HookWriter.swift CodexHook/main.swift -o build/test-codex
swiftc -D HOOK_TEST Sources/SantaEvent.swift HookWriter.swift SantaHook/main.swift -o build/test-ag
node Tests/hooks.mjs
```

集成测试使用临时事件和独立的 AppKit 测试窗口，需要已登录的图形桌面。Three.js 的 MIT 许可证嵌入离线 HTML。
