import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let folders = FlutterMethodChannel(name: "photo_index/folders", binaryMessenger: flutterViewController.engine.binaryMessenger)
    folders.setMethodCallHandler { [weak self] call, result in
      guard call.method == "choose", let window = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      let panel = NSOpenPanel()
      panel.canChooseFiles = false
      panel.canChooseDirectories = true
      panel.allowsMultipleSelection = false
      panel.prompt = "选择文件夹"
      panel.beginSheetModal(for: window) { response in
        result(response == .OK ? panel.url?.path : nil)
      }
    }

    super.awakeFromNib()
    self.title = "菜鱼照片小助手"

    // 默认窗口给大一点：左侧栏 + 工具条 + 时间轴 + 信息面板，800×632 会让
    // 「导出与备份」这类长页面把关键内容挤到折线以下。取可视区域的 92%，
    // 再压到 1180×820 以内，小屏笔记本也不会越界。
    if let screen = self.screen ?? NSScreen.main {
      let visible = screen.visibleFrame.size
      let width = min(1180, visible.width * 0.92)
      let height = min(820, visible.height * 0.92)
      self.setContentSize(NSSize(width: width, height: height))
      self.minSize = NSSize(width: 900, height: 600)
      self.center()
    }

    // 调试用：PHOTO_WIN_W / PHOTO_WIN_H 可指定初始窗口尺寸（只在自动化验收时用）。
    // 放在下一轮主线程执行，避免被窗口状态恢复覆盖。发布版不认这两个变量。
    #if DEBUG
    if let w = ProcessInfo.processInfo.environment["PHOTO_WIN_W"],
       let h = ProcessInfo.processInfo.environment["PHOTO_WIN_H"],
       let width = Double(w), let height = Double(h) {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
        self.setContentSize(NSSize(width: width, height: height))
        self.center()
        self.makeKeyAndOrderFront(nil)
        NSLog("PHOTO_WIN_SIZE applied: \(self.frame.size)")
      }
    }
    #endif
  }
}
