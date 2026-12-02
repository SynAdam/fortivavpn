import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterStreamHandler {
    private var eventSink: FlutterEventSink?
    private var tunnelChannel: TunnelChannel?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let controller = window?.rootViewController as! FlutterViewController
        let messenger = controller.binaryMessenger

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

        TunnelManager.shared.onLine = { [weak self] line in self?.eventSink?(line) }
        TunnelManager.shared.start()
        _ = NetworkFacts.shared

        GeneratedPluginRegistrant.register(with: self)
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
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
