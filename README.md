# 🐟 菜鱼照片小助手 · Caiyu Photo Index

[![版本 release](https://img.shields.io/github/v/release/cykx-ok/photo-index?label=release&color=168078)](https://github.com/cykx-ok/photo-index/releases)
[![平台 platform](https://img.shields.io/badge/macOS%20%C2%B7%20Android%20%C2%B7%20iOS-10334c)](#下载)
[![许可 license](https://img.shields.io/github/license/cykx-ok/photo-index?color=168078)](LICENSE)

**简体中文** ｜ [English](#english)

![示意图：同一个人的照片按人脸自动聚成一组](screenshots/people-diagram.png)

> 上图是示意图，卡片与头像为占位图形；真实界面里显示的是你自己的头像网格，只在本机。

---

## 中文

<!-- intro:zh:start -->
**手机空间不够了，照片又舍不得删？把照片和视频搬到电脑，实况还能动，找人、搜字也一样方便。**

- **安卓原样备份**：一键把照片和视频打包成 ZIP。备份转到电脑或移动硬盘，解压确认完整后再清理手机，腾出空间。
- **实况照片不用手动配对**：自动识别安卓动态照片和苹果 Live Photo，支持播放和格式互转，换手机也留住按下快门前后的那几秒。
- **人脸聚类**：同一个人的照片自动归到一组。想看孩子从小到大的照片，点开头像按时间翻。
- **文字识别（OCR）**：票根、菜单、聊天截图里的字都能搜。只记得一个店名，也能找回那张照片。

人脸和文字识别都在本机完成，不用注册账号，也不用把相册上传到云端。
<!-- intro:zh:end -->

### 高清演示

![菜鱼桌面版：按天浏览、切换平铺、打开大图](screenshots/promo/library.gif)

[文件名搜索](screenshots/promo/search.gif) · [任务暂停与继续](screenshots/promo/tasks.gif) · [深海 / 白天主题](screenshots/promo/themes.gif) · [手机相册](screenshots/promo/mobile.gif)

五支 GIF 均为 1440 × 1000，由真实界面与示例数据合成，并非设备录屏。[在项目介绍页按需播放](https://cykx-ok.github.io/posts/7/)。

> **v0.6.7 · 2026-12-15**：桌面与手机全面升级照片浏览、任务控制和加载性能。扫描、相似分析、实况检查与转换、安卓 ZIP 备份均可暂停、继续或停止；桌面中断扫描保留上一次完整索引。人脸与文字识别继续完全在本机运行。

[Live Photo 和动态照片互转，人物按脸聚类：菜鱼照片小助手](https://cykx-ok.github.io/posts/7/) · [博客项目页](https://cykx-ok.github.io/#project-photo-index)

### 下载

**当前可下载：v0.6.7（build 14）** · 2026-12-15 · [全部版本与更新说明](https://github.com/cykx-ok/photo-index/releases) · [完整项目介绍](https://cykx-ok.github.io/#project-photo-index)

| 平台 | 下载 | 大小 | 系统要求 |
|---|---|---|---|
| **macOS** | [DMG 安装包](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-macos-v0.6.7.dmg) · [ZIP 备选](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-macos-v0.6.7.zip) | 183 MB / 178 MB | macOS 13+，Apple Silicon（M1 及以后） |
| **Android** | [arm64-v8a](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-android-arm64-v0.6.7.apk) · [armeabi-v7a](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-android-armeabi-v7a-v0.6.7.apk) · [x86_64](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-android-x86_64-v0.6.7.apk) | 215 / 204 / 220 MB | Android 8.0+；不确定选 arm64-v8a |
| **iOS** | [未签名 IPA](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-ios-v0.6.7-unsigned.ipa) | 7.8 MB | iOS 15+，需自行签名 |

安装：

1. **macOS** —— 打开 dmg，把「菜鱼照片小助手」拖进「应用程序」。第一次启动被系统拦下时，在应用图标上**右键 → 打开**，之后正常双击即可。
2. **Android** —— 按机型架构选 APK（不确定就选 arm64-v8a）。覆盖安装请选择与已装版本架构、签名一致的包；遇到签名或版本冲突，不要为安装而直接卸载，先备份应用数据。
3. **iOS** —— IPA 需自行签名，也可以按 [BUILD.md](BUILD.md) 编译。

### 昼夜预览

新用户默认进入「深海」。桌面侧栏的太阳或月亮、手机照片页左上角的小鱼都能切换主题。想让界面随系统变化，可在设置里选择「跟随系统」。

| 深海 · 小鱼、星光与水纹 | 白天 · 浅色背景 |
| --- | --- |
| ![深海欢迎页](screenshots/caiyu-deep-sea.png) | ![白天欢迎页](screenshots/caiyu-daylight.png) |
| ![深海时间轴](screenshots/caiyu-library-deep-sea.png) | ![白天时间轴](screenshots/caiyu-library-daylight.png) |

<p align="center">
  <img src="screenshots/caiyu-mobile-dark.png" width="32%" alt="手机深海主题的旅行相册">
  <img src="screenshots/caiyu-mobile-light.png" width="32%" alt="手机白天主题的旅行相册">
</p>

静态分步查看：[平铺](screenshots/caiyu-grid.png) → [搜索「山野」](screenshots/caiyu-search.png) → [大图预览](screenshots/caiyu-viewer.png)。截图由 Flutter 界面渲染，使用[公开样片和模拟日期](screenshots/SOURCES.md)，不含私人相册。

### 快速上手

1. **先浏览**：Mac 选择照片目录，手机选择允许访问的照片。首次扫描耗时取决于数量和设备，之后可复用本地索引。
2. **找票根或截图**：在「图中文字」中启动识别，完成后搜索地名或店名。只想按文件名找图，用照片页搜索框即可。
3. **整理连拍**：在「相似」中逐组比对，确认清晰度和实况内容后再决定保留哪张。
4. **搬到电脑**：导出后通过数据线或自选存储服务转移。需要保留实况时，记得同时备份配对的视频；核验副本后再清理手机。

### 功能

| 功能 | 说明 |
|---|---|
| 时间轴浏览 | 年 / 月 / 日分组、网格与列表两种密度、原图与信息面板、视频首帧预览 |
| 相似照片 | 9×8 dHash（64 位）分桶 + 汉明距离聚类，把连拍、重复保存、截图副本归到一组 |
| 图中文字搜索 | 离线 OCR，结果持久化；多词 AND、命中片段裁切与高亮 |
| 人脸找人 | YuNet 检测 → ArcFace R50 512 维特征 → 平均链接聚类（相似度 0.55）；人物命名、隐藏、按时间轴看某个人的照片 |
| 实况照片 | 识别 iOS / Android 两种实况封装，实况 ↔ 动态照片互转 |
| 空间治理 | 占用分析（类型 / 年份 / 月份 / 设备 / 地点）、缩略图缓存统计、按组清理、导出压缩、本地备份 zip |
| 索引维护 | 复用本地缓存，支持清空缓存和重建索引 |

### 技术架构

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

### 数据放在哪

| 内容 | 位置 |
|---|---|
| 照片源 | 默认 `~/Pictures/相册`（Mac），可在设置里改 |
| 索引与缩略图 | `~/Library/Application Support/相册小帮手/`（目录名沿用旧称，不会因为改名丢索引：`scan-cache.json`、`hashes.json`、`faces.json`、`ocr.json`、`thumbs/`、`face_covers/`） |
| 导出副本 | `~/Pictures/相册导出/<时间>/`，备份 zip 默认落在桌面 |
| 人脸库 | SQLite（默认 `~/Projects/face-arcface.db`） |
| 移动端 | 应用私有目录，OCR 索引键 `ocr.index.v1` |

本地识别不会自动上传照片或特征。导出副本由你选择保存和分享的位置。

### 自己编译

见 [BUILD.md](BUILD.md)：环境版本、引擎与 App 的编译顺序、三端打包命令，以及踩过的坑（AGP 8 的 `BuildConfig`、macOS `.app` 要手工补引擎、Gradle journal 锁、APK 版本号公式）。

模型权重（`yunet.onnx`、`sface.onnx`、`w600k_r50.onnx`）和 ONNX Runtime 不打进仓库，先跑：

```bash
./scripts/fetch-models.sh
```

### 文档

| 文档 | 内容 |
|---|---|
| [BUILD.md](BUILD.md) | 编译环境与三端构建步骤 |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | 模块、数据流、缓存与阈值 |
| [docs/CHANGELOG.md](docs/CHANGELOG.md) | 版本变更史 |
| [docs/FIX-0.6.5-ocr-search.md](docs/FIX-0.6.5-ocr-search.md) | 0.6.5 修「搜图里的字只剩几条」的三处根因与实测 |
| [docs/FIX-cluster-cut.md](docs/FIX-cluster-cut.md) | 修「所有人在人物页被并成一个人」：聚类阈值 0.83 → 0.45 的实测依据 |
| [docs/ARCHIVE.md](docs/ARCHIVE.md) | 完整档案：引擎、通道、性能基线、装机路径、已知限制 |

### 已知限制

- macOS 端只支持 Apple Silicon；安装包未签名，首次启动要右键打开。
- iOS 端只能读「照片」App 的相册，不能指任意目录；IPA 未签名，需要自签。
- 人脸聚类是轻量的层次聚类：人很多、角度跨度很大时仍可能合并错误，阈值在 `engine/src/api.cpp` 的 `PHOTOCORE_CLUSTER_CUT`（默认 0.45，即相似度 0.55）与 Android 的 `FaceEngine.kt` 里可调。
- 移动端到电脑的搬运走「导出 / 打包 + 网盘或数据线」，应用本身不做局域网直传。
- 安卓 release 包沿用 debug 签名，只适合自用分发，不能上架。
- 安装包体积（APK 215 MB）主要来自 166 MB 的 ArcFace 模型。

### 许可

代码以 MIT 发布，见 [LICENSE](LICENSE)；模型与第三方运行时另见 [NOTICE.md](NOTICE.md)。

| 组件 | 许可 | 备注 |
|---|---|---|
| YuNet 2023mar（`yunet.onnx`） | MIT | 可商用 |
| SFace 2021dec（`sface.onnx`） | Apache-2.0 | 可商用，可作为 ArcFace 的降级方案（128 维） |
| ArcFace w600k_r50（`w600k_r50.onnx`） | InsightFace 非商用 | 仅限研究/个人使用，仓库不包含、由脚本下载 |
| ONNX Runtime | MIT | 由脚本下载 |
| ML Kit / Vision | Google / Apple 条款 | 随系统与应用分发 |

---

## English

**Out of phone storage but not ready to delete anything? Move your photos and videos to a computer — Live Photos keep moving, and finding people or text stays easy.**

- **Verbatim Android backup.** Pack photos and videos into a ZIP with one tap, transfer it to a computer or external drive, verify the archive, then clear the phone and reclaim the space.
- **No manual Live Photo pairing.** Android Motion Photos and Apple Live Photos are detected automatically, playable, and convertible between formats, so the seconds before and after the shutter survive a phone switch.
- **Face clustering.** Photos of the same person are grouped automatically. Tap a face to scroll a child's photos from infancy onwards along the timeline.
- **In-image text search (OCR).** Receipts, menus and chat screenshots become searchable. A half-remembered shop name is enough to find the picture again.

Face and text recognition run entirely on-device. No account, no upload of your library to a cloud.

### HD demos

[Desktop library](screenshots/promo/library.gif) · [Filename search](screenshots/promo/search.gif) · [Pause and resume](screenshots/promo/tasks.gif) · [Themes](screenshots/promo/themes.gif) · [Mobile library](screenshots/promo/mobile.gif)

All five GIFs are 1440 × 1000 and assembled from real app screens with sample data. [Play them on demand on the project page](https://cykx-ok.github.io/posts/7/).

> **v0.6.7 · 2026-12-15** upgrades photo browsing, background task controls and loading performance across desktop and mobile. Scans, similarity analysis, Live Photo inspection/conversion and Android ZIP backups can be paused, resumed or stopped. Interrupted desktop scans preserve the last complete index; face and text recognition remain on-device.

[Project post: finding last year's photo from a few words on a ticket stub](https://cykx-ok.github.io/posts/7/) · [Project page on the blog](https://cykx-ok.github.io/#project-photo-index)

### Download

**Current downloads: v0.6.7 (build 14)** · 2026-12-15 · [All versions and release notes](https://github.com/cykx-ok/photo-index/releases) · [Project overview](https://cykx-ok.github.io/#project-photo-index)

| Platform | Download | Size | Requirements |
|---|---|---|---|
| **macOS** | [DMG installer](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-macos-v0.6.7.dmg) · [ZIP fallback](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-macos-v0.6.7.zip) | 183 MB / 178 MB | macOS 13+, Apple Silicon (M1 or later) |
| **Android** | [arm64-v8a](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-android-arm64-v0.6.7.apk) · [armeabi-v7a](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-android-armeabi-v7a-v0.6.7.apk) · [x86_64](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-android-x86_64-v0.6.7.apk) | 215 / 204 / 220 MB | Android 8.0+; pick arm64-v8a if unsure |
| **iOS** | [Unsigned IPA](https://github.com/cykx-ok/photo-index/releases/download/v0.6.7/photo-index-ios-v0.6.7-unsigned.ipa) | 7.8 MB | iOS 15+, sign it yourself |

Installing:

1. **macOS** — open the dmg and drag 「菜鱼照片小助手」 into Applications. If macOS blocks the first launch, right-click the icon → Open; afterwards a normal double-click works.
2. **Android** — pick the APK that matches your CPU (arm64-v8a if unsure). For an in-place upgrade, match the existing installation's ABI and signing key. If Android reports a conflict, back up app data before considering an uninstall.
3. **iOS** — the IPA is unsigned. Sign it yourself, or build from source with [BUILD.md](BUILD.md).

### Themes

New installs start in Deep Sea. On the desktop, the sun or moon at the bottom of the sidebar switches themes; on mobile, the little fish at the top-left of the photo page does the same. To follow the system appearance, choose "Follow system" in Settings.

| Deep Sea · fish, starlight, water ripples | Daylight · light background |
| --- | --- |
| ![Deep Sea welcome screen](screenshots/caiyu-deep-sea.png) | ![Daylight welcome screen](screenshots/caiyu-daylight.png) |
| ![Deep Sea timeline](screenshots/caiyu-library-deep-sea.png) | ![Daylight timeline](screenshots/caiyu-library-daylight.png) |

<p align="center">
  <img src="screenshots/caiyu-mobile-dark.png" width="32%" alt="Mobile Deep Sea theme, travel album">
  <img src="screenshots/caiyu-mobile-light.png" width="32%" alt="Mobile Daylight theme, travel album">
</p>

Step-by-step stills: [tile view](screenshots/caiyu-grid.png) → [searching "山野"](screenshots/caiyu-search.png) → [full-screen viewer](screenshots/caiyu-viewer.png). These are Flutter renders using [public sample photos and simulated dates](screenshots/SOURCES.md); no private albums are involved.

### Quick start

1. **Browse first.** On Mac pick a photo folder; on mobile grant photo access. The first scan takes as long as your library requires, and later launches reuse the local index.
2. **Find a receipt or a screenshot.** Start recognition in "Text in photos", then search a place or shop name. To find files by name only, use the search box on the photos page.
3. **Tidy up bursts.** In "Similar", compare group by group; check sharpness and Live Photo contents before deciding what to keep.
4. **Move to the computer.** Export, then transfer over a cable or your own storage service. If Live Photos matter, back up the paired videos too, and verify the copies before cleaning the phone.

### Features

| Feature | What it does |
|---|---|
| Timeline browsing | Year / month / day grouping, grid and list densities, original-size view with an info panel, video first-frame previews |
| Similar photos | 9×8 dHash (64-bit) bucketing + Hamming clustering groups bursts, re-saves and duplicated screenshots |
| In-image text search | Offline OCR with persisted results; multi-word AND, hit snippets cropped and highlighted |
| Find by face | YuNet detection → ArcFace R50 512-d embeddings → average-linkage clustering (0.55 similarity); rename, hide, or browse one person along the timeline |
| Live Photos | Recognises both the iOS and the Android container; converts Live Photo ↔ Motion Photo byte-for-byte |
| Space management | Usage breakdown (type / year / month / device / place), thumbnail cache stats, per-group cleanup, compressed export, local backup zip |
| Index maintenance | Reuses the local cache; clear the cache or rebuild the index on demand |

### Architecture

```
lib/                     Flutter UI (shared by desktop and mobile)
├── main.dart            Desktop entry: timeline / similar / text / export / motion / settings
├── main_mobile.dart     Mobile entry → MobileShellApp
├── store.dart           Index and state, engine paths, incremental scanning
├── views.dart           Grids, detail panel, OCR hit snippets
├── motion_lab.dart      Byte-level Live Photo ↔ Motion Photo conversion
└── mobile/              Mobile shell: five tabs, faces, motion, media access

engine/                  C++ on-device engine (macOS)
├── src/api.cpp          C API: pc_create / pc_hash_many / pc_face_scan / pc_ocr_one
├── src/face.cpp         YuNet detection + ArcFace/SFace embeddings
├── src/cluster.cpp      Average-linkage clustering (UPGMA, nearest-neighbour chain)
├── src/ocr.mm           Vision OCR
└── src/store.cpp        SQLite face index

android/                 Kotlin: FaceEngine (ONNX Runtime Android), ML Kit Chinese OCR
ios/                     Swift: Vision detection and recognition, face/OCR channels
macos/                   Swift: window and engine loading
```

Platform split:

| Capability | macOS | Android | iOS |
|---|---|---|---|
| Image decode / thumbnails | C++ + ImageIO | MediaStore + Kotlin | PhotoKit |
| Similarity hash | engine `dhash` | same algorithm | same algorithm |
| Face detection | YuNet (ONNX Runtime) | YuNet (onnxruntime-android) | Vision `VNDetectFaceRectangles` |
| Face embedding | ArcFace w600k_r50 512-d | ArcFace R50 512-d | Vision feature (falls back to pixel features) |
| Text recognition | Vision OCR | ML Kit Chinese | Vision OCR |
| Live Photos | Both containers recognised + converted | Same | Same |

### Where data lives

| What | Where |
|---|---|
| Photo source | `~/Pictures/相册` by default on Mac; changeable in Settings |
| Index and thumbnails | `~/Library/Application Support/相册小帮手/` — the folder keeps the old name so renaming the app does not lose the index: `scan-cache.json`, `hashes.json`, `faces.json`, `ocr.json`, `thumbs/`, `face_covers/` |
| Exports | `~/Pictures/相册导出/<timestamp>/`; backup zips land on the Desktop by default |
| Face database | SQLite (`~/Projects/face-arcface.db` by default) |
| Mobile | App-private directory; OCR index key `ocr.index.v1` |

On-device recognition never uploads photos or embeddings. Where exported copies are stored and shared is entirely your choice.

### Building from source

See [BUILD.md](BUILD.md) for toolchain versions, the engine-then-app build order, the packaging commands for all three platforms, and the pitfalls already hit (AGP 8 `BuildConfig`, the macOS `.app` needing the engine copied in by hand, Gradle journal locks, the APK version-code formula).

Model weights (`yunet.onnx`, `sface.onnx`, `w600k_r50.onnx`) and ONNX Runtime are not committed. Fetch them first:

```bash
./scripts/fetch-models.sh
```

### Documentation

| Document | Contents |
|---|---|
| [BUILD.md](BUILD.md) | Build environment and per-platform steps |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Modules, data flow, caches, thresholds |
| [docs/CHANGELOG.md](docs/CHANGELOG.md) | Version history |
| [docs/FIX-0.6.5-ocr-search.md](docs/FIX-0.6.5-ocr-search.md) | The three stacked root causes behind "searching text in photos returns only a few hits", plus measurements |
| [docs/FIX-cluster-cut.md](docs/FIX-cluster-cut.md) | Fixing "everyone merged into one person": the evidence behind moving the clustering cut from 0.83 to 0.45 |
| [docs/ARCHIVE.md](docs/ARCHIVE.md) | Full archive: engine, channels, performance baselines, install paths, known limits |

### Known limitations

- macOS builds are Apple Silicon only, and the installer is unsigned — right-click → Open on first launch.
- On iOS the app can only read the Photos library, not an arbitrary folder; the IPA is unsigned and needs signing.
- Face clustering is lightweight hierarchical clustering: with many people and wide pose variation it can still merge the wrong faces. The threshold is adjustable in `PHOTOCORE_CLUSTER_CUT` (`engine/src/api.cpp`, default 0.45, i.e. 0.55 similarity) and in Android's `FaceEngine.kt`.
- Moving photos from phone to computer is "export / pack + cloud drive or cable"; the app itself does no LAN transfer.
- The Android release build still uses the debug keystore — fine for personal distribution, not for store submission.
- The APK is 215 MB mostly because of the 166 MB ArcFace model.

### License

Code is MIT, see [LICENSE](LICENSE); models and third-party runtimes are covered in [NOTICE.md](NOTICE.md).

| Component | License | Notes |
|---|---|---|
| YuNet 2023mar (`yunet.onnx`) | MIT | Commercial use allowed |
| SFace 2021dec (`sface.onnx`) | Apache-2.0 | Commercial use allowed; usable as a 128-d fallback for ArcFace |
| ArcFace w600k_r50 (`w600k_r50.onnx`) | InsightFace, non-commercial | Research / personal use only; not in this repo, downloaded by script |
| ONNX Runtime | MIT | Downloaded by script |
| ML Kit / Vision | Google / Apple terms | Shipped with the system and the app |

[回到中文](#中文)
