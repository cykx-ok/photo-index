## 中文

**菜鱼照片小助手 v0.6.7（build 14）**：三端界面与后台任务体验全面升级。目录扫描、相似分析、实况扫描与批量拆分、安卓 ZIP 备份支持暂停/继续/停止；桌面扫描中断保留上一次完整索引。

- 桌面侧栏可查看活跃任务并直接暂停、继续；任务卡持续显示进度。
- 手机增加全局任务进度条，快速查看、暂停和继续后台工作。
- 手机图库搜索防抖，筛选无结果时可一键清除；照片分类与日期分组复用缓存。
- 相似照片聚类移至后台线程，重复指纹减少冗余比对。
- 安卓备份支持真正暂停 ZIP 写入，继续或取消后安全清理未完成文件。
- 人脸与文字识别均在本机运行，不用注册账号，不上传照片。

### 安装

- **macOS**：Apple Silicon，macOS 13 或更新版本。打开 DMG，将应用拖入「应用程序」。首次启动如被系统拦截，右键应用并选择「打开」。
- **Android**：Android 8 或更新版本，按设备架构下载 APK；不确定时选 arm64。APK 使用项目调试签名，不能直接提交应用商店。
- **iOS**：提供未签名 IPA，需要自行签名后安装。

照片索引和应用数据会保留；Android 更新安装时请使用与已安装版本相同的签名和架构。下载后请先确认备份可打开，再清理手机原件。

源码与编译说明：<https://github.com/cykx-ok/photo-index> · <https://github.com/cykx-ok/photo-index/blob/main/BUILD.md>

人脸识别使用的 ArcFace `w600k_r50` 模型遵循 InsightFace 的非商业许可；模型许可与应用源码许可不同，请先阅读仓库 `NOTICE.md`。

## English

**Caiyu Photo Index v0.6.7 (build 14)** improves browsing, background tasks and performance across desktop and mobile. Scanning, similarity analysis, Live Photo inspection/conversion and Android ZIP backup can be paused, resumed or stopped. Interrupted desktop scans keep the last complete index.

- macOS: Apple Silicon, macOS 13+. Open the DMG and drag the app to Applications. On first launch, use right-click → Open if Gatekeeper blocks it.
- Android: Android 8+. Choose the APK matching your CPU architecture; arm64 is the usual choice. The APK uses a debug signing key and is not for store submission.
- iOS: unsigned IPA; signing is required before installation.

Face and text recognition run on-device. No account or photo upload is required. Verify your backup before deleting originals.

The ArcFace `w600k_r50` model used for face recognition is subject to InsightFace's non-commercial terms; see `NOTICE.md` before use.
