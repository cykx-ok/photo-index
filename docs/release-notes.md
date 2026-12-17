## 中文

**菜鱼照片小助手 v0.6.16（build 24）**：修复人脸分析或其它后台任务刷新时，点击查看人物/照片容易串到别人、别张照片的问题。

- **分析中不串台**：人物编号跨轮稳定继承（上一轮的重叠簇沿用原号，新人物才拿新号）；头像换新文件名避免缓存旧脸；名字、隐藏设置和封面始终跟着同一个人。
- **点到哪张看哪张**：人物网格、人物详情、相似组、文字结果、按天视图和照片网格全部加上稳定 key，并以人物编号 / 图片路径实时解析最新数据，列表刷新重排时不会误开别的条目。
- **细节**：人物详情打开期间称呼保持进入时的顺序编号（改过名字则实时跟新名字）；旧头像在新索引替换成功后才清理，刷新时不闪断。
- **验证**：真实图库连续两轮聚类 + 中途一次 PARTIAL 快照，人物编号、成员、封面完全一致；最前面两位仍是 1,608 / 486 张人脸（1,511 / 474 张照片）。

### 安装

- **macOS**：Apple Silicon，macOS 13 或更新版本。打开 DMG，将应用拖入「应用程序」。首次启动如被系统拦截，右键应用并选择「打开」。
- **Android**：Android 8 或更新版本，按设备架构下载 APK；不确定时选 arm64。APK 使用项目调试签名，不能直接提交应用商店。
- **iOS**：提供未签名 IPA，需要自行签名后安装。

照片索引和应用数据会保留；Android 更新安装时请使用与已安装版本相同的签名和架构。下载后请先确认备份可打开，再清理手机原件。

源码与编译说明：<https://github.com/cykx-ok/photo-index> · <https://github.com/cykx-ok/photo-index/blob/main/BUILD.md>

人脸识别使用的 ArcFace `w600k_r50` 模型遵循 InsightFace 的非商业许可；模型许可与应用源码许可不同，请先阅读仓库 `NOTICE.md`。

## English

**Caiyu Photo Index v0.6.16 (build 24)** fixes taps landing on the wrong person or photo while face analysis or other background jobs refresh the lists.

- **No cross-wiring during analysis**: person IDs now persist across re-clustering rounds (overlapping clusters keep their previous IDs; only new people get new IDs), cover files get a fresh filename so cached old faces can't stick around, and names, hidden flags and avatars stay attached to the same person.
- **Tap what you see**: person grid and detail, similarity groups, OCR results, day view and photo grid all use stable keys and resolve live data by person ID or photo path, so a list reshuffle never opens a different item.
- **Details**: the label shown in an open person detail keeps its entry-time numbering (or follows a custom name live); old covers are removed only after the new index atomically replaces the old one, avoiding flicker.
- **Verified**: two consecutive full clusterings plus a mid-run PARTIAL snapshot on a real library produce identical person IDs, memberships and covers; the top two people remain 1,608 / 486 faces (1,511 / 474 photos).

### Install

- **macOS**: Apple Silicon, macOS 13 or later. Open the DMG and drag the app into Applications; right-click → Open if Gatekeeper blocks the first launch.
- **Android**: Android 8 or later. Pick the APK matching your device ABI (arm64 if unsure). APKs use the project debug signing key and are not store-ready.
- **iOS**: unsigned IPA; sign it yourself before installing.

Library indexes and app data are preserved. On Android, update with the same signing key and ABI. Verify your backup opens before deleting originals from your phone.

Source and build instructions: <https://github.com/cykx-ok/photo-index> · <https://github.com/cykx-ok/photo-index/blob/main/BUILD.md>

The ArcFace `w600k_r50` model follows InsightFace's non-commercial license, which differs from the app source license; see `NOTICE.md`.
