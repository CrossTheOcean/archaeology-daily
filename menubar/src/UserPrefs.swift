import Foundation

final class Prefs {

    static let shared = Prefs()

    private let defaults = UserDefaults.standard
    private(set) var config: Config
    private(set) var copy: Copy

    private init() {
        Paths.ensureDirs()
        config = Prefs.loadConfig()
        copy = Prefs.loadCopy()
    }

    // MARK: - 配置

    private static func loadConfig() -> Config {
        let fallback = Config.defaults()
        let fm = FileManager.default
        guard fm.fileExists(atPath: Paths.configFile) else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            if let data = try? encoder.encode(fallback) {
                try? data.write(to: URL(fileURLWithPath: Paths.configFile))
            }
            return fallback
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: Paths.configFile)),
              var loaded = try? JSONDecoder().decode(Config.self, from: data) else {
            Log.shared.warn("config.json 无法解析，使用默认配置")
            return fallback
        }
        // 合并新增字段的默认值
        if loaded.reportDir.isEmpty { loaded.reportDir = fallback.reportDir }
        if loaded.panelWidth < 200 { loaded.panelWidth = fallback.panelWidth }
        if loaded.panelHeight < 200 { loaded.panelHeight = fallback.panelHeight }
        if loaded.pointsPerCard < 1 { loaded.pointsPerCard = fallback.pointsPerCard }
        // 折叠尺寸的钳制：越界就置空，交给计算属性兜 200×40
        if let w = loaded.panelCollapsedWidth, w < 140 || w > loaded.panelWidth {
            Log.shared.warn("config.json 里的 panelCollapsedWidth=\(w) 不合理，改用默认 200")
            loaded.panelCollapsedWidth = nil
        }
        if let h = loaded.panelCollapsedHeight, h < 32 || h > loaded.panelHeight {
            Log.shared.warn("config.json 里的 panelCollapsedHeight=\(h) 不合理，改用默认 40")
            loaded.panelCollapsedHeight = nil
        }
        // 弹窗尺寸上下限，防止手改出离谱的值把内容裁掉
        if loaded.popoverWidth < 320 || loaded.popoverWidth > 900 {
            Log.shared.warn("config.json 里的 popoverWidth=\(loaded.popoverWidth) 不合理，改用默认 \(fallback.popoverWidth)")
            loaded.popoverWidth = fallback.popoverWidth
        }
        if loaded.popoverHeight < 360 || loaded.popoverHeight > 1100 {
            Log.shared.warn("config.json 里的 popoverHeight=\(loaded.popoverHeight) 不合理，改用默认 \(fallback.popoverHeight)")
            loaded.popoverHeight = fallback.popoverHeight
        }
        return loaded
    }

    private static func loadCopy() -> Copy {
        let fallback = Copy.defaults()
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: Paths.copyFile)),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return fallback
        }
        func pick(_ key: String, _ def: String) -> String {
            guard let v = dict[key], !v.isEmpty else { return def }
            return v
        }
        return Copy(emptyTitle: pick("emptyTitle", fallback.emptyTitle),
                    waitingBanner: pick("waitingBanner", fallback.waitingBanner),
                    staleBanner: pick("staleBanner", fallback.staleBanner),
                    generatingBanner: pick("generatingBanner", fallback.generatingBanner),
                    noneAvailable: pick("noneAvailable", fallback.noneAvailable),
                    parseFailed: pick("parseFailed", fallback.parseFailed),
                    openFull: pick("openFull", fallback.openFull),
                    readOriginal: pick("readOriginal", fallback.readOriginal),
                    readLocalPdfSuffix: pick("readLocalPdfSuffix", fallback.readLocalPdfSuffix),
                    readWebFallbackSuffix: pick("readWebFallbackSuffix", fallback.readWebFallbackSuffix),
                    readUnavailable: pick("readUnavailable", fallback.readUnavailable),
                    foldedPrefix: pick("foldedPrefix", fallback.foldedPrefix),
                    dateUnknown: pick("dateUnknown", fallback.dateUnknown),
                    headlineTag: pick("headlineTag", fallback.headlineTag),
                    partialBanner: pick("partialBanner", fallback.partialBanner),
                    menuOpenFull: pick("menuOpenFull", fallback.menuOpenFull),
                    menuRevealInFinder: pick("menuRevealInFinder", fallback.menuRevealInFinder),
                    menuHistory: pick("menuHistory", fallback.menuHistory),
                    menuTogglePanel: pick("menuTogglePanel", fallback.menuTogglePanel),
                    menuRefresh: pick("menuRefresh", fallback.menuRefresh),
                    menuQuit: pick("menuQuit", fallback.menuQuit),
                    menuPanelSection: pick("menuPanelSection", fallback.menuPanelSection),
                    menuPanelVisible: pick("menuPanelVisible", fallback.menuPanelVisible),
                    menuPanelCollapse: pick("menuPanelCollapse", fallback.menuPanelCollapse),
                    collapseTitle: pick("collapseTitle", fallback.collapseTitle),
                    barWaiting: pick("barWaiting", fallback.barWaiting),
                    barStalePrefix: pick("barStalePrefix", fallback.barStalePrefix),
                    barEmptyLabel: pick("barEmptyLabel", fallback.barEmptyLabel),
                    barFailedLabel: pick("barFailedLabel", fallback.barFailedLabel),
                    barPreviewPrefix: pick("barPreviewPrefix", fallback.barPreviewPrefix),
                    barUnit: pick("barUnit", fallback.barUnit))
    }

    func reloadConfig() {
        config = Prefs.loadConfig()
        copy = Prefs.loadCopy()
    }

    // MARK: - 已读状态

    var lastSeenDate: String {
        get { defaults.string(forKey: "lastSeenDate") ?? "" }
        set { defaults.set(newValue, forKey: "lastSeenDate") }
    }

    func markSeen(_ fileDate: String) {
        if lastSeenDate != fileDate {
            lastSeenDate = fileDate
            Log.shared.info("标记已读：\(fileDate)")
        }
    }

    func isUnread(_ fileDate: String) -> Bool {
        lastSeenDate != fileDate
    }

    // MARK: - 面板状态

    /// 桌面卡片是否显示。键不存在时默认**关闭**——菜单栏弹窗已经是主入口，
    /// 桌面常驻卡片默认不再占位。保留 nil 判断而不是直接 bool(forKey:)，
    /// 是为了还能区分「用户从没表过态」和「用户明确关掉了」。
    var panelVisible: Bool {
        get {
            if defaults.object(forKey: "panelVisible") == nil { return false }
            return defaults.bool(forKey: "panelVisible")
        }
        set { defaults.set(newValue, forKey: "panelVisible") }
    }

    /// 是否收起成小条。键不存在时默认展开——首次打开先看到完整卡片，
    /// 之后一直记住用户上次的选择。
    var panelCollapsed: Bool {
        get {
            if defaults.object(forKey: "panelCollapsed") == nil { return false }
            return defaults.bool(forKey: "panelCollapsed")
        }
        set { defaults.set(newValue, forKey: "panelCollapsed") }
    }

    var panelOriginX: Double {
        get { defaults.object(forKey: "panelOriginX") == nil ? config.panelX : defaults.double(forKey: "panelOriginX") }
        set { defaults.set(newValue, forKey: "panelOriginX") }
    }

    var panelTopY: Double {
        get { defaults.object(forKey: "panelTopY") == nil ? config.panelTopInset : defaults.double(forKey: "panelTopY") }
        set { defaults.set(newValue, forKey: "panelTopY") }
    }

    // MARK: - 阅读窗口位置
    // nil 表示用户没拖过，交给 ReaderWindowController 用默认的"贴右上角"

    var readerOriginX: Double? {
        get { defaults.object(forKey: "readerOriginX") == nil ? nil : defaults.double(forKey: "readerOriginX") }
        set {
            if let newValue { defaults.set(newValue, forKey: "readerOriginX") }
            else { defaults.removeObject(forKey: "readerOriginX") }
        }
    }

    var readerTopY: Double? {
        get { defaults.object(forKey: "readerTopY") == nil ? nil : defaults.double(forKey: "readerTopY") }
        set {
            if let newValue { defaults.set(newValue, forKey: "readerTopY") }
            else { defaults.removeObject(forKey: "readerTopY") }
        }
    }
}
