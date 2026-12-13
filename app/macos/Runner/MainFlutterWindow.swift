import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// How tall the app's top row is, the row of tabs. The window buttons sit
  /// in its middle.
  private let topRow: CGFloat = 46

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // The app draws its own window: content runs under the title bar, and
    // the window buttons sit at the left of the row of tabs. No toolbar: on
    // newer macOS a toolbar makes the buttons big and glassy, and in full
    // screen it stays as a dark bar over the top of the app.
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)
    self.minSize = NSSize(width: 720, height: 480)
    self.setContentSize(NSSize(width: 1320, height: 840))
    self.center()
    self.setFrameAutosaveName("SommeMainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)
    OpenWith.shared.listen(on: flutterViewController.engine.binaryMessenger)
    NativeBits.shared.listen(on: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()

    // macOS puts the buttons back in their usual place when the window
    // changes, so they are placed again each time.
    let changes: [NSNotification.Name] = [
      NSWindow.didResizeNotification,
      NSWindow.didExitFullScreenNotification,
      NSWindow.didBecomeKeyNotification,
      NSWindow.didResignKeyNotification,
      NSWindow.didChangeScreenNotification,
    ]
    for name in changes {
      NotificationCenter.default.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
        self?.placeButtons()
      }
    }
    DispatchQueue.main.async { [weak self] in self?.placeButtons() }
  }

  /// Puts the window buttons in the middle of the app's top row, at the
  /// Mac's usual size and shape.
  private func placeButtons() {
    // In full screen macOS shows them itself, when the pointer is at the top.
    if styleMask.contains(.fullScreen) { return }
    guard let close = standardWindowButton(.closeButton),
          let minimize = standardWindowButton(.miniaturizeButton),
          let zoom = standardWindowButton(.zoomButton),
          let titleBar = close.superview?.superview
    else { return }
    var frame = titleBar.frame
    frame.size.height = topRow
    frame.origin.y = self.frame.height - topRow
    titleBar.frame = frame
    let step = max(minimize.frame.minX - close.frame.minX, 20)
    for (index, button) in [close, minimize, zoom].enumerated() {
      button.setFrameOrigin(NSPoint(x: 18 + CGFloat(index) * step, y: ((topRow - button.frame.height) / 2).rounded()))
    }
  }
}
