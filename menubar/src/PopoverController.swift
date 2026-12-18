import AppKit

/// 菜单栏弹窗：左键点图标时弹出，内容是按弹窗宽度排版的卡片页。
/// 行为与旧版一致（点别处自动收起），网页部分复用 CardWebView。
final class PopoverController: NSObject {

    private let popover = NSPopover()
    private let web = CardWebView(frame: .zero)
    private let config: Config

    var onCommand: ((String) -> Void)?
    var onExternalOpen: ((URL) -> Void)?

    init(config: Config) {
        self.config = config
        super.init()

        let controller = NSViewController()
        controller.view = web
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = fittedSize()

        web.onCommand = { [weak self] command in self?.onCommand?(command) }
        web.onExternalOpen = { [weak self] url in self?.onExternalOpen?(url) }
    }

    var isShown: Bool { popover.isShown }

    func apply(state: StoreState, copy: Copy) {
        web.update(html: HTMLRenderer.render(state: state, copy: copy, config: config, density: "popover"))
    }

    func show(relativeTo button: NSStatusBarButton) {
        popover.contentSize = fittedSize()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        web.focus()
    }

    func close() {
        popover.performClose(nil)
    }

    /// 弹窗高度不能超出屏幕：配置 700 时，在 800 高的屏幕上取 695（与旧版一致）
    private func fittedSize() -> NSSize {
        let width = config.popoverWidth
        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenHeight = screen.map { Double($0.frame.height) } ?? config.popoverHeight + 105
        let available = screenHeight - 105
        let height = max(320, min(config.popoverHeight, available))
        Log.shared.info("弹窗尺寸 \(Int(width))x\(Int(height))")
        return NSSize(width: width, height: height)
    }
}
