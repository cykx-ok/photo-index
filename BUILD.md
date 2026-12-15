# 编译指南

三种产物各自需要的环境不同，先看表再往下走。整套在本机验证过的组合是 macOS 14+ / Apple Silicon。

## 一、环境

| 组件 | 版本 | 用途 |
|---|---|---|
| macOS | 13 及以上，Apple Silicon | 三端都能编；Intel Mac 需自己换 ONNX Runtime 架构 |
| Xcode | 27.2（27B52） | macOS 与 iOS 构建，含命令行工具 `xcodebuild` |
| Flutter | 3.50.2（stable） | 全平台 UI |
| Dart | 3.14.2 | 随 Flutter 一起装 |
| JDK | 17（Temurin 17.0.21） | Android Gradle 构建 |
| Android SDK | Platform 34、Build-Tools 34、platform-tools | 安卓构建与 `adb` |
| CMake | 3.20+ | 编 C++ 引擎 |
| Ninja | 任意近期版本 | 引擎构建器 |
| CocoaPods | 随 Flutter 调用 | iOS / macOS 依赖 |

装齐工具链的参考命令（Homebrew）：

```bash
brew install cmake ninja cocoapods
# Flutter 与 JDK 17 按官方文档装好后确认：
flutter doctor -v
java -version
```

`android/app/build.gradle.kts` 里 `compileSdk` 跟随 Flutter 的默认值，`targetSdk = 34`，`minSdk` 取 Flutter 默认（当前为 24）。安卓端依赖 `com.microsoft.onnxruntime:onnxruntime-android:1.19.2` 与 `com.google.mlkit:text-recognition-chinese:16.0.0`，首次构建会联网拉取。

## 二、取代码与模型

```bash
git clone <本仓库地址> photo-index
cd photo-index
./scripts/fetch-models.sh          # 下载 yunet / sface / w600k_r50 与 ONNX Runtime
flutter pub get
```

模型体积大、许可不一，不入库。脚本会放到两处：

- `engine/models/`：`yunet.onnx`、`sface.onnx`（可选）、`w600k_r50.onnx`
- `android/app/src/main/assets/models/`：`yunet.onnx`、`w600k_r50.onnx`（打包进 APK）
- `engine/third_party/onnxruntime-osx-arm64-1.20.1/`：macOS 引擎用的运行时

> `w600k_r50.onnx` 来自 InsightFace，**非商用许可**，166 MB。不想用它也能编：删掉该文件，macOS/安卓会回退到 128 维的 SFace（精度略降）。

## 三、先编引擎（macOS 桌面版必需）

```bash
cd engine
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build
cd ..
```

产物在 `engine/build/`：

- `photocore`（命令行，`hash` / `ocr` / `face` / `thumb` / `export` / `bench` 子命令）
- `libphotocore.dylib`
- `libonnxruntime.1.20.1.dylib`（CMake 自动拷到产物旁边）

自测一下：

```bash
printf '%s\n' ~/Pictures/相册/某张图.jpg | ./engine/build/photocore hash   # 输出 16 位 hex
printf '%s\n' ~/Pictures/相册/某张图.jpg | ./engine/build/photocore ocr    # 输出识别文字
```

## 四、macOS 桌面版

```bash
flutter build macos --release -t lib/main.dart
```

**关键坑**：`flutter build macos` 不会把引擎打进 `.app`。打完要手工补：

```bash
APP=build/macos/Build/Products/Release/photo_index_app.app
mkdir -p "$APP/Contents/Resources/core"
cp engine/build/photocore engine/build/libphotocore.dylib engine/build/libonnxruntime.1.20.1.dylib "$APP/Contents/Resources/core/"
cp -R engine/models "$APP/Contents/Resources/core/"
# 引擎指纹 = 文件长度 + 修改时间；拷进来后对齐 mtime，否则旧缓存会被判失效，重新全量扫描
touch -r engine/build/photocore "$APP/Contents/Resources/core/photocore"
```

调试时还有更快的路子：直接 `flutter run -d macos -t lib/main.dart`，Debug 包会优先用 `engine/build/` 里的引擎（`EnginePaths._devCore`），不必每改一次 C++ 都重新打包。

## 五、Android

```bash
flutter build apk --release -t lib/main_mobile.dart --split-per-abi
```

