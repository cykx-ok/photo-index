# 相册小帮手 · 完整档案

> 版本：移动端与桌面端源码 `0.6.5+11`（已安装的桌面旧包为 `0.2.0(2)`，0.6.5 桌面包见 `01-安装包/相册小帮手-macOS-0.6.5.zip`）
> 生成时间：2026-12-09　工程：`~/Projects/photo_index_app`（Flutter）+ `~/Projects/PhotoCore`（C++ 引擎）
> 本文是全部内容的单一入口：定位、架构、三端细节、引擎、数据、接口、验收证据、版本史、装机、命令、限制、文件清单。

---

## 一、这是什么

一个**纯本地**的相册整理工具：扫描你 Mac 上某个相册文件夹（或手机相册），在本地完成索引、人物聚类、相似/重复检测、文字识别、实况照片拆合、压缩导出与备份。**一张照片都不上传**，所有推理在本机跑。

它解决的具体痛点：

- 几万张照片里"找某个人"——按人脸自动分组，可起名字。
- 连拍、重复保存、微信重复存图——按感知哈希分组。
- 截图里的文字、菜单、地址——OCR 后可搜索。
- 实况照片（Live Photo / 安卓动态照片）跨平台互转。
- 相册太大装不下——按范围压缩导出 + 打包备份。

三种载体，同一套功能：**macOS 桌面版**（母版，功能最全）、**安卓版**、**iOS 版**。

---

## 二、总体架构

```
┌──────────────────────── Dart（Flutter）────────────────────────┐
│  Mac: lib/main.dart / views.dart / store.dart / scanner.dart    │
│       lib/similarity.dart / jobs.dart / motion_lab.dart         │
│  移动: lib/mobile/shell.dart / app.dart / people.dart / state…  │
└───────────────┬─────────────────────────┬──────────────────────┘
                │ 桌面：直接 dart:io      │ 移动：MethodChannel
                │ + Process 调 CLI        │ photoindex/media
      ┌─────────▼─────────┐     ┌─────────▼──────────────────────┐
      │ PhotoCore (C++)   │     │ Android: MainActivity.kt        │
      │ photocore CLI     │     │   FaceEngine.kt / JobService.kt │
      │ libphotocore.dylib│     │ iOS: AppDelegate.swift          │
      │ ORT 1.20.1 arm64  │     │   Vision / PhotoKit / UNUser…   │
      └───────────────────┘     └─────────────────────────────────┘
```

一句话：**UI 一份 Dart 写三遍适配，重活交给各平台原生**；桌面版更进一步，把重活抽成独立 C++ 进程/动态库，Flutter 只负责渲染。

### 代码规模

| 层 | 文件 | 行数 |
|---|---|---|
| 桌面 UI | `lib/main.dart` | 1183 |
| 桌面视图 | `lib/views.dart` | 2867 |
| 桌面状态/索引 | `lib/store.dart` | 2015 |
| 桌面扫描/相似/任务 | `scanner.dart` 646 / `similarity.dart` 308 / `jobs.dart` 268 | 1222 |
| 移动 Shell（含 5 个 tab） | `lib/mobile/shell.dart` | 3637 |
| 移动组件库 | `lib/mobile/app.dart` | 2257 |
| 移动通道封装 | `media_api.dart` 462 / `people.dart` 362 / `state.dart` 193 / `similar.dart` 138 / `motion.dart` 138 / `theme.dart` 61 | 1354 |
| C++ 引擎 | `api.cpp` 755 / `image.mm` 497 / `face.cpp` 354 / `main.cpp` 344 / `store.cpp` 309 / `cluster.cpp` 304 / `ocr.mm` 104 / `dhash.cpp` 9 | 2676 |

依赖极简：`flutter_localizations`、`cupertino_icons`、`material_ui`。**没有第三方图像/OCR/人脸库**——全部走系统框架和自己编译的引擎。

---

## 三、Mac 桌面版（母版）

### 3.1 形态

