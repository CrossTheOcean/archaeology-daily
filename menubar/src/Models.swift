import Foundation

enum Paths {
    static let supportDir = ProcessInfo.processInfo.environment["ARCHAEOLOGY_SUPPORT"]
        ?? (NSHomeDirectory() + "/Library/Application Support/考古日报")
    static var cacheDir: String { supportDir + "/cache" }
    static var logsDir: String { supportDir + "/logs" }
    static var cacheFile: String { cacheDir + "/latest.json" }
    static var configFile: String { supportDir + "/config.json" }
    static var themeFile: String { supportDir + "/theme.css" }
    static var copyFile: String { supportDir + "/copy.json" }

    static func ensureDirs() {
        for d in [supportDir, cacheDir, logsDir] {
            try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        }
    }
}

struct Point: Codable, Identifiable {
    var id: Int
    var label: String
    var detail: String
}

struct Entry: Codable, Identifiable {
    var id: String
    var index: Int
    var title: String
    var note: String?
    var publishedDate: String?
    var dateGuessed: Bool
    var isHeadline: Bool
    var tag: String?
    var sectionName: String
    var sectionKind: String
    var narrative: String
    var points: [Point]
    var source: String?
    var links: [String]
    var methodNote: String?
    var localPdf: String? = nil
    var localPdfMissingNote: String? = nil
}

struct BriefItem: Codable {
    var label: String?
    var text: String
}

struct Declared: Codable {
    var entryCount: Int?
    var incrementalCount: Int?
    var excludedCount: Int?
    var watchCount: Int?
}

struct Report: Codable {
    var schemaVersion: Int = 1
    var fileDate: String
    var weekday: String
    var titleRaw: String
    var monitorWindow: String?
    var previousDate: String?
    var summaryLine: String?
    var declared: Declared?
    var entries: [Entry]
    var incremental: [BriefItem]
    var excluded: [BriefItem]
    var watch: [BriefItem]
    var parseConfidence: String
    var validationIssues: [String]
    var rawTextFallback: String?
    var sourcePath: String
    var mtime: Double
    var parsedAt: Double

    var visibleEntries: [Entry] {
        entries.filter { $0.sectionKind == "primary" || $0.sectionKind == "supplement" }
    }
}

struct Config: Codable {
    var reportDir: String
    var panelWidth: Double
    var panelHeight: Double
    var panelX: Double
    var panelTopInset: Double
    var popoverWidth: Double
    var popoverHeight: Double
    var pointsPerCard: Int
    var pointsPerHeadlineCard: Int

    // 折叠尺寸。必须声明成可选：解码用的是 try?，加一个必填字段会让
    // 已有的 config.json（缺这个键）整份解码失败，reportDir 等全部被重置。
    var panelCollapsedWidth: Double?
    var panelCollapsedHeight: Double?

    var collapsedWidth: Double { panelCollapsedWidth ?? 200 }
    var collapsedHeight: Double { panelCollapsedHeight ?? 40 }

    static func defaults() -> Config {
        Config(reportDir: NSHomeDirectory() + "/Documents/ArchaeologyDaily/reports",
               panelWidth: 372, panelHeight: 580, panelX: 32, panelTopInset: 28,
               popoverWidth: 440, popoverHeight: 700,
               pointsPerCard: 3, pointsPerHeadlineCard: 4)
    }
}

struct Copy {
    var emptyTitle: String
    var waitingBanner: String
    var staleBanner: String
    var generatingBanner: String
    var noneAvailable: String
    var parseFailed: String
    var openFull: String
    var readOriginal: String
    var readLocalPdfSuffix: String
    var readWebFallbackSuffix: String
    var readUnavailable: String
    var foldedPrefix: String
    var dateUnknown: String
    var headlineTag: String
    var partialBanner: String
    var menuOpenFull: String
    var menuRevealInFinder: String
    var menuHistory: String
    var menuTogglePanel: String
    var menuRefresh: String
    var menuQuit: String
    var menuPanelSection: String
    var menuPanelVisible: String
    var menuPanelCollapse: String
    var collapseTitle: String
    var barWaiting: String
    var barStalePrefix: String
    var barEmptyLabel: String
    var barFailedLabel: String
    var barPreviewPrefix: String
    var barUnit: String

    static func defaults() -> Copy {
        Copy(emptyTitle: "暂无日报",
             waitingBanner: "今天（{today}）的日报还没生成 · 已等待 {wait} · 以下是最近一期 {last}",
             staleBanner: "今日尚未生成 · 最近一期 {last}，已隔 {days} 天",
             generatingBanner: "今日生成中 · 最近一期 {last}",
             noneAvailable: "今日尚未生成 · 也没有找到可用的最近一期",
             parseFailed: "日报格式解析失败，已保留上一次内容",
             openFull: "打开完整日报",
             readOriginal: "阅读原文",
             readLocalPdfSuffix: " · 本地 PDF",
             readWebFallbackSuffix: " · 网页原文",
             readUnavailable: "暂无本地 PDF 或网页链接",
             foldedPrefix: "另有",
             dateUnknown: "日期未标注",
             headlineTag: "头条",
             partialBanner: "部分内容无法解析，已按简化样式显示",
             menuOpenFull: "打开完整日报",
             menuRevealInFinder: "在访达中显示日报文件夹",
             menuHistory: "往期（最近 7 期）",
             menuTogglePanel: "显示 / 隐藏桌面卡片",
             menuRefresh: "立即刷新",
             menuQuit: "退出考古日报",
             menuPanelSection: "桌面卡片",
             menuPanelVisible: "显示在桌面",
             menuPanelCollapse: "折叠为小条",
             collapseTitle: "收起",
             barWaiting: "今日尚未生成",
             barStalePrefix: "最近",
             barEmptyLabel: "无新增",
             barFailedLabel: "解析异常",
             barPreviewPrefix: "往期",
             barUnit: "条")
    }
}
