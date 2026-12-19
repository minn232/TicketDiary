import Flutter
import UIKit
import FirebaseMessaging
import firebase_messaging
import google_mobile_ads

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var adsChannel: FlutterMethodChannel?
  private var notificationSettingsChannel: FlutterMethodChannel?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // UIScene의 Flutter 엔진 생성보다 먼저 알림 delegate를 연결한다.
    FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    // Release 최적화 빌드도 개발 서명으로 설치할 수 있다.
    // DEBUG 매크로 대신 실제 provisioning profile에서 APNs 환경을 추론한다.
    Messaging.messaging().setAPNSToken(deviceToken, type: .unknown)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    FLTGoogleMobileAdsPlugin.registerNativeAdFactory(
      engineBridge.pluginRegistry, factoryId: "ticketDiaryNewsCard", nativeAdFactory: NewsNativeAdFactory()
    )
    if let adsRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "TicketDiaryAds") {
      let channel = FlutterMethodChannel(name: "ticketdiary/ads", binaryMessenger: adsRegistrar.messenger())
      adsChannel = channel
      channel.setMethodCallHandler { call, result in
        if call.method == "appId" { result(Bundle.main.object(forInfoDictionaryKey: "GADApplicationIdentifier")) }
        else { result(FlutterMethodNotImplemented) }
      }
    }
    guard let registrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "TicketDiaryNotifications"
    ) else { return }
    let channel = FlutterMethodChannel(
      name: "ticketdiary/notifications", binaryMessenger: registrar.messenger()
    )
    notificationSettingsChannel = channel
    channel.setMethodCallHandler { call, result in
      guard call.method == "settings" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(FlutterError(code: "settings-unavailable", message: "설정을 열 수 없어요.", details: nil))
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in
        if opened {
          result(nil)
        } else {
          result(FlutterError(code: "settings-unavailable", message: "설정을 열 수 없어요.", details: nil))
        }
      }
    }
  }
}