- 安装位置：`/Applications/相册小帮手.app`，234 MB，版本 `0.2.0 (2)`，构建于 12 月 7 日。
- 包内自带：`Contents/Resources/core/photocore`（CLI）、`libphotocore.dylib`(243 KB)、`libonnxruntime.1.20.1.dylib`(24 MB)、`models/`。
- 一次点选：首次启动问「照片所在的文件夹」，之后直接读索引秒进。

### 3.2 八个一级入口

| 入口 | 能力 |
|---|---|
| **照片** | 三列网格按日分组；年份时间轴 + 右侧滑轨跳年；全部/照片/视频/实况四档筛选；按天/平铺两种排布；多选批量；大图查看（缩放、左右滑、EXIF/地点/文件位置面板、图片内文字、在访达中显示）；实况可播放视频 |
| **人物** | 人脸聚类出人物卡（数量 + 引擎裁的 256×256 头像封面）；长按改名、隐藏截图里的人；详情页按月分段 / 只看时间顺序两种视图，全部/实况/普通三档筛选 |
| **相似** | dHash 64 位指纹 + 并查集分组；区分「完全重复」与「相似/连拍」；单张「与这张相似的照片」检索 |
| **文字** | Vision OCR 全量或按需；关键词即时本地过滤；点结果跳大图并高亮 |
| **导出** | 范围：全部 / 仅实况 / 按年份 / 按人物；长边与质量可调；实时体积预估；保留拍摄时间地点参数；可打 zip；有百度网盘上传队列（未授权，暂缓） |
| **实验室** | 实况识别（字节级 XMP/MP4 解析）；实况拆成 jpg + mp4；jpg + mp4 反向合成安卓动态照片 |
| **任务** | 六类任务（扫描/人脸/相似/OCR/缩略图/导出）统一队列，可暂停/继续/重试，显示进度、速率、剩余、内存占用 |
| **设置** | 索引信息；缩略图缓存开关与体积；清缓存；占用分析（按类型/年份/设备/地点）；主题三档；本地 zip 备份；恢复出厂 |

### 3.3 引擎怎么接的

桌面版**不走 MethodChannel**（`macos/Runner/AppDelegate.swift` 只有 13 行），全部通过 `Process.start` 调 `photocore` 的 stdin/stdout 行协议，以及 SQLite 人脸库直读：

| 调用 | 命令 | 说明 |
|---|---|---|
| OCR | `photocore ocr` | stdin 每行一个路径 → stdout `路径<TAB>文字`，`OCR_FAST=1` 切快速档 |
| 感知哈希 | `photocore hash` | 9×8 dHash，输出 16 位 hex |
| 人脸扫描 | `photocore face --root … --db … --out … --threads 6` | 行协议 `PROGRESS / CURRENT / PARTIAL / DONE / ERROR` |
| 缩略图 | `photocore thumb` | ImageIO + vImage，HEIC/WebP 都能解 |
| 导出压缩 | `photocore export` | 批量重编码 |
| 基准 | `photocore bench --root … --n 300` | 一次性出耗时分布 |

稳定性细节：父进程消失（`getppid()==1`）子进程自行退出，不留孤儿；`SIGTERM` 先落盘再退；换引擎后按文件长度+修改时间生成 `coreFingerprint`，指纹一变旧缓存全部作废，避免"旧特征配新模型"的错乱。

### 3.4 实测数字（Mac，M 系列芯片）

| 场景 | 数字 |
|---|---|
| 冷启动到列表可见 | ≈1.0 s（`Fully drawn +1s16ms`） |
| 缩略图缓存 | 18 895 个文件，默认自动生成 |
| OCR 全量 | 7.2 MB 结果文件（`ocr.json`） |
| 索引规模 | `scan-cache.json` 7.2 MB、`faces.json` 261 KB、`hashes.json` 1.9 MB、人脸库 SQLite 29 MB |
| 数据目录总占用 | 828 MB（`~/Library/Application Support/相册小帮手`） |

---

## 四、PhotoCore：本地引擎（C++）

一个进程集齐原来三套脚本（Swift OCR 助手 + Swift 哈希助手 + Python 人脸导出）的能力，是"Mac 与手机同源"的关键。

