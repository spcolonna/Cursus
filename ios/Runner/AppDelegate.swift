import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Necesario para que las notificaciones locales programadas se muestren
    // también con la app en primer plano (iOS 10+).
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate =
        self as? UNUserNotificationCenterDelegate
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Reloj monotónico (incluye el tiempo dormido y no se puede cambiar a
    // mano): lo usa TrustedTimeService para el reloj del juego.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CursusClock") {
      let channel = FlutterMethodChannel(
        name: "cursus/clock", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "elapsedRealtime" {
          result(Int(clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000_000))
        } else if call.method == "bootId" {
          result(AppDelegate.bootSessionId())
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }

    // Número del ícono: cuántas decisiones esperan (NotificationScheduler).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CursusBadge") {
      let channel = FlutterMethodChannel(
        name: "cursus/badge", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "set", let count = call.arguments as? Int else {
          result(FlutterMethodNotImplemented)
          return
        }
        if #available(iOS 16.0, *) {
          UNUserNotificationCenter.current().setBadgeCount(count) { _ in }
        } else {
          UIApplication.shared.applicationIconBadgeNumber = count
        }
        result(nil)
      }
    }
  }

  /// Identificador único de este encendido del teléfono (cambia al
  /// reiniciar, no al cambiar la hora). nil si el sistema no lo da.
  static func bootSessionId() -> String? {
    var size = 0
    guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0
    else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0
    else { return nil }
    return String(cString: buffer)
  }
}
