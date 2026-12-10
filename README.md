# 相册小帮手 · Photo Index

**把相册变成本地搜索引擎**：图片里的文字能搜、人脸能找人、重复照片能去重。所有计算都在你自己的设备上完成，不联网、不上传、不建账号。

## 下载

最新版本 **0.6.5** · 2026-12-10 · [全部版本与更新说明](../../releases)

| 平台 | 下载 | 大小 | 系统要求 |
|---|---|---|---|
| **macOS** | [photo-index-macos-v0.6.5.dmg](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-macos-v0.6.5.dmg) · [zip 备选](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-macos-v0.6.5.zip) | 182 MB / 177 MB | macOS 13+，Apple Silicon（M1 及以后） |
| **Android** | [photo-index-android-arm64-v0.6.5.apk](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-android-arm64-v0.6.5.apk) | 215 MB | Android 8.0+，arm64 机型 |
| **iOS** | [photo-index-ios-v0.6.5-unsigned.ipa](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-ios-v0.6.5-unsigned.ipa) | 7.2 MB | iOS 15+，需自行签名 |

安装：

1. **macOS** —— 打开 dmg，把「相册小帮手」拖进「应用程序」。第一次启动被系统拦下时，在应用图标上**右键 → 打开**，之后正常双击即可。
2. **Android** —— 手机上直接打开 apk，按提示允许「安装未知应用」。从旧版升级时用 `adb install -r -d <apk>`（版本号会升到 2011）。
3. **iOS** —— 未签名包，用 Xcode、Sideloadly 或 AltStore 签一次即可安装；也可以按 [BUILD.md](BUILD.md) 自己编。

首次打开会申请相册读取权限，然后在你本机建索引：1 万张大约几分钟，之后冷启动 1 秒内可用。

## 它能解决什么问题

- **记得图上有字，不记得哪张图**：发票、门票、菜单、公示牌、聊天截图，输入关键词直接定位，命中片段高亮显示。
- **同一张照片存了好几份**：连拍、重复保存、截图副本自动归组，一次清掉。
- **只想看某个人的照片**：人脸聚类后按人物浏览，支持命名与隐藏。

## 界面

照片页：按年 / 月 / 日聚合的时间轴，顶部可切「全部 / 照片 / 视频」，也支持相册与文件夹筛选。

![照片页](screenshots/01-照片页.jpg)

图中文字：离线 OCR 结果会落盘，关掉再开不用重跑；进度按「已认 x / y 张」显示，只补没认过的。

![文字页](screenshots/02-文字页.jpg)

搜索命中：多个词用空格分隔按 AND 匹配，每条结果显示命中词前后的一段原文并高亮，而不是只给一张缩略图。

![搜索 2026](screenshots/03-搜索2026.jpg)

人物页：YuNet 找人脸、ArcFace R50 出 512 维特征、同一套阈值做增量聚类。这里是扫 21 张找到 11 张脸，出现 ≥3 次的 2 位各自聚到 5 张照片，长按头像可以改名。

![人物页](screenshots/04-人物页.jpg)

设置页：照片/视频/实况统计、占用分析（按类型/年份/月份/设备/地点）、缩略图缓存、主题与索引维护。

![设置页](screenshots/05-设置页.jpg)

> 截图来自 Android 模拟器（1080×2400 / API 34），相册里是自动生成的演示素材，不含任何真实照片。

## 功能

| 功能 | 说明 |
|---|---|
| 时间轴浏览 | 年 / 月 / 日分组、网格与列表两种密度、原图与信息面板、视频首帧预览 |
| 相似照片 | 9×8 dHash（64 位）分桶 + 汉明距离聚类，把连拍、重复保存、截图副本归到一组 |
| 图中文字搜索 | 离线 OCR，结果持久化；多词 AND、命中片段裁切与高亮 |
| 人脸找人 | 检测 → 512 维特征 → 增量聚类；人物命名、隐藏、按时间轴看某个人的照片 |
| 实况照片 | 识别 Live Photo 配对，提供安卓 ↔ 苹果互转实验室 |
| 空间治理 | 占用分析、缩略图缓存统计、按组清理、导出压缩、本地备份 zip |
| 索引维护 | 冷启动直接读缓存（Mac ≈1.0 s），可一键清空缓存 / 重建索引 |

## 技术架构

```
lib/                     Flutter UI（桌面 + 移动共用）
├── main.dart            桌面入口：时间轴 / 相似 / 文字 / 设置
├── main_mobile.dart     移动入口 → MobileShellApp
├── store.dart           索引与状态、引擎路径、增量扫描
├── views.dart           网格、详情、文字命中片段等组件
└── mobile/              移动端外壳：五个标签页、人脸、实况、媒体访问

engine/                  C++ 本地引擎（macOS）
├── src/api.cpp          C API：pc_create / pc_hash_many / pc_face_scan / pc_ocr_one
├── src/face.cpp         YuNet 检测 + ArcFace/SFace 特征
├── src/cluster.cpp      增量聚类与中心合并
├── src/ocr.mm           Vision OCR
└── src/store.cpp        SQLite 人脸索引

android/                 Kotlin：FaceEngine（ONNX Runtime Android）、ML Kit 中文 OCR
ios/                     Swift：Vision 检测 + 识别、人脸/OCR 通道
macos/                   Swift：窗口与引擎加载
```