产物：`build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`（以及 armeabi-v7a、x86_64 三个）。

装到设备：

```bash
adb install -r -d build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

**注意版本号**：`split-per-abi` 时 Flutter 会把版本号算成 `1000 × ABI序号 + pubspec 的 versionCode`，所以 0.6.6+12 的 arm64 包是 `2012`、armeabi-v7a 是 `1012`、x86_64 是 `4012`。覆盖安装低版本要带 `-d`（允许降级）。

签名：release 直接用 debug 签名（`signingConfig = debug`），自用够，不能上架。要自己的签名就在 `android/app/build.gradle.kts` 里换成自己的 keystore。

**两个已踩过的坑**：

1. AGP 8 默认不生成 `BuildConfig`，而代码里用 `BuildConfig.DEBUG` 关诊断日志 —— 已在 `android/app/build.gradle.kts` 里加 `buildFeatures { buildConfig = true }`；如果你改动时删掉这行，构建会直接报 `Unresolved reference: BuildConfig`。
2. 构建被中断后，Gradle / Kotlin 守护进程可能占住 `~/.gradle/caches/journal-1`，报 `Timeout waiting to lock journal cache`。处理：

```bash
pkill -9 -f "GradleDaemon|KotlinCompileDaemon|org.gradle.launcher"
# 想用 ./gradlew --stop 的话，先确认 JAVA_HOME 已设置，否则会报 "Unable to locate a Java Runtime"
```

## 六、iOS

未签名 IPA（自己签名或用 Xcode 侧载）：

```bash
flutter build ios --release --no-codesign -t lib/main_mobile.dart
mkdir -p Payload
cp -R build/ios/iphoneos/Runner.app Payload/
zip -qry 相册小帮手-ios.ipa Payload
```

只跑模拟器：

```bash
flutter build ios --simulator -t lib/main_mobile.dart
xcrun simctl install booted build/ios/iphonesimulator/Runner.app
```

`CFBundleIdentifier = com.photoindex.photoIndexApp`，`MinimumOSVersion = 15.0`，想装真机就把 Bundle ID 和开发团队改成自己的。

## 七、常见问题

| 现象 | 原因与处理 |
|---|---|
| macOS 打开后文字页 0 张、一直在扫描 | `.app/Contents/Resources/core/` 缺引擎或 mtime 不对，按第四节补齐并 `touch -r` |
| 安卓首页空白、相册 0 张 | 没给相册权限；系统设置里授权，或 `adb shell pm grant com.photoindex.photo_index_app android.permission.READ_MEDIA_IMAGES` |
| 安卓人脸报「缺特征模型」 | APK 里没带 `w600k_r50.onnx`；重跑 `scripts/fetch-models.sh` 后重新打包，或手动 `adb push` 到应用外部目录 `files/models/` |
| 人脸结果全是 0 个人 | 聚类要求同一个人出现 ≥3 次；照片少或人脸少时本来就是空列表 |
| `flutter build ios` 卡在 Pod install | `cd ios && pod repo update && pod install` |
| 移动端首次扫描很久 | 冷启动要算 dHash + 人脸 + OCR；OCR 结果会落盘，第二次打开直接可用 |

## 八、云端验证与发布

在 GitHub Actions 手动运行 **Verify platform builds (not for distribution)**：编译三端并运行实况、备份回归。不扫描真实图库、不下载 ArcFace 权重、不上传安装包、不发布 Release。Android 测试 APK 的调试签名不是旧安装包的升级签名，macOS 只检查引擎和 App 能否编译，iOS 只检查无签名编译。

正式发布前检查：

1. **macOS**：确认模型的分发许可覆盖安装包，按第四节打入引擎和模型；在 Apple Silicon 设备上试装 DMG / ZIP，验证索引、OCR、人脸和导出校验。
2. **Android**：确认许可与签名连续性，验证三个 APK 的版本及 ABI，并用已安装旧版的设备验证可覆盖升级、原样备份 ZIP 可解压。不要把云端临时调试密钥的包当升级包，也不要提交签名密钥。
3. **iOS**：生成未签名 IPA 并标明侧载要求，用签名后的实际设备验证相册访问和实况导入。
4. 三端安装包齐全后，新建 Release，不覆盖旧标签；逐个核对下载资产，再更新 README 的正式下载链接。
