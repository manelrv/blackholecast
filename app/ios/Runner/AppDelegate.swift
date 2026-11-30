import Flutter
import UIKit
import os
import UserNotifications
import flutter_local_notifications
import flutter_secure_storage_darwin
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// `blackholecast/storage`: free space and backup exclusion for the
  /// on-device transcription models (lib/data/transcription/device_storage.dart).
  private var storageChannel: FlutterMethodChannel?
  /// `blackholecast/thermal`: the device thermal state, which pauses an
  /// on-device transcription job when it is serious or critical
  /// (lib/data/transcription/platform_thermal_monitor.dart).
  private var thermalChannel: FlutterMethodChannel?
  /// `blackholecast/log`: writes a line to the device log with os_log as a
  /// public string. In release builds Dart's stdout does not reach the iOS
  /// syslog (lib/data/transcription/device_log.dart).
  private var logChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Background refresh (S8). The identifier matches Info.plist
    // (BGTaskSchedulerPermittedIdentifiers) and `backgroundRefreshTask` in
    // lib/data/background/workmanager_refresh_scheduler.dart. With the scene
    // lifecycle the plugin registers after this method returns, so the launch
    // handlers are registered here (workmanager README).
    WorkmanagerPlugin.registerPeriodicTask(withIdentifier: "com.blackholecast.app.refresh")
    WorkmanagerPlugin.registerLaunchHandlers()
    // The background engine registers ONLY the plugins the refresh worker
    // uses (keychain, notifications). Never audio_service, just_audio,
    // audio_session, background_downloader and the rest: audio_service binds
    // its static iOS handler channel to the first registrar, so a
    // worker-first launch would take the audio handler from the UI engine.
    // WorkmanagerPlugin is not registered either: its register(with:) would
    // overwrite the main binary messenger. The UI engine still registers
    // everything through GeneratedPluginRegistrant (see
    // didInitializeImplicitFlutterEngine). path_provider, sqlite3 and drift
    // need no registration (FFI / native assets).
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      if let registrar = registry.registrar(forPlugin: "FlutterSecureStorageDarwinPlugin") {
        FlutterSecureStorageDarwinPlugin.register(with: registrar)
      }
      if let registrar = registry.registrar(forPlugin: "FlutterLocalNotificationsPlugin") {
        FlutterLocalNotificationsPlugin.register(with: registrar)
      }
    }
    // Required by flutter_local_notifications (README, iOS setup).
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Siri / Shortcuts App Intents (D29); see ShortcutBridge.swift.
    ShortcutBridge.shared.attach(messenger: engineBridge.applicationRegistrar.messenger())
    // iPadOS 26 window controls inset; see WindowControlsBridge.swift.
    WindowControlsBridge.shared.attach(messenger: engineBridge.applicationRegistrar.messenger())
    attachStorageChannel(messenger: engineBridge.applicationRegistrar.messenger())
    attachThermalChannel(messenger: engineBridge.applicationRegistrar.messenger())
    attachLogChannel(messenger: engineBridge.applicationRegistrar.messenger())
  }

  private func attachLogChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/log", binaryMessenger: messenger)
    let log = OSLog(
      subsystem: Bundle.main.bundleIdentifier ?? "blackholecast", category: "app")
    channel.setMethodCallHandler { call, result in
      guard call.method == "log", let line = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      os_log("%{public}@", log: log, type: .default, line)
      result(nil)
    }
    logChannel = channel
  }

  private func attachThermalChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/thermal", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "thermalState" else {
        result(FlutterMethodNotImplemented)
        return
      }
      // 0 nominal, 1 fair, 2 serious, 3 critical.
      switch ProcessInfo.processInfo.thermalState {
      case .nominal: result(0)
      case .fair: result(1)
      case .serious: result(2)
      case .critical: result(3)
      @unknown default: result(-1)
      }
    }
    thermalChannel = channel
  }

  private func attachStorageChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/storage", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard let path = call.arguments as? String else {
        result(FlutterError(code: "bad_args", message: "path expected", details: nil))
        return
      }
      var url = URL(fileURLWithPath: path)
      switch call.method {
      case "freeSpace":
        // What the system would let the app use for important data (it counts
        // space it can purge), as Apple recommends before a large download.
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        result(values?.volumeAvailableCapacityForImportantUsage)
      case "excludeFromBackup":
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
          try url.setResourceValues(values)
          result(nil)
        } catch {
          result(FlutterError(code: "exclude_failed", message: "\(error)", details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    storageChannel = channel
  }
}
