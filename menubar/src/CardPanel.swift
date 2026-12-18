import AppKit
import QuartzCore

/// 拖动把手 / 点击热区。
/// 关键：用屏幕绝对坐标判定位移，不用 event.deltaX——窗口自己在动，
/// 窗口内坐标是常量，算不出位移；而且增量语义不完全可靠。
final class DragHandle: NSView {

    var onClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onDragEnd: (() -> Void)?

    /// 超过这个位移才算拖动，否则抬起当作点击
    private let dragThreshold: CGFloat = 4

    private var startMouse = NSPoint.zero
    private var startOrigin = NSPoint.zero
    private var latched = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        startMouse = NSEvent.mouseLocation
        startOrigin = window.frame.origin
        latched = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let point = NSEvent.mouseLocation
        if !latched {
            let moved = hypot(point.x - startMouse.x, point.y - startMouse.y)
            guard moved >= dragThreshold else { return }
            // 越过阈值才锁存为拖动，并在这儿重新取基准，避免前 4pt 被吞掉后跳一下
            latched = true
            startMouse = point
            startOrigin = window.frame.origin
            NSCursor.closedHand.push()
        }
        window.setFrameOrigin(NSPoint(x: startOrigin.x + (point.x - startMouse.x),
                                      y: startOrigin.y + (point.y - startMouse.y)))
    }

    override func mouseUp(with event: NSEvent) {
        if latched {
            NSCursor.pop()
            onDragEnd?()
        } else {
            onClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }
}

final class CardPanelController {

    enum Mode {
        case expanded
        case collapsed
    }

    private let panel: NSPanel
    private let effect: NSVisualEffectView
    private let web: CardWebView        // 展开态：完整卡片列表
    private let barWeb: CardWebView     // 折叠态：一条小横条
    private let handle: DragHandle      // 展开态顶部拖动条
    private let overlay: DragHandle     // 折叠态整条热区

    private var fullWidthConstraint: NSLayoutConstraint!
    private var fullHeightConstraint: NSLayoutConstraint!
    private var barWidthConstraint: NSLayoutConstraint!
    private var barHeightConstraint: NSLayoutConstraint!

    var onCommand: ((String) -> Void)?
    var onExternalOpen: ((URL) -> Void)?
    var onMoved: (() -> Void)?

    private(set) var mode: Mode = .expanded
    var isCollapsed: Bool { mode == .collapsed }

    private var currentConfig: Config
    private var isAnimating = false
    private var isReclamping = false
    private(set) var lastBarSummary = ""

