## 中文

**菜鱼照片小助手 v0.6.15（build 23）**：在人脸聚类更准、文字识别更快、看图不黑屏的基础上，继续打磨界面动效。

- **动效打磨**：桌面网格缩略图悬停时轻微放大反馈；打开/关闭大图使用淡入 + 轻微缩放过渡；侧栏切换内容区 180 ms 淡入上移；原图加载完成后淡入。

- **人脸聚类**：修复平均链接聚类的过期堆条目导致同一个人被拆成多组的问题；ArcFace R50（512 维）距离阈值统一为 **0.865**（Mac 与 Android），真实相册前两位人物由 1,185 / 349 变为 1,608 / 486。
- **图中文字识别提速**：截图精确模式 1280 → 1024、照片快速模式 1024 → 640；每个识别进程改为单线程并降低优先级，吞吐持平、线程数减半，识别时看图不再卡。
- **看图优先**：大图预览先显示缓存缩略图，原图按屏幕宽度解码并淡入；信息面板与横向小图改用缩略图；网格占位改为柔和底色，不再黑屏；自动预取相邻两张缩略图。
- **文档**：同步更新任务耗时文案、README 与架构文档的阈值说明。

### 安装

- **macOS**：Apple Silicon，macOS 13 或更新版本。打开 DMG，将应用拖入「应用程序」。首次启动如被系统拦截，右键应用并选择「打开」。
- **Android**：Android 8 或更新版本，按设备架构下载 APK；不确定时选 arm64。APK 使用项目调试签名，不能直接提交应用商店。
- **iOS**：提供未签名 IPA，需要自行签名后安装。

照片索引和应用数据会保留；Android 更新安装时请使用与已安装版本相同的签名和架构。下载后请先确认备份可打开，再清理手机原件。

源码与编译说明：<https://github.com/cykx-ok/photo-index> · <https://github.com/cykx-ok/photo-index/blob/main/BUILD.md>

人脸识别使用的 ArcFace `w600k_r50` 模型遵循 InsightFace 的非商业许可；模型许可与应用源码许可不同，请先阅读仓库 `NOTICE.md`。

## English

**Caiyu Photo Index v0.6.15 (build 23)** builds on better face grouping, faster OCR and non-black image loading with another pass of UI motion polish.

- **Motion polish**: desktop grid thumbnails gently scale on hover; opening and closing the viewer fades and scales in; section switches use a 180 ms fade-and-rise; full images fade in once decoded.

- **Face clustering**: fixed stale heap entries in average-link clustering that split one person into several groups; the ArcFace R50 (512-d) distance threshold is now **0.865** across macOS and Android, taking the two largest people in a real library from 1,185 / 349 to 1,608 / 486 photos.
- **Faster OCR**: screenshot accuracy mode 1280 → 1024 and photo fast mode 1024 → 640; each recognizer process runs single-threaded at lower priority for the same throughput with half the threads, so browsing stays smooth while OCR runs.
- **Images first**: the viewer shows the cached thumbnail immediately while the full image decodes at screen width and fades in; the info panel and filmstrip use thumbnails; grid placeholders use a soft surface color instead of black; adjacent thumbnails are prefetched.
- **Docs**: task duration copy, README and architecture threshold notes updated.

### Install

- **macOS**: Apple Silicon, macOS 13 or later. Open the DMG and drag the app into Applications; right-click → Open if Gatekeeper blocks the first launch.
- **Android**: Android 8 or later. Pick the APK matching your device ABI (arm64 if unsure). APKs use the project debug signing key and are not store-ready.
- **iOS**: unsigned IPA; sign it yourself before installing.

Library indexes and app data are preserved. On Android, update with the same signing key and ABI. Verify your backup opens before deleting originals from your phone.

Source and build instructions: <https://github.com/cykx-ok/photo-index> · <https://github.com/cykx-ok/photo-index/blob/main/BUILD.md>

The ArcFace `w600k_r50` model follows InsightFace's non-commercial license, which differs from the app source license; see `NOTICE.md`.
