import Flutter
import UIKit

/// 诊断日志：只在 Debug 构建里输出，发布版完全静默。
/// 调用写法与 NSLog 一致：piLog("PI/bg begin %@ id=%d", name, id.rawValue)
func piLog(_ format: String, _ args: CVarArg...) {
  #if DEBUG
    NSLog("%@", String(format: format, arguments: args))
  #endif
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let ok = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    // 新版 Flutter 走 UIScene + implicit engine：didFinish 时 window 还是 nil，
    // 通道必须放到 didInitializeImplicitFlutterEngine 里注册，否则 Dart 侧
    // invokeMethod 等不到回包，首屏会一直转圈。
    if let controller = window?.rootViewController as? FlutterViewController {
      MediaBridge.register(with: controller.binaryMessenger)
      piLog("PI/native registered via window rootVC")
    }
    return ok
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "PhotoIndexMediaBridge") {
      MediaBridge.register(with: reg.messenger())
      piLog("PI/native registered via plugin registrar")
    } else {
      piLog("PI/native registrar(forPlugin:) returned nil")
    }
  }
}

import AVFoundation
import AVKit
import CoreLocation
import Flutter
import Photos
import UIKit
import UserNotifications
import Vision

/// iOS 侧的 media 通道：PhotoKit 取图、缩略图、OCR、压缩导出、键值设置。
/// 人脸引擎（ONNX）暂时未接，faces 返回空数组并把原因写进 faceStatus。
final class MediaBridge {
  static let shared = MediaBridge()
  private let io = DispatchQueue(label: "photoindex.io", qos: .userInitiated)
  private var thumbCache = [String: Data]()
  private let cacheLock = NSLock()

  /// iOS 一进后台就被挂起，长任务会停在半路。
  /// 用 beginBackgroundTask 向系统借一段时间（通常 30 秒左右），把当前这批干完。
  private var bgTask: UIBackgroundTaskIdentifier = .invalid
  private let bgLock = NSLock()

  private func beginBgTask(_ name: String) {
    bgLock.lock()
    let already = (bgTask != .invalid)
    bgLock.unlock()
    if already { return }
    DispatchQueue.main.async {
      var id: UIBackgroundTaskIdentifier = .invalid
      id = UIApplication.shared.beginBackgroundTask(withName: name) {
        // 系统要收回时间了：先收尾，别被强杀
        UIApplication.shared.endBackgroundTask(id)
        self.bgLock.lock()
        self.bgTask = .invalid
        self.bgLock.unlock()
        piLog("PI/bg expired")
      }
      self.bgLock.lock()
      self.bgTask = id
      self.bgLock.unlock()
      piLog("PI/bg begin %@ id=%d", name, id.rawValue)
    }
  }

  private func endBgTask() {
    bgLock.lock()
    let id = bgTask
    bgTask = .invalid
    bgLock.unlock()
    guard id != .invalid else { return }
    DispatchQueue.main.async {
      UIApplication.shared.endBackgroundTask(id)
      piLog("PI/bg end")
    }
  }

