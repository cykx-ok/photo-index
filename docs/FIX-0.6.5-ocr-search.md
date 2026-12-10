# v0.6.5：图中文字搜索修复

> 2026-12-09　影响范围：macOS / iOS / 安卓全平台　版本：`0.6.5+11`

## 一、你反馈的现象

「查找图片中的文字很不顺畅，查找了但是候选集只剩那几个。」

不是搜索框坏了，是**三个独立的 bug 叠在一起**，每个都会让候选集变小，而且在三个平台上表现不一样。

## 二、三个根因

### 根因 1：移动端识别结果只在内存里（iOS + 安卓）

`_OcrTabState` 里 `_results` 是个纯内存 Map。后果：

- 每次打开 App，文字页都是空的，必须先点「开始识别」把 35～38 张重新认一遍（40 秒以上）。
- 认到一半切走/退出，**只有那几张能搜到**，剩下的虽然相册里有、文字也认得出，但不在 `_results` 里 → 搜出来的候选自然只剩几个。
- 手机越用越多照片，这个问题越明显。

### 根因 2：Mac 冷启动落在文字页时，结果表根本没用上

`ensureOcr()`（把 `ocr.json` 读进内存）只在 `goTo(Section.text)` 里调用。而 App 启动时恢复「上次停留页面」是直接赋值：

```dart
for (final v in Section.values) {
  if (v.name == savedSection) section = v;   // 绕过了 goTo，ensureOcr 没跑
}
```

所以上次停在「图中文字」的人，重启后看到的是 **0 张 / 还在识别…**，一直等着；必须点别的分区再点回来才有数据。这就是"搜不出来"的第一层。

### 根因 3：Mac 文字页的搜索既没生效、又默认关着

- 页面渲染用的是 `state.files`（**没经过搜索过滤**），而顶栏计数用的是 `state.visible`（过滤后）。搜「百度」时顶栏显示命中 629 张，下面照样把 13,182 张全列出来，看着就是"搜了没用"。
- 就算过滤生效，文字匹配还挂在顶部那个 `Tx` 小开关上，默认是关的 → 默认只按文件名匹配，中文基本搜不到。

## 三、改法

**移动端（一份 Dart，iOS/安卓同时生效）**

| 改动 | 说明 |
|---|---|
| 结果落盘 | OCR 结果写进 kv 键 `ocr.index.v1`，每 8 张落一次、跑完再落一次；启动时读回，只认还在相册里的项 |
| 断点续跑 | 识别只补「没认过的」，按钮文案随状态变成「识别剩余」，副标题显示 `已认 x / y 张` |
| 搜索覆盖 | 搜索范围 = 历史全部识别结果，不再等于本次会话 |
| 多关键词 | 空格/逗号/顿号分隔，多个词同时命中（AND） |
| 命中定位 | 卡片文字自动裁到命中词前后各 16 字，命中词用主题色加粗；卡片上不再只显示开头两行 |
| 覆盖率提示 | 「找到 N 张 · 另有 M 张还没识别」+「补识别」，没有识别完的会明说 |

**Mac**

| 改动 | 说明 |
|---|---|
| 冷启动补加载 | 恢复分区后，若落在 `Section.text` 就补一次 `ensureOcr()` |
| 列表用过滤结果 | 文字页改用 `state.visible`，页面计数与列表一致 |
| 搜索强制含图中文字 | 文字分区不再看 `Tx` 开关，永远搜 OCR 文本 |
| 结果列表 | 有搜索词时网格换成「缩略图 + 命中片段」列表，命中词高亮，标题变「搜「xxx」」 |

**顺带做的调试清理（同一版）**

- iOS 18 处 `NSLog` 收进 `piLog()`，`#if DEBUG` 才输出；
- 安卓 `BuildConfig.DEBUG` 门禁日志（`buildConfig = true`）；macOS 窗口尺寸环境变量只在 Debug 生效；
- `PHOTO_HOME`、`START_TAB`、`AUTORUN`、`AUTO_OPEN`、`START_QUERY` 全部在 `kReleaseMode` 下失效；
- Mac 的 `~/Projects/PhotoCore/build/photocore` 开发机兜底路径只在 Debug 生效。

## 四、验证（装机实测，不是"代码写了就算"）

| 平台 / 环境 | 场景 | 结果 |
|---|---|---|
| 安卓 AVD px34（1080×2400 / API 34） | OCR 全量，38 张 | 头部显示 `已认 37 / 38 张`，列表出 37 条 |
| 安卓 | 搜索框输入 `2026` | 「找到 2 张」；片段裁到 `预计2026年8月完工` 附近，`2026` 高亮 |
| 安卓 | `am force-stop` 后重开 | 一进文字页就是 37 张，不需要重跑 |
| 安卓 正式包 0.6.5 | 覆盖安装后启动 | 仍是 37 张（kv 保留）；`AUTORUN` 在正式包无效果，仍在照片页 |
| iOS 模拟器（iPhone 16 Pro / iOS 27.2） | OCR 全量，35 张 | `已认 28 / 35 张`，列表 28 条 |
| iOS | 杀进程重开 | 立刻 28 张，同时后台补齐剩余 7 张（进度 6/7） |
| macOS 0.6.5 | **冷启动直接进文字页** | 13,182 张（修复前：0 张 / 还在识别…） |

对应截图在 `03-截图/0.6.5/`：`安卓-00~03`、`iOS-01/02`、`macOS-01`。

**一处没复测**：Mac 的「搜索词 → 命中片段列表」改动已编进 0.6.5 并通过编译，但复测时你正在视频通话，我没有再去抢窗口。等你方便时在 Mac 版搜索框敲任意词就能看到新的列表样式。

## 五、这一版的文件

| 文件 | 大小 | SHA-256 前 12 位 |
|---|---|---|
| `01-安装包/相册小帮手-android-v0.6.5-arm64.apk` | 215 MB | `1663cb9f7949` |
| `01-安装包/相册小帮手-ios-0.6.5-unsigned.ipa` | 7.2 MB | `7249ece246ae` |
| `01-安装包/相册小帮手-macOS-0.6.5.zip` | 177 MB | `a00e7ced3b85` |

Mac 包来源 `~/Projects/photo_index_app/build/macos/Build/Products/Release/photo_index_app.app`，已把 `core/`（photocore、libphotocore、onnxruntime、models）一并打进包里，解压后可直接运行；想替换桌面旧版就把 app 拖进「应用程序」覆盖。

## 六、改动代码位置

- `lib/mobile/shell.dart` — `_OcrTabState` 整体重写（落盘、续跑、多词搜索、片段高亮）、`kAutoRun/kAutoOpen/_startTab` 加发布门禁
- `lib/mobile/shell.dart` — 关于文案版本号 0.6.5
- `lib/store.dart` — 文字分区恒搜 OCR 文本；恢复分区后补 `ensureOcr()`；`PHOTO_HOME`/开发机引擎路径 Debug 门禁
- `lib/views.dart` — `TextView` 改用 `state.visible`、新增 `OcrSnippet` 命中片段组件
- `ios/Runner/AppDelegate.swift` — `piLog()` + 18 处日志改调用
- `macos/Runner/MainFlutterWindow.swift` — 窗口尺寸环境变量收进 `#if DEBUG`
- `android/app/build.gradle.kts` — `buildFeatures { buildConfig = true }`，清理模板 TODO
- `android/.../MainActivity.kt`、`FaceEngine.kt` — 日志加 `BuildConfig.DEBUG` 门禁
- `pubspec.yaml` — `0.6.5+11`
