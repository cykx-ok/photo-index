## 中文

**菜鱼照片小助手 v0.6.13（build 21）**：修复 macOS 查看照片时可能因辅助功能文字编辑生命周期异常而退出的问题。

- 详情、导出结果和实验室路径文字仍可选择复制，同时避免将只读动态文本包装为可编辑文本框。
- 增加详情更新、反复打开和关闭预览的回归覆盖；增加 macOS 多格式及损坏、缺失文件预览集成场景。
- 延续 v0.6.12 的组合筛选、暂停和换库修复，以及指纹相同与文件完全相同的明确区分。

### 延续上一版的功能

- 日期范围可与照片、视频、实况类型叠加；双引号搜索完整短语，筛选可独立清除。
- 对人脸错误重试、日期选择器打开/清除、整日边界、短语匹配、任务暂停/恢复和中断扫描续跑均有专门回归测试；回归使用公开样片和隔离临时目录。
- 可一次暂停正在运行的桌面索引与导出；重启不会擅自恢复已暂停的扫描。
- 扫描中途暂停不替换现有图库，同一会话内继续时复用已完成的解析。
- 首次运行自动创建 `~/Projects` 人脸索引目录，避免 SQLite 报「unable to open database file」。
- 旧版残留的不可用状态可以恢复和重试；人物页会展示模型或目录等具体错误。
- 新增真实照片原生端到端测试，验证识别聚类、头像封面、损坏照片跳过与索引复用；发布前还会验证打包引擎。

> 下方其他平台的系统要求与安装方式保持不变；安装包由 GitHub Actions 在本次发布中重建。

### 安装

- **macOS**：Apple Silicon，macOS 13 或更新版本。打开 DMG，将应用拖入「应用程序」。首次启动如被系统拦截，右键应用并选择「打开」。
- **Android**：Android 8 或更新版本，按设备架构下载 APK；不确定时选 arm64。APK 使用项目调试签名，不能直接提交应用商店。
- **iOS**：提供未签名 IPA，需要自行签名后安装。

照片索引和应用数据会保留；Android 更新安装时请使用与已安装版本相同的签名和架构。下载后请先确认备份可打开，再清理手机原件。

源码与编译说明：<https://github.com/cykx-ok/photo-index> · <https://github.com/cykx-ok/photo-index/blob/main/BUILD.md>

人脸识别使用的 ArcFace `w600k_r50` 模型遵循 InsightFace 的非商业许可；模型许可与应用源码许可不同，请先阅读仓库 `NOTICE.md`。

## English

**Caiyu Photo Index v0.6.13 (build 21)** fixes a macOS crash triggered by the accessibility/editing lifecycle of dynamic read-only text while viewing photo details.

- Copyable detail, export, and lab text remains selectable without creating an editable text field.
- Regression coverage exercises changing details and repeatedly opening and closing previews; a macOS integration scenario covers image formats, corrupt files, and missing files.
- Earlier releases added composable Mac filters, more reliable pause and library switching, and clearer file-identity comparisons.

Face and text recognition run on-device. No account or photo upload is required. Verify your backup before deleting originals.

The ArcFace `w600k_r50` model used for face recognition is subject to InsightFace's non-commercial terms; see `NOTICE.md` before use.
