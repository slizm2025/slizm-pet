# slizm-pet 4.7.1 · 锦福与绘本圣诞

锦福的颈部连续绑定头部和上身，抬头时绕衣领上方转动。两个 3D 角色共用 `Scene/motion.js`，切换动作时保留原动作的速度和节奏。跑步时双脚交替支撑，打字时会停下来看屏幕，核对时逐行落笔，完成后只起跳一次。

锦福的双髻、垂珠、毛领、披肩、袖口和卷轴由 Blender 生成，花钿和梅花刺绣绘制在 `Art/Fortune.png` 上。漆木小桌、青玉色电脑和梅花底座由 `Scene/props.js` 在运行时创建，不在 GLB 中。仅更新锦福时可运行 `blender -b --factory-startup --python-exit-code 1 -P Art/fortune.py`，再按下文构建并刷新贴边素材。

打开 `slizm-pet.app`。本机 ad hoc 签名，独立应用 ID 与位置设置。单击挥手，拖动移动。右键桌宠、贴边小人或点击菜单栏头像，可打开任务面板、切换角色、预览动作和调整大小。「桌宠设置」集中管理贴边、花瓣或飘雪、减少动态效果、气泡和日志兜底。隐藏后从菜单栏选择「显示」即可恢复。

主菜单只列出有活动的 Agent，等待授权和回复优先。单击一项可跳转到对应应用；多会话或应用已退出时打开任务面板。角色列表提供全身缩略图；动作按日常、工作、等待与结果分组，预览期间可在主菜单选择「结束预览，恢复实时」。收到新的任务事件也会自动退出预览。

AppKit 负责窗口和气泡，透明 WebKit 中的 Three.js 渲染本地 GLB。状态和指针通过原生桥传入，不发送提示词或命令。窗口隐藏时停止绘制。若模型、贴图或 WebGL 无法加载，回退经典画面。

## 多会话与任务面板

「任务期间显示气泡」默认开启，替代旧的「常显状态气泡」。空闲和悬停都不会列出待机 Agent。活动期间只显示有任务的 Agent，包括等待授权或回复的会话；有其他任务时，完成的行直接收起。最后一项完成或中断会提示约 2.5 秒，随后淡出，不打断角色动画。手动预览不会覆盖活动提示。气泡、任务面板和菜单从已安装的应用读取图标，缺失时使用系统符号。

右键桌宠或点击菜单栏头像，选择「任务面板」。会话按授权、回复、错误、工作、完成、待机和更新时间排序。气泡每个 Agent 最多一行；多会话显示数量，点击进入列表。面板显示项目目录名、会话尾号、状态、从本轮开始或首次观测起的时长和来源。点击有效 UUID 的 Codex 会话会尝试用 `codex://threads/<id>` 打开；Antigravity 或缺少可用 ID 时只激活对应应用。客户端须已运行。授权、回复仍在原应用操作。

两个独立的 Hook 桥接器在 `~/.gemini/santa-pet/` 原子更新 `state.json` 和 `codex.json`，分别追加 `.events` 文件，每份约 256 KiB 后轮转，仅保留当前与上一份。文件仅本人可读写，包含会话和轮次标识、项目末级目录名、时间与预设事件状态，不记录提示、工具参数、命令或输出。桌宠监听目录变更，约 3 秒补扫一次，兼容旧快照。短步骤可能合并为最后一个动作。未提供会话标识的事件按 Agent 合并。无后续事件时思考 120 秒、工作与待处理 300 秒后过期，完成保留 8 秒。

「Codex 本地日志兜底」默认开启，在「桌宠设置」中可停用。后台每 2 秒扫描 `$CODEX_HOME/sessions`（默认 `~/.codex/sessions`）今天和昨天目录下最近 5 分钟更新的最多 24 个 rollout 日志，每个文件每次最多读取尾部 256 KiB，识别生命周期和工具类别，仅在内存保留状态。日志并非完整 Hook 替代品，旧日期会话、超大行或遗漏的阶段可能无法恢复。Antigravity 只使用插件 Hook。

`build/Fortune.html`（锦福）和 `build/SantaPet.html`（绘本圣诞）是单文件离线动作预览，不监听真实事件。自动轮播；单击下一动作，左右拖动查看不同角度，双击恢复轮播。模型为桌面正面视角设计，采用有深度的曲面贴图和立体衣裙、手臂等，不适合 360 度近距离展示。

