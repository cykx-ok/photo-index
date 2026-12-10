# 变更记录

版本号与 `pubspec.yaml` 一致；`+N` 为构建号。

## 0.6.5 — 图中文字搜索修复

三个根因，缺一个都还是「搜得出但只剩几条」：

1. **识别结果只在内存里**：移动端 OCR 结果原先只存在状态里，重开就要重跑一遍，跑一半时能被搜的只有跑完的那几张。改为落盘到 kv 键 `ocr.index.v1`（每 8 张落一次、结束再落一次），启动时 `_restore()` 读回，识别改成「只补没认的」，按钮文案改为「识别剩余」，副标题显示 `已认 x / y 张`。搜索支持空格分词 AND；结果卡片把片段裁到命中词前后 ±16 字并高亮。
2. **Mac 冷启动落在文字页时不触发识别**：恢复分区时直接赋值 `section = v`，绕过了 `goTo`，`ensureOcr()` 从未被调用。恢复分区后补一次 `unawaited(ensureOcr())`。
3. **Mac 文字页渲染用了未过滤的列表**：`TextView` 用 `state.files` 而顶栏计数用 `visible`，且文字匹配挂在默认关闭的 `Tx` 开关上。改用 `state.visible`，文字分区恒搜 OCR 文本，有搜索词时网格换成「缩略图 + 命中片段」列表（新组件 `OcrSnippet`）。

同版本做的调试代码清理：

- iOS 18 处 `NSLog` 收敛到 `piLog()`，且只在 `#if DEBUG` 输出。
- Android 打开 `buildConfig = true`，`MainActivity.kt` / `FaceEngine.kt` 的日志用 `BuildConfig.DEBUG` 门禁。
- macOS `MainFlutterWindow.swift` 的窗口尺寸调试块包进 `#if DEBUG`。
- `PHOTO_HOME`、`START_TAB`、`AUTORUN`、`AUTO_OPEN`、`START_QUERY` 在 `kReleaseMode` 下全部失效；`EnginePaths._devCore` 只在 `kDebugMode` 生效。
- 清掉 `android/app/build.gradle.kts` 里两处 Flutter 模板 TODO。

实测：

| 端 | 结果 |
|---|---|
| Android（AVD px34 / API 34） | OCR 38 张 → `已认 37 / 38`；搜 `2026` → 找到 2 张并高亮 `…预计2026年8月完工`；`am force-stop` 重开仍是 37 张；正式包覆盖安装后仍 37 张且 `AUTORUN` 无效 |
| iOS（iPhone 16 Pro 模拟器 / iOS 27.2） | 35 张 → `已认 28 / 35`；重开立刻 28 张，后台补 7 张 |
| macOS | 冷启动直接进文字页显示 13,182 张（修复前 0 张） |

细节见 [FIX-0.6.5-ocr-search.md](FIX-0.6.5-ocr-search.md)。

## 0.6.4 — 后台任务与通知

安卓前台服务双通道、iOS 借时 + 分级通知 + 临时授权；三端装机验证与截图归档。

## 0.6.3 — iOS 真正跑起来

修掉三层通道坑，补模拟器回退路径，按数字级别验收（人脸、OCR 数量与桌面一致）。

## 0.6.2 — 实况与通道补齐

实况照片识别 / 拆分 / 合成 / 播放打通；iOS 通道补齐；顶栏收口。

## 0.6.1 — 详情与治理

人物详情时间轴、导出范围与预估、相似分组、主题三档、占用分析、EXIF 面板。

## 0.6.0 — 安卓五标签

照片 / 人物 / 相似 / 文字 / 实况五标签建成；实况实验室；任务页与暂停 / 继续。

## 0.5.0 — 人脸并发

人脸推理并发化（35 张 / 22 张脸：3.3 s → 2.3 s）；人物命名持久化；隐藏截图人物。

## 0.4.0 — 人脸上线

人脸引擎同源校验、特征缓存、模型缺失引导。

## 0.3.0 — 桌面六标签

六标签骨架、年份滑轨、导出、备份 zip。

## 0.2.0 — 第一个能用的桌面版

时间轴 / 相似 / 文字 / 设置可用；打包安装到 `/Applications`。

## 0.1.x — 骨架

Flutter 工程、扫描与缩略图缓存。
