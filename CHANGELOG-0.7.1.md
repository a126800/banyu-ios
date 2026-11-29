# 肥鱼伴侣 0.7.1 (build 16)

## 修复：切屏（多任务）界面应用图标显示空白
- 原因：图标只提供了一张 1024 的单尺寸大图，切屏、设置、搜索用到的 20/29/40/60pt 小图标依赖编译时自动生成，在 iOS 15/16 和 TrollStore 安装时可能读不到。
- 现在 AppIcon 提供完整的 iPhone / iPad 全部尺寸（20～180px 共 12 张，外加 1024 商店图），并开启 `ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS`。
- 构建流程新增检查：IPA 里必须带 AppIcon60x60@2x/@3x，并写进 Info.plist，否则构建直接失败。
- 版本号升到 0.7.1 / 16，系统会重新登记图标。
