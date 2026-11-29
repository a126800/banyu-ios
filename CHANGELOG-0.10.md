# 肥鱼伴侣 0.10.0（build 20）

## 新增：三家语音服务可选
设置 → 语音回复 → 顶部「语音服务」切换：**小米 MiMo / 火山引擎 / Breeze Blue**，各自填 API Key 即可，密钥分别存在钥匙串里，互不覆盖。

### 火山引擎（豆包语音）
- 只需要一个 API Key（控制台「API Key 管理」创建）。旧版控制台也可以填 `APP ID:Access Token`。
- 需要开通「豆包语音合成 2.0」；用克隆音色还要开通「声音复刻 2.0」。
- 内置 20 个 2.0 官方音色（Vivi、撒娇学妹、萌丫头、俏皮女声……），每个都能点 ▶ 试听；也能手动填任意音色 ID。
- 流式合成（HTTP Chunked，PCM 24k），边生成边播放；官方音色会按情绪加语气提示。
- 克隆：上传录音（或直接用 MiMo 里已存的样本）→ 自动训练、自动轮询状态 → 完成后试听并选中。
  - 填 `S_` 开头的音色 ID = 用控制台买好的音色槽位；
  - 留空 = 后付费自定义音色（训练和官方试听不收费，第一次正式说话时火山收音色费）。
- 「填入已有 ID」：控制台里已经复刻好的音色可以直接加进来。
- 试听克隆音色时优先用火山返回的官方 demo（免费），不会误触发后付费计费。

### Breeze Blue
- 填 Breeze 开发者 API Key（`brz_…`）。
- 「加载 Breeze 中文音色」列出热门中文公开音色，可试听、点选；不选则自动用最热门的中文音色。
- 流式合成（PCM 24k），官方音色会按情绪写入语气指令；克隆音色开启 speaker boost 保持相似度。
- 克隆三步：上传样本 → 先生成试听 → 满意再「保存并使用」（不满意可换样本重来）。
- 「同步账号音色」：把在 Breeze 网站上做好的音色同步进来。删除会同时从账号删除。

### 通用
- 克隆音色可以保存多个，点选即用；每个都能试听、重命名、删除。每个角色各记各的选择。
- 主界面、通话、房间语音模式都会按当前语音服务判断「是否已配置」，提示也会写对应服务名。
- MiMo 原有的克隆样本库、试听、分段补念逻辑全部保留不变。

## 文件
- 新增 `Sources/CloudVoices.swift`：服务枚举、本机克隆列表、火山引擎/Breeze 的合成、克隆、查询接口。
- 新增 `Sources/CloudVoiceSettings.swift`：音色列表面板、添加克隆音色页面。
- 修改：`Services.swift`（设置字段、预连接）、`SpeechPipeline.swift`（云端音色分支）、`PocketCompanionApp.swift`（统一 `makeSpeech` / `voiceReady`）、`SettingsScreen.swift`、`RoomScreen.swift`、`ChatScreen.swift`。

## 注意
- 本版没有在真机上跑过火山 / Breeze 的接口，如遇错误，设置页会直接显示服务返回的错误码和原因，截图给我即可。

## 构建修复
- `build-ipa.yml` 里三条独立 `swiftc` 烟测命令补上 `Sources/CloudVoices.swift`（及其依赖 `Sources/Samples.swift`），修复 `cannot find type 'VoiceProvider'`。App 源码未改动。
- 打包校验不再写死 `AppIcon60x60@3x.png`（Xcode 只把 @2x 作为散文件拷进 .app，@3x 在 Assets.car 里）；改为检查实际存在的 `AppIcon60x60*.png` 和 `Assets.car`。
