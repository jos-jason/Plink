import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // The share extension and the app exchange files in the App Group
    // container; Dart asks for its path here (lib/data/share_inbox.dart).
    let channel = FlutterMethodChannel(
      name: "plink/app_group", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "containerPath" else {
        return result(FlutterMethodNotImplemented)
      }
      let url = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: "group.Babymechanical.Plink")
      result(url?.path)
    }

    super.awakeFromNib()
  }
}
