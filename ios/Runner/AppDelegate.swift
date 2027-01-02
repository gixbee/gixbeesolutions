import Flutter
import QuickLook
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Required for FCM: FlutterAppDelegate forwards APNs device tokens.
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
    }
    application.registerForRemoteNotifications()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ResumePreview") else {
      return
    }
    let offers = FlutterMethodChannel(name: "gixbee/photography", binaryMessenger: registrar.messenger())
    offers.setMethodCallHandler { call, result in
      guard call.method == "shareOffer" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let pdf = call.arguments as? FlutterStandardTypedData, !pdf.data.isEmpty,
            let host = registrar.viewController, host.presentedViewController == nil else {
        result(FlutterError(code: "unavailable", message: "Could not share offer", details: nil))
        return
      }
      let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("Gixbee-offer-\(UUID().uuidString).pdf")
      do {
        try pdf.data.write(to: file, options: [.atomic, .completeFileProtection])
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
          popover.sourceView = host.view
          popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
          popover.permittedArrowDirections = []
        }
        sheet.completionWithItemsHandler = { _, _, _, _ in
          try? FileManager.default.removeItem(at: file)
        }
        host.present(sheet, animated: true)
        result(nil)
      } catch {
        result(FlutterError(code: "unavailable", message: "Could not prepare offer", details: nil))
      }
    }
    let channel = FlutterMethodChannel(name: "gixbee/resume", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "preview" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let arguments = call.arguments as? [String: Any],
            let bytes = arguments["bytes"] as? FlutterStandardTypedData,
            let ext = arguments["extension"] as? String,
            ["pdf", "doc", "docx"].contains(ext),
            let host = registrar.viewController else {
        result(FlutterError(code: "invalid", message: "Unsupported document", details: nil))
        return
      }
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
      do {
        try bytes.data.write(to: url, options: [.atomic, .completeFileProtection])
        guard QLPreviewController.canPreview(url as NSURL) else {
          try? FileManager.default.removeItem(at: url)
          result(false)
          return
        }
        host.present(ResumePreview(document: url), animated: true)
        result(true)
      } catch {
        result(FlutterError(code: "unavailable", message: "Could not prepare document", details: nil))
      }
    }
  }
}

private final class ResumePreview: QLPreviewController, QLPreviewControllerDataSource {
  private let document: URL

  init(document: URL) {
    self.document = document
    super.init(nibName: nil, bundle: nil)
    dataSource = self
  }

  required init?(coder: NSCoder) { return nil }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
    document as NSURL
  }

  deinit {
    try? FileManager.default.removeItem(at: document)
  }
}
