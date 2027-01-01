import Cocoa
import FlutterMacOS
import window_manager

/// Draws the normal application icon with a Chrome-style download badge in the
/// bottom-right corner. NSDockTile only exposes notification-style badges, so
/// both the count and its progress ring are rendered in this content view.
class DockProgressView: NSView {
  private let icon: NSImage?
  private var taskCount = 0
  private var progress: Double?
  private var spinStart: Date?

  init(frame frameRect: NSRect, icon: NSImage?) {
    self.icon = icon
    super.init(frame: frameRect)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isFlipped: Bool { true }

  func update(taskCount: Int, progress: Double?) {
    self.taskCount = taskCount
    if self.progress == nil && progress != nil {
      spinStart = nil
    } else if self.progress != nil && progress == nil {
      spinStart = Date()
    }
    self.progress = progress
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard bounds.width > 0, bounds.height > 0 else { return }

    let iconRect = bounds.insetBy(dx: 1, dy: 1)
    if let icon {
      icon.draw(
        in: iconRect,
        from: CGRect(origin: .zero, size: icon.size),
        operation: .sourceOver,
        fraction: 1,
        respectFlipped: true,
        hints: nil
      )
    }

    let tileSide = min(bounds.width, bounds.height)
    let badgeDiameter = tileSide * 0.48
    let badgeInset = tileSide * 0.015
    let badgeRect = CGRect(
      x: bounds.width - badgeDiameter - badgeInset,
      y: bounds.height - badgeDiameter - badgeInset,
      width: badgeDiameter,
      height: badgeDiameter
    )
    let badgeCenter = CGPoint(x: badgeRect.midX, y: badgeRect.midY)

    let badgePath = NSBezierPath(ovalIn: badgeRect)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.2)
    shadow.shadowBlurRadius = 2
    shadow.shadowOffset = NSSize(width: 0, height: -1)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.white.setFill()
    badgePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    let ringLineWidth = max(1.5, tileSide * 0.032)
    let ringRadius = badgeRect.width / 2 + ringLineWidth * 0.35
    let ringRect = CGRect(
      x: badgeCenter.x - ringRadius,
      y: badgeCenter.y - ringRadius,
      width: ringRadius * 2,
      height: ringRadius * 2
    )

    NSColor.systemGray.withAlphaComponent(0.28).setStroke()
    let track = NSBezierPath(ovalIn: ringRect)
    track.lineWidth = ringLineWidth
    track.stroke()

    NSColor.systemBlue.setStroke()
    let ring = NSBezierPath()
    ring.lineWidth = ringLineWidth
    ring.lineCapStyle = .round
    if let progress {
      let endAngle = -CGFloat.pi / 2 + CGFloat.pi * 2 * CGFloat(max(0, min(progress, 1)))
      ring.appendArc(
        withCenter: badgeCenter,
        radius: ringRadius,
        startAngle: -CGFloat.pi / 2,
        endAngle: endAngle,
        clockwise: true
      )
    } else {
      let elapsed = spinStart.map { Date().timeIntervalSince($0) } ?? 0
      let startAngle = -CGFloat.pi / 2 + CGFloat(elapsed) * 2
      ring.appendArc(
        withCenter: badgeCenter,
        radius: ringRadius,
        startAngle: startAngle,
        endAngle: startAngle + 1.6,
        clockwise: true
      )
    }
    ring.stroke()

    let countText = taskCount > 99 ? "99+" : "\(taskCount)"
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: badgeDiameter * 0.46, weight: .semibold),
      .foregroundColor: NSColor.black.withAlphaComponent(0.82),
    ]
    let textSize = (countText as NSString).size(withAttributes: attributes)
    let textRect = CGRect(
      x: badgeCenter.x - textSize.width / 2,
      y: badgeCenter.y - textSize.height / 2,
      width: textSize.width,
      height: textSize.height
    )
    (countText as NSString).draw(in: textRect, withAttributes: attributes)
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
    progressView.update(taskCount: taskCount, progress: progress)
    dockTile.badgeLabel = nil
    dockTile.display()

    if progress == nil && dockProgressRefreshTimer == nil {
      // The Dock renders a snapshot, so request redraws for the indeterminate ring.
      dockProgressRefreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
        self?.dockProgressView?.needsDisplay = true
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