三端分工：

| 能力 | macOS | Android | iOS |
|---|---|---|---|
| 图片解码 / 缩略图 | C++ + ImageIO | MediaStore + Kotlin | PhotoKit |
| 相似哈希 | 引擎 `dhash` | 引擎同算法 | 引擎同算法 |
| 人脸检测 | YuNet (ONNX Runtime) | YuNet (onnxruntime-android) | Vision `VNDetectFaceRectangles` |
| 人脸特征 | ArcFace w600k_r50 512 维 | ArcFace R50 512 维 | Vision 特征（回退到像素特征） |
| 文字识别 | Vision OCR | ML Kit 中文 | Vision OCR |
| 聚类 | 增量聚类，余弦阈值 0.65 | 与 Mac 同参数 | 与 Mac 同参数 |

## 数据放在哪

| 内容 | 位置 |
|---|---|
| 照片源 | 默认 `~/Pictures/相册`（Mac），可在设置里改 |
| 索引与缩略图 | `~/Library/Application Support/相册小帮手/`（`scan-cache.json`、`hashes.json`、`faces.json`、`ocr.json`、`thumbs/`、`face_covers/`） |
| 人脸库 | SQLite（默认 `~/Projects/face-arcface.db`） |
| 移动端 | 应用私有目录，OCR 索引键 `ocr.index.v1` |

没有任何一步会把图片或特征发到网络：引擎不联网，移动端只申请相册读权限。

## 自己编译

见 [BUILD.md](BUILD.md)：环境版本、引擎与 App 的编译顺序、三端打包命令，以及踩过的坑（AGP 8 的 `BuildConfig`、macOS `.app` 要手工补引擎、Gradle journal 锁、APK 版本号公式）。

模型权重（`yunet.onnx`、`sface.onnx`、`w600k_r50.onnx`）和 ONNX Runtime 不打进仓库，先跑：

```bash
./scripts/fetch-models.sh
```

## 文档

| 文档 | 内容 |
|---|---|
| [BUILD.md](BUILD.md) | 编译环境与三端构建步骤 |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | 模块、数据流、缓存与阈值 |
| [docs/CHANGELOG.md](docs/CHANGELOG.md) | 版本变更史 |
| [docs/FIX-0.6.5-ocr-search.md](docs/FIX-0.6.5-ocr-search.md) | 0.6.5 修「搜图里的字只剩几条」的三处根因与实测 |
| [docs/ARCHIVE.md](docs/ARCHIVE.md) | 完整档案：引擎、通道、性能基线、装机路径、已知限制 |

## 实测数字

| 项目 | 结果 |
|---|---|
| 人脸并发（35 张 / 22 张脸） | 3.3 s → 2.3 s（ORT intra=2 × 4 路） |
| 全缓存二次打开 | 0.1 s，0 次推理 |
| OCR（30 张） | 29 张成功，约 40 s |
| 聚类（22 张脸） | < 50 ms |
| Mac 冷启动 | ≈ 1.0 s，文字页直接可用 |
| 安卓索引恢复 | 38 张认完 37 张，杀进程重开仍是 37 张 |

## 已知限制

- macOS 端只支持 Apple Silicon；安装包未签名，首次启动要右键打开。
- iOS 端只能读「照片」App 的相册，不能指任意目录；IPA 未签名，需要自签。
- 人脸聚类是轻量的增量算法：人很多、角度跨度很大时会有合并错误，阈值在 `cluster.cpp` / `FaceEngine.kt` 里可调。
- 安卓 release 包沿用 debug 签名，只适合自用分发，不能上架。
- 安装包体积（APK 215 MB）主要来自 166 MB 的 ArcFace 模型。

## 许可

代码以 MIT 发布，见 [LICENSE](LICENSE)。

模型与第三方运行时**不在本仓库**，使用时请遵守各自许可：

| 组件 | 许可 | 备注 |
|---|---|---|
| YuNet 2023mar（`yunet.onnx`） | MIT | 可商用 |
| SFace 2021dec（`sface.onnx`） | Apache-2.0 | 可商用，可作为 ArcFace 的降级方案（128 维） |
| ArcFace w600k_r50（`w600k_r50.onnx`） | InsightFace 非商用 | 仅限研究/个人使用，仓库不包含、由脚本下载 |
| ONNX Runtime | MIT | 由脚本下载 |
| ML Kit / Vision | Google / Apple 条款 | 随系统与应用分发 |
