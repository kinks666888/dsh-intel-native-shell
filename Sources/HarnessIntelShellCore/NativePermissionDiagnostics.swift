import AVFoundation
import ApplicationServices
import CoreGraphics
import Foundation

public enum NativePermissionDiagnostics {
    public static func report() -> String {
        let accessibility = AXIsProcessTrusted() ? "已授权" : "未授权"
        let screen = CGPreflightScreenCaptureAccess() ? "已授权" : "未授权"
        let camera = mediaStatus(AVCaptureDevice.authorizationStatus(for: .video))
        let microphone = mediaStatus(AVCaptureDevice.authorizationStatus(for: .audio))
        let automation = automationStatus()
        return """
        辅助功能：\(accessibility)
        屏幕录制：\(screen)
        摄像头：\(camera)
        麦克风：\(microphone)
        自动化：\(automation)
        """
    }

    private static func mediaStatus(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: "已授权"
        case .denied: "已拒绝"
        case .restricted: "受限制"
        case .notDetermined: "未请求"
        @unknown default: "未知"
        }
    }

    private static func automationStatus() -> String {
        var error: NSDictionary?
        let script = NSAppleScript(source: "tell application \"System Events\" to get name of first process")
        _ = script?.executeAndReturnError(&error)
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String ?? "未授权或不可用"
            return "未通过（\(message)）"
        }
        return "已授权"
    }
}
