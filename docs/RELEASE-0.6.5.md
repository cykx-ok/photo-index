# 0.6.5

图中文字搜索这一版修的是「搜得到，但候选只剩几条」，同时把三端的调试代码全部收进 Debug 开关。

## 修了什么

找到的是三个叠在一起的根因，只修其中一个都还会复现：

1. **识别结果只存在内存里** —— 移动端重开就要重跑 OCR，跑到一半时能被搜的只有已认完的那几张。现在结果落盘（kv 键 `ocr.index.v1`，每 8 张落一次、结束再落一次），启动时读回，识别改成「只补没认的」，按钮文案改成「识别剩余」，副标题显示 `已认 x / y 张`。
2. **Mac 冷启动落在文字页时不触发识别** —— 恢复分区走的是直接赋值，绕过了 `goTo`，`ensureOcr()` 从来没被调用。恢复分区后补一次 `ensureOcr()`。
3. **Mac 文字页渲染用错了列表** —— 页面用未过滤的 `state.files`、顶栏计数用 `visible`，文字匹配还挂在一个默认关闭的开关上。现在统一用 `visible`，文字分区恒搜 OCR 文本；有搜索词时网格换成「缩略图 + 命中片段」列表，片段裁到命中词前后 ±16 字并高亮。

顺带：搜索支持空格分词 AND。

## 顺手清掉的调试痕迹

- iOS 18 处 `NSLog` 收敛到 `piLog()`，只在 `#if DEBUG` 输出。
- Android 打开 `buildConfig = true`，`MainActivity`、`FaceEngine` 的日志用 `BuildConfig.DEBUG` 门禁。
- macOS 窗口尺寸调试块包进 `#if DEBUG`。
- `PHOTO_HOME`、`START_TAB`、`AUTORUN`、`AUTO_OPEN`、`START_QUERY` 在 release 包里全部失效。
- 清掉 Gradle 脚本里的两处模板 TODO。

## 实测

| 端 | 结果 |
|---|---|
| Android（AVD px34 / API 34） | 38 张认完 37 张；搜 `2026` → 找到 2 张，片段 `…预计2026年8月完工` 高亮；`am force-stop` 重开仍 37 张；正式包覆盖安装后仍 37 张，`AUTORUN` 无效 |
| iOS（iPhone 16 Pro 模拟器 / iOS 27.2） | 35 张 → `已认 28 / 35`；重开立刻 28 张，后台补 7 张（进度 6/7） |
| macOS | 冷启动直接进文字页显示 13,182 张（修复前 0 张） |

## 安装

- `photo-index-android-arm64-v0.6.5.apk` —— arm64-v8a，覆盖旧版用 `adb install -r -d`（版本号 2011）
- `photo-index-ios-v0.6.5-unsigned.ipa` —— 未签名，需自签或 Xcode 侧载
- `photo-index-macos-v0.6.5.dmg` —— 打开后拖进「应用程序」，首次启动右键 → 打开（推荐）
- `photo-index-macos-v0.6.5.zip` —— 解压后拖进「应用程序」，同上（备用）
- `photo-index-demo-macos-v0.6.5.mp4` —— 19 秒演示（照片时间轴 → 人物聚类 → 文字搜索 → 导出压缩）

> 2026-12-10 追加：macOS 的 dmg / zip 已重新打包（216 MB / 211 MB）。这一版修掉桌面端人脸聚类阈值写错（0.83 → 0.45）导致「所有人在人物页被并成一个人」的问题，并把 512 维的 ArcFace R50 一并打进包里。版本号保持不变，细节见 [FIX-cluster-cut.md](FIX-cluster-cut.md)。

## 已知问题

- macOS 包只支持 Apple Silicon；`.app` 内的 `core/` 是手工补进去的引擎与模型。
- 移动端 OCR 与安装包体积主要来自 166 MB 的 ArcFace 模型；不想用可删掉回退到 128 维 SFace。
- 人脸聚类要求同一人出现 ≥3 次，照片少时人物页为空属正常。

完整源码与编译说明见本仓库 README / BUILD.md。
