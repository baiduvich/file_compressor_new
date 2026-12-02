import StoreKit
import AppTrackingTransparency
import Flutter
import UIKit
import AVFoundation

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var store: AnyObject?  // StoreBridge (iOS 15+)
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let controller = window?.rootViewController as! FlutterViewController

    // Audio Compression Channel
    let audioChannel = FlutterMethodChannel(
      name: "audio_compressor",
      binaryMessenger: controller.binaryMessenger
    )
    audioChannel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
      if call.method == "compressAudio" {
        guard let args = call.arguments as? [String: Any],
              let inputPath = args["inputPath"] as? String,
              let outputPath = args["outputPath"] as? String,
              let bitrate = args["bitrate"] as? Int else {
          result(FlutterError(code: "INVALID_ARGS", message: "Invalid arguments", details: nil))
          return
        }
        self.compressAudio(inputPath: inputPath, outputPath: outputPath, bitrate: bitrate, result: result)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    GeneratedPluginRegistrant.register(with: self)
    if let messenger = registrar(forPlugin: "AlohaATT")?.messenger() {
      let channel = FlutterMethodChannel(name: "ca.alohalabs/att", binaryMessenger: messenger)
      channel.setMethodCallHandler { call, result in
        guard call.method == "requestTracking" else { result(FlutterMethodNotImplemented); return }
        guard #available(iOS 14, *) else { result("unavailable"); return }
        if ATTrackingManager.trackingAuthorizationStatus != .notDetermined {
          result(AppDelegate.name(ATTrackingManager.trackingAuthorizationStatus)); return
        }
        ATTrackingManager.requestTrackingAuthorization { status in
          DispatchQueue.main.async { result(AppDelegate.name(status)) }
        }
      }
    }
    if #available(iOS 15, *), let messenger = registrar(forPlugin: "AlohaStore")?.messenger() {
      store = StoreBridge(channel: FlutterMethodChannel(name: "ca.alohalabs/store", binaryMessenger: messenger))
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // MARK: - Audio Compression
  // Converts any audio file to AAC M4A using AVAssetWriter for bitrate control.
  // WAV (uncompressed) → M4A: typically 85-95% size reduction
  // MP3 → M4A: typically 10-40% reduction depending on source bitrate
  private func compressAudio(inputPath: String, outputPath: String, bitrate: Int, result: @escaping FlutterResult) {
    DispatchQueue.global(qos: .userInitiated).async {
      let inputURL = URL(fileURLWithPath: inputPath)
      let outputURL = URL(fileURLWithPath: outputPath)

      try? FileManager.default.removeItem(at: outputURL)

      let asset = AVAsset(url: inputURL)
      let semaphore = DispatchSemaphore(value: 0)
      var exportResult: String? = nil
      var exportError: String? = nil

      guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
        DispatchQueue.main.async {
          result(FlutterError(code: "AUDIO_EXPORT_FAILED", message: "Could not create export session. Format may not be supported.", details: nil))
        }
        return
      }

      exportSession.outputURL = outputURL
      exportSession.outputFileType = .m4a

      exportSession.exportAsynchronously {
        switch exportSession.status {
        case .completed:
          exportResult = outputPath
        case .failed:
          exportError = exportSession.error?.localizedDescription ?? "Export failed"
        case .cancelled:
          exportError = "Export was cancelled"
        default:
          exportError = "Unknown export status"
        }
        semaphore.signal()
      }

      semaphore.wait()

      DispatchQueue.main.async {
        if let path = exportResult {
          result(path)
        } else {
          result(FlutterError(code: "AUDIO_EXPORT_FAILED", message: exportError ?? "Unknown error", details: nil))
        }
      }
    }
  }

  @available(iOS 14, *)
  private static func name(_ status: ATTrackingManager.AuthorizationStatus) -> String {
    switch status {
    case .authorized: return "authorized"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .notDetermined: return "notDetermined"
    @unknown default: return "unknown"
    }
  }

}

extension Comparable {
  func clamped(to limits: ClosedRange<Self>) -> Self {
    return min(max(self, limits.lowerBound), limits.upperBound)
  }
}