角色有锦福、绘本圣诞和经典圣诞。首次使用或原角色不可用时默认选择锦福。两个 3D 角色支持 16 种阶段：待机、收到请求、思考、查阅文件、检索资料、编辑代码、绘制插画、执行命令、分派任务、整理结果、等待授权、等待回复、中断、出错、完成、休眠。右键「预览动作」可逐个查看。经典圣诞为 2.5D，沿用原有 8 种状态。

实时模式按两边 Hook 已提供的事件和标签区分阶段。收到请求后 1.7 秒转入思考，工具正常返回后先核对清单，3 秒后转入思考，遇到新事件随时更新。只有整轮完成才会庆祝。绘制插画依赖 Antigravity 的对应标签。

交互参考了 Clawd on Desk。气泡中的待授权和待回复行会置顶并以琥珀色标出。3D 角色对附近指针轻微转头，开启「减少动态效果」可关闭。两个 3D 角色空闲约 90 秒后会原地闭眼小憩，不会自动贴边。

「桌宠设置 → 拖到左右边缘收起」默认开启。实时模式下，手动将角色拖到屏幕左侧或右侧松手，才会缩成迷你全身像并暂停实时渲染。拖动经过边缘后移回、启动和结束任务均不会触发收起。工作期间手动贴边仍显示当前任务气泡。单击迷你角色或收到新任务时展开，右键可直接打开菜单。

`Sources/Resources/Edge` 中的全身像随应用打包。更换模型后，可先运行 `npm test`，再运行 `node Art/edge.mjs` 从透明截图和原有皮肤生成贴边素材，最后执行 `./build.sh`。

## 构建

在项目根目录执行 `./build.sh`，需要 Node.js、npm 和 Xcode 命令行工具。第一次会安装锁定的 npm 依赖。应用运行时不需要这些工具或 Blender。

构建不会自动改动任何客户端。已有本机 Hook 配置的环境中，更新时将 `build/santa-codex-hook` 和 `build/santa-hook` 分别安装到 `~/.codex/santa-pet/santa-codex-hook` 和 `~/.gemini/config/plugins/santa-pet/bin/santa-hook`，保留原配置与权限。旧版桥接器不支持按会话聚合。新版源码为 `CodexHook/`、`SantaHook/`、`HookWriter.swift` 和 `Sources/SantaEvent.swift`。

`Art/Story.blend` 是可编辑的带骨骼文件，`Art/Story.glb` 是场景使用的模型，`Art/Story.usdz` 用于交换；道具、表情和动作由 `Scene` 运行时驱动，不是烘焙到模型里的动画片段。用 `./build.sh --model` 重新生成时会覆盖这三份文件，手工编辑前请另存。生成器在 Blender 5.3.1 上测试。

锦福使用 `Art/Fortune.blend`（23 骨骼，持卷姿势）、`Art/Fortune.glb`（绑定姿势）和 `Art/Fortune.png`（纹理图集）。`--model` 同样会覆盖这两个模型文件。图集已包含在项目中，需要重新分离原始参考图时运行 `uv run --python 3.12 --with pillow --with numpy --with opencv-python-headless python Art/paint.py`。参考图仅用于本地制作，公开发布前请确认素材授权。

## 测试（zsh）

```zsh
./build.sh
npm test  # 动作曲线、颈部逐帧透明度和场景测试；Playwright 使用本机 Chrome
swiftc -parse-as-library Sources/{Santa*,Studio*}.swift Tests/BubbleGallery.swift -o build/gallery
build/gallery  # 使用 npm test 生成的角色截图渲染四档气泡对照图
swiftc -parse-as-library Sources/{Santa*,Studio*}.swift Tests/Smoke.swift -o build/smoke
build/smoke
swiftc -parse-as-library Sources/{Santa*,Studio*}.swift Tests/BubbleTest.swift -o build/bubble-test
build/bubble-test
swiftc -parse-as-library Sources/{Santa*,Studio*}.swift Tests/Sessions.swift -o build/sessions
build/sessions
swiftc -D HOOK_TEST Sources/SantaEvent.swift HookWriter.swift CodexHook/main.swift -o build/test-codex
swiftc -D HOOK_TEST Sources/SantaEvent.swift HookWriter.swift SantaHook/main.swift -o build/test-ag
node Tests/hooks.mjs
```

集成测试使用临时事件和独立的 AppKit 测试窗口，需要已登录的图形桌面。Three.js 的 MIT 许可证嵌入离线 HTML。
