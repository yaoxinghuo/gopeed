import Cocoa
import FlutterMacOS
import QuartzCore
import window_manager

class DockProgressView: NSView {
  private let iconView = NSImageView()
  private let trackLayer = CAShapeLayer()
  private let progressLayer = CAShapeLayer()

  init(frame frameRect: NSRect, icon: NSImage?) {
    super.init(frame: frameRect)

    wantsLayer = true
    iconView.image = icon
    iconView.imageScaling = .scaleAxesIndependently
    addSubview(iconView)

    for layer in [trackLayer, progressLayer] {
      layer.fillColor = nil
      layer.lineWidth = 3
      layer.lineCap = .round
      layer.strokeStart = 0
      self.layer?.addSublayer(layer)
    }
    trackLayer.strokeColor = NSColor.systemGray.withAlphaComponent(0.4).cgColor
    progressLayer.strokeColor = NSColor.systemBlue.cgColor
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func update(progress: Double?) {
    progressLayer.removeAllAnimations()
    if let progress {
      progressLayer.strokeStart = 0
      progressLayer.strokeEnd = max(0, min(progress, 1))
    } else {
      progressLayer.strokeStart = 0
      progressLayer.strokeEnd = 0.22
      let rotation = CABasicAnimation(keyPath: "transform.rotation")
      rotation.fromValue = 0
      rotation.toValue = CGFloat.pi * 2
      rotation.duration = 1
      rotation.repeatCount = .infinity
      progressLayer.add(rotation, forKey: "dockProgressSpin")
    }
  }

  override func layout() {
    super.layout()
    iconView.frame = bounds.insetBy(dx: 5, dy: 5)

    let diameter = max(0, min(bounds.width, bounds.height) - 7)
    let ringRect = CGRect(
      x: (bounds.width - diameter) / 2,
      y: (bounds.height - diameter) / 2,
      width: diameter,
      height: diameter
    )
    let ringPath = CGPath(ellipseIn: ringRect, transform: nil)
    for layer in [trackLayer, progressLayer] {
      layer.frame = bounds
      layer.path = ringPath
    }
  }
}

class MainFlutterWindow: NSWindow {
  private var dockProgressChannel: FlutterMethodChannel?
  private var dockProgressView: DockProgressView?
  private var dockProgressRefreshTimer: Timer?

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
      binaryMessenger: controller.engine.binaryMessenger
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
      dockProgressRefreshTimer?.invalidate()
      dockProgressRefreshTimer = nil
      dockProgressView = nil
      dockTile.contentView = nil
      dockTile.badgeLabel = nil
      dockTile.display()
      return
    }

    let progressView: DockProgressView
    if let existingView = dockProgressView {
      progressView = existingView
    } else {
      progressView = DockProgressView(
        frame: NSRect(origin: .zero, size: dockTile.size),
        icon: NSApp.applicationIconImage
      )
      progressView.autoresizingMask = [.width, .height]
      dockProgressView = progressView
      dockTile.contentView = progressView
    }
    progressView.update(progress: progress)
    dockTile.badgeLabel = "\(taskCount)"
    dockTile.display()

    if progress == nil && dockProgressRefreshTimer == nil {
      // The Dock renders a snapshot, so request redraws for the indeterminate ring.
      dockProgressRefreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in
        NSApp.dockTile.display()
      }
    } else if progress != nil {
      dockProgressRefreshTimer?.invalidate()
      dockProgressRefreshTimer = nil
    }
  }

  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    hiddenWindowAtLaunch()
  }
}
