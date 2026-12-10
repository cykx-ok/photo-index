#!/usr/bin/env bash
# 下载本仓库不包含的模型权重与 ONNX Runtime。
# 重量级文件（模型、运行时）放不进 Git，也不希望别人 clone 时拉 200 MB。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE_MODELS="$ROOT/engine/models"
ANDROID_MODELS="$ROOT/android/app/src/main/assets/models"
ORT_DIR="$ROOT/engine/third_party/onnxruntime-osx-arm64-1.20.1"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$ENGINE_MODELS" "$ANDROID_MODELS" "$ROOT/engine/third_party"

fetch() { # url dest
  local url="$1" dest="$2"
  if [ -s "$dest" ]; then
    echo "✓ 已存在 $(basename "$dest")"
    return
  fi
  echo "↓ $(basename "$dest")"
  curl -fL --retry 3 --progress-bar -o "$dest.part" "$url"
  mv "$dest.part" "$dest"
}

echo "== YuNet（检测，MIT，227 KB）=="
fetch "https://github.com/opencv/opencv_zoo/raw/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx" "$ENGINE_MODELS/yunet.onnx"
cp "$ENGINE_MODELS/yunet.onnx" "$ANDROID_MODELS/yunet.onnx"

echo "== SFace（128 维备选特征，Apache-2.0，37 MB）=="
fetch "https://github.com/opencv/opencv_zoo/raw/main/models/face_recognition_sface/face_recognition_sface_2021dec.onnx" "$ENGINE_MODELS/sface.onnx"

echo "== ArcFace w600k_r50（512 维主特征，InsightFace 非商用，166 MB）=="
if [ -s "$ENGINE_MODELS/w600k_r50.onnx" ]; then
  echo "✓ 已存在 w600k_r50.onnx"
else
  echo "↓ buffalo_l.zip（只取其中的 w600k_r50.onnx）"
  curl -fL --retry 3 --progress-bar -o "$TMP/buffalo_l.zip" \
    "https://github.com/deepinsight/insightface/releases/download/v0.7/buffalo_l.zip"
  ( cd "$TMP" && unzip -o -q buffalo_l.zip && find . -name 'w600k_r50.onnx' -exec cp {} "$ENGINE_MODELS/w600k_r50.onnx" \; )
fi
cp "$ENGINE_MODELS/w600k_r50.onnx" "$ANDROID_MODELS/w600k_r50.onnx"

echo "== ONNX Runtime 1.20.1（macOS arm64，MIT，34 MB）=="
if [ -d "$ORT_DIR/lib" ]; then
  echo "✓ 已存在 onnxruntime"
else
  curl -fL --retry 3 --progress-bar -o "$TMP/ort.tgz" \
    "https://github.com/microsoft/onnxruntime/releases/download/v1.20.1/onnxruntime-osx-arm64-1.20.1.tgz"
  tar -xzf "$TMP/ort.tgz" -C "$ROOT/engine/third_party"
fi

echo
echo "完成。产物位置："
ls -lh "$ENGINE_MODELS"
echo "APK 资产目录：$ANDROID_MODELS"
echo "注意：w600k_r50.onnx 为 InsightFace 非商用许可，仅限研究/个人使用。"
