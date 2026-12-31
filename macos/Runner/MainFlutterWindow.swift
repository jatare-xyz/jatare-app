import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // Окно как на Windows/Linux: вертикальное, «телефонной» компоновки.
    let windowSize = NSSize(width: 460, height: 900)
    self.setContentSize(windowSize)
    self.minSize = NSSize(width: 380, height: 640)
    self.title = "Jatare"
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
