import Foundation

/// JavaScript injected at document start. It exposes the same `window.MoonCastNative` contract
/// the official Android client uses, so the existing React frontend switches into "native shell" mode:
/// playback goes through the iOS native player, settings open the native sheet, etc.
enum BridgeScript {
    static func source(versionName: String, versionCode: String) -> String {
        let nameLiteral = jsStringLiteral(versionName)
        let code = Int(versionCode) ?? 1
        return """
        (function () {
          if (window.MoonCastNative && window.MoonCastNative.__mooncastIOS) { return; }
          var post = function (action, payload) {
            try {
              window.webkit.messageHandlers.mooncast.postMessage({ action: action, payload: payload === undefined ? null : payload });
            } catch (err) {}
          };
          window.MoonCastNative = {
            __mooncastIOS: true,
            getCapabilities: function () {
              return JSON.stringify({ platform: 'ios', flavor: 'mobile', player: 'native', ota: false, versionCode: \(code), versionName: \(nameLiteral) });
            },
            openPlayer: function (payloadJson) { post('openPlayer', String(payloadJson || '')); },
            openServerSettings: function () { post('openServerSettings', ''); },
            checkUpdate: function () { post('checkUpdate', ''); },
            copyDiagnosticLogs: function () { post('copyDiagnosticLogs', ''); },
            syncAuthToken: function (token) { post('syncAuthToken', String(token || '')); },
            setStatusBarDarkIcons: function (lightBg) { post('setStatusBarDarkIcons', !!lightBg); }
          };
          try { window.dispatchEvent(new Event('mooncast:native-ready')); } catch (err) {}
        })();
        """
    }

    private static func jsStringLiteral(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return "'\(escaped)'"
    }
}