| 能力 | 实现 | 授权/体积 |
|---|---|---|
| 图片解码 / 缩略图 | ImageIO + Accelerate vImage，支持 JPEG/PNG/HEIC/WebP | 系统框架，体积 0 |
| 相似度哈希 | 9×8 dHash（64 位） | 自己实现，9 行 |
| 人脸检测 | **YuNet 2023mar**（ONNX），输入 640×640 BGR，0–255 不做均值归一化 | MIT，可商用 |
| 人脸特征 | **ArcFace w600k_r50**（ONNX），Umeyama 五点对齐 112×112，512 维 L2 归一化；缺模型时回退 **SFace**（128 维） | Apache 2.0 |
| 人物聚类 | 增量聚类 + 中心合并 + 全量重分配，余弦距离阈值 0.65 | 移植自 `core/face.py` |
| 文字识别 | Vision `VNRecognizeTextRequest`，中英，精确/快速两档 | 系统框架 |
| 人脸索引 | SQLite（系统库） | — |
| 推理运行时 | onnxruntime-osx-arm64 1.20.1 | 24 MB dylib |

构建：`cmake -G Ninja -DCMAKE_BUILD_TYPE=Release`，产物 `build/photocore`（63 KB）与 `libphotocore.dylib`。C API 在 `include/photocore.h`（`pc_create / pc_hash_many / pc_face_scan / pc_ocr_one / pc_destroy`），本来留给 Flutter FFI 直连，现网走的是 CLI 路线。

模型文件：`models/yunet.onnx`、`models/w600k_r50.onnx`、`models/sface.onnx`（共 166 MB 量级，**不进安装包**，靠一次导入脚本放置）。

---

## 五、功能矩阵：三端对照

| 模块 | 能力 | Mac | iOS | 安卓 |
|---|---|---|---|---|
| 照片 | 按日网格 / 年份滑轨 / 四档筛选 | ✅ | ✅ | ✅ |
| 照片 | 多选批量 | ✅ | ✅ | ✅ |
| 照片 | 大图缩放、EXIF/GPS 面板 | ✅ | ✅ | ✅ |
| 照片 | 实况播放 | ✅ | ✅ | ✅ |
| 人物 | YuNet + ArcFace 同源聚类 | ✅ | ✅（回退 CIDetector） | ✅ |
| 人物 | 改名 / 隐藏截图人物 | ✅ | ✅ | ✅ |
| 人物 | 详情月分段 / 时间顺序 | ✅ | ✅ | ✅ |
| 人物 | 全部/实况/普通筛选 | ✅ | ✅ | ✅ |
| 相似 | 完全重复 vs 相似分组 | ✅ | ✅ | ✅ |
| 相似 | 单张相似检索 | ✅ | ✅ | ✅ |
| 文字 | OCR + 关键词搜索 | ✅ | ✅ | ✅（ML Kit） |
| 实况 | 识别 / 拆分 / 合成 | ✅ | ✅ | ✅ |
| 导出 | 压缩副本 + 范围 + 预估 + zip | ✅ | ✅ | ✅ |
| 备份 | 本地 zip 打包 | ✅ | ✅ | ✅ |
| 设置 | 占用分析 / 主题三档 / 清缓存 | ✅ | ✅ | ✅ |
| 任务 | 后台进度 + 完成通知 | ✅（进程内） | ✅（本地通知） | ✅（前台服务通知） |
| 分发 | 安装包 | .app | 未签名 IPA | APK |

---

## 六、iOS 实现细节（v0.6.4）

### 6.1 通道

`AppDelegate.swift` 约 950 行，注册点从 `didFinishLaunchingWithOptions` 挪到 `didInitializeImplicitFlutterEngine`（新版 Flutter 走 UIScene + implicit engine，前者拿不到 window）。27 个方法：`query / thumb / thumbs / readBytes / tailBytes / saveBytes / compress / compressTo / export / exif / ocr / faces / faceStatus / faceFlush / motionVideo / open / openPath / openSettings / permissions / requestPermission / jobNotify / notifyStatus / requestNotify / kv / kvGet / kvSet / backupZip / cacheInfo / clearCacheFiles / clearCacheKind`。