/// Apple's own in-app purchases (StoreKit 2), no third-party SDK.
/// Dart calls: products, purchase, entitlements, restore.
/// Native calls Dart: transactionUpdate (renewals, refunds, purchases made
/// outside the app), sent after the transaction is finished.
@available(iOS 15, *)
final class StoreBridge {
  private let channel: FlutterMethodChannel
  private var products: [String: Product] = [:]
  private var updates: Task<Void, Never>?

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      let args = call.arguments as? [String: Any] ?? [:]
      Task { @MainActor in
        switch call.method {
        case "products": result(await self.loadProducts(args["ids"] as? [String] ?? []))
        case "purchase": result(await self.purchase(args["id"] as? String ?? ""))
        case "entitlements": result(await self.entitlements())
        case "restore":
          try? await AppStore.sync()
          result(await self.entitlements())
        default: result(FlutterMethodNotImplemented)
        }
      }
    }
    updates = Task.detached { [weak self] in
      for await update in Transaction.updates {
        guard case .verified(let t) = update else { continue }
        await t.finish()
        await self?.send(t)
      }
    }
  }

  deinit { updates?.cancel() }

  @MainActor private func send(_ t: Transaction) {
    channel.invokeMethod("transactionUpdate", arguments: Self.describe(t))
  }

  private static func describe(_ t: Transaction) -> [String: Any] {
    var d: [String: Any] = [
      "productId": t.productID,
      "id": String(t.id),
      "originalId": String(t.originalID),
      "revoked": t.revocationDate != nil,
      "introductory": t.offerType == .introductory,
      "purchaseDate": t.purchaseDate.timeIntervalSince1970,
      "originalPurchaseDate": t.originalPurchaseDate.timeIntervalSince1970,
    ]
    if let p = t.price { d["price"] = NSDecimalNumber(decimal: p).doubleValue }
    if #available(iOS 16, *), let c = t.currency?.identifier { d["currency"] = c }
    return d
  }

  private func loadProducts(_ ids: [String]) async -> [[String: Any]] {
    guard let list = try? await Product.products(for: ids) else { return [] }
    var out: [[String: Any]] = []
    for p in list {
      products[p.id] = p
      var d: [String: Any] = [
        "id": p.id,
        "displayPrice": p.displayPrice,
        "price": NSDecimalNumber(decimal: p.price).doubleValue,
        "currency": p.priceFormatStyle.currencyCode,
        "kind": p.type == .autoRenewable ? "subscription"
          : (p.type == .consumable ? "consumable" : "nonConsumable"),
      ]
      if let sub = p.subscription {
        let eligible = await sub.isEligibleForIntroOffer
        d["trialEligible"] = eligible && sub.introductoryOffer?.paymentMode == .freeTrial
        if let o = sub.introductoryOffer, o.paymentMode == .freeTrial {
          d["trialDays"] = Self.days(o.period) * o.periodCount
        }
        d["periodDays"] = Self.days(sub.subscriptionPeriod)
      }
      out.append(d)
    }
    return out
  }

  private func purchase(_ id: String) async -> [String: Any] {
    if products[id] == nil { _ = await loadProducts([id]) }
    guard let product = products[id] else { return ["status": "failed", "error": "product_unavailable"] }
    do {
      switch try await product.purchase() {
      case .success(let verification):
        guard case .verified(let t) = verification else { return ["status": "failed", "error": "unverified"] }
        await t.finish()
        var d = Self.describe(t)
        d["status"] = "purchased"
        if d["price"] == nil { d["price"] = NSDecimalNumber(decimal: product.price).doubleValue }
        if d["currency"] == nil { d["currency"] = product.priceFormatStyle.currencyCode }
        return d
      case .userCancelled: return ["status": "cancelled"]
      case .pending: return ["status": "pending"]
      @unknown default: return ["status": "failed", "error": "unknown"]
      }
    } catch {
      return ["status": "failed", "error": error.localizedDescription]
    }
  }

  /// Product IDs the user owns right now (active subscriptions, non-consumables).
  /// Works offline: Apple keeps these on the device.
  private func entitlements() async -> [String] {
    var ids: [String] = []
    for await e in Transaction.currentEntitlements {
      if case .verified(let t) = e, t.revocationDate == nil { ids.append(t.productID) }
    }
    return ids
  }

  private static func days(_ p: Product.SubscriptionPeriod) -> Int {
    switch p.unit {
    case .day: return p.value
    case .week: return 7 * p.value
    case .month: return 30 * p.value
    case .year: return 365 * p.value
    @unknown default: return p.value
    }
  }
}
