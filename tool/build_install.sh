#!/bin/zsh
# 编译 Release 版本并安装到 /Applications，同时在桌面生成 dmg。
set -e
source ~/Projects/.env-photo-tool
cd ~/Projects/photo_index_app

echo "[1/3] 静态检查"
flutter analyze 2>&1 | grep -E "error •" && { echo "有错误，停止"; exit 1; } || true

echo "[2/3] 编译"
flutter build macos --release > /tmp/photo_build.log 2>&1 || { tail -20 /tmp/photo_build.log; exit 1; }
grep -q "Built build/macos" /tmp/photo_build.log || { tail -5 /tmp/photo_build.log; exit 1; }

echo "[2.5/3] 打包 C++ 核心"
APP=build/macos/Build/Products/Release/photo_index_app.app
./tool/pack_core.sh "$APP"
codesign --force --deep -s - "$APP" > /dev/null 2>&1 || true

echo "[3/3] 安装"
osascript -e 'tell application "菜鱼照片小助手" to quit' 2>/dev/null || true
sleep 1
rm -rf /Applications/菜鱼照片小助手.app
ditto build/macos/Build/Products/Release/photo_index_app.app /Applications/菜鱼照片小助手.app

rm -rf /tmp/dmgstage && mkdir -p /tmp/dmgstage
cp -R /Applications/菜鱼照片小助手.app /tmp/dmgstage/
ln -s /Applications /tmp/dmgstage/Applications
hdiutil create -volname "菜鱼照片小助手" -srcfolder /tmp/dmgstage -ov -format UDZO ~/Desktop/菜鱼照片小助手.dmg > /dev/null
rm -rf /tmp/dmgstage
echo "完成：$(date '+%H:%M:%S')"