### 6.2 三层坑与修法

| 坑 | 表现 | 修法 |
|---|---|---|
| 注册时机 | 通道整段没执行，首屏永远转圈 | `engineBridge.pluginRegistry.registrar(forPlugin:)` 拿 messenger |
| 回包线程 | 11 处 `io.async` 在自建队列上回调 `FlutterResult`，Dart Future 永不完成 | 统一 `bg(_ reply:_ work:)`：工作队列干活，`DispatchQueue.main.async` 回包 |
| 数据格式 | Swift 返回逗号分隔 String，Dart 只认 `Float64List`/`List` | Dart 加 String 分支 split 解析 |

### 6.3 模拟器能力边界（实测结论，可用于后续判断）

| 能力 | 模拟器 | 结论 |
|---|---|---|
| Vision 人脸检测 | ❌ `Could not create inference context` | 回退 **CIDetector**（7 张图出 10 张脸） |
| Vision featurePrint | ❌ `Failed to create espresso context` | 回退 **16×16 灰度像素指纹**（去均值 + L2 归一化） |
| Vision OCR | ✅ | 直接用，28/35 张有文字 |
| 真机 Vision | 未验证 | 代码路径保留，优先走 Vision |

### 6.4 后台与通知

- 借时：`beginBackgroundTask`，实测约 **30 秒**（19:13:51 begin → 19:14:21 expired，期间 OCR 15/35 → 18/35）。
- 进度通知：`pi.job` 通道，`UNNotificationInterruptionLevel.passive`，每 5 张静默原位更新。
- 完成通知：`pi.job.done`，`.active` + 默认声音，做完顺带打 `getDeliveredNotifications` 日志核对。
- 授权：`requestAuthorization` 加 `.provisional`（不弹窗静默投递）；只在 `.notDetermined` 或强制时才请求，修掉"每次启动弹允许完全访问"。
- 设置页新增「通知」行：已允许 / 已允许（静默）/ 已关闭 · 点这里去开，点击跳系统设置。

### 6.5 落盘

`Documents/实况/`、`Documents/备份/`、`Documents/导出/`。Info.plist 已开 `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`，可直接在「文件」App 里看产物。

---

## 七、安卓实现细节（v0.6.4）

- 通道 28 个方法（比 iOS 多 `share`、`face`，少 `compressTo/notifyStatus/openSettings`）。
- OCR 用 **ML Kit** 中文识别；人脸走 `FaceEngine.kt`（ORT + YuNet + R50，intra=2 × 4 路并发）。
- 后台任务用**前台服务**（`JobService.kt`），双通道：
  - `job_progress_v2`（IMPORTANCE_DEFAULT，`FOREGROUND_SERVICE_IMMEDIATE`，category=progress）——状态栏常驻，切后台可见。
  - `job_done`（IMPORTANCE_HIGH）——完成/失败弹一条结果通知。
  - 旧的 `job_progress` 通道建了即删（channel 建后不可改，只能换新 ID）。
- 5 个叠加问题（本轮全修）：LOW 通道被国产 ROM 折叠 / channel 不可改 / Android 12+ 通知默认压 10 秒 / 「打包本地备份」没接 `jobStart` / `jobEnd` 只 stop 不给结果。
- 完成通知在 Activity 里 `postDone` 再 `stopService`，避开 `startForegroundService` 5 秒 ANR。

---

## 八、数据与存储

### Mac

`~/Library/Application Support/相册小帮手/`

| 文件 | 大小 | 作用 |
|---|---|---|
| `scan-cache.json` | 7.2 MB | 扫描索引（路径、类型、时间、EXIF、实况标记） |
| `faces.json` | 261 KB | 人物分组结果（组 id、文件列表、封面路径） |
| `hashes.json` | 1.9 MB | 64 位 dHash |
| `ocr.json` | 7.2 MB | 文字识别结果 |
| `thumbs/` | 18 895 个 | 缩略图 LRU 缓存 |
| `face_covers/` | 165 个 | 256×256 人物头像 |
| `video_meta.json` | 57 KB | 视频时长/首帧 |
| `settings.json` / `jobs.json` / `cloud_upload_queue.json` | 小 | 设置、任务断点、上传队列 |

