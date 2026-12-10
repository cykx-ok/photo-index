# PhotoCore —— 相册小帮手的本地引擎（C++）

一个进程搞定三件事，替代原来的 `ocr_helper`(Swift) + `hash_helper`(Swift) + `export_faces.py`(Python)：

| 能力 | 实现 | 说明 |
|---|---|---|
| 图片解码 / 缩略图 | ImageIO + Accelerate(vImage) | 走系统框架，体积 0，支持 JPEG/PNG/HEIC/WebP |
| 相似度哈希 | 9×8 dHash（64 位） | 与旧版同一算法，输出 hex |
| 人脸检测 | YuNet 2023mar（ONNX） | MIT 许可，可商用；输入 640×640 BGR，0–255，不做均值归一化 |
| 人脸特征 | SFace 2021dec（ONNX） | Apache 2.0，可商用；Umeyama 五点对齐 112×112，128 维，L2 归一化 |
| 人物聚类 | 增量聚类 + 中心合并 + 全量重分配 | 移植自 `core/face.py`，阈值 0.65（余弦距离） |
| 文字识别 | Vision `VNRecognizeTextRequest` | 中英，精确/快速两档 |
| 人脸索引 | SQLite（系统库） | 表结构见 `src/store.cpp` |

## 构建

```bash
cd engine
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

产物：`build/libphotocore.dylib`、`build/photocore`（命令行）。

依赖（ONNX Runtime）与模型不入库，先在仓库根目录执行 `./scripts/fetch-models.sh` 下载到 `third_party/` 与 `models/`。

## 命令行用法

```bash
# 相似度哈希：stdin 每行一个路径，stdout 输出 “路径<TAB>16位hex”
printf '%s\n' "$HOME/Pictures/相册/DCIM/Camera/xxx.jpg" | ./build/photocore hash

# 文字识别：stdin 每行一个路径，stdout 输出 “路径<TAB>文字”
printf '%s\n' /path/a.jpg | ./build/photocore ocr
OCR_FAST=1 ... # 快速模式

# 人脸扫描：输出与旧 export_faces.py 相同的行协议
./build/photocore face --root "$HOME/Pictures/相册" --db ~/Projects/face-sface.db \
    --out "$HOME/Library/Application Support/相册小帮手/faces.json" --threads 6

# 基准测试
./build/photocore bench --root "$HOME/Pictures/相册" --n 300
```

## 行协议（与旧引擎兼容）

```
PROGRESS 已完成 总数
CURRENT 正在处理的路径        （每 10 张）
PARTIAL 人物数 人脸数         （每 400 张重新归并并写一次 JSON）
DONE 人物数 入簇人脸数
ERROR 原因                    （退出码 2 = 模型/依赖不可用）
```

父进程消失（`getppid()==1`）时自行退出，不留后台进程；`SIGTERM` 时先落盘再退出。

## C API

见 `include/photocore.h`：`pc_create / pc_hash_many / pc_face_scan / pc_ocr_one / pc_destroy`，
供 Flutter 通过 `dart:ffi` 直接调用（避免进程间序列化）。