  static func register(with messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "photoindex/media", binaryMessenger: messenger)
    ch.setMethodCallHandler { call, result in
      shared.handle(call, result)
    }
  }

  /// 后台干活、主线程回包：FlutterResult 必须在平台线程（主线程）调用，
  /// 否则 Dart 侧的 Future 永远不会完成（表现为一直转圈）。
  private func bg(_ reply: @escaping FlutterResult, _ work: @escaping () -> Any?) {
    io.async {
      let v = work()
      DispatchQueue.main.async { reply(v ?? nil) }
    }
  }

  // MARK: - 通道分发

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let a = call.arguments as? [String: Any] ?? [:]
    piLog("PI/native call=%@", call.method)
    switch call.method {
    case "permissions":
      let ps = permState()
      piLog("PI/native perm state=%@", "\(ps)")
      result(ps)
    case "requestPermission":
      // 只有「还没问过」才弹系统面板。
      // 已经是 .limited 时再调 requestAuthorization，系统会每次启动都弹「允许完全访问」那张表，
      // 用户会觉得 App 在反复要权限 —— 这里直接回当前状态，想加照片走「选择更多照片」。
      let force = a["force"] as? Bool ?? false
      let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
      if st == .notDetermined || force {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
          DispatchQueue.main.async { result(self.permState()) }
        }
      } else {
        result(self.permState())
      }
    case "query":
      bg(result) { self.query() }
    case "thumb":
      let id = a["uri"] as? String ?? (a["id"] as? String ?? "")
      let video = a["video"] as? Bool ?? false
      let px = a["px"] as? Int ?? 320
      bg(result) { self.thumb(id: id, video: video, px: px) }
    case "open", "share":
      let id = a["uri"] as? String ?? (a["id"] as? String ?? "")
      io.async { self.openShare(id: id) }
      result(nil)
    case "readBytes":
      let id = a["uri"] as? String ?? (a["id"] as? String ?? "")
      bg(result) { self.readBytes(id: id) }
    case "tailBytes":
      let id = a["uri"] as? String ?? (a["id"] as? String ?? "")
      let n = a["n"] as? Int ?? (a["count"] as? Int ?? 2 * 1024 * 1024)
      bg(result) { self.tailBytes(id: id, count: n) }
    case "saveBytes":
      let bytes = (a["bytes"] as? FlutterStandardTypedData)?.data ?? Data()
      let name = a["name"] as? String ?? "out.jpg"
      let folder = a["folder"] as? String ?? "相册小帮手"
      bg(result) { self.save(bytes: bytes, name: name, folder: folder)?["path"] }
    case "compress":
      let id = a["uri"] as? String ?? (a["id"] as? String ?? "")
      let maxDim = a["maxDim"] as? Int ?? 2048
      let quality = a["quality"] as? Int ?? 80
      let name = a["name"] as? String ?? "photo.jpg"
      bg(result) { self.compress(id: id, maxDim: maxDim, quality: quality, name: name) }
    case "ocr":
      let id = a["uri"] as? String ?? (a["id"] as? String ?? "")
      bg(result) { self.ocr(id: id) }
    case "motionVideo":
      let id = a["uri"] as? String ?? (a["id"] as? String ?? "")
      bg(result) { self.motionVideo(id: id) }
    case "faces":
      let id = a["uri"] as? String ?? (a["id"] as? String ?? "")
      let video = a["video"] as? Bool ?? false
      bg(result) { self.faces(id: id, video: video) }
    case "faceStatus":
      result(self.faceStatus())
    case "faceFlush":
      result(nil)
    case "kvGet":
      let k = a["key"] as? String ?? ""
      result(UserDefaults.standard.string(forKey: "pi.\(k)"))
    case "kvSet":
      let k = a["key"] as? String ?? ""
      UserDefaults.standard.set(a["value"] as? String, forKey: "pi.\(k)")
      result(nil)
    case "exif":
      let id = a["uri"] as? String ?? (a["id"] as? String ?? "")
      bg(result) { self.exif(id: id) }
    case "cacheInfo":
      bg(result) { self.cacheInfo() }
    case "requestNotify":
      // .provisional = 临时授权：系统直接给，不弹窗，通知安静地进通知中心。
      // 想升级成横幅/声音，让用户在设置页点一下（系统会自己给「保持/关闭」）。
      UNUserNotificationCenter.current()
        .requestAuthorization(options: [.alert, .sound, .badge, .provisional]) { _, err in
          if let err = err { piLog("PI/notify auth err=%@", "\(err)") }
          DispatchQueue.main.async { result(true) }
        }
    case "notifyStatus":
      UNUserNotificationCenter.current().getNotificationSettings { s in
        let txt: String
        switch s.authorizationStatus {
        case .authorized, .ephemeral: txt = "已允许"
        case .provisional: txt = "已允许（静默）"
        case .denied: txt = "已关闭 · 点这里去开"
        default: txt = "还没问过 · 点这里去开"
        }
        DispatchQueue.main.async { result(txt) }
      }
    case "openSettings":
      DispatchQueue.main.async {
        if let u = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(u)
        }
        result(true)
      }
    case "jobNotify":
      let stop = a["stop"] as? Bool ?? false
      let finish = a["finish"] as? Bool ?? false
      let title = a["title"] as? String ?? "菜鱼照片小助手"
      let text = a["text"] as? String ?? ""
      let center = UNUserNotificationCenter.current()

      if finish {
        // 任务做完：收掉进度那条，补一条会响的「完成」，并归还原来的后台时间
        endBgTask()
        center.removePendingNotificationRequests(withIdentifiers: ["pi.job"])
        center.removeDeliveredNotifications(withIdentifiers: ["pi.job"])
        if !text.isEmpty {
          let c = UNMutableNotificationContent()
          c.title = title.isEmpty ? "菜鱼照片小助手" : title
          c.body = text
          c.sound = .default
          if #available(iOS 15.0, *) { c.interruptionLevel = .active }
          center.add(UNNotificationRequest(
            identifier: "pi.job.done", content: c, trigger: nil)) { err in
            if let err = err { piLog("PI/notify done err=%@", "\(err)") }
            else {
              piLog("PI/notify done ok")
              UNUserNotificationCenter.current().getDeliveredNotifications { list in
                for n in list where n.request.identifier.hasPrefix("pi.job") {
                  piLog("PI/notify delivered id=%@ title=%@ body=%@",
                        n.request.identifier,
                        n.request.content.title, n.request.content.body)
                }
              }
            }
          }
        }
        result(true)
        return
      }

      if stop {
        endBgTask()
        center.removePendingNotificationRequests(withIdentifiers: ["pi.job"])
        center.removeDeliveredNotifications(withIdentifiers: ["pi.job"])
        result(true)
        return
      }

      // 进度：passive 级别，只在通知中心里安静地更新同一张卡，不弹横幅、不响
      beginBgTask(title)
      let c = UNMutableNotificationContent()
      c.title = title
      c.body = text
      if #available(iOS 15.0, *) { c.interruptionLevel = .passive }
      center.add(UNNotificationRequest(
        identifier: "pi.job", content: c, trigger: nil)) { err in
        if let err = err { piLog("PI/notify progress err=%@", "\(err)") }
        else { piLog("PI/notify progress ok") }
      }
      result(true)
    case "openPath":
      let path = a["path"] as? String ?? ""
      DispatchQueue.main.async { result(self.playLocal(path: path)) }
    case "clearCacheKind":
      let kind = a["kind"] as? String ?? "all"
      cacheLock.lock()
      thumbCache.removeAll()
      cacheLock.unlock()
      let fm = FileManager.default
      let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      let thumbs = caches.appendingPathComponent("thumbs")
      let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
      let export = docs.appendingPathComponent("导出")
      switch kind {
      case "thumbs":
        try? fm.removeItem(at: thumbs)
      case "export":
        if let fs = try? fm.contentsOfDirectory(at: export, includingPropertiesForKeys: nil) {
          for f in fs { try? fm.removeItem(at: f) }
        }
      case "kv":
        UserDefaults.standard.removeObject(forKey: "pi.theme.mode")
        UserDefaults.standard.removeObject(forKey: "pi.people.names")
        UserDefaults.standard.removeObject(forKey: "pi.people.hidden")
        UserDefaults.standard.removeObject(forKey: "pi.people.splits")
      default:
        try? fm.removeItem(at: thumbs)
      }
      result(true)
    case "clearCacheFiles":
      cacheLock.lock()
      thumbCache.removeAll()
      cacheLock.unlock()
      result(true)
    case "backupZip":
      let ids = a["uris"] as? [String] ?? []
      let names = a["names"] as? [String] ?? []
      let zipName = a["zipName"] as? String ?? "backup.zip"
      io.async {
        do {
          let out = try self.backupZip(ids: ids, names: names, zipName: zipName)
          DispatchQueue.main.async { result(out) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "backup_failed", message: "\(error)", details: nil))
          }
        }
      }
    case "compressTo":
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - 实况视频（iOS 的照片和视频是两份资源）

  private func motionVideo(id: String) -> String? {
    guard let a = asset(id) else { return nil }
    let resources = PHAssetResource.assetResources(for: a)
    guard let video = resources.first(where: { $0.type == .pairedVideo }) else { return nil }
    let sem = DispatchSemaphore(value: 0)
    var out = Data()
    let opts = PHAssetResourceRequestOptions()
    opts.isNetworkAccessAllowed = true
    PHAssetResourceManager.default().requestData(for: video, options: opts) { chunk in
      out.append(chunk)
    } completionHandler: { _ in
      sem.signal()
    }
    sem.wait()
    if out.isEmpty { return nil }
    // 存成 mp4，交给系统播放器；名字带上稳定 id，重复点不会越攒越多
    let name = "live_\(stableId(id)).mp4"
    guard let saved = save(bytes: out, name: name, folder: "相册小帮手/实况") else { return nil }
    return saved["path"] as? String
  }

  // MARK: - 人脸（系统 Vision：检测 + 特征，不引外部权重也能出「人物」页）

  private func facesDir() -> URL {
    let c = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("faces", isDirectory: true)
    if !FileManager.default.fileExists(atPath: c.path) {
      try? FileManager.default.createDirectory(at: c, withIntermediateDirectories: true)
    }
    return c
  }

  private func faceStatus() -> [String: Any] {
    // 维度取决于系统版本，跑过才有准数；这里报 Vision 的真实能力
    return [
      "ready": true,
      "dim": MediaBridge.faceDim,
      "arcface": false,
      "det": true,
      "rec": true,
      "engine": MediaBridge.pixelMode ? "模拟器像素特征" : "Vision featurePrint",
      "pixel": MediaBridge.pixelMode,
      "error": NSNull(),
    ]
  }

  // 第一次算出来的维度记下来，faceStatus 好报给界面
  private static var faceDim = 0
  /// featurePrint 不可用（模拟器）时退化成像素特征，界面据此选聚类阈值
  private static var pixelMode = false

  private func faces(id: String, video: Bool) -> [String: Any] {
    if video { return ["faces": [Any](), "cached": false] }
    let key = String(stableId(id))
    let file = facesDir().appendingPathComponent("\(key).json")
    if let d = try? Data(contentsOf: file),
       let arr = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] {
      return ["faces": arr, "cached": true]
    }
    guard let a = asset(id) else {
      piLog("PI/faces asset NOT FOUND id=%@", id)
      return ["faces": [Any](), "cached": false]
    }
    guard let img = fullImage(a) else {
      piLog("PI/faces image nil for %@ %dx%d", id, a.pixelWidth, a.pixelHeight)
      return ["faces": [Any](), "cached": false]
    }
    let arr = detectFaces(in: img)
    piLog("PI/faces ok id=%@ size=%@ n=%ld", id, "\(Int(img.size.width))x\(Int(img.size.height))", arr.count)
    if let d = try? JSONSerialization.data(withJSONObject: arr) { try? d.write(to: file) }
    return ["faces": arr, "cached": false]
  }

  /// 一张人脸框，归一化坐标、原点左下（Vision 和 CoreImage 都转成这个口径）
  private struct FaceBox {
    let x: Double, y: Double, w: Double, h: Double, score: Double
  }

  /// Vision 在模拟器上返回空结果（真机上正常），空的时候回退 CoreImage 的 CIDetector，
  /// 保证模拟器也能出人脸和分组；真机上仍然是 Vision 的精度。
  private func faceBoxes(_ cg: CGImage) -> [FaceBox] {
    var out: [FaceBox] = []
    let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
    let req = VNDetectFaceRectanglesRequest()
    if (try? handler.perform([req])) != nil, let rs = req.results {
      for f in rs where f.confidence >= 0.5 {
        let b = f.boundingBox
        out.append(FaceBox(
          x: Double(b.minX), y: Double(b.minY),
          w: Double(b.width), h: Double(b.height), score: Double(f.confidence)))
      }
    }
    if !out.isEmpty { return out }
    guard let det = CIDetector(
      ofType: CIDetectorTypeFace, context: nil,
      options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return [] }
    let W = Double(cg.width), H = Double(cg.height)
    for f in det.features(in: CIImage(cgImage: cg)) {
      let b = f.bounds
      if Double(b.width) < 24 || Double(b.height) < 24 { continue }
      out.append(FaceBox(
        x: Double(b.minX) / W, y: Double(b.minY) / H,
        w: Double(b.width) / W, h: Double(b.height) / H, score: 0.6))
    }
    return out
  }

  private func detectFaces(in img: UIImage) -> [[String: Any]] {
    guard let cg = img.cgImage else { return [] }
    let W = Double(cg.width), H = Double(cg.height)
    var out: [[String: Any]] = []
    var noVec = 0
    for bb in faceBoxes(cg) {
      // 外扩 25% 再裁，太贴边会把人脸切掉下巴和额头
      let padW = bb.w * 0.25, padH = bb.h * 0.25
      let x0 = max(0, (bb.x - padW) * W)
      let y0 = max(0, (1 - (bb.y + bb.h) - padH) * H)
      let w0 = min((bb.w + padW * 2) * W, W - x0)
      let h0 = min((bb.h + padH * 2) * H, H - y0)
      guard w0 >= 24, h0 >= 24 else { continue }
      guard let crop = cg.cropping(to: CGRect(x: x0, y: y0, width: w0, height: h0)) else { continue }
      guard let faceCG = resizeSquare(crop, side: 224) else { continue }
      var vec = featurePrint(faceCG)
      if vec == nil {
        vec = pixelPrint(faceCG)
        if vec != nil { MediaBridge.pixelMode = true }
      }
      guard let vec else { noVec += 1; continue }
      out.append([
        "x": bb.x,
        "y": 1 - (bb.y + bb.h),
        "w": bb.w,
        "h": bb.h,
        "score": bb.score,
        "px": w0,
        "vec": vec,
      ])
    }
    if noVec > 0 { piLog("PI/faces featurePrint nil x%d", noVec) }
    return out
  }

  private func resizeSquare(_ cg: CGImage, side: Int) -> CGImage? {
    let fmt = UIGraphicsImageRendererFormat.default()
    fmt.scale = 1
    let size = CGSize(width: side, height: side)
    let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
      UIImage(cgImage: cg).draw(in: CGRect(origin: .zero, size: size))
    }
    return img.cgImage
  }

  /// 模拟器上 Vision 的 featurePrint 建不了 espresso context（真机正常），
  /// 退回自己的像素特征：16x16 灰度、去均值后 L2 归一化。
  /// 只用于模拟器验收；真机拿到 featurePrint 就不会走这里。
  private func pixelPrint(_ cg: CGImage, side: Int = 16) -> String? {
    var buf = [UInt8](repeating: 0, count: side * side * 4)
    guard let ctx = CGContext(
      data: &buf, width: side, height: side, bitsPerComponent: 8,
      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
    var v = [Double](repeating: 0, count: side * side)
    for i in 0..<(side * side) {
      let r = Double(buf[i * 4]), g = Double(buf[i * 4 + 1]), b = Double(buf[i * 4 + 2])
      v[i] = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
    }
    let mean = v.reduce(0, +) / Double(v.count)
    var n2 = 0.0
    for i in 0..<v.count { v[i] -= mean; n2 += v[i] * v[i] }
    let norm = sqrt(n2)
    if !(norm > 0) { return nil }
    return v.map { String(format: "%.6f", $0 / norm) }.joined(separator: ",")
  }

  private func featurePrint(_ cg: CGImage) -> String? {
    let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
    let req = VNGenerateImageFeaturePrintRequest()
    req.imageCropAndScaleOption = .centerCrop
    do { try handler.perform([req]) } catch { return nil }
    guard let obs = req.results?.first as? VNFeaturePrintObservation else { return nil }
    let n = obs.elementCount
    if n == 0 { return nil }
    // 不同系统版本维度/精度不一样，按字节长度判断：n*4 是 float32，n*8 是 double
    var vals = [Float](repeating: 0, count: n)
    let bytes = obs.data.count
    if bytes == n * 4 {
      vals.withUnsafeMutableBytes { obs.data.copyBytes(to: $0) }
    } else if bytes == n * 8 {
      var d = [Double](repeating: 0, count: n)
      d.withUnsafeMutableBytes { obs.data.copyBytes(to: $0) }
      for i in 0..<n { vals[i] = Float(d[i]) }
    } else {
      return nil
    }
    var sum = 0.0
    for v in vals { sum += Double(v) * Double(v) }
    let norm = sqrt(sum)
    if !(norm > 0) { return nil }
    if MediaBridge.faceDim != n { MediaBridge.faceDim = n }
    var parts = [String]()
    parts.reserveCapacity(n)
    for v in vals { parts.append(String(format: "%.6f", Double(v) / norm)) }
    return parts.joined(separator: ",")
  }

  // MARK: - 权限 / 查询

  private func permState() -> [String: Any] {
    let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    let granted = (s == .authorized || s == .limited)
    return ["granted": granted, "partial": s == .limited, "sdk": 0]
  }

  private func query() -> [[String: Any]] {
    var out: [[String: Any]] = []
    let opts = PHFetchOptions()
    opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    let assets = PHAsset.fetchAssets(with: opts)
    out.reserveCapacity(assets.count)
    assets.enumerateObjects { asset, _, _ in
      let res = PHAssetResource.assetResources(for: asset).first
      var size = 0
      if let r = res, let n = (r.value(forKey: "fileSize") as? NSNumber)?.intValue {
        size = n
      }
      let name = res?.originalFilename ?? "IMG"
      let isVideo = asset.mediaType == .video
      let motion = asset.mediaSubtypes.contains(.photoLive)
      out.append([
        "id": self.stableId(asset.localIdentifier),
        "uri": asset.localIdentifier,
        "name": name,
        "mime": isVideo ? "video/quicktime" : (name.lowercased().hasSuffix(".png") ? "image/png" : "image/jpeg"),
        "date": Int((asset.creationDate?.timeIntervalSince1970 ?? 0) * 1000),
        "size": size,
        "w": asset.pixelWidth,
        "h": asset.pixelHeight,
        "bucket": asset.sourceType == .typeUserLibrary ? "相机胶卷" : "其他",
        "video": isVideo,
        "duration": Int(asset.duration * 1000),
        "motion": motion,
      ])
    }
    return out
  }

  /// String.hashValue 每次启动会变，这里用 FNV-1a 保证 id 稳定
  private func stableId(_ s: String) -> Int {
    var h: UInt64 = 0xcbf29ce484222325
    for b in s.utf8 {
      h ^= UInt64(b)
      h = h &* 0x100000001b3
    }
    return Int(h & 0x7fff_ffff)
  }

  private func asset(_ id: String) -> PHAsset? {
    PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
  }

  // MARK: - 缩略图 / 字节

  private func thumbsDir() -> URL {
    let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("thumbs", isDirectory: true)
    if !FileManager.default.fileExists(atPath: d.path) {
      try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    }
    return d
  }

  private func thumb(id: String, video: Bool, px: Int) -> FlutterStandardTypedData? {
    let key = "\(id)@\(px)"
    cacheLock.lock()
    if let hit = thumbCache[key] {
      cacheLock.unlock()
      return FlutterStandardTypedData(bytes: hit)
    }
    cacheLock.unlock()
    // 磁盘缓存：算过一次就落盘，下次直接读
    let file = thumbsDir().appendingPathComponent("\(stableId(key))_\(px).jpg")
    if let onDisk = try? Data(contentsOf: file), !onDisk.isEmpty {
      cacheLock.lock()
      thumbCache[key] = onDisk
      cacheLock.unlock()
      return FlutterStandardTypedData(bytes: onDisk)
    }
    guard let asset = asset(id) else { return nil }
    var data: Data?
    if video {
      let opts = PHImageRequestOptions()
      opts.isNetworkAccessAllowed = true
      opts.isSynchronous = true
      PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: px, height: px), contentMode: .aspectFill, options: opts) { img, _ in
        data = img?.jpegData(compressionQuality: 0.8)
      }
    } else {
      let opts = PHImageRequestOptions()
      opts.isNetworkAccessAllowed = true
      opts.isSynchronous = true
      opts.resizeMode = .fast
      PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: px, height: px), contentMode: .aspectFill, options: opts) { img, _ in
        data = img?.jpegData(compressionQuality: 0.8)
      }
    }
    guard let d = data else { return nil }
    try? d.write(to: file)
    cacheLock.lock()
    if thumbCache.count > 600 { thumbCache.removeAll() }
    thumbCache[key] = d
    cacheLock.unlock()
    return FlutterStandardTypedData(bytes: d)
  }

  private func readBytes(id: String) -> FlutterStandardTypedData? {
    guard let asset = asset(id) else { return nil }
    guard let res = PHAssetResource.assetResources(for: asset).first else { return nil }
    let sem = DispatchSemaphore(value: 0)
    var out = Data()
    let opts = PHAssetResourceRequestOptions()
    opts.isNetworkAccessAllowed = true
    PHAssetResourceManager.default().requestData(for: res, options: opts) { chunk in
      out.append(chunk)
    } completionHandler: { _ in
      sem.signal()
    }
    sem.wait()
    return out.isEmpty ? nil : FlutterStandardTypedData(bytes: out)
  }

  private func tailBytes(id: String, count: Int) -> FlutterStandardTypedData? {
    guard let all = readBytes(id: id)?.data else { return nil }
    let n = min(count, all.count)
    return FlutterStandardTypedData(bytes: all.suffix(n))
  }

  private func fullImage(_ asset: PHAsset) -> UIImage? {
    let opts = PHImageRequestOptions()
    opts.isNetworkAccessAllowed = true
    opts.isSynchronous = true
    opts.deliveryMode = .highQualityFormat
    var img: UIImage?
    PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: asset.pixelWidth, height: asset.pixelHeight), contentMode: .aspectFit, options: opts) { i, _ in
      img = i
    }
    return img
  }

  // MARK: - 保存 / 压缩

  // MARK: - 本地备份 zip（原文件逐字节打包，store 模式不压缩）

  private func backupDir() -> URL {
    let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("备份", isDirectory: true)
    if !FileManager.default.fileExists(atPath: d.path) {
      try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    }
    return d
  }

  private func backupZip(ids: [String], names: [String], zipName: String) throws -> [String: Any] {
    var entries: [(name: String, data: Data)] = []
    var ok = 0
    var failed = 0
    for (i, id) in ids.enumerated() {
      let nm = i < names.count ? names[i] : "file_\(i)"
      if let d = readBytes(id: id)?.data, !d.isEmpty {
        entries.append((nm, d))
        ok += 1
      } else {
        failed += 1
      }
    }
    let df = DateFormatter()
    df.locale = Locale(identifier: "zh_CN")
    df.dateFormat = "yyyy-MM-dd HH:mm"
    let stamp = """
    菜鱼照片小助手 · 本地备份
    生成时间：\(df.string(from: Date()))
    文件数：\(ok)\(failed > 0 ? "（失败 \(failed) 个）" : "")

    这是原始文件的逐字节副本，未压缩、未修改，抖音/网盘/移动硬盘都能直接用。
    """
    entries.append(("备份说明.txt", Data(stamp.utf8)))

    let folder = backupDir().appendingPathComponent(zipName)
    let data = ZipStore.build(entries: entries)
    try data.write(to: folder)
    return ["path": folder.path, "bytes": data.count, "count": ok, "failed": failed]
  }

  private func exportDir() -> URL {
    let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("导出", isDirectory: true)
    if !FileManager.default.fileExists(atPath: d.path) {
      try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    }
    return d
  }

  /// Dart 传的 folder 是「相册小帮手/实况」这种，iOS 沙盒 Documents 本身就叫「相册小帮手」，
  /// 所以把前缀去掉落在 Documents/<子目录>，在「文件」App 里就是「相册小帮手 › 实况」。
  private func saveDir(_ folder: String) -> URL {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    var sub = folder
    for p in ["相册小帮手/", "相册小帮手"] where sub.hasPrefix(p) {
      sub = String(sub.dropFirst(p.count))
      break
    }
    sub = sub.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    if sub.isEmpty { return docs }
    let d = docs.appendingPathComponent(sub, isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
  }

  private func save(bytes: Data, name: String, folder: String) -> [String: Any]? {
    let url = saveDir(folder).appendingPathComponent(name)
    do {
      try bytes.write(to: url)
      return ["path": url.path, "bytes": bytes.count]
    } catch {
      return nil
    }
  }

  private func compress(id: String, maxDim: Int, quality: Int, name: String) -> [String: Any]? {
    guard let asset = asset(id), let img = fullImage(asset) else { return nil }
    let w = img.size.width, h = img.size.height
    let longest = max(w, h)
    var target = img
    if maxDim > 0 && longest > CGFloat(maxDim) {
      let scale = CGFloat(maxDim) / longest
      let size = CGSize(width: max(1, w * scale), height: max(1, h * scale))
      let f = UIGraphicsImageRendererFormat.default()
      f.scale = 1
      target = UIGraphicsImageRenderer(size: size, format: f).image { _ in
        img.draw(in: CGRect(origin: .zero, size: size))
      }
    }
    guard let data = target.jpegData(compressionQuality: CGFloat(quality) / 100.0) else { return nil }
    var out = save(bytes: data, name: name, folder: "相册小帮手/导出") ?? [:]
    out["w"] = Int(target.size.width)
    out["h"] = Int(target.size.height)
    return out
  }

  // MARK: - 分享 / OCR / EXIF

  private func openShare(id: String) {
    guard let asset = asset(id) else { return }
    let sem = DispatchSemaphore(value: 0)
    var url: URL?
    if asset.mediaType == .video {
      let opts = PHVideoRequestOptions()
      opts.isNetworkAccessAllowed = true
      PHImageManager.default().requestAVAsset(forVideo: asset, options: opts) { av, _, _ in
        if let u = (av as? AVURLAsset)?.url { url = u }
        sem.signal()
      }
      sem.wait()
    } else {
      if let res = PHAssetResource.assetResources(for: asset).first {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(res.originalFilename)
        do {
          try? FileManager.default.removeItem(at: tmp)
          let sem2 = DispatchSemaphore(value: 0)
          PHAssetResourceManager.default().writeData(for: res, toFile: tmp, options: nil) { err in
            if err == nil { url = tmp }
            sem2.signal()
          }
          sem2.wait()
          url = tmp
        } catch {}
      }
    }
    guard let u = url else { return }
    DispatchQueue.main.async {
      guard let root = UIApplication.shared.connectedScenes
        .compactMap({ ($0 as? UIWindowScene)?.keyWindow })
        .first?.rootViewController else { return }
      let ac = UIActivityViewController(activityItems: [u], applicationActivities: nil)
      root.present(ac, animated: true)
    }
  }

  /// 返回 {text, blocks}，与安卓同一份契约（Dart 侧按 Map 取 text）
  private func ocr(id: String) -> [String: Any]? {
    guard let asset = asset(id), let img = fullImage(asset), let cg = img.cgImage else { return nil }
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.recognitionLanguages = ["zh-Hans", "en-US"]
    req.usesLanguageCorrection = true
    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    do {
      try handler.perform([req])
      let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
      // 模拟器上 Vision 建不了推理上下文时 results 为空，这里照常返回空文本，
      // 界面显示「0 张有文字」而不是报错
      return ["text": lines.joined(separator: "\n"), "blocks": lines.count]
    } catch {
      return ["text": "", "blocks": 0]
    }
  }

  private func exif(id: String) -> [String: Any]? {
    guard let asset = asset(id) else { return nil }
    var out: [String: Any] = [:]
    if let loc = asset.location {
      out["lat"] = loc.coordinate.latitude
      out["lon"] = loc.coordinate.longitude
      // 反查地名：最多等 2.5 秒，查不到就只给经纬度（跟安卓一个口径）
      let sem = DispatchSemaphore(value: 0)
      var place: String?
      CLGeocoder().reverseGeocodeLocation(
        loc, preferredLocale: Locale(identifier: "zh_CN")
      ) { marks, _ in
        if let m = marks?.first {
          var parts: [String] = []
          for p in [m.country, m.administrativeArea, m.locality,
                    m.subLocality, m.name].compactMap({ $0 }) where parts.last != p {
            parts.append(p)
          }
          place = parts.joined(separator: " · ")
        }
        sem.signal()
      }
      _ = sem.wait(timeout: .now() + 2.5)
      if let p = place, !p.isEmpty { out["place"] = p }
    }
    if let res = PHAssetResource.assetResources(for: asset).first {
      out["file"] = res.originalFilename
    }
    return out
  }

  /// 本地视频/文件：iOS 不能把 file:// 丢给外部播放器，直接弹 AVPlayer
  private func playLocal(path: String) -> Bool {
    guard !path.isEmpty else { return false }
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: url.path) else { return false }
    let player = AVPlayer(url: url)
    let vc = AVPlayerViewController()
    vc.player = player
    guard let root = topVC() else { return false }
    root.present(vc, animated: true) { player.play() }
    return true
  }

  private func topVC() -> UIViewController? {
    var vc = UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.keyWindow }
      .first?.rootViewController
    while let p = vc?.presentedViewController { vc = p }
    return vc
  }

  private func dirBytes(_ url: URL) -> Int {
    guard let fs = try? FileManager.default.contentsOfDirectory(
      at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
    var n = 0
    for f in fs { n += (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
    return n
  }

  private func cacheInfo() -> [String: Int] {
    cacheLock.lock()
    let n = thumbCache.count
    cacheLock.unlock()
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    var export: Int = 0
    if let files = try? FileManager.default.contentsOfDirectory(at: docs.appendingPathComponent("导出"), includingPropertiesForKeys: [.fileSizeKey]) {
      for f in files {
        export += (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
      }
    }
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let thumbs = dirBytes(caches.appendingPathComponent("thumbs"))
    _ = n
    return ["faceCache": 0, "kv": 0, "models": 0, "thumbs": thumbs, "export": export]
  }
}


/// 最小 zip 写入器：只用 store 模式（不压缩），保证照片/视频逐字节不变。
/// iOS 没有内置 zip 打包 API，自己按 PKZIP 结构拼，字段都是定长小端。
enum ZipStore {
  private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
    var c = UInt32(i)
    for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1) }
    return c
  }

  private static func crc32(_ data: Data) -> UInt32 {
    var c: UInt32 = 0xFFFF_FFFF
    data.withUnsafeBytes { raw in
      for b in raw.bindMemory(to: UInt8.self) {
        c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8)
      }
    }
    return c ^ 0xFFFF_FFFF
  }

  private static func u16(_ v: Int) -> Data {
    var x = UInt16(truncatingIfNeeded: v)
    return Data(bytes: &x, count: 2)
  }

  private static func u32(_ v: UInt32) -> Data {
    var x = v.littleEndian
    return Data(bytes: &x, count: 4)
  }

  static func build(entries: [(name: String, data: Data)]) -> Data {
    var out = Data()
    var central = Data()
    // 固定时间戳，避免同一份备份两次打包得到不同字节
    let dosTime: UInt16 = 0x6000  // 12:00:00
    let dosDate: UInt16 = 0x5A6E  // 2025-03-14 左右的无害占位

    for e in entries {
      let nameBytes = Data(e.name.utf8)
      let crc = crc32(e.data)
      let size = UInt32(e.data.count)
      let offset = UInt32(out.count)

      // 本地文件头
      out.append(contentsOf: u32(0x0403_4B50))
      out.append(contentsOf: u16(20))
      out.append(contentsOf: u16(0x0800))  // UTF-8 文件名
      out.append(contentsOf: u16(0))       // store
      out.append(contentsOf: u16(Int(dosTime)))
      out.append(contentsOf: u16(Int(dosDate)))
      out.append(contentsOf: u32(crc))
      out.append(contentsOf: u32(size))
      out.append(contentsOf: u32(size))
      out.append(contentsOf: u16(nameBytes.count))
      out.append(contentsOf: u16(0))
      out.append(nameBytes)
      out.append(e.data)

      // 中央目录项
      central.append(contentsOf: u32(0x0201_4B50))
      central.append(contentsOf: u16(20))  // version made by
      central.append(contentsOf: u16(20))  // version needed
      central.append(contentsOf: u16(0x0800))
      central.append(contentsOf: u16(0))
      central.append(contentsOf: u16(Int(dosTime)))
      central.append(contentsOf: u16(Int(dosDate)))
      central.append(contentsOf: u32(crc))
      central.append(contentsOf: u32(size))
      central.append(contentsOf: u32(size))
      central.append(contentsOf: u16(nameBytes.count))
      central.append(contentsOf: u16(0))  // extra
      central.append(contentsOf: u16(0))  // comment
      central.append(contentsOf: u16(0))  // disk
      central.append(contentsOf: u16(0))  // internal attr
      central.append(contentsOf: u32(0))  // external attr
      central.append(contentsOf: u32(offset))
      central.append(nameBytes)
    }

    let cdOffset = UInt32(out.count)
    out.append(central)
    out.append(contentsOf: u32(0x0605_4B50))
    out.append(contentsOf: u16(0))
    out.append(contentsOf: u16(0))
    out.append(contentsOf: u16(entries.count))
    out.append(contentsOf: u16(entries.count))
    out.append(contentsOf: u32(UInt32(central.count)))
    out.append(contentsOf: u32(cdOffset))
    out.append(contentsOf: u16(0))
    return out
  }
}
