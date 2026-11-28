import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The in-process iSH sandbox channel (lib/src/local/ish_native.dart).
    // Registered as soon as the engine exists so the Dart side can probe it
    // while the local-deployment screen is still loading.
    ISHBridge.register(with: engineBridge.applicationRegistrar.messenger())
  }
}
