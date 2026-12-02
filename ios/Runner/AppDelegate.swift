import Flutter
import UIKit

// The app uses the UIScene life cycle (Info.plist,
// UIApplicationSceneManifest): FlutterSceneDelegate makes the window and
// the FlutterViewController from Main.storyboard when the scene connects,
// after didFinishLaunching. So the plugins and the tunnel's channels are set
// up in didInitializeImplicitFlutterEngine, once that view's engine exists.
@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, FlutterStreamHandler {
    private var eventSink: FlutterEventSink?
    private var tunnelChannel: TunnelChannel?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // The status stream starts at launch, before Dart listens. A line
        // sent before then is kept in lastLine, which onListen sends.
        TunnelManager.shared.onLine = { [weak self] line in self?.eventSink?(line) }
        TunnelManager.shared.start()
        _ = NetworkFacts.shared
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        let messenger = engineBridge.applicationRegistrar.messenger()

        // The tunnel's calls (TunnelChannel) and its status stream
        // (TunnelManager), as Android names and answers them.
        let channel = TunnelChannel()
        tunnelChannel = channel
        FlutterMethodChannel(name: "com.vpn.fortivavpn/tunnel", binaryMessenger: messenger)
            .setMethodCallHandler { call, result in
                channel.handle(call.method, call.arguments, result)
            }
        FlutterEventChannel(name: "com.vpn.fortivavpn/tunnel/status", binaryMessenger: messenger)
            .setStreamHandler(self)
    }

    // MARK: - FlutterStreamHandler

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        eventSink = events
        // The status iOS reported last. Before the configuration has loaded
        // there is none, and the load sends it.
        if let line = TunnelManager.shared.lastLine { events(line) }
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        eventSink = nil
        return nil
    }
}