    init(config: Config) {
        currentConfig = config
        mode = Prefs.shared.panelCollapsed ? .collapsed : .expanded

        let startSize = CardPanelController.size(for: mode, config: config)
        let frame = NSRect(x: 0, y: 0, width: startSize.width, height: startSize.height)
        panel = NSPanel(contentRect: frame,
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered,
                        defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        if let raw = ProcessInfo.processInfo.environment["AD_LEVEL"], let value = Int32(raw) {
            panel.level = NSWindow.Level(rawValue: Int(value))
            Log.shared.warn("窗口层级被环境变量覆盖：\(value)")
        } else {
            panel.level = NSWindow.Level(rawValue: -1) // 桌面层：壁纸与桌面图标之上、普通应用窗口之下
        }
        // 注意：不要加 .fullScreenNone，实测会让窗口完全不显示
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        effect = NSVisualEffectView(frame: frame)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true

        let borderColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(white: 1, alpha: 0.10)
                : NSColor(white: 0, alpha: 0.08)
        }
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = borderColor.cgColor

        web = CardWebView(frame: .zero)
        barWeb = CardWebView(frame: .zero)
        handle = DragHandle(frame: .zero)
        overlay = DragHandle(frame: .zero)

        panel.contentView = effect

        handle.translatesAutoresizingMaskIntoConstraints = false
        web.translatesAutoresizingMaskIntoConstraints = false
        barWeb.translatesAutoresizingMaskIntoConstraints = false
        overlay.translatesAutoresizingMaskIntoConstraints = false

        // 顺序要紧：overlay 必须最后加，才压得住两个 WebView 收到点击
        effect.addSubview(handle)
        effect.addSubview(web)
        effect.addSubview(barWeb)
        effect.addSubview(overlay)

        let fullWidth = config.panelWidth
        let fullHeight = config.panelHeight
        fullWidthConstraint = web.widthAnchor.constraint(equalToConstant: fullWidth)
        fullHeightConstraint = web.heightAnchor.constraint(equalToConstant: fullHeight)
        barWidthConstraint = barWeb.widthAnchor.constraint(equalToConstant: config.collapsedWidth)
        barHeightConstraint = barWeb.heightAnchor.constraint(equalToConstant: config.collapsedHeight)

        NSLayoutConstraint.activate([
            // 拖动条压在标题行左侧，右侧 76pt 留给「收起」和「⋯」两个按钮
            handle.topAnchor.constraint(equalTo: effect.topAnchor, constant: 4),
            handle.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            handle.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -76),
            handle.heightAnchor.constraint(equalToConstant: 20),

            // 展开态 WebView 铺满整窗，用固定尺寸：折叠动画期间窗口在缩小，
            // 若让它跟着变，每一帧都要重排全部卡片文字。
            web.topAnchor.constraint(equalTo: effect.topAnchor),
            web.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            fullWidthConstraint,
            fullHeightConstraint,

            // 折叠条同样固定尺寸：窗口只有 200×40 时正好铺满，
            // 展开时被裁切且隐藏，永远按最终尺寸排版，不做重排。
            barWeb.topAnchor.constraint(equalTo: effect.topAnchor),
            barWeb.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            barWidthConstraint,
            barHeightConstraint,

            overlay.topAnchor.constraint(equalTo: effect.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            overlay.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
        ])

        web.onCommand = { [weak self] command in self?.onCommand?(command) }
        web.onExternalOpen = { [weak self] url in self?.onExternalOpen?(url) }
        barWeb.onExternalOpen = { [weak self] url in self?.onExternalOpen?(url) }

        handle.onDragEnd = { [weak self] in self?.persistPosition() }

        overlay.onClick = { [weak self] in self?.onCommand?("expand") }
        overlay.onRightClick = { [weak self] in self?.onCommand?("menu") }
        overlay.onDragEnd = { [weak self] in self?.persistPosition() }

        applyVisibility()
        restorePosition()
    }

    // MARK: - 内容

    func apply(state: StoreState, copy: Copy) {
        let html = HTMLRenderer.render(state: state, copy: copy, config: currentConfig, density: "panel")
        web.update(html: html)
        barWeb.update(html: HTMLRenderer.renderBar(state: state, copy: copy, config: currentConfig))
        lastBarSummary = HTMLRenderer.barSummary(state: state, copy: copy)
    }

    func updateConfig(_ config: Config) {
        currentConfig = config
        fullWidthConstraint.constant = config.panelWidth
        fullHeightConstraint.constant = config.panelHeight
        barWidthConstraint.constant = config.collapsedWidth
        barHeightConstraint.constant = config.collapsedHeight
        var frame = panel.frame
        frame.size = CardPanelController.size(for: mode, config: config)
        panel.setFrame(frame, display: true)
        restorePosition()
    }

    // MARK: - 折叠 / 展开

    func setCollapsed(_ collapsed: Bool, animated: Bool) {
        let target: Mode = collapsed ? .collapsed : .expanded
        guard target != mode, !isAnimating else { return }

        let topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        let targetFrame = frame(for: target, anchoredTopLeft: topLeft)
        let duration = animated ? 0.18 : 0

        isAnimating = true

        if collapsed {
            // 先缩窗口：展开态文档被窗口裁切，看到的是 header 一点点被吃掉
            setCornerRadius(20)
            animate(to: targetFrame, duration: duration) { [weak self] in
                guard let self else { return }
                self.mode = .collapsed
                self.applyVisibility()
                self.isAnimating = false
                Prefs.shared.panelCollapsed = true
                self.persistPosition()
                Log.shared.info("面板收起 frame=(\(Int(targetFrame.minX)),\(Int(targetFrame.minY)),\(Int(targetFrame.width))x\(Int(targetFrame.height)))")
            }
        } else {
            // 先换内容：此刻窗口还是 200×40，看到的是展开态 header 的左上角，形状几乎一样
            mode = .expanded
            applyVisibility()
            setCornerRadius(18)
            animate(to: targetFrame, duration: duration) { [weak self] in
                guard let self else { return }
                self.isAnimating = false
                Prefs.shared.panelCollapsed = false
                self.persistPosition()
                Log.shared.info("面板展开 frame=(\(Int(targetFrame.minX)),\(Int(targetFrame.minY)),\(Int(targetFrame.width))x\(Int(targetFrame.height)))")
            }
        }
    }

