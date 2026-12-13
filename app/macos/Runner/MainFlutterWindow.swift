import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // The app draws its own window: content runs under the title bar and the
    // traffic lights sit inside the glass sidebar. An empty unified toolbar
    // makes the title bar tall, which moves the lights down and in.
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)
    let toolbar = NSToolbar(identifier: "main")
    toolbar.showsBaselineSeparator = false
    self.toolbar = toolbar
    self.toolbarStyle = .unified
    self.minSize = NSSize(width: 900, height: 560)
    self.setContentSize(NSSize(width: 1320, height: 840))
    self.center()
    self.setFrameAutosaveName("SommeMainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)
    OpenWith.shared.listen(on: flutterViewController.engine.binaryMessenger)
    NativeBits.shared.listen(on: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