人脸向量另存 SQLite：`~/Projects/face-arcface.db`（29 MB，当前）；历史库 `face-sface.db`（6.1 MB）、`face-index.db`（51 MB）保留未删。

### 移动

- iOS：`Documents/{实况,备份,导出}` + `Library/Application Support` 下索引；人脸缓存 `face_cache.json`。
- 安卓：`/data/data/com.photoindex.photo_index_app/files/`（`face_cache.json`、`kv.json` 等）。

---

## 九、接口契约（MethodChannel `photoindex/media`）

| 方法 | 入参 | 出参 | 三端 |
|---|---|---|---|
| `permissions` / `requestPermission` | — | Map（相册授权状态） | 全 |
| `query` | 分页/筛选 | 照片列表（id、路径、时间、类型、实况标记） | 全 |
| `thumb` / `thumbs` / `readBytes` / `tailBytes` | id / 路径 | 字节 | 全 |
| `saveBytes` / `compress` / `compressTo` | 字节+目标 | 落盘路径 / 体积 | iOS 有 compressTo |
| `export` | 范围+长边+质量 | 产物列表 | 全 |
| `backupZip` | 目录 | zip 路径 + 文件数 + 体积 | 全 |
| `ocr` | 路径 | `{text, blocks}` | 全 |
| `faces` / `faceFlush` / `faceStatus` | 路径/缓存 | 分组 + 状态（含 `pixel` 字段标识回退模式） | 全 |
| `motionVideo` | 实况 id | mp4 路径 | 全 |
| `exif` | 路径 | EXIF Map | 全 |
| `kv` / `kvGet` / `kvSet` | 键值 | 值 | 全 |
| `jobNotify` | 标题/文案/进度/完成标记 | — | 全 |
| `notifyStatus` / `openSettings` / `requestNotify` | — | 状态字符串 / 跳转 | iOS |
| `open` / `openPath` / `share` | 路径/地址 | bool | 全（share 仅安卓） |
| `cacheInfo` / `clearCacheFiles` / `clearCacheKind` | 类型 | 体积 / 清理结果 | 全 |

---

## 十、验收证据

### 截图（`03-截图/0.6.4/`，8 张）

| 文件 | 证明什么 |
|---|---|
| `01-切到后台-状态栏有图标.png` | 安卓任务在后台时状态栏出现进度图标 |
| `02-通知栏常驻进度.png` | 通知栏「识别文字 20/38 · 53%」 |
| `03-做完弹提示.png` | 完成通知「完成 · 认出 37 张」 |
| `04-备份完成提示.png` | 备份「41 个文件 34.5 MB」 |
| `05-人脸任务后台进度.png` | 人脸任务同样走通知 |
| `ios-01-任务面板.png` | iOS 任务面板与进度 |
| `ios-02-切后台回来接着跑.png` | 切到设置 App 再回来，任务停在 18/35 且列表 18 条 |
| `ios-03-设置-通知状态.png` | 设置页「通知」行状态显示 |

### 录屏（`04-演示视频/iOS-人物页-扫描到详情.mp4`）

30 秒、1080×2400：人物页开始扫描 → 出人物卡 → 自动进第一个人详情（2 张照片、按 2026 年 12 月分段）。

### 数字级验证汇总

| 项 | 数字 | 环境 |
|---|---|---|
| iOS 首页出图 | 35 张 | iPhone 16 Pro 模拟器 / iOS 27.2 |
| iOS 人物 | 10 张脸 / 2 位 | 同上（CIDetector 回退） |
| iOS 文字 | 28 / 35 | 同上（Vision OCR） |
| iOS 后台借时 | ≈30 s，OCR 15→18 张 | 同上 |
| 安卓识别完成 | 37 张 | AVD px34 / Android 14 |
| 安卓备份 | 41 个文件 34.5 MB | 同上 |
| 安卓通知 | `id=1001 channel=job_progress_v2 importance=3 category=progress isForeground=true` | `dumpsys notification` |
| 人脸并发 A/B | 3.3 s → 2.3 s（ORT intra=2 × 4 路，35 张 / 22 脸） | px34 |
| 人脸二次（全缓存） | 0.1 s，0 次推理 | px34 |
| OCR 30 张 | 29 成功，约 40 s | px34 |
| 引擎同源校验 | 22 张脸逐维余弦中位 0.9966，17/22 ≥ 0.99；聚类 5 张文件级一致 | Mac vs 安卓 |
| 聚类耗时 | 22 张脸 < 50 ms | px34 |

