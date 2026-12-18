import AppKit

/// Dock 图标。不引入 .icns 打包流程，运行时用矢量绘制。
/// 用 drawingHandler 而不是先渲染成位图：Dock、⌘Tab、访达任何缩放下都会重绘，不会糊。
enum AppIcon {

    static func make() -> NSImage {
        let side: CGFloat = 512
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let inset = side * 0.058
            let body = NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset),
                                    xRadius: side * 0.2237,
                                    yRadius: side * 0.2237)
            let gradient = NSGradient(colors: [
                NSColor(srgbRed: 0.42, green: 0.30, blue: 0.17, alpha: 1),
                NSColor(srgbRed: 0.20, green: 0.14, blue: 0.10, alpha: 1)
            ])
            gradient?.draw(in: body, angle: -90)

            let config = NSImage.SymbolConfiguration(pointSize: side * 0.42, weight: .regular)
            guard let glyph = NSImage(systemSymbolName: "doc.text.magnifyingglass",
                                      accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { return true }

            let tinted = NSImage(size: glyph.size, flipped: false) { glyphRect in
                glyph.draw(in: glyphRect)
                NSColor(srgbRed: 0.89, green: 0.69, blue: 0.36, alpha: 1).set()
                glyphRect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: NSRect(x: (side - tinted.size.width) / 2,
                                   y: (side - tinted.size.height) / 2,
                                   width: tinted.size.width,
                                   height: tinted.size.height))
            return true
        }
    }
}

/// 阅读窗口。Esc 必须拦在窗口层：WKWebView 是第一响应者，会把 keyDown 吃掉。
final class ReaderPanel: NSPanel {

    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.keyCode == 53 {
            onEscape?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// 菜单栏图标排不下了（整条菜单栏有 19 项、859pt，可用只有 642pt），
/// 阅读界面改成独立窗口：Dock 点一下就能开，不受菜单栏位置影响。
final class ReaderWindowController: NSObject, NSWindowDelegate {

    private let panel: ReaderPanel
    private let web: CardWebView
    private(set) var isOpen = false
    private var didRestorePosition = false

    var onCommand: ((String) -> Void)?

    init(config: Config) {
        let size = ReaderWindowController.resolvedSize(config: config)
        panel = ReaderPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .closable],
                            backing: .buffered,
                            defer: false)
        web = CardWebView(frame: NSRect(origin: .zero, size: size))
        super.init()

        panel.title = "考古日报"
        panel.isReleasedWhenClosed = false     // 少了这行，关窗即过度释放
        panel.hidesOnDeactivate = true         // 点任何别的 App 自动收起，不挡事
        panel.level = .normal
        panel.collectionBehavior = [.moveToActiveSpace]
        panel.isMovableByWindowBackground = false
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.hide() }

        web.autoresizingMask = [.width, .height]
        panel.contentView = web

        web.onCommand = { [weak self] command in self?.onCommand?(command) }
        web.onExternalOpen = { url in
            NSWorkspace.shared.open(url)       // 打开外链但不关窗，方便回来看
        }

        restorePosition(force: true)
        Log.shared.info("阅读窗口已创建 size=\(Int(size.width))x\(Int(size.height)) hidesOnDeactivate=true level=0")
    }

    /// 沿用 popoverWidth/popoverHeight，并钳到屏幕可见区。
    /// 不给窗口单独加配置键：Config 用 try? 解码，加非可选字段会让整份配置失败。
    static func resolvedSize(config: Config) -> NSSize {
        var width = max(320, min(config.popoverWidth, 900))
        var height = max(360, config.popoverHeight)
        if let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            width = min(width, visible.width - 40)
            height = min(height, visible.height - 60)
        }
        return NSSize(width: width, height: height)
    }

    // MARK: - 内容

    /// FSEvents 的出口。窗口没开必须是安全的空操作，绝不能在这里创建窗口。
    func applyIfOpen(state: StoreState, copy: Copy, config: Config) {
        guard isOpen else { return }
        let html = HTMLRenderer.render(state: state, copy: copy, config: config, density: "popover")
        web.update(html: html)
    }

    // MARK: - 显隐

    func show(state: StoreState, copy: Copy, config: Config) {
        let html = HTMLRenderer.render(state: state, copy: copy, config: config, density: "popover")
        web.update(html: html)
        restorePosition(force: false)
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        isOpen = true

        let f = panel.frame
        Log.shared.info("阅读窗口显示 frame=(\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height))) level=\(panel.level.rawValue)")
    }

    func hide() {
        panel.orderOut(nil)
        isOpen = false
        Log.shared.info("阅读窗口收起")
    }

    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        isOpen = true
    }

    // MARK: - 自检

    var diagnostics: String {
        let f = panel.frame
        return "reader open=\(isOpen) visible=\(panel.isVisible) "
            + "frame=(\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height))) "
            + "hidesOnDeactivate=\(panel.hidesOnDeactivate)"
    }

    // MARK: - 位置

    private func restorePosition(force: Bool) {
        guard force || !didRestorePosition else { return }
        didRestorePosition = true
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size

        // 没存过位置就默认贴右上角，和原来菜单栏弹窗的空间习惯一致
        let originX = Prefs.shared.readerOriginX ?? (visible.maxX - size.width - 24)
        let topY = Prefs.shared.readerTopY ?? 24

        var x = originX
        var top = visible.maxY - CGFloat(topY)
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        top = min(max(top, visible.minY + size.height + 8), visible.maxY - 8)

        panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height),
                       display: false)
    }

    private func persistPosition() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let frame = panel.frame
        Prefs.shared.readerOriginX = Double(frame.minX - visible.minX)
        Prefs.shared.readerTopY = Double(visible.maxY - frame.maxY)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false          // 不真关，留着复用
    }

    func windowDidMove(_ notification: Notification) {
        persistPosition()
    }
}
