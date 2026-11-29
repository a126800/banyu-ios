# 肥鱼伴侣 0.10.2（build 22）

## 修复：添加克隆音色要选两遍
- 原因：文件选择器包在 SwiftUI 弹窗里，选完文件时选择器自己关闭、弹窗也在关闭，两者冲突导致第一次选择丢失。
- 现在由 `FilePicker` 直接从当前页面弹出系统「文件」，选一次就生效。MiMo 克隆、火山 / Breeze 克隆页、人格卡导入都改用它。

## 修复：命名音色输入框是空白，保存后却有名字
- 原因：系统提示框里的输入框在 iOS 15 上根本不显示、iOS 16 上常把预填的文件名显示成空白，但名字其实已经填好了。
- 现在换成独立的命名页面（`NameEntrySheet`）：预填文件名、自动弹出键盘、可清空、显示字数，取消则不保存。
- 同样修复了：MiMo 音色「重命名」、火山 / Breeze 音色「重命名」、火山「填入已有 ID」。

## 文件
- 新增 `Sources/Pickers.swift`；修改 `SettingsScreen.swift`、`CloudVoiceSettings.swift`、`PersonaPresets.swift`。