---

## 十一、版本时间线

**桌面版（母版）**：0.1.x 骨架 → 0.2.0（已安装，12 月 7 日）→ 之后源码持续演进到与移动端同号 0.6.4（未重新打包安装）。

| 版本 | 主要内容 |
|---|---|
| 0.3.0 | 六标签骨架、年份滑轨、导出、备份 |
| 0.4.0 | 人脸引擎同源校验；特征缓存；模型缺失引导 |
| 0.5.0 | 人脸并发 3.3→2.3 s；人物命名持久化；隐藏截图人物 |
| 0.6.0 | 安卓五标签建成；实况实验室；任务页与暂停/继续 |
| 0.6.1 | 人物详情时间轴、导出范围与预估、相似分组、主题三档、占用分析、EXIF 面板 |
| 0.6.2 | 实况打通（识别/拆分/合成/播放）；iOS 通道补齐；顶栏收口 |
| 0.6.3 | iOS 真正跑起来（三层坑修复 + 模拟器回退 + 数字级验收） |
| 0.6.4 | 后台任务与通知（安卓前台服务双通道 / iOS 借时 + 分级通知 + 临时授权） |
| 0.6.5 | 图中文字搜索修复（三处根因）+ 全平台调试代码清理，见 `0.6.5-图中文字搜索修复.md` |

**累计 34 项任务**，从「启动即用索引」「相似度移出主线程」到「512 维 ArcFace A/B 评测」「人脸封面按质量裁切」「实况跨平台互转」，均在任务清单里留有完成记录。

---

## 十二、装机

### 安卓（已完成）

`相册小帮手-android-v0.6.4-arm64.apk`（215 MB）——传到手机点安装，或 `adb install -r`。首次进入授予相册/通知权限；国产 ROM 建议把「电池优化」设为不限制，否则后台任务可能被折叠。

### iOS（卡在签名）

现状：本机 `security find-identity` **0 valid identities**、无描述文件、未连真机、无 `Simulator.app`，所以只能产出未签名 IPA。

| 路径 | 花费 | 有效期 | 维护 |
|---|---|---|---|
| A 免费 Apple ID（个人团队） | 0 | 7 天 | 每 7 天插线点一次 Run；覆盖安装，数据不丢 |
| B 开发者账号 + Ad Hoc | $99/年 | 1 年 | 登记对方 UDID 一次，之后基本不用管 |
| C TrollStore 永久免签 | 0 | 永久 | 仅 iOS 14.0–16.6.1 或 17.0 整；17.0.1 以上无方案（越狱同样无解） |

A 的操作：手机开开发者模式并重启 → 插线信任电脑 → Xcode 登录 Apple ID → 打开 `ios/Runner.xcworkspace` 选 Team、改唯一 Bundle ID → 选设备点 ▶ → 手机「VPN 与设备管理」里信任。

---

## 十三、构建 / 调试 / 恢复

