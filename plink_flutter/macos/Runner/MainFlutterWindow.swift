import Cocoa
import FlutterMacOS
import ImageIO
import LinkPresentation
import Network
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  private var linkPreviews: LinkPreviewChannel?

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

    linkPreviews = LinkPreviewChannel(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// Apple's link previews for lib/services/system_preview.dart: a page's
/// title, picture and icon, from the same service Messages uses.
final class LinkPreviewChannel {
  private let network = NWPathMonitor()

  init(messenger: FlutterBinaryMessenger) {
    network.start(queue: .global(qos: .utility))
    let channel = FlutterMethodChannel(name: "plink/link_preview", binaryMessenger: messenger)
    channel.setMethodCallHandler { [self] call, result in
      guard call.method == "fetch", let arguments = call.arguments as? [String: Any],
        let text = arguments["url"] as? String, let url = URL(string: text)
      else { return result(FlutterMethodNotImplemented) }
      let path = network.currentPath
      if arguments["background"] as? Bool == true, path.isExpensive || path.isConstrained {
        return result(FlutterError(code: "metered", message: nil, details: nil))
      }
      Task { @MainActor in
        let provider = LPMetadataProvider()
        provider.timeout = 20
        guard let found = try? await provider.startFetchingMetadata(for: url) else {
          return result(FlutterError(code: "failed", message: nil, details: nil))
        }
        var reply: [String: Any] = ["title": found.title ?? ""]
        // Re-encoded here because Dart can't read every format sites use.
        if let data = await Self.data(from: found.imageProvider),
          let image = Self.scaled(data, maxSide: 1200, jpeg: true) {
          reply["image"] = FlutterStandardTypedData(bytes: image)
        }
        if let data = await Self.data(from: found.iconProvider),
          let icon = Self.scaled(data, maxSide: 180, jpeg: false) {
          reply["icon"] = FlutterStandardTypedData(bytes: icon)
        }
        result(reply)
      }
    }
  }

  private static func data(from provider: NSItemProvider?) async -> Data? {
    guard let provider else { return nil }
    return await withCheckedContinuation { continuation in
      _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
        continuation.resume(returning: data)
      }
    }
  }

  private static func scaled(_ data: Data, maxSide: CGFloat, jpeg: Bool) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxSide,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    let out = NSMutableData()
    let type = (jpeg ? UTType.jpeg : UTType.png).identifier as CFString
    guard let target = CGImageDestinationCreateWithData(out, type, 1, nil) else { return nil }
    let quality = [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary
    CGImageDestinationAddImage(target, image, quality)
    return CGImageDestinationFinalize(target) ? out as Data : nil
  }
}
