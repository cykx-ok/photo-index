# 🐟 菜鱼照片小助手 · Photo Index

**手机空间不够了，照片又舍不得删？把照片和视频搬到电脑，实况还能动，找人、搜字也一样方便。**

- **安卓原样备份**：一键把照片和视频打包成 ZIP。把备份转到电脑或移动硬盘，解压确认文件完整后，再清理手机，腾出空间。
- **实况照片不用手动配对**：自动识别安卓动态照片和苹果 Live Photo，支持播放和格式互转，换手机也能留住按下快门前后的那几秒。
- **人脸聚类**：自动把同一个人的照片归到一起。想看孩子从小到大的照片，点开头像就能按时间翻。
- **文字识别（OCR）**：票根、菜单、聊天截图里的字都能搜。只记得一个店名，也能找回那张照片。

人脸和文字识别都在本机完成，不用注册账号，也不用把相册上传到云端。

[![版本](https://img.shields.io/github/v/release/cykx-ok/photo-index?label=release&color=168078)](https://github.com/cykx-ok/photo-index/releases)
[![平台](https://img.shields.io/badge/macOS%20%C2%B7%20Android%20%C2%B7%20iOS-10334c)](#下载)
[![许可](https://img.shields.io/github/license/cykx-ok/photo-index?color=168078)](LICENSE)

[下载安装](#下载) · [昼夜预览](#昼夜预览) · [快速上手](#快速上手) · [数据存放](#数据放在哪) · [源码构建](BUILD.md) · [English](#english)

![菜鱼桌面版：按天浏览、平铺、按文件名搜索山野、打开大图、切换白天主题](screenshots/demo.gif)

> **v0.6.5 三端安装包已于 2026-12-14 重新打包**：macOS / Android / iOS 下载到的都是新版「菜鱼照片小助手」，深海 / 白天双主题、新的导航与搜索、预览翻页快捷键。沿用原索引目录（`~/Library/Application Support/相册小帮手/`），升级不会重建索引。

[项目文章：用票根上的几个字，找回去年的照片](https://cykx-ok.github.io/posts/7/) · [博客项目页](https://cykx-ok.github.io/#projects)

## 下载

**v0.6.5** · 2026-12-10 · [全部版本与更新说明](https://github.com/cykx-ok/photo-index/releases)

| 平台 | 下载 | 大小 | 系统要求 |
|---|---|---|---|
| **macOS** | [photo-index-macos-v0.6.5.dmg](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-macos-v0.6.5.dmg) · [zip 备选](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-macos-v0.6.5.zip) | 183 MB / 178 MB | macOS 13+，Apple Silicon（M1 及以后） |
| **Android** | [photo-index-android-arm64-v0.6.5.apk](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-android-arm64-v0.6.5.apk) | 215 MB | Android 8.0+，arm64 机型 |
| **iOS** | [photo-index-ios-v0.6.5-unsigned.ipa](https://github.com/cykx-ok/photo-index/releases/download/v0.6.5/photo-index-ios-v0.6.5-unsigned.ipa) | 7.8 MB | iOS 15+，需自行签名 |

安装：

1. **macOS** —— 打开 dmg，把「菜鱼照片小助手」拖进「应用程序」。第一次启动被系统拦下时，在应用图标上**右键 → 打开**，之后正常双击即可。
2. **Android** —— 打开 APK，按系统提示确认安装。
3. **iOS** —— IPA 需自行签名，也可以按 [BUILD.md](BUILD.md) 编译。

## 昼夜预览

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

## 快速上手

1. **先浏览**：Mac 选择照片目录，手机选择允许访问的照片。首次扫描耗时取决于数量和设备，之后可复用本地索引。
2. **找票根或截图**：在「图中文字」中启动识别，完成后搜索地名或店名。只想按文件名找图，用照片页搜索框即可。
3. **整理连拍**：在「相似」中逐组比对，确认清晰度和实况内容后再决定保留哪张。
4. **搬到电脑**：导出后通过数据线或自选存储服务转移。需要保留实况时，记得同时备份配对的视频；核验副本后再清理手机。

## English

Running out of phone storage? Back up original photos and videos to a ZIP on Android, transfer it to your computer and verify the files before freeing up space. Photo Index recognizes and converts Android Motion Photos and Apple Live Photos. On-device face clustering and OCR let you find people and search text in photos without a cloud account.

The Deep Sea and Daylight themes shown here are available in [source builds](BUILD.md). The [v0.6.5 downloads](https://github.com/cykx-ok/photo-index/releases/tag/v0.6.5) still use the previous name and interface.

## 功能

| 功能 | 说明 |
|---|---|
| 时间轴浏览 | 年 / 月 / 日分组、网格与列表两种密度、原图与信息面板、视频首帧预览 |
| 相似照片 | 9×8 dHash（64 位）分桶 + 汉明距离聚类，把连拍、重复保存、截图副本归到一组 |
| 图中文字搜索 | 离线 OCR，结果持久化；多词 AND、命中片段裁切与高亮 |
| 人脸找人 | YuNet 检测 → ArcFace R50 512 维特征 → 平均链接聚类（相似度 0.55）；人物命名、隐藏、按时间轴看某个人的照片 |
| 实况照片 | 识别 iOS / Android 两种实况封装，实况 ↔ 动态照片互转 |
| 空间治理 | 占用分析（类型 / 年份 / 月份 / 设备 / 地点）、缩略图缓存统计、按组清理、导出压缩、本地备份 zip |
| 索引维护 | 复用本地缓存，支持清空缓存和重建索引 |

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
| 索引与缩略图 | `~/Library/Application Support/相册小帮手/`（目录名沿用旧称，不会因为改名丢索引：`scan-cache.json`、`hashes.json`、`faces.json`、`ocr.json`、`thumbs/`、`face_covers/`） |
| 导出副本 | `~/Pictures/相册导出/<时间>/`，备份 zip 默认落在桌面 |
| 人脸库 | SQLite（默认 `~/Projects/face-arcface.db`） |
| 移动端 | 应用私有目录，OCR 索引键 `ocr.index.v1` |

本地识别不会自动上传照片或特征。导出副本由你选择保存和分享的位置。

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
