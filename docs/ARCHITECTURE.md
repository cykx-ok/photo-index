# 架构

## 分层

```
┌─────────────────────────────────────────────────────────┐
│ Flutter UI（lib/，桌面与移动共用组件与状态模型）            │
├──────────────┬──────────────────────┬───────────────────┤
│ macOS        │ Android              │ iOS               │
│ dart:ffi /   │ MethodChannel        │ MethodChannel     │
│ Process 调   │ + Kotlin FaceEngine  │ + Swift Vision    │
│ PhotoCore    │ + ML Kit OCR         │                   │
├──────────────┴──────────────────────┴───────────────────┤
│ 本地数据：scan-cache / hashes.json / faces.json / ocr.json│
│           thumbs/ · face_covers/ · SQLite 人脸库          │
└─────────────────────────────────────────────────────────┘
```

## 桌面端（母版）

`lib/main.dart` 起 `AppState`（`lib/store.dart`）与 `JobManager`（`lib/jobs.dart`）。一次扫描的流水线：

1. **枚举**：从根目录（默认 `~/Pictures/相册`）递归取图片与视频，读 EXIF（时间、设备、地点、朝向）、识别 Live Photo 配对。
2. **缩略图**：`photocore thumb` 批量出 300px 小图到 `thumbs/`，按需补齐。
3. **相似**：`photocore hash` 走 stdin/stdout 行协议，每行「路径<TAB>16 位 hex」；UI 侧按汉明距离分桶成组。
4. **人脸**：`photocore face` 输出 `PROGRESS / CURRENT / PARTIAL / DONE` 行协议，UI 把中间结果写 `faces.json`；SQLite 里存 512 维特征做增量。
5. **文字**：`photocore ocr` 输出「路径<TAB>文字」，结果合并进 `ocr.json`。

引擎是独立进程（`Process.start`），父进程消失（`getppid()==1`）时自行退出，不留后台残留；`SIGTERM` 先落盘再退。

## 引擎（C++，`engine/`）

约 2,700 行，单库 `libphotocore.dylib` + 一个 CLI `photocore`：

| 文件 | 行数 | 职责 |
|---|---|---|
| `src/api.cpp` | 755 | C API：`pc_create / pc_hash_many / pc_face_scan / pc_ocr_one / pc_destroy` |
| `src/image.mm` | 497 | ImageIO 解码、vImage 缩放、取像素给 dHash |
| `src/face.cpp` | 354 | YuNet 检测 + 五点对齐 + ArcFace/SFace 推理 |
| `src/main.cpp` | 344 | CLI 子命令与行协议 |
| `src/store.cpp` | 309 | SQLite 人脸索引 |
| `src/cluster.cpp` | 304 | 增量聚类、中心合并、全量重分配 |
| `src/ocr.mm` | 104 | Vision `VNRecognizeTextRequest` |
| `src/dhash.cpp` | 9 | 9×8 dHash（64 位） |

并发模型：ONNX Runtime `intra_op = 2`，外层 4 路并行，35 张照片 22 张脸从 3.3 s 降到 2.3 s；全缓存二次扫描 0.1 s、0 次推理。

## 移动端

`lib/main_mobile.dart` → `MobileShellApp`（`lib/mobile/`）：

- `shell.dart`：五个标签（照片 / 人物 / 相似 / 文字 / 实况）+ 设置；OCR 状态与持久化都在这里。
- `people.dart`：人物列表与详情、命名、隐藏。
- `similar.dart`：相似分组。
- `motion.dart`：实况实验室（识别 / 拆分 / 合成）。
- `state.dart`、`media_api.dart`：MediaStore / PhotoKit 访问，统一走 MethodChannel `photoindex/media`。

通道契约（`photoindex/media`）主要方法：`listMedia`、`thumb`、`origin`、`exif`、`hashBatch`、`faceScan`、`ocrBatch`、`motionInfo`、`motionSplit`、`motionCompose`、`exportBatch`。移动端人脸在安卓走 Kotlin `FaceEngine`（ONNX Runtime Android），iOS 走 Vision；OCR 安卓用 ML Kit、iOS 用 Vision。

## 聚类参数

余弦距离阈值 0.65 为基准；移动端为适配不同特征来源各有一套阈值（`cut / minSize / expand / margin`）：

| 场景 | cut | minSize | expand | margin |
|---|---|---|---|---|
| 安卓 / Mac（ArcFace R50 512 维） | 0.865 | 3 | 0.50 | 0.10 |
| iOS Vision 特征 | 0.66 | 2 | 0.52 | 0.05 |
| iOS 像素回退 | 0.30 | 2 | 0.25 | 0.05 |

「只保留出现 ≥3 次的人」是为了压掉偶发人脸；照片少的时候人物页为空是预期行为。

## 缓存与落盘

| 文件 / 目录 | 内容 | 规模参考（13k 张） |
|---|---|---|
| `scan-cache.json` | 文件清单与元信息 | 7.2 MB |
| `hashes.json` | dHash | 1.9 MB |
| `faces.json` | 人脸框、特征、人物归属 | 261 KB |
| `ocr.json` | 每张图的识别文本 | 7.2 MB |
| `thumbs/` | 300px 缩略图 | 18,895 个 |
| `face_covers/` | 人物封面裁图 | 165 个 |
| `video_meta.json` | 视频时长、首帧信息 | 57 KB |
| `face-arcface.db` | SQLite 人脸库 | 29 MB |

引擎指纹 = 可执行文件「长度-修改时间」。打包 macOS `.app` 后如果引擎 mtime 变了，旧缓存会被判失效而触发全量重扫，所以 BUILD.md 里强调 `touch -r` 对齐时间。

## 为什么是「进程 + 行协议」而不是全 FFI

C API 是给 `dart:ffi` 用的，但长任务（人脸、OCR）用独立进程更省事：崩溃不影响 UI、可以被 `kill`、天然支持进度回传与「父进程消失就退出」。移动端没有进程可开，就退化成 Kotlin/Swift 的直接调用 + 平台 OCR。
