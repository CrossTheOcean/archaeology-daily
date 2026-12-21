import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var store: ReportStore!
    /// 桌面面板改成懒创建：默认关闭时连对象都不存在，
    /// 也就不会有两个 WKWebView 和两个 WebContent 进程白占内存。
    private var panel: CardPanelController?
    /// 阅读窗口。菜单栏图标被挤到刘海外，Dock 图标是主入口。
    private var reader: ReaderWindowController?
    /// 菜单栏弹窗。懒创建：第一次点图标时才建
    private var popover: PopoverController?
    private var status: StatusItemController!
    var selfTest = false
    var toggleTest = false
    var readerTest = false
    var popoverTest = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        installMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Paths.ensureDirs()
        Log.shared.info("启动，日报目录：\(Prefs.shared.config.reportDir)")

        let config = Prefs.shared.config
        store = ReportStore(reportDir: config.reportDir)
        status = StatusItemController()

        NSApp.applicationIconImage = AppIcon.make()
        Log.shared.info("Dock 图标已设置 512x512")

        wireUp()

        store.onChange = { [weak self] state in self?.render(state) }
        store.start()
        render(store.state)   // 这时 panel 还是 nil，面板那一段是空操作

        if Prefs.shared.panelVisible {
            ensurePanel().show()
        } else {
            Log.shared.info("桌面面板默认关闭，不创建面板与 WebView")
        }

        // 弹窗自检：启动后自动弹出一次，用来核对真实弹窗的显示
        if popoverTest {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, let button = self.status.button else { return }
                self.togglePopover(from: button)
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.panel?.reclampForCurrentMode()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.status.logState()
        }

        if selfTest {
            ensurePanel().show()   // 自检要覆盖面板路径，否则面板回归测不出来
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                self.printDiagnostics()
                exit(0)
            }
        }

        if toggleTest {
            ensurePanel().show()
            runToggleTest()
        }

        if readerTest {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                print(self.reader?.diagnostics ?? "reader 未创建")
                print("reportDir=\(Prefs.shared.config.reportDir)")
                print("badge=\(NSApp.dockTile.badgeLabel ?? "清空")")
                self.reader?.hide()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { exit(0) }
            }
        }
    }

    // MARK: - 主菜单
    // .regular 之后没有主菜单就等于 ⌘Q 失效、菜单栏一片空白，看着像程序坏了一半

    private func installMainMenu() {
        let name = "考古日报"
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于\(name)",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏\(name)",
                        action: #selector(NSApplication.hide(_:)),
                        keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其他",
                                         action: #selector(NSApplication.hideOtherApplications(_:)),
                                         keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "显示全部",
                        action: #selector(NSApplication.unhideAllApplications(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出\(name)",
                        action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        // 给 ⌘W / ⌘M 一个归宿，target 留 nil 交给响应链
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口",
                           action: #selector(NSWindow.performClose(_:)),
                           keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化",
                           action: #selector(NSWindow.performMiniaturize(_:)),
                           keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
        Log.shared.info("主菜单已安装")
    }

    // MARK: - 应用级回调

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// 点 Dock 图标（或 open -a 一个已在运行的实例）走这里
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let reader, reader.isOpen {
            reader.bringToFront()
        } else {
            openReader()
        }
        return true
    }

    private func openReader() {
        let controller = ensureReader()
        if let report = store?.state.report {
            Prefs.shared.markSeen(report.fileDate)
        }
        controller.show(state: store.state, copy: Prefs.shared.copy, config: Prefs.shared.config)
        render(store.state)   // 已读状态变了，角标与菜单栏标题要跟着刷
    }

    @discardableResult
    private func ensureReader() -> ReaderWindowController {
        if let existing = reader { return existing }
        let controller = ReaderWindowController(config: Prefs.shared.config)
        controller.onCommand = { [weak self] command in self?.handle(command) }
        reader = controller
        return controller
    }

    /// 只在「今天这期还没看过」时出数字，与菜单栏红点同语义
    private func updateDockBadge(_ state: StoreState) {
        guard NSApp.activationPolicy() == .regular else { return }
        let label: String? = {
            guard case .today = state, let report = state.report else { return nil }
            guard Prefs.shared.isUnread(report.fileDate) else { return nil }
            let count = report.visibleEntries.count
            return count == 0 ? nil : (count > 99 ? "99+" : "\(count)")
        }()
        let tile = NSApp.dockTile
        guard tile.badgeLabel != label else { return }   // 值没变就不碰，避免无意义重绘
        tile.badgeLabel = label
        tile.display()
        Log.shared.info("Dock 角标=\(label ?? "清空")")
    }

    /// 面板懒创建，幂等。创建、接回调、灌一遍当前数据三件事都在这里做。
    /// onCommand / onExternalOpen 原本接在 wireUp() 里，面板不存在时没处接，
    /// 必须搬过来——漏搬的后果是卡片里所有按钮和外链失灵，而且不报错。
    @discardableResult
    private func ensurePanel() -> CardPanelController {
        if let existing = panel { return existing }

        let controller = CardPanelController(config: Prefs.shared.config)
        controller.onCommand = { [weak self] command in self?.handle(command) }
        controller.onExternalOpen = { url in NSWorkspace.shared.open(url) }
        panel = controller

        // 启动时那次 render 早于面板创建（那时是空操作），这里补一次当前状态，
        // 否则面板要等下一次 FSEvent 才有内容，可能等到明天。
        if let store = store {
            controller.apply(state: store.state, copy: Prefs.shared.copy)
        }
        Log.shared.info("面板已创建（懒创建）")
        return controller
    }

    /// 收起 → 展开各来一次，打印三次 frame。用来验证「左上角不动」这条不变量。
    /// 走的是和真实点击完全相同的命令链路（handle → collapse/expand）。
    private func runToggleTest() {
        let savedSeen = Prefs.shared.lastSeenDate
        let savedCollapsed = Prefs.shared.panelCollapsed
        let savedX = Prefs.shared.panelOriginX
        let savedY = Prefs.shared.panelTopY

        let panel = ensurePanel()
        // 起点固定为展开：否则用户偏好是收起时，「收起后」那行和「初始」一模一样，看着像测坏了
        panel.setCollapsed(false, animated: false)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            print("初始  \(panel.frameSnapshot) bar=\"\(panel.lastBarSummary)\"")
            self.handle("collapse")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                print("收起后 \(panel.frameSnapshot) bar=\"\(panel.lastBarSummary)\"")
                self.handle("expand")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    print("展开后 \(panel.frameSnapshot) bar=\"\(panel.lastBarSummary)\"")
                    print("已读标记 lastSeen=\(Prefs.shared.lastSeenDate)")
                    // 测试不能留下痕迹，否则会永久改掉用户的折叠状态和位置
                    Prefs.shared.lastSeenDate = savedSeen
                    Prefs.shared.panelCollapsed = savedCollapsed
                    Prefs.shared.panelOriginX = savedX
                    Prefs.shared.panelTopY = savedY
                    print("已恢复 lastSeen=\(Prefs.shared.lastSeenDate) collapsed=\(Prefs.shared.panelCollapsed)")
                    exit(0)
                }
            }
        }
    }

    func printDiagnostics() {
        if let panel = panel {
            print(panel.diagnostics)
        } else {
            print("panel 未创建（panelVisible=false，懒创建未触发）")
        }
        print(status.diagnostics)
        print(reader?.diagnostics ?? "reader 未创建")
        print("badge=\(NSApp.dockTile.badgeLabel ?? "清空")")
        if let report = store.state.report {
            print("report fileDate=\(report.fileDate) weekday=\(report.weekday) entries=\(report.visibleEntries.count) conf=\(report.parseConfidence)")
        } else {
            print("report 无数据，state=\(store.state)")
        }
        print("prefs lastSeen=\(Prefs.shared.lastSeenDate) panelVisible=\(Prefs.shared.panelVisible) panelCollapsed=\(Prefs.shared.panelCollapsed)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.stop()
        Log.shared.info("退出")
    }

    // MARK: - 装配

    private func wireUp() {
        status.onCommand = { [weak self] command in self?.handle(command) }
        status.onOpenReader = { [weak self] in self?.openReader() }
        status.onTogglePopover = { [weak self] button in self?.togglePopover(from: button) }
        status.onRefresh = { [weak self] in self?.store.reload(force: true) }
        status.onTogglePanel = { [weak self] in self?.togglePanel() }
        status.onReveal = { [weak self] in self?.revealInFinder() }
        status.onQuit = { NSApp.terminate(nil) }
        status.onHistoryPick = { [weak self] file in self?.store.preview(file) }
        status.onBackToLatest = { [weak self] in self?.store.backToLatest() }
        status.onToggleLoginItem = { [weak self] in self?.toggleLoginItem() }
        // 面板没创建时按「不在桌面上、未收起」回答，菜单勾选态才诚实
        status.panelVisibleProvider = { [weak self] in self?.panel?.isVisible ?? false }
        status.collapsedProvider = { [weak self] in self?.panel?.isCollapsed ?? false }
        status.onToggleCollapse = { [weak self] in self?.panel?.toggleCollapsed() }
    }

    private func handle(_ command: String) {
        switch command {
        case "open-report":
            openCurrentReport()
        case "latest":
            store.backToLatest()
        case "menu":
            status.showMenuAtMouse()
        case "collapse":
            // 只有面板自己会发这条；面板不存在时静默忽略，
            // 不能为了「收起」反过来去创建一个面板出来
            panel?.setCollapsed(true, animated: true)
        case "expand":
            expandPanel()
        default:
            if command.hasPrefix("open-pdf/") {
                let raw = String(command.dropFirst("open-pdf/".count))
                guard let index = Int(raw), index > 0 else {
                    Log.shared.warn("非法 open-pdf 命令：\(command)")
                    NSSound.beep()
                    return
                }
                openPaper(at: index)
            }
        }
    }

    private func openPaper(at index: Int) {
        guard let report = store.state.report,
              let entry = report.visibleEntries.first(where: { $0.index == index }) else {
            Log.shared.warn("open-pdf 未找到条目：\(index)")
            NSSound.beep()
            return
        }
        let action = LocalPaperResolver.openAction(for: entry,
                                                   archiveRoot: LocalPaperResolver.archiveRoot(for: report),
                                                   fileDate: report.fileDate)
        switch action {
        case .local(let fileURL):
            NSWorkspace.shared.open(fileURL)
            Log.shared.info("打开本地 PDF：\(fileURL.lastPathComponent)")
        case .web(let url, let reason, let missingLocalFile):
            if let missingLocalFile {
                Log.shared.warn("本地 PDF 点击时缺失或校验失败（\(missingLocalFile)），回退打开网页：\(reason ?? "")")
            } else {
                Log.shared.info("无本地 PDF，打开网页原文（第 \(entry.index) 条）：\(url.absoluteString)")
            }
            NSWorkspace.shared.open(url)
        case .none:
            Log.shared.warn("第 \(entry.index) 条既无本地 PDF 也无网页链接")
            NSSound.beep()
        }
    }

    /// 展开就算「开始看了」，与点开菜单栏弹窗同一语义。
    /// 顺序要紧：先标记已读再渲染，小条红点与菜单栏圆点才会同步熄灭；
    /// 展开态文档里没有红点，HTML 不变，所以展开瞬间不会重载、不会闪。
    private func expandPanel() {
        guard let panel = panel else { return }
        if let report = store.state.report {
            Prefs.shared.markSeen(report.fileDate)
        }
        panel.setCollapsed(false, animated: true)
        render(store.state)
    }

    // MARK: - 渲染

    private func render(_ state: StoreState) {
        let config = Prefs.shared.config
        let copy = Prefs.shared.copy
        let history = ReportStore.historyFiles(in: config.reportDir, limit: 7)
        status.update(state: state,
                      copy: copy,
                      config: config,
                      history: history,
                      isPreviewing: store.isPreviewing)
        panel?.apply(state: state, copy: copy)   // 面板没建就是空操作，不能在这里创建
        popover?.apply(state: state, copy: copy)  // 弹窗没建也是空操作
        reader?.applyIfOpen(state: state, copy: copy, config: config)
        updateDockBadge(state)
    }

    // MARK: - 动作

    private func togglePopover(from button: NSStatusBarButton) {
        let controller = ensurePopover()
        if controller.isShown {
            controller.close()
            return
        }
        if let report = store.state.report {
            Prefs.shared.markSeen(report.fileDate)
        }
        controller.apply(state: store.state, copy: Prefs.shared.copy)
        controller.show(relativeTo: button)
        render(store.state)   // 已读状态变了，菜单栏圆点要跟着灭
    }

    @discardableResult
    private func ensurePopover() -> PopoverController {
        if let existing = popover { return existing }
        let controller = PopoverController(config: Prefs.shared.config)
        controller.onCommand = { [weak self] command in self?.handle(command) }
        controller.onExternalOpen = { url in NSWorkspace.shared.open(url) }
        popover = controller
        return controller
    }

    private func togglePanel() {
        // 已经显示 → 关掉，但不销毁，下次打开复用
        if let existing = panel, existing.isVisible {
            existing.hide()
            Prefs.shared.panelVisible = false
            Log.shared.info("桌面面板已关闭")
            return
        }

        let isFirstCreation = (panel == nil)
        let controller = ensurePanel()

        // 第一次从菜单打开时先给 200×40 小条，而不是整块 372×620。
        // 必须在 show() 之前——duration=0 是同步改尺寸，反过来会闪一帧大卡片。
        if isFirstCreation && !controller.isCollapsed {
            controller.setCollapsed(true, animated: false)
        }

        controller.show()
        Prefs.shared.panelVisible = true
        render(store.state)
    }

    private func toggleLoginItem() {
        if LoginItem.isEnabled {
            if let failure = LoginItem.disable() {
                Log.shared.error("取消开机自启失败：\(failure)")
            }
        } else {
            if let failure = LoginItem.enable() {
                Log.shared.error("设置开机自启失败：\(failure)")
                LoginItem.openSystemSettings()
            }
        }
        render(store.state)
    }

    private func openCurrentReport() {
        guard let report = store.state.report else { return }
        let url = URL(fileURLWithPath: report.sourcePath)
        NSWorkspace.shared.open(url)
        Log.shared.info("打开完整日报：\(report.sourcePath)")
    }

    private func revealInFinder() {
        let dir = Prefs.shared.config.reportDir
        NSWorkspace.shared.open(URL(fileURLWithPath: dir))
    }
}