```bash
source ~/Projects/.env-photo-tool     # JAVA_HOME / ANDROID_HOME / flutter(3.50.2, Dart 3.14.2)

# 安卓
cd ~/Projects/photo_index_app
flutter build apk --release -t lib/main_mobile.dart --split-per-abi

# iOS 未签名
flutter build ios --release --no-codesign -t lib/main_mobile.dart
mkdir -p /tmp/ipa/Payload && cp -R build/ios/iphoneos/Runner.app /tmp/ipa/Payload/
cd /tmp/ipa && zip -qry 相册小帮手-ios.ipa Payload

# iOS 模拟器（无窗口）
flutter build ios --debug --simulator -t lib/main_mobile.dart
xcrun simctl install A74DE0E0-C426-4830-B855-9F72FFCE5FCD build/ios/iphonesimulator/Runner.app
xcrun simctl launch A74DE0E0-C426-4830-B855-9F72FFCE5FCD com.photoindex.photoIndexApp
xcrun simctl io A74DE0E0-C426-4830-B855-9F72FFCE5FCD screenshot /tmp/x.png

# 引擎
cd ~/Projects/PhotoCore && .tools/bin/cmake --build build
```

自动化开关（无 GUI 时驱动页面）：`--dart-define=START_TAB=n`、`--dart-define=AUTORUN=people|similar|ocr|lab|lab_split|people_detail|backup`、`--dart-define=AUTO_OPEN=viewer`。

安卓回归：AVD `px34`（1080×2400 / API 34），`adb -s emulator-5554` 显式指定设备；媒体入库靠 `content call --uri content://media --method scan_volume`。

日志：iOS `xcrun simctl spawn <UDID> log show --last 60s --predicate 'process == "Runner"'`（过滤 `PI/`）；安卓 `dumpsys notification --noredact | grep -A16 "pkg=com.photoindex"`。

---

## 十四、已知限制与待办

1. iOS 真机路径（Vision 人脸 + featurePrint）只验证到能编译，从未在真机跑；模拟器上的 CIDetector / 像素指纹阈值（cut 0.66 / minSize 2 / expand 0.52）未经真机标定。
2. iOS 后台仅约 30 秒借时，整批几十张跑不完；要做完需 `BGProcessingTask` + 后台标识。
3. 安卓后台依赖 ROM 通知策略，未加电池白名单仍可能被折叠。
4. iOS 人脸不做真机 Vision 时会明显慢于安卓（像素指纹是兜底，不是最优）。
5. 百度网盘上传仍未授权（连接器 not_ready），队列文件 `cloud_upload_queue.json` 已在等。
6. 桌面版安装包还是 0.2.0，源码已到 0.6.4，重新编译即可覆盖。
7. 模型 166 MB 不进安装包，新机器需先导入模型；缺模型时会显示目录、文件名与重检入口。

---

## 十五、文件清单

**交付目录**：`~/DoubaoWork/chats/2026-12-08/new-chat/`（已按类别分目录，见同目录 `README.md`）

| 文件 | 大小 | 说明 |
|---|---|---|
| `01-安装包/相册小帮手-android-v0.6.5-arm64.apk` | 215 MB | SHA-256 `1663cb9f7949…` |
| `01-安装包/相册小帮手-ios-0.6.5-unsigned.ipa` | 7.2 MB | SHA-256 `7249ece246ae…`；0.6.5/11；最低 iOS 15.0 |
| `01-安装包/相册小帮手-macOS-0.6.5.zip` | 177 MB | SHA-256 `a00e7ced3b85…`；含引擎与模型 |
| `02-文档/相册小帮手-完整档案.md` | 本文 | 全部细节 |
| `交付总览-0.6.4.md` | — | 简版交付说明 |
| `相册小帮手-总览与改造计划.md` | 32 KB | 14 节改造记录（第 1 节功能矩阵、第 3 节性能基线） |
| `阶段性交接说明.md` | 59 KB | 过程级交接 |
| `多平台方案调研.md` / `人脸聚类与引擎实验室.md` | 9.6 KB / 19 KB | 早期选型与引擎实验记录 |
| `03-截图/0.6.4/` | 8 张 | 验收截图 |
| `04-演示视频/iOS-人物页-扫描到详情.mp4` | 2.1 MB | 30 秒录屏 |

**源码**：`~/Projects/photo_index_app`（Flutter，安卓/iOS/macOS 三工程）、`~/Projects/PhotoCore`（C++ 引擎 + models）。
**旧版本包**：已移入废纸篓 `~/.Trash/相册小帮手-旧版本-20261209/`（13 个包 + 两套旧截图，约 900 MB，清空废纸篓可释放）。
