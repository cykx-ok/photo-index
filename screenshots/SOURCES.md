# 菜鱼界面演示素材

风景样片来自 [Unsplash](https://unsplash.com/license)，仅用于界面演示。日期、文件名、相册与实况标记均为演示数据。截图由 Flutter 组件渲染，并非设备录屏。

在 macOS 上将以下 18 张图片按链接中的编号保存为 `<编号>.jpg`，放到单独的目录。设置 `FLUTTER_ROOT` 和 `CAIYU_DEMO` 分别指向 Flutter SDK 和样片目录。在项目根目录运行：

```sh
PHOTO_HOME="$(mktemp -d)" flutter test tool/preview_brand.dart
python3 tool/preview_gif.py
```

第二步需要 Pillow，在 `screenshots/promo/` 输出五组 1440 × 1000 GIF 及 WebP 封面。桌面截图按原始像素排版，手机截图等比缩小。任务演示通过真实任务中心按钮驱动，计数来自可重复的示例任务，不代表实际扫描速度；搜索演示是文件名搜索，并非 OCR。原始样片不随仓库分发。

- [1441974231531-c6227db76b6e](https://images.unsplash.com/photo-1441974231531-c6227db76b6e?w=640&q=85)
- [1464822759023-fed622ff2c3b](https://images.unsplash.com/photo-1464822759023-fed622ff2c3b?w=640&q=85)
- [1469474968028-56623f02e42e](https://images.unsplash.com/photo-1469474968028-56623f02e42e?w=640&q=85)
- [1470071459604-3b5ec3a7fe05](https://images.unsplash.com/photo-1470071459604-3b5ec3a7fe05?w=640&q=85)
- [1470252649378-9c29740c9fa8](https://images.unsplash.com/photo-1470252649378-9c29740c9fa8?w=640&q=85)
- [1470770841072-f978cf4d019e](https://images.unsplash.com/photo-1470770841072-f978cf4d019e?w=640&q=85)
- [1470770903676-69b98201ea1c](https://images.unsplash.com/photo-1470770903676-69b98201ea1c?w=640&q=85)
- [1472214103451-9374bd1c798e](https://images.unsplash.com/photo-1472214103451-9374bd1c798e?w=640&q=85)
- [1473116763249-2faaef81ccda](https://images.unsplash.com/photo-1473116763249-2faaef81ccda?w=640&q=85)
- [1493246507139-91e8fad9978e](https://images.unsplash.com/photo-1493246507139-91e8fad9978e?w=640&q=85)
- [1497250681960-ef046c08a56e](https://images.unsplash.com/photo-1497250681960-ef046c08a56e?w=640&q=85)
- [1500530855697-b586d89ba3ee](https://images.unsplash.com/photo-1500530855697-b586d89ba3ee?w=640&q=85)
- [1500534314209-a25ddb2bd429](https://images.unsplash.com/photo-1500534314209-a25ddb2bd429?w=640&q=85)
- [1500534623283-312aade485b7](https://images.unsplash.com/photo-1500534623283-312aade485b7?w=640&q=85)
- [1501785888041-af3ef285b470](https://images.unsplash.com/photo-1501785888041-af3ef285b470?w=640&q=85)
- [1507525428034-b723cf961d3e](https://images.unsplash.com/photo-1507525428034-b723cf961d3e?w=640&q=85)
- [1518837695005-2083093ee35b](https://images.unsplash.com/photo-1518837695005-2083093ee35b?w=640&q=85)
- [1519681393784-d120267933ba](https://images.unsplash.com/photo-1519681393784-d120267933ba?w=640&q=85)
