import AppKit

let arguments = CommandLine.arguments

if let dumpFlag = arguments.firstIndex(of: "--dump") {
    let dir = Prefs.shared.config.reportDir
    let explicitPath: String? = {
        if arguments.count > dumpFlag + 1 {
            let candidate = arguments[dumpFlag + 1]
            return candidate.hasPrefix("-") ? nil : candidate
        }
        return nil
    }()
    exit(ReportStore.dump(dir: dir, path: explicitPath))
}

if arguments.contains("--render-bar") {
    let config = Prefs.shared.config
    let store = ReportStore(reportDir: config.reportDir)
    store.reload(force: true)
    print(HTMLRenderer.renderBar(state: store.state, copy: Prefs.shared.copy, config: config))
    exit(0)
}

if let pdfActionFlag = arguments.firstIndex(of: "--pdf-action") {
    exit(LocalPaperResolver.runCLI(arguments: arguments, flagIndex: pdfActionFlag))
}

func renderState(arguments: [String], flag: String) -> StoreState {
    let config = Prefs.shared.config
    if let flagIndex = arguments.firstIndex(of: flag),
       arguments.count > flagIndex + 1,
       !arguments[flagIndex + 1].hasPrefix("-") {
        let path = arguments[flagIndex + 1]
        if let report = ReportStore.load(path: path) {
            return .preview(report)
        }
        FileHandle.standardError.write("读取日报失败：\(path)\n".data(using: .utf8)!)
        exit(1)
    }
    let store = ReportStore(reportDir: config.reportDir)
    store.reload(force: true)
    return store.state
}

if arguments.contains("--render") {
    let state = renderState(arguments: arguments, flag: "--render")
    let html = HTMLRenderer.render(state: state, copy: Prefs.shared.copy,
                                   config: Prefs.shared.config, density: "panel")
    print(html)
    exit(0)
}

// 与 --render 平行：输出菜单栏弹窗那一版的 HTML，用来核对弹窗尺寸下的排版
if arguments.contains("--render-popover") {
    let state = renderState(arguments: arguments, flag: "--render-popover")
    print(HTMLRenderer.render(state: state, copy: Prefs.shared.copy,
                              config: Prefs.shared.config, density: "popover"))
    exit(0)
}

if arguments.contains("--login-status") {
    print("登录项状态：\(LoginItem.statusText)（enabled=\(LoginItem.isEnabled)）")
    exit(0)
}

if arguments.contains("--login-enable") {
    if let failure = LoginItem.enable() {
        print("注册失败：\(failure)")
        exit(1)
    }
    print("注册成功：\(LoginItem.statusText)")
    exit(0)
}

if arguments.contains("--login-disable") {
    if let failure = LoginItem.disable() {
        print("取消注册失败：\(failure)")
        exit(1)
    }
    print("已取消：\(LoginItem.statusText)")
    exit(0)
}

// 枚举菜单栏各项的几何位置，用来验证本程序的图标落在可见段还是被挤出屏幕。
// 必须放在单实例守护之前：这一步不起 NSApplication，只读窗口列表。
if arguments.contains("--menubar-map") {
    let screen = NSScreen.main
    let left = screen?.auxiliaryTopLeftArea?.maxX
    let right = screen?.auxiliaryTopRightArea?.minX
    print("屏宽=\(Int(screen?.frame.width ?? 0)) "
          + "刘海左边界=\(left.map { Int($0) } ?? -1) 右边界=\(right.map { Int($0) } ?? -1)")
    let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    let rows: [(Int, Int, String, Int)] = list.compactMap { info in
        guard (info[kCGWindowLayer as String] as? Int) == 25,
              let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
        let owner = info[kCGWindowOwnerName as String] as? String ?? "?"
        let pid = info[kCGWindowOwnerPID as String] as? Int ?? 0
        return (Int(bounds["X"] ?? 0), Int(bounds["Width"] ?? 0), owner, pid)
    }.sorted { $0.0 < $1.0 }
    for (x, w, owner, pid) in rows {
        print("x=\(x) w=\(w) \(owner) pid=\(pid)")
    }
    exit(0)
}

// 单实例守护
let selfTest = arguments.contains("--selftest")
let toggleTest = arguments.contains("--toggle-test")
let readerTest = arguments.contains("--reader-test")
let popoverTest = arguments.contains("--popover-test")
let bundleIdentifier = "com.crosstheocean.archaeologydaily"
let myPID = ProcessInfo.processInfo.processIdentifier
let siblings = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
    .filter { $0.processIdentifier != myPID }
if !siblings.isEmpty && !selfTest && !toggleTest && !readerTest && !popoverTest {
    Log.shared.info("已有实例运行（pid \(siblings.map { $0.processIdentifier })），本次退出")
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
delegate.selfTest = selfTest
delegate.toggleTest = toggleTest
delegate.readerTest = readerTest
delegate.popoverTest = popoverTest
application.delegate = delegate
// 保持现有菜单栏应用形态；本次修复不同时切换 Dock/阅读窗口交互。
let policySet = application.setActivationPolicy(.accessory)
Log.shared.info("激活策略 accessory（set 返回 \(policySet)）")
application.run()
