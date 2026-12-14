import Flutter
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let deviceIdChannelName = "org.iump.himnario2026/device_id"
  private let keychainService = "org.iump.himnario2026.telemetry"
  private let keychainAccount = "stable_device_id"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: deviceIdChannelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "getStableDeviceId":
        let args = call.arguments as? [String: Any]
        let seedId = args?["seedId"] as? String
        result(self.getOrCreateKeychainDeviceId(seedId: seedId))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func readKeychainDeviceId() -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: keychainAccount,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess,
          let data = item as? Data,
          let value = String(data: data, encoding: .utf8),
          !value.isEmpty
    else {
      return nil
    }
    return value
  }

  private func getOrCreateKeychainDeviceId(seedId: String?) -> String? {
    if let existing = readKeychainDeviceId() {
      return existing
    }
    let trimmedSeed = seedId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let newId: String
    if trimmedSeed.count >= 6 && trimmedSeed.count <= 120 {
      newId = trimmedSeed
    } else {
      let compactUuid = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
      newId = "ios_\(compactUuid.prefix(24))"
    }
    guard let data = newId.data(using: .utf8) else {
      return newId
    }
    let addQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: keychainService,
      kSecAttrAccount as String: keychainAccount,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      kSecValueData as String: data,
    ]
    SecItemAdd(addQuery as CFDictionary, nil)
    return newId
  }
}
