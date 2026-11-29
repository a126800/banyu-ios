# Empty Box：空盒子 · 肥鱼伴侣集成版

版本：0.12.0（28）。在用户给定的 FeiYuCompanion 原项目内增量实现，Bundle ID 继续使用 com.pocketcompanion.app。

## 使用入口

主房间顶部新增盒子按钮，进入 Empty Box 三角色聊天。三个选项是 L（Load）、左见、林创；L 与 Load 的内部 ID 均为 load。原肥鱼房间、设置、模型 API 与钥匙串账户保留。

角色立绘左上角进入角色卡；右上角“设置”管理闯入频率、请勿打扰、场景、跨会话记忆和专名表。角色卡的人设方案可以新增、保存并启用、切换或恢复原设；不会清空聊天。

## 配音配置

1. 默认所有角色配音关闭，声线状态“原声未配置”。未找到可合成任意新台词的游戏原声资源。
2. 每位角色分别进入角色卡，主动选择“我提供的授权原声”或“非游戏原声 · 日语音色”，填写独立 voiceID，并确认接口支持新日语台词合成。
3. 可选择沿用原有火山/Breeze 的服务密钥，或配置独立 HTTPS 合成接口。三个角色的自定义密钥分别保存在原项目 Secrets 封装管理的 iOS Keychain，不进入源码、消息存档和日志。
4. 自定义接口接收 POST JSON：`input` 为日语、`voice` 为该角色 voiceID、`model` 为填写值、`language` 为 `ja`、`response_format` 为 `wav`；Bearer 验证。完整地址由用户填写，不自动猜接口路由。
5. 返回原始 WAV/MP3 音频，或 JSON：`audio_base64`（音频 Base64）、可选 `mouth` 数组，每项为 `time`（秒）与 `opening`（0–1）。
6. 生成与翻译继续调用原项目 Services，沿用当前文字 API、模型 ID、地址兼容机制与对应 Keychain 密钥。关闭某角色配音会跳过翻译和 TTS。失败后点击该条消息的“重试配音”，不重复生成中文。

字幕和消息始终读取该消息的中文原文。日语翻译只交给语音服务，不回译成中文字幕。专名表默认汉字写法可编辑，不声称已核验官方日语读音。

## 立绘与口型

游戏是 RenPy 资源格式。对 RPA 索引使用限制全局对象的静态解析，对 RPYC 使用 pickletools 遍历字符串，不执行游戏脚本。检查了 291 个脚本资源、805 个图片资源和 85 个音频条目。

本功能提取三位角色的默认、开心、生气、难过/担忧、害羞 PNG 各开/闭口差分，共 30 张；统一裁切坐标并缩小到高 1450 像素。每位角色的 provenance.json 记录具体 archivePath、尺寸和 SHA256。未提取成人 CG、整段游戏剧情或全量音频进入 App。

开口仅由实际播放器状态驱动。有时间轴优先用时间轴，默认按原项目 Voice 的实际音量读取切换开/闭口差分。暂停、停止、结束、切会话、后台会闭嘴。没有 Live2D 模型，不宣称真实音素级动画；这是开闭口差分口型。

可从系统文件选择器导入立绘文件夹。默认文件 `normal-closed.png` 必需，`normal-open.png` 可选；可带 `portrait.json` 指定 `closed` 与 `open` 文件名。支持 PNG/JPEG/WebP 图片，文件名也可在角色卡修改。只有闭口图时保持静态并提示缺少开口素材。

## 隐私与闯入

独立类型保存消息 ID、会话 ID、speakerID、中文、日语、voiceStatus、voiceBinding 快照、音频缓存、情绪、时间轴以及 audience。每个角色私聊与摘要分开保存。跨会话记忆默认关闭。Load 入场生成看不到入场前私聊，仅得知用户正在和原角色交谈。已在场时才接收后续可听见消息。

轮数与亲近词累积倾向，每至少三轮且达到阈值才做概率判断；全局冷却分别为偶尔 15 分钟、适中 8 分钟、较频繁 3 分钟。Load 私聊、已在场、冷却、关闭开关、当前请勿打扰时不重复触发。

触发不切换会话：等当前短句音频队列结束，再生成入场台词和侧边进入的立绘。原角色仍在场。可以“回应 Load”“继续和原角色聊”“请 Load 先离开”。输入草稿、消息、会话 ID 与滚动位置保留。异步回复和语音各自携带取消代次，跨会话过期回调被忽略。

调试构建有强制触发入口，仍遵守关闭、在场和冷却限制；Release IPA 无该按钮。UI 验收可用调试参数触发带明确测试音的固定数据，测试音不是游戏原声，正式版不启用。

## 改动文件

- 新增 Sources/EmptyBoxModels.swift：角色、方案、消息、会话、摘要、可见范围与闯入倾向。
- 新增 Sources/EmptyBoxServices.swift：文字/翻译接口、现有 TTS 适配、独立合成接口与播放器桥接。
- 新增 Sources/EmptyBoxStore.swift：持久化、隔离上下文、串行播放队列、取消、重试、入退场。
- 新增 Sources/EmptyBoxScreen.swift、EmptyBoxEditors.swift：原 App 内聊天、立绘、人设、音色、导入、互动设置。
- 新增 Sources/EmptyBoxDebugFixture.swift：仅 DEBUG 编译的自动验收固定模型与测试音。
- 修改 Sources/PocketCompanionApp.swift：仅增加调试验收入口。
- 修改 Sources/RoomScreen.swift：新增功能入口；新界面展示时暂停原房间自动发言。
- 修改 Sources/Services.swift：增加转调原 chat 的内部接口，不改原有配置或密钥。
- 修改 Sources/Voice.swift：暴露文件播放时钟，增加暂停/恢复并保留原有音频计量。
- 新增 Resources/EmptyBox/{load,zuojian,linchuang}：差分图及出处记录。
- 新增 Tests/EmptyBox/EmptyBoxTests.swift、Tests/UI/EmptyBoxSmokeTests.swift。
- 修改 project.yml 与 .github/workflows/build-ipa.yml：资源、测试目标、版本号与原私有 CI 的测试/打包步骤。

## 存储与回滚

新模块存于 Application Support/EmptyBox/sessions-v1.json，并在每次成功保存前保留可解码的 .backup；音频缓存和导入立绘也在该模块目录下。原 ChatStore 的 UserDefaults 存档与 Keychain 不迁移、不覆写。

原项目被编辑前，Sources、Tests、project.yml、.github 已在当前工作目录 work/baseline 保存。源代码交付包含已编辑原工程；如需回滚，只恢复变更清单对应原文件并删除新增 EmptyBox 文件/资源即可。

## 尚需用户资源及真机确认

需分别提供支持合成日语新台词的三套独立 voiceID/接口，并由用户填写。现有游戏 audio.rpa 只发现 BGM 和音效，未发现角色语音数据或 TTS 模型。

素材来源为用户指定本地游戏；未在工具中核实额外分发许可。自用安装使用本次提取素材，对外分发前需准备相应立绘许可。

自动测试通过不等同于真实账号 API 成功或原声音色一致。真实模型翻译质量、用户语音接口、设备实际声音、TrollStore 安装与真机手势需要使用已配置账户和手机最终确认。