    func toggleCollapsed() {
        setCollapsed(!isCollapsed, animated: true)
    }

    private func animate(to frame: NSRect, duration: Double, completion: @escaping () -> Void) {
        guard duration > 0 else {
            panel.setFrame(frame, display: true)
            completion()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: completion)
    }

    private func applyVisibility() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch mode {
        case .expanded:
            web.isHidden = false
            barWeb.isHidden = true
            overlay.isHidden = true
            handle.isHidden = false
        case .collapsed:
            web.isHidden = true
            barWeb.isHidden = false
            overlay.isHidden = false
            handle.isHidden = true
        }
        CATransaction.commit()
    }

    private func setCornerRadius(_ radius: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effect.layer?.cornerRadius = radius
        CATransaction.commit()
    }

    // MARK: - 显隐

    var isVisible: Bool { panel.isVisible }

    func show() {
        restorePosition()
        panel.orderFrontRegardless()
        let f = panel.frame
        Log.shared.info("面板显示 frame=(\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height))) level=\(panel.level.rawValue) mode=\(isCollapsed ? "collapsed" : "expanded")")
    }

    func hide() {
        panel.orderOut(nil)
        Log.shared.info("面板隐藏")
    }

    func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    // MARK: - 自检

    /// 形变前后用来断言「左上角没动」
    var frameSnapshot: String {
        let f = panel.frame
        return "mode=\(isCollapsed ? "collapsed" : "expanded") minX=\(Int(f.minX)) maxY=\(Int(f.maxY)) "
            + "size=\(Int(f.width))x\(Int(f.height))"
    }

    var diagnostics: String {
        let frame = panel.frame
        let occluded = panel.occlusionState.contains(.visible)
        return "panel mode=\(isCollapsed ? "collapsed" : "expanded") visible=\(panel.isVisible) "
            + "level=\(panel.level.rawValue) "
            + "frame=(\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width))x\(Int(frame.height))) "
            + "occlusionVisible=\(occluded) alpha=\(panel.alphaValue) "
            + "webHidden=\(web.isHidden) barHidden=\(barWeb.isHidden) "
            + "overlayHidden=\(overlay.isHidden) handleHidden=\(handle.isHidden) "
            + "bar=\"\(lastBarSummary)\""
    }

    // MARK: - 位置

    private static func size(for mode: Mode, config: Config) -> NSSize {
        switch mode {
        case .expanded:
            return NSSize(width: config.panelWidth, height: config.panelHeight)
        case .collapsed:
            return NSSize(width: config.collapsedWidth, height: config.collapsedHeight)
        }
    }

    /// 面板现在在哪块屏上。不能写死 NSScreen.main，多屏时会把面板瞬移回主屏。
    private func screenForPanel() -> NSScreen? {
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        if let hit = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return hit
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    /// 以左上角为不动点算出目标 frame，并保证整个窗口留在可见区域内
    private func frame(for target: Mode, anchoredTopLeft topLeft: NSPoint) -> NSRect {
        let size = CardPanelController.size(for: target, config: currentConfig)
        var x = topLeft.x
        var top = topLeft.y
        if let visible = screenForPanel()?.visibleFrame {
            x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
            top = min(max(top, visible.minY + size.height + 8), visible.maxY - 8)
        }
        return NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    private func restorePosition() {
        guard let screen = screenForPanel() ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = CardPanelController.size(for: mode, config: currentConfig)

        var x = visible.minX + CGFloat(Prefs.shared.panelOriginX)
        var top = visible.maxY - CGFloat(Prefs.shared.panelTopY)

        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        top = min(max(top, visible.minY + size.height + 8), visible.maxY - 8)

        panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
    }

    /// 分辨率或显示器变化后，把当前模式的窗口拉回可见区
    func reclampForCurrentMode() {
        guard !isAnimating, !isReclamping else { return }
        isReclamping = true
        defer { isReclamping = false }
        let topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        let target = frame(for: mode, anchoredTopLeft: topLeft)
        if target != panel.frame {
            panel.setFrame(target, display: true)
        }
        persistPosition()
    }

    private func persistPosition() {
        // 动画过程中的 frame 是中间态，写进去会把位置永久搞歪
        guard !isAnimating, !isReclamping else { return }
        guard let screen = screenForPanel() ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let frame = panel.frame
        Prefs.shared.panelOriginX = Double(frame.minX - visible.minX)
        Prefs.shared.panelTopY = Double(visible.maxY - frame.maxY)
        onMoved?()
    }
}
