import Foundation
import ServiceManagement

/// 开机自动启动：用系统原生的登录项接口（macOS 13+）。
/// 早期实现走 launchd plist，但当前环境下 launchctl 写不进用户域，
/// 因此改成由程序自己向系统注册登录项。
enum LoginItem {

    static var isAvailable: Bool {
        if #available(macOS 13.0, *) { return true }
        return false
    }

    static var isEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    static var statusText: String {
        guard #available(macOS 13.0, *) else { return "当前系统不支持" }
        switch SMAppService.mainApp.status {
        case .enabled: return "已启用"
        case .notRegistered: return "未注册"
        case .notFound: return "系统没找到这个程序"
        case .requiresApproval: return "等待你在系统设置里允许"
        @unknown default: return "未知状态"
        }
    }

    /// 返回 nil 表示成功，否则返回错误说明
    @discardableResult
    static func enable() -> String? {
        guard #available(macOS 13.0, *) else { return "当前系统不支持登录项接口" }
        do {
            try SMAppService.mainApp.register()
            return nil
        } catch {
            return "\(error.localizedDescription)（错误码 \((error as NSError).code)）"
        }
    }

    @discardableResult
    static func disable() -> String? {
        guard #available(macOS 13.0, *) else { return "当前系统不支持登录项接口" }
        do {
            try SMAppService.mainApp.unregister()
            return nil
        } catch {
            return "\(error.localizedDescription)（错误码 \((error as NSError).code)）"
        }
    }

    /// 状态变成「等待允许」时，把用户送到系统设置的登录项页面
    static func openSystemSettings() {
        if #available(macOS 13.0, *) {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
