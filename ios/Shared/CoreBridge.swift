// The Swift side of FortivaCore, the shared Go tunnel core
// (windows/core/apple, built by ios/core/build.sh). The app checks doors
// with it and the packet tunnel extension runs the tunnel with it. This
// file is compiled into both targets.

import Foundation
import FortivaCore

/// What FortivaCore answered: `{"ok":true,"result":...}` or
/// `{"ok":false,"error":{"code":...,"message":...}}`, the desktop pipe's
/// framing (windows/core/internal/control).
struct CoreAnswer {
    let ok: Bool
    let result: Any?
    let code: String?
    let message: String?

    init(ok: Bool, result: Any?, code: String?, message: String?) {
        self.ok = ok
        self.result = result
        self.code = code
        self.message = message
    }

    /// Reads the JSON text the core returned. Text that is not an answer is
    /// an internal error, never a success.
    init(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json, options: [.fragmentsAllowed]),
              let map = object as? [String: Any],
              let ok = map["ok"] as? Bool else {
            self.init(ok: false, result: nil, code: CoreCode.internal, message: "the core gave no answer")
            return
        }
        let error = map["error"] as? [String: Any]
        let result = map["result"]
        self.init(
            ok: ok,
            result: result is NSNull ? nil : result,
            code: error?["code"] as? String,
            message: error?["message"] as? String
        )
    }

    static func failure(_ code: String, _ message: String) -> CoreAnswer {
        CoreAnswer(ok: false, result: nil, code: code, message: message)
    }

    /// The result as a map, or nil.
    var map: [String: Any]? { result as? [String: Any] }
}

/// Error codes of the core (windows/core/internal/control/protocol.go), and
/// the one this file adds.
enum CoreCode {
    static let badRequest = "BAD_REQUEST"
    static let invalidLink = "INVALID_LINK"
    static let startFailed = "START_FAILED"
    static let notConnected = "NOT_CONNECTED"
    static let timeout = "TIMEOUT"
    static let `internal` = "INTERNAL"
    /// A call made on the main thread. The core's calls block for seconds
    /// (prepare looks names up and fetches through the doors; a door check
    /// lasts up to its timeout), so a call there would freeze the app and
    /// iOS's watchdog could end it. The bridge refuses it instead.
    static let mainThread = "MAIN_THREAD"
}

/// The calls the app and the extension make into FortivaCore. A protocol,
/// so the tests can stand in for the core.
protocol CoreCalling: AnyObject {
    /// FortivaInit: start the binding afresh with these parameters.
    func initialize(_ params: [String: Any]) -> CoreAnswer
    /// FortivaCall: one call, `{"v":1,"method":...,"params":...}`.
    func call(_ method: String, _ params: [String: Any]?) -> CoreAnswer
    /// FortivaAttachTun: attach the utun descriptor to the prepared tunnel.
    func attachTun(_ fd: Int32) -> CoreAnswer
}

/// FortivaCore itself. Every function refuses the main thread
/// (CoreCode.mainThread) rather than block it.
final class FortivaCoreBridge: CoreCalling {
    static let shared = FortivaCoreBridge()

    /// The protocol version of the core's calls (control.ProtocolVersion).
    static let protocolVersion = 1

    func initialize(_ params: [String: Any]) -> CoreAnswer {
        if Thread.isMainThread { return Self.refusedOnMain }
        guard let text = Self.json(params) else {
            return .failure(CoreCode.badRequest, "the parameters are not JSON")
        }
        return Self.take(FortivaInit(text))
    }

    func call(_ method: String, _ params: [String: Any]?) -> CoreAnswer {
        if Thread.isMainThread { return Self.refusedOnMain }
        var request: [String: Any] = ["v": Self.protocolVersion, "method": method]
        if let params = params { request["params"] = params }
        guard let text = Self.json(request) else {
            return .failure(CoreCode.badRequest, "the parameters are not JSON")
        }
        return Self.take(FortivaCall(text))
    }

    func attachTun(_ fd: Int32) -> CoreAnswer {
        if Thread.isMainThread { return Self.refusedOnMain }
        return Self.take(FortivaAttachTun(fd))
    }

    private static let refusedOnMain = CoreAnswer.failure(
        CoreCode.mainThread, "FortivaCore is never called on the main thread"
    )

    /// The JSON text of a map, or nil when it holds something JSON cannot.
    static func json(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Reads and frees a string the core returned.
    private static func take(_ text: UnsafeMutablePointer<CChar>?) -> CoreAnswer {
        guard let text = text else {
            return .failure(CoreCode.internal, "the core gave no answer")
        }
        defer { FortivaFree(text) }
        return CoreAnswer(json: Data(bytes: text, count: strlen(text)))
    }
}
