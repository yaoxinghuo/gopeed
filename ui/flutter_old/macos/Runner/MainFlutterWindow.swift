import Cocoa
import FlutterMacOS
import window_manager

class MainFlutterWindow: NSWindow {
  private var dockProgressChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController.init()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    registerDockProgressChannel(flutterViewController)
    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  private func registerDockProgressChannel(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "gopeed.com/dock_progress",
      binaryMessenger: controller.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update",
            let arguments = call.arguments as? [String: Any],
            let taskCount = arguments["taskCount"] as? Int,
            taskCount >= 0 else {
        result(FlutterMethodNotImplemented)
        return
      }
      let progress = (arguments["progress"] as? NSNumber)?.doubleValue

      DispatchQueue.main.async {
        self?.updateDockTile(taskCount: taskCount, progress: progress)
        result(nil)
      }
    }
    dockProgressChannel = channel
  }

  private func updateDockTile(taskCount: Int, progress: Double?) {
    let dockTile = NSApp.dockTile
    guard taskCount > 0 else {
      dockTile.badgeLabel = nil
      dockTile.progressIndicator.isDisplayedWhenStopped = false
      dockTile.progressIndicator.isIndeterminate = false
      dockTile.progressIndicator.doubleValue = 0
      dockTile.display()
      return
    }

    dockTile.badgeLabel = "\(taskCount)"
    let indicator = dockTile.progressIndicator
    indicator.minValue = 0
    indicator.maxValue = 1
    indicator.isDisplayedWhenStopped = true
    indicator.isIndeterminate = progress == nil
    indicator.doubleValue = progress.map { min(max($0, 0), 1) } ?? 0
    dockTile.display()
  }

  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    hiddenWindowAtLaunch()
  }
}
