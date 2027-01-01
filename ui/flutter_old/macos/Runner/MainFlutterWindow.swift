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
  private var showsCompletion = false

  init(frame frameRect: NSRect, icon: NSImage?) {
    self.icon = icon
    super.init(frame: frameRect)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isFlipped: Bool { true }

  func update(taskCount: Int, progress: Double?) {
    showsCompletion = false
    self.taskCount = taskCount
    if self.progress == nil && progress != nil {
      spinStart = nil
    } else if self.progress != nil && progress == nil {
      spinStart = Date()
    }
    self.progress = progress
    needsDisplay = true
  }

  func showCompletion() {
    showsCompletion = true
    progress = nil
    spinStart = nil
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
    let badgeDiameter = tileSide * (showsCompletion ? 0.26 : 0.28)
    let badgeInset = tileSide * (showsCompletion ? 0.05 : 0.04)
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
    if showsCompletion {
      NSColor.systemGreen.setFill()
    } else {
      NSColor.white.setFill()
    }
    badgePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    if showsCompletion {
      NSColor.white.setStroke()
      let check = NSBezierPath()
      check.lineWidth = max(1.5, tileSide * 0.026)
      check.lineCapStyle = .round
      check.lineJoinStyle = .round
      check.move(to: CGPoint(
        x: badgeCenter.x - badgeDiameter * 0.2,
        y: badgeCenter.y
      ))
      check.line(to: CGPoint(
        x: badgeCenter.x - badgeDiameter * 0.05,
        y: badgeCenter.y + badgeDiameter * 0.15
      ))
      check.line(to: CGPoint(
        x: badgeCenter.x + badgeDiameter * 0.22,
        y: badgeCenter.y - badgeDiameter * 0.17
      ))
      check.stroke()
      return
    }

    let ringLineWidth = max(1.2, tileSide * 0.0213)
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
    let startAngle: CGFloat
    let endAngle: CGFloat
    if let progress {
      startAngle = -CGFloat.pi / 2
      endAngle = startAngle + CGFloat.pi * 2 * CGFloat(max(0, min(progress, 1)))
    } else {
      let elapsed = spinStart.map { Date().timeIntervalSince($0) } ?? 0
      startAngle = -CGFloat.pi / 2 + CGFloat(elapsed) * 2
      endAngle = startAngle + 1.6
    }
    let segmentCount = max(2, Int((endAngle - startAngle) * 24))
    for segment in 0...segmentCount {
      let angle = startAngle + (endAngle - startAngle) * CGFloat(segment) / CGFloat(segmentCount)
      let point = CGPoint(
        x: badgeCenter.x + ringRadius * cos(angle),
        y: badgeCenter.y + ringRadius * sin(angle)
      )
      if segment == 0 {
        ring.move(to: point)
      } else {
        ring.line(to: point)
      }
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
  private var activeTaskCount = 0
  private var activeProgress: Double?
  private var completionPending = false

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
      switch call.method {
      case "showCompletion":
        DispatchQueue.main.async {
          self?.showDockCompletion()
          result(nil)
        }
      case "update":
        guard let arguments = call.arguments as? [String: Any],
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
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    dockProgressChannel = channel
  }

  private func makeDockProgressView() -> DockProgressView {
    if let existingView = dockProgressView {
      return existingView
    }
    let progressView = DockProgressView(
      frame: NSRect(origin: .zero, size: NSApp.dockTile.size),
      icon: NSApp.applicationIconImage
    )
    progressView.autoresizingMask = [.width, .height]
    dockProgressView = progressView
    NSApp.dockTile.contentView = progressView
    return progressView
  }

  private func updateDockTile(taskCount: Int, progress: Double?) {
    activeTaskCount = taskCount
    activeProgress = progress

    if taskCount > 0 {
      makeDockProgressView().update(taskCount: taskCount, progress: progress)
    } else if completionPending {
      makeDockProgressView().showCompletion()
    } else {
      clearDockTile()
      return
    }

    NSApp.dockTile.badgeLabel = nil
    NSApp.dockTile.display()
    updateRefreshTimer()
  }

  private func showDockCompletion() {
    completionPending = true
    guard activeTaskCount == 0 else { return }
    makeDockProgressView().showCompletion()
    NSApp.dockTile.badgeLabel = nil
    NSApp.dockTile.display()
    stopRefreshTimer()
  }

  func clearCompletedDownload() {
    guard completionPending else { return }
    completionPending = false
    if activeTaskCount > 0 {
      makeDockProgressView().update(
        taskCount: activeTaskCount,
        progress: activeProgress
      )
      NSApp.dockTile.display()
      updateRefreshTimer()
    } else {
      clearDockTile()
    }
  }

  private func clearDockTile() {
    stopRefreshTimer()
    dockProgressView = nil
    NSApp.dockTile.contentView = nil
    NSApp.dockTile.badgeLabel = nil
    NSApp.dockTile.display()
  }

  private func updateRefreshTimer() {
    guard activeTaskCount > 0, activeProgress == nil else {
      stopRefreshTimer()
      return
    }
    guard dockProgressRefreshTimer == nil else { return }
    // The Dock renders a snapshot, so request redraws for the indeterminate ring.
    dockProgressRefreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
      self?.dockProgressView?.needsDisplay = true
      NSApp.dockTile.display()
    }
  }

  private func stopRefreshTimer() {
    dockProgressRefreshTimer?.invalidate()
    dockProgressRefreshTimer = nil
  }

  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    hiddenWindowAtLaunch()
  }
}
