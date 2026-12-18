import AppKit

final class StatusItemController: NSObject {

    private let statusItem: NSStatusItem

    private var state: StoreState = .none(waitingMinutes: nil)
    private var copy: Copy = Copy.defaults()
    private var config: Config = Config.defaults()
    private var history: [FileInfo] = []
    private var isPreviewing = false

    var onCommand: ((String) -> Void)?
    var onOpenReader: (() -> Void)?
    var onTogglePopover: ((NSStatusBarButton) -> Void)?
    var onTogglePanel: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onHistoryPick: ((FileInfo) -> Void)?
    var onBackToLatest: (() -> Void)?
    var onQuit: (() -> Void)?
    var onReveal: (() -> Void)?
    var onToggleLoginItem: (() -> Void)?
    var onToggleCollapse: (() -> Void)?
    var collapsedProvider: (() -> Bool)?
    var panelVisibleProvider: (() -> Bool)?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "doc.text.magnifyingglass",
                                accessibilityDescription: "考古日报")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeft
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "考古日报"
        }
        statusItem.autosaveName = "com.crosstheocean.archaeologydaily.status"
    }

    /// 弹窗要挂在菜单栏按钮上
    var button: NSStatusBarButton? { statusItem.button }

    // MARK: - 更新

    func update(state: StoreState, copy: Copy, config: Config, history: [FileInfo], isPreviewing: Bool) {
        self.state = state
        self.copy = copy
        self.config = config
        self.history = history
        self.isPreviewing = isPreviewing
        refreshTitle()
        if let report = state.report {
            statusItem.button?.toolTip = "考古日报 \(ReportStore.displayDate(report.fileDate)) · \(report.visibleEntries.count) 条"
        }
    }

    private func refreshTitle() {
        guard let button = statusItem.button else { return }
        let report = state.report
        let isToday: Bool = {
            if case .today = state { return true }
            return false
        }()
        let unread = report.map { Prefs.shared.isUnread($0.fileDate) } ?? false

        var countText = ""
        if let report {
            countText = "\(report.visibleEntries.count)"
        }

        let title = NSMutableAttributedString()
        let dotColor: NSColor
        var dot: String?

        if report == nil {
            dot = "○"
            dotColor = .secondaryLabelColor
        } else if isToday {
            dot = unread ? "●" : nil
            dotColor = unread ? .systemRed : .secondaryLabelColor
        } else {
            dot = "○"
            dotColor = .secondaryLabelColor
        }

        if let dot {
            title.append(NSAttributedString(string: dot, attributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .bold),
                .foregroundColor: dotColor,
                .baselineOffset: 0.6
            ]))
            title.append(NSAttributedString(string: " ", attributes: [
                .font: NSFont.systemFont(ofSize: 10)
            ]))
        }
        if !countText.isEmpty {
            title.append(NSAttributedString(string: countText, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: NSColor.labelColor
            ]))
        }
        button.attributedTitle = title
    }

    // MARK: - 自检

    /// 状态栏项落在菜单栏的哪个位置。判的是屏幕几何，不是 occlusionState
    /// （这台机器上它永远是 false，既不能证真也不能证伪）。
    enum MenuBarZone: String {
        case visible = "可见段"
        case inNotch = "刘海内"
        case leftOfNotch = "刘海左侧"
        case noNotch = "无刘海屏"
    }

    struct MenuBarGeometry {
        /// 用「是否与右段/左段有交叠」判断，不用 midX：
        /// 项跨在刘海边界上时 midX 会误判成"在刘海里"，实际左半边是可见的。
        static func zone(frame: NSRect, screen: NSScreen?) -> MenuBarZone {
            guard let screen,
                  let left = screen.auxiliaryTopLeftArea?.maxX,
                  let right = screen.auxiliaryTopRightArea?.minX,
                  right > left + 1 else { return .noNotch }
            if frame.minX >= right - 0.5 { return .visible }
            if frame.maxX <= left + 0.5 { return .leftOfNotch }
            return .inNotch
        }

        static func boundsText(_ screen: NSScreen?) -> String {
            guard let screen,
                  let left = screen.auxiliaryTopLeftArea?.maxX,
                  let right = screen.auxiliaryTopRightArea?.minX else { return "刘海=（无）" }
            return "刘海=\(Int(left))..\(Int(right))"
        }
    }

    var diagnostics: String {
        guard let button = statusItem.button else { return "statusItem: 没有按钮" }
        guard let window = button.window else { return "statusItem: 按钮还没上屏" }
        let f = window.frame
        let zone = MenuBarGeometry.zone(frame: f, screen: window.screen ?? NSScreen.main)
        return "statusItem visible=\(statusItem.isVisible) zone=\(zone.rawValue) "
            + "buttonFrame=(\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height))) "
            + "title=\"\(button.attributedTitle.string)\""
    }

    /// 启动几秒后给一句结论：图标到底在菜单栏的哪一段。
    /// 这台机器的菜单栏有 19 项共 859pt，可用只有 642pt，本项被挤到刘海左侧。
    func logState() {
        guard let button = statusItem.button else {
            Log.shared.warn("状态栏项：没有按钮")
            return
        }
        guard let window = button.window else {
            Log.shared.warn("状态栏项：按钮还没进窗口")
            return
        }
        let frame = window.frame
        let screen = window.screen ?? NSScreen.main
        let zone = MenuBarGeometry.zone(frame: frame, screen: screen)
        let base = "状态栏项 title=\"\(button.attributedTitle.string)\" "
            + "frame=(\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width))x\(Int(frame.height))) "
            + "\(MenuBarGeometry.boundsText(screen)) 屏幕可见=\(window.occlusionState.contains(.visible))"

        switch zone {
        case .leftOfNotch:
            Log.shared.warn(base + " → 菜单栏已排满，本图标被挤到刘海左侧（x=\(Int(frame.minX)) 小于刘海左边界），"
                            + "屏幕上看不见。用 Dock 图标打开即可。")
        case .inNotch:
            Log.shared.warn(base + " → 本图标落在刘海正下方（\(Int(frame.minX))..\(Int(frame.maxX))），"
                            + "屏幕上看不见。用 Dock 图标打开即可。")
        case .visible:
            Log.shared.info(base + " → 图标在可见段")
        case .noNotch:
            Log.shared.info(base + " → 无刘海（或外接屏），按可见处理")
        }
    }

    // MARK: - 点击

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        let isRight = event.type == .rightMouseUp || event.modifierFlags.contains(.control)
        if isRight {
            showMenu()
        } else {
            onTogglePopover?(sender)
        }
    }

    // MARK: - 右键菜单

    /// 从卡片里的「⋯」按钮调用：在鼠标位置弹出同一个菜单
    func showMenuAtMouse() {
        let menu = buildMenu()
        let point = NSEvent.mouseLocation
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    private func showMenu() {
        statusItem.menu = buildMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        if let report = state.report {
            let head = NSMenuItem(title: "\(ReportStore.displayDate(report.fileDate)) · 收录 \(report.visibleEntries.count) 条",
                                  action: nil, keyEquivalent: "")
            head.isEnabled = false
            menu.addItem(head)
            menu.addItem(.separator())
        }

        let open = NSMenuItem(title: copy.menuOpenFull, action: #selector(menuOpenReport), keyEquivalent: "o")
        open.target = self
        menu.addItem(open)

        let reader = NSMenuItem(title: "在阅读窗口打开", action: #selector(menuOpenReader), keyEquivalent: "")
        reader.target = self
        menu.addItem(reader)

        let reveal = NSMenuItem(title: copy.menuRevealInFinder, action: #selector(menuReveal), keyEquivalent: "")
        reveal.target = self
        menu.addItem(reveal)

        if !history.isEmpty {
            menu.addItem(.separator())
            let historyItem = NSMenuItem(title: copy.menuHistory, action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for (index, file) in history.prefix(7).enumerated() {
                let isCurrent = state.report?.fileDate == file.date
                let item = NSMenuItem(title: ReportStore.displayDate(file.date) + (isCurrent ? "  ✓" : ""),
                                      action: #selector(menuPickHistory(_:)),
                                      keyEquivalent: index < 9 ? "\(index + 1)" : "")
                item.tag = index
                item.target = self
                submenu.addItem(item)
            }
            if isPreviewing {
                submenu.addItem(.separator())
                let back = NSMenuItem(title: "回到最新一期", action: #selector(menuBackToLatest), keyEquivalent: "")
                back.target = self
                submenu.addItem(back)
            }
            historyItem.submenu = submenu
            menu.addItem(historyItem)
        }

        menu.addItem(.separator())

        // 「显示/隐藏」和「收起成小条」是两回事，收进子菜单免得看混
        let panelSection = NSMenuItem(title: copy.menuPanelSection, action: nil, keyEquivalent: "")
        let panelMenu = NSMenu()
        let visibleItem = NSMenuItem(title: copy.menuPanelVisible,
                                     action: #selector(menuTogglePanel),
                                     keyEquivalent: "d")
        visibleItem.target = self
        let isPanelVisible = panelVisibleProvider?() ?? true
        visibleItem.state = isPanelVisible ? .on : .off
        panelMenu.addItem(visibleItem)

        let collapseItem = NSMenuItem(title: copy.menuPanelCollapse,
                                      action: #selector(menuToggleCollapse),
                                      keyEquivalent: "")
        collapseItem.target = self
        collapseItem.state = (collapsedProvider?() ?? false) ? .on : .off
        collapseItem.isEnabled = isPanelVisible
        panelMenu.addItem(collapseItem)

        panelSection.submenu = panelMenu
        menu.addItem(panelSection)

        let refresh = NSMenuItem(title: copy.menuRefresh, action: #selector(menuRefresh), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)

        let login = NSMenuItem(title: "开机自动启动", action: #selector(menuToggleLoginItem), keyEquivalent: "")
        login.target = self
        login.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: copy.menuQuit, action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    @objc private func menuToggleLoginItem() {
        onToggleLoginItem?()
    }

    @objc private func menuOpenReader() {
        onOpenReader?()
    }

    @objc private func menuOpenReport() {
        onCommand?("open-report")
    }

    @objc private func menuReveal() {
        onReveal?()
    }

    @objc private func menuTogglePanel() {
        onTogglePanel?()
    }

    @objc private func menuToggleCollapse() {
        onToggleCollapse?()
    }

    @objc private func menuRefresh() {
        onRefresh?()
    }

    @objc private func menuQuit() {
        onQuit?()
    }

    @objc private func menuBackToLatest() {
        onBackToLatest?()
    }

    @objc private func menuPickHistory(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < history.count else { return }
        onHistoryPick?(history[sender.tag])
    }
}
