#!/bin/zsh
# 把 C++ 核心（photocore + libphotocore + ORT + 模型）塞进 .app 包，
# 并改成包内相对路径，保证换台机器、换目录都能跑。
set -e
APP="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${PHOTOCORE_ROOT:-$ROOT/engine}"
DEST="$APP/Contents/Resources/core"

if [[ ! -x "$SRC/build/photocore" ]]; then
  echo "找不到 $SRC/build/photocore，先编译 $SRC"; exit 1
fi

rm -rf "$DEST"
mkdir -p "$DEST/models"
cp "$SRC/build/photocore" "$DEST/"
cp "$SRC/build/libphotocore.dylib" "$DEST/"
cp "$SRC/third_party/onnxruntime-osx-arm64-1.20.1/lib/libonnxruntime.1.20.1.dylib" "$DEST/"
cp "$SRC/models/yunet.onnx" "$DEST/models/"
# 只带 ArcFace R50（512 维，当前默认）。SFace 37MB 的回退模型不打进包，
# 装完就是 166MB 的 R50，省 37MB 体积。
cp "$SRC/models/w600k_r50.onnx" "$DEST/models/"

# 主程序从 Contents/MacOS 出发找核心库；dylib 从自己所在目录找 ORT
install_name_tool -add_rpath @executable_path/../Resources/core "$DEST/photocore" 2>/dev/null || true
install_name_tool -add_rpath @loader_path "$DEST/libphotocore.dylib" 2>/dev/null || true

for f in libonnxruntime.1.20.1.dylib libphotocore.dylib photocore; do
  codesign --force -s - "$DEST/$f" > /dev/null 2>&1
done

echo "核心已打包: $(du -sh "$DEST" | cut -f1)"
