# 相册小帮手 · Photo Index

**手机相册快撑爆了？把照片（连同实况）原样搬到电脑，顺手变成一个能搜的相册。**
一张原图都不删不改，所有识别都跑在你自己电脑和手机上：不联网、不上传、不注册。

[![release](https://img.shields.io/github/v/release/cykx-ok/photo-index?label=release&color=5b5bd6)](https://github.com/cykx-ok/photo-index/releases)
[![downloads](https://img.shields.io/github/downloads/cykx-ok/photo-index/total?label=downloads&color=5b5bd6)](https://github.com/cykx-ok/photo-index/releases)
[![platform](https://img.shields.io/badge/platform-macOS%20%7C%20Android%20%7C%20iOS-5b5bd6)](https://github.com/cykx-ok/photo-index/releases)
[![license](https://img.shields.io/github/license/cykx-ok/photo-index?color=5b5bd6)](LICENSE)
[![local](https://img.shields.io/badge/100%25%20local-no%20upload-3fbf7f)](#%E6%95%B0%E6%8D%AE%E6%94%BE%E5%9C%A8%E5%93%AA)

![演示：照片时间轴 → 人物聚类 → 图中文字搜索 → 导出压缩](screenshots/demo.gif)

<sub>2 倍速 8 秒循环（820 px / 0.7 MB）。完整 19 秒：[demo-macos-v0.6.5.mp4](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-demo-macos-v0.6.5.mp4)</sub>

## 下载

最新版本 **0.6.5** · 2026-12-10 · [全部版本与更新说明](../../releases)

| 平台 | 下载 | 大小 | 系统要求 |
|---|---|---|---|
| **macOS** | [photo-index-macos-v0.6.5.dmg](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-macos-v0.6.5.dmg) · [zip 备选](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-macos-v0.6.5.zip) | 216 MB / 211 MB | macOS 13+，Apple Silicon（M1 及以后） |
| **Android** | [photo-index-android-arm64-v0.6.5.apk](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-android-arm64-v0.6.5.apk) | 215 MB | Android 8.0+，arm64 机型 |
| **iOS** | [photo-index-ios-v0.6.5-unsigned.ipa](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-ios-v0.6.5-unsigned.ipa) | 7.2 MB | iOS 15+，需自行签名 |

安装：

1. **macOS** —— 打开 dmg，把「相册小帮手」拖进「应用程序」。第一次启动被系统拦下时，在应用图标上**右键 → 打开**，之后正常双击即可。
2. **Android** —— 手机上直接打开 apk，按提示允许「安装未知应用」。从旧版升级时用 `adb install -r -d <apk>`（版本号会升到 2011）。
3. **iOS** —— 未签名包，用 Xcode、Sideloadly 或 AltStore 签一次即可安装；也可以按 [BUILD.md](BUILD.md) 自己编。

首次打开会申请相册读取权限，然后在你本机建索引：1 万张大约几分钟，之后冷启动 1 秒内可用。

## English

A local-first photo library for macOS, Android and iOS. Point it at a folder and it turns tens of thousands of photos into something you can actually search — offline, no server, no account.

- **Face clustering** — YuNet detection + ArcFace R50 (512-d) embeddings, average-linkage clustering; rename or hide anyone.
- **OCR search** — text inside photos via the system OCR engine, persisted to disk, AND-matching across words, hit snippets highlighted.
- **Live Photos** — understands both the Apple pairing (HEIC + MOV) and the Android "video appended to JPEG" container, and converts between them byte-for-byte.
- **Duplicate cleanup** — 9×8 dHash buckets + Hamming distance grouping for bursts and re-saves.
- **Space control** — export compressed copies (2048 px / q0.85 ≈ 17% of the original) with EXIF preserved, then zip the batch for a NAS or cloud drive.

Downloads: [macOS dmg](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-macos-v0.6.5.dmg) · [Android apk](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-android-arm64-v0.6.5.apk) · [iOS ipa, unsigned](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-ios-v0.6.5-unsigned.ipa)

Build from source: [BUILD.md](BUILD.md) · Architecture and thresholds: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## 三个最要命的问题

### 一、手机内存爆炸：把照片搬去电脑，顺便搬成一个能搜的相册

手机提示「存储空间不足」的时候，真正占地方的是那几万张照片和视频。删舍不得，传电脑又变成一堆按日期乱放的文件夹，想找一张还是得翻。

相册小帮手的做法是：**照片照原样搬过去，同时在电脑上建一份索引**。搬完打开应用，看到的是按年 / 月 / 日排好的时间轴，不是一堆文件夹：

- 想找「去年在哪个景区拍的票」——直接搜票面上的地名或金额，命中的那张图和原文字段一起出来。
- 只想看某个人的照片——人脸聚类后按人浏览，可以给他起个名字。
- 同一张照片存了三份——相似分组自动归到一起，一次清掉，手机和电脑都腾出空间。

导出时可以选择**只搬压缩副本**（2048 px / q0.85 大约压到原体积的 17%），也可以保留原始 EXIF 拍摄时间、地点、设备信息；选中「导出并打包」会得到一个 zip，直接丢给网盘或移动硬盘就行。

### 二、实况照片：搬到电脑上不该变成一张死图

iPhone 的 Live Photo 是一张 HEIC + 一段 3 秒 MOV，靠文件里的配对标记认亲；Android 的动态照片（Google Motion Photo、小米、OPPO、三星）是**把视频直接追加在 JPEG 末尾**，靠 XMP 里的偏移量播放。两种封装完全不同，拷到电脑上、换个软件打开，经常就只剩一张静态图，动态那一段悄悄丢了。

这个应用两种格式都认：扫索引的时候就把实况标记、视频长度、视频偏移读出来，列表里单独标出「实况」，播放时能取到那段视频；「实况互转」实验室还能做**安卓动态照片 ↔ 苹果 Live Photo 的字节级互转**，导出的文件在对面平台上照样能长按播放。

### 三、不想为了找张照片，把相册传上云

上面那些识别全部在本地完成：人脸检测是 YuNet、特征是 ArcFace R50（512 维）、OCR 走系统 Vision / ML Kit，模型随安装包一起发，运行时一次网络请求都没有。没有账号、没有上传、没有「同步中…」。

## 怎么用

1. **把照片放到电脑上一个文件夹**（默认 `~/Pictures/相册`）。iPhone 用「访达 → 设备 → 导入」，Android 直接把 `DCIM` 拷过来，或者用手机端导出后丢网盘再下载。
2. **指给应用，点「开始扫描」**。一万张几分钟，进度可暂停，关掉应用也能接着做。
3. **之后每次打开都是秒进**。新增照片会被增量识别（只补没处理过的），也可以手动「检查新增照片」。

手机端（Android / iOS）可以直接在手机上建同样的索引：五个标签页是照片 / 人物 / 相似 / 图中文字 / 设置，另有实况互转与导出备份，适合先把手机清空、以后在电脑上慢慢翻。

## 界面（macOS）

照片页：按年 / 月 / 日聚合的时间轴，右侧年份刻度直接跳转，顶部可切「全部 / 照片 / 视频 / 实况」。

![macOS 照片页](screenshots/mac-01-照片页.jpg)

人物页：YuNet 找人脸、ArcFace R50 出 512 维特征、平均链接聚类。30 张演示素材（含同一人的多张变体）扫出 27 张脸，聚成 4 个人，点头像可以改名、隐藏。

![macOS 人物页](screenshots/mac-02-人物页.jpg)

图中文字：离线 OCR 结果落盘，关掉再开不用重跑；多词空格分隔按 AND 匹配，结果显示命中词前后的一段原文并高亮。

![macOS 图中文字](screenshots/mac-03-图中文字.jpg)

导出与备份：选年份 / 人物 / 画幅，估算压缩后的体积，导出到 `~/Pictures/相册导出/<时间>/`，可一键打包成 zip 交给网盘；原图一张不动。

![macOS 导出与备份](screenshots/mac-04-导出与备份.jpg)

## 界面（Android）

同样的索引逻辑搬到了手机上：

| 照片页 | 图中文字 | 搜索命中 |
|---|---|---|
| ![照片页](screenshots/01-照片页.jpg) | ![文字页](screenshots/02-文字页.jpg) | ![搜索 2026](screenshots/03-搜索2026.jpg) |

| 人物页 | 设置页 |
|---|---|
| ![人物页](screenshots/04-人物页.jpg) | ![设置页](screenshots/05-设置页.jpg) |

> 所有截图来自自动生成的演示素材（风景、票据、菜单、人像），不含任何真实照片；Android 那组是 21 张素材、扫出 11 张脸、出现 ≥3 次的 2 位各聚到 5 张。

## 功能

| 功能 | 说明 |
|---|---|
| 时间轴浏览 | 年 / 月 / 日分组、网格与列表两种密度、原图与信息面板、视频首帧预览 |
| 相似照片 | 9×8 dHash（64 位）分桶 + 汉明距离聚类，把连拍、重复保存、截图副本归到一组 |
| 图中文字搜索 | 离线 OCR，结果持久化；多词 AND、命中片段裁切与高亮 |
| 人脸找人 | YuNet 检测 → ArcFace R50 512 维特征 → 平均链接聚类（相似度 0.55）；人物命名、隐藏、按时间轴看某个人的照片 |
| 实况照片 | 识别 iOS / Android 两种实况封装，实况 ↔ 动态照片互转 |
| 空间治理 | 占用分析（类型 / 年份 / 月份 / 设备 / 地点）、缩略图缓存统计、按组清理、导出压缩、本地备份 zip |
| 索引维护 | 冷启动直接读缓存（Mac ≈1.0 s），可一键清空缓存 / 重建索引 |

## 和别的方案比

只比「能力有没有、装起来要不要服务器」，不比谁的 AI 更聪明。按各自官方文档整理（2025-12），有出入以官方为准。

| | 相册小帮手 | Apple 照片 | Immich | PhotoPrism |
|---|---|---|---|---|
| 跑在哪 | 本机 App，**不需要服务器** | Apple 设备 | 自建服务器（Docker） | 自建服务器（Docker） |
| 平台 | macOS / Android / iOS | Apple 生态 | Web + iOS / Android | Web（PWA） |
| 装起来要多久 | 下载 → 拖进「应用程序」 | 系统自带 | 备机器、装 Docker、配数据库 | 同左，还要配索引与转码 |
| 实况照片 | Apple 与 Android 两种封装都认，可互转 | 原生 | 保留 iOS Live Photo，可自动配对 | 支持 Live Photo 与安卓 Motion Photo |
| 图中文字搜索 | 有（系统 OCR，离线） | 有（实况文本） | 有（v2.2.0 起） | 未内置 OCR 文字搜索 |
| 人脸分组 | 有 | 有 | 有 | 有 |
| 数据会不会出本机 | 不出 | iCloud 可选 | 出到你自己的服务器 | 出到你自己的服务器 |
| 适合谁 | 只想把手机清空、在电脑上找得到图的人 | 全家都是 Apple 设备 | 有 NAS、愿意运维的人 | 同左，且更看重浏览体验 |

**一句话**：Immich / PhotoPrism 是「自建一个云相册」，你出服务器；这个是「一台电脑或手机就够」，你只出一次下载。

## 技术架构

```
lib/                     Flutter UI（桌面 + 移动共用）
├── main.dart            桌面入口：时间轴 / 相似 / 文字 / 导出 / 实况 / 设置
├── main_mobile.dart     移动入口 → MobileShellApp
├── store.dart           索引与状态、引擎路径、增量扫描
├── views.dart           网格、详情、文字命中片段等组件
├── motion_lab.dart      实况照片字节级互转
└── mobile/              移动端外壳：五个标签页、人脸、实况、媒体访问

engine/                  C++ 本地引擎（macOS）
├── src/api.cpp          C API：pc_create / pc_hash_many / pc_face_scan / pc_ocr_one
├── src/face.cpp         YuNet 检测 + ArcFace/SFace 特征
├── src/cluster.cpp      平均链接聚类（UPGMA，最近邻链实现）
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
| 实况照片 | iOS / Android 双封装识别 + 互转 | 同左 | 同左 |

## 数据放在哪

| 内容 | 位置 |
|---|---|
| 照片源 | 默认 `~/Pictures/相册`（Mac），可在设置里改 |
| 索引与缩略图 | `~/Library/Application Support/相册小帮手/`（`scan-cache.json`、`hashes.json`、`faces.json`、`ocr.json`、`thumbs/`、`face_covers/`） |
| 导出副本 | `~/Pictures/相册导出/<时间>/`，备份 zip 默认落在桌面 |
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
| [docs/FIX-cluster-cut.md](docs/FIX-cluster-cut.md) | 修「所有人在人物页被并成一个人」：聚类阈值 0.83 → 0.45 的实测依据 |
| [docs/ARCHIVE.md](docs/ARCHIVE.md) | 完整档案：引擎、通道、性能基线、装机路径、已知限制 |

## 实测数字

| 项目 | 结果 |
|---|---|
| 人脸并发（35 张 / 22 张脸） | 3.3 s → 2.3 s（ORT intra=2 × 4 路） |
| 全缓存二次打开 | 0.1 s，0 次推理 |
| OCR（30 张） | 30 张成功，约 45 s |
| 聚类（30 张 / 27 张脸） | 4 个人，< 60 ms；同人相似度 0.89–0.96，异人 0.08–0.30 |
| Mac 冷启动 | ≈ 1.0 s，文字页直接可用 |
| 安卓索引恢复 | 38 张认完 37 张，杀进程重开仍是 37 张 |

## 已知限制

- macOS 端只支持 Apple Silicon；安装包未签名，首次启动要右键打开。
- iOS 端只能读「照片」App 的相册，不能指任意目录；IPA 未签名，需要自签。
- 人脸聚类是轻量的层次聚类：人很多、角度跨度很大时仍可能合并错误，阈值在 `engine/src/api.cpp` 的 `PHOTOCORE_CLUSTER_CUT`（默认 0.45，即相似度 0.55）与 Android 的 `FaceEngine.kt` 里可调。
- 移动端到电脑的搬运走「导出 / 打包 + 网盘或数据线」，应用本身不做局域网直传。
- 安卓 release 包沿用 debug 签名，只适合自用分发，不能上架。
- 安装包体积（APK 215 MB）主要来自 166 MB 的 ArcFace 模型。

## 许可

代码以 MIT 发布，见 [LICENSE](LICENSE)；模型与第三方运行时另见 [NOTICE.md](NOTICE.md)。

模型与第三方运行时**不在本仓库**，使用时请遵守各自许可：

| 组件 | 许可 | 备注 |
|---|---|---|
| YuNet 2023mar（`yunet.onnx`） | MIT | 可商用 |
| SFace 2021dec（`sface.onnx`） | Apache-2.0 | 可商用，可作为 ArcFace 的降级方案（128 维） |
| ArcFace w600k_r50（`w600k_r50.onnx`） | InsightFace 非商用 | 仅限研究/个人使用，仓库不包含、由脚本下载 |
| ONNX Runtime | MIT | 由脚本下载 |
| ML Kit / Vision | Google / Apple 条款 | 随系统与应用分发 |
