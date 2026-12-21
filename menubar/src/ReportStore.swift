import AppKit
import Foundation

enum StoreState {
    case today(Report)
    case stale(Report, daysBehind: Int)
    /// 今天还没有正式日报，但任务正在生成：展示最近一期并提示「生成中」
    case generating(Report, daysBehind: Int)
    case preview(Report)
    case none(waitingMinutes: Int?)
    case failed(String)

    var report: Report? {
        switch self {
        case .today(let r): return r
        case .stale(let r, _): return r
        case .generating(let r, _): return r
        case .preview(let r): return r
        default: return nil
        }
    }
}

struct FileInfo {
    var path: String
    var date: String
    var mtime: Double
    var size: Int
}

final class ReportStore {

    private(set) var state: StoreState = .none(waitingMinutes: nil)
    private(set) var latest: FileInfo?
    private(set) var isPreviewing = false
    var reportDir: String

    var onChange: ((StoreState) -> Void)?

    private var dirSource: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var pendingReload: DispatchWorkItem?
    private var lastLoadedMtime: Double = 0
    private var lastLoadedPath: String = ""

    init(reportDir: String) {
        self.reportDir = reportDir
    }

    // MARK: - 生命周期

    func start() {
        reload(force: true)
        startWatching()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.reload(force: false)
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Log.shared.info("系统唤醒，强制刷新")
            self?.reload(force: true)
        }
    }

    func stop() {
        dirSource?.cancel()
        dirSource = nil
        timer?.invalidate()
        timer = nil
    }

    // MARK: - 文件发现

    static func latestFile(in dir: String) -> FileInfo? {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return nil }
        var best: FileInfo?
        for name in names {
            guard name.hasPrefix("archaeology_daily_report_"), name.hasSuffix(".md") else { continue }
            let digits = name.dropFirst("archaeology_daily_report_".count).dropLast(3)
            guard digits.count == 8, digits.allSatisfy({ $0.isNumber }) else { continue }
            let full = dir + "/" + name
            guard let attrs = try? fm.attributesOfItem(atPath: full),
                  let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970,
                  let size = attrs[.size] as? Int else { continue }
            if let current = best, current.mtime >= mtime { continue }
            best = FileInfo(path: full, date: String(digits), mtime: mtime, size: size)
        }
        return best
    }

    static func historyFiles(in dir: String, limit: Int) -> [FileInfo] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        var all: [FileInfo] = []
        for name in names {
            guard name.hasPrefix("archaeology_daily_report_"), name.hasSuffix(".md") else { continue }
            let digits = name.dropFirst("archaeology_daily_report_".count).dropLast(3)
            guard digits.count == 8, digits.allSatisfy({ $0.isNumber }) else { continue }
            let full = dir + "/" + name
            guard let attrs = try? fm.attributesOfItem(atPath: full),
                  let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970,
                  let size = attrs[.size] as? Int else { continue }
            all.append(FileInfo(path: full, date: String(digits), mtime: mtime, size: size))
        }
        all.sort { $0.date > $1.date }
        return Array(all.prefix(limit))
    }

    // MARK: - 加载

    func reload(force: Bool) {
        if isPreviewing && !force { return }
        guard let info = ReportStore.latestFile(in: reportDir) else {
            latest = nil
            publish(.none(waitingMinutes: ReportStore.waitingMinutes()))
            return
        }
        latest = info

        if !force && info.mtime == lastLoadedMtime && info.path == lastLoadedPath {
            return
        }

        guard let content = try? String(contentsOfFile: info.path, encoding: .utf8) else {
            Log.shared.error("读取失败：\(info.path)")
            publish(.failed("读取失败"))
            return
        }

        let parsed = ReportParser.parse(text: content,
                                        fileDate: info.date,
                                        path: info.path,
                                        mtime: info.mtime)
        // 合法的零新增日报没有三级标题，也是完整文件。只有无法解析的新文件
        // 才按“可能仍在写入”重试，避免 empty 日报无辜等待三分钟。
        if parsed.parseConfidence == "raw" && Date().timeIntervalSince1970 - info.mtime < 180 {
            Log.shared.warn("文件可能仍在写入，1.5 秒后重试：\(info.path)")
            scheduleRetry(after: 1.5)
            return
        }
        let report = LocalPaperResolver.enrich(report: parsed)
        lastLoadedMtime = info.mtime
        lastLoadedPath = info.path

        if report.entries.isEmpty && report.parseConfidence == "raw" {
            Log.shared.error("解析未得到条目：\(info.path)")
        }

        writeCache(report)

        let today = ReportStore.todayString()
        if info.date == today {
            publish(.today(report))
        } else {
            let behind = max(ReportStore.daysBetween(info.date, today), 1)
            // 没有今日正式日报时，看任务是否正在生成：有新鲜的生成中标记就提示「生成中」
            if isGenerating(today: today) {
                publish(.generating(report, daysBehind: behind))
            } else {
                publish(.stale(report, daysBehind: behind))
            }
        }
    }

    // MARK: - 生成中标记

    /// DSH 任务在开始/结束时写 `index/dsh-runs/YYYYMMDD-status.json`。
    /// 这里只认「今天、状态是生成中、且很新」的标记，过期或已完成都不算。
    func isGenerating(today: String, now: Date = Date()) -> Bool {
        let archive = (reportDir as NSString).deletingLastPathComponent
        let path = archive + "/index/dsh-runs/" + today + "-status.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        let status = (obj["status"] as? String ?? obj["state"] as? String ?? "").lowercased()
        let stage = (obj["stage"] as? String ?? "").lowercased()
        // 进行中：status 是生成中，或 stage 处于采集/编辑阶段
        let activeStatus = ["generating", "running", "in_progress", "started", "collecting", "editing"]
        let activeStage = ["collector_running", "editor_running", "collecting", "editing", "validating", "publishing"]
        let inProgress = activeStatus.contains(status) || activeStage.contains(stage)
        guard inProgress else { return false }
        // 已发布、已结束或失败一律不算生成中
        if let published = obj["published"] as? Bool, published { return false }
        if ["done", "failed", "finished", "completed"].contains(status) { return false }
        if let finished = obj["finishedAt"] as? String, !finished.isEmpty { return false }
        // 新鲜度：用文件修改时间，避免解析各种时间格式。超过 6 小时视为过期。
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = (attrs[FileAttributeKey.modificationDate] as? Date) else { return false }
        return now.timeIntervalSince(mtime) < 6 * 3600
    }

    // MARK: - 往期预览

    func preview(_ file: FileInfo) {
        guard let content = try? String(contentsOfFile: file.path, encoding: .utf8) else {
            Log.shared.error("往期读取失败：\(file.path)")
            return
        }
        let report = LocalPaperResolver.enrich(report: ReportParser.parse(text: content,
                                                                          fileDate: file.date,
                                                                          path: file.path,
                                                                          mtime: file.mtime))
        isPreviewing = true
        Log.shared.info("预览往期：\(file.date)")
        publish(.preview(report))
    }

    func backToLatest() {
        isPreviewing = false
        reload(force: true)
    }

    private func scheduleRetry(after seconds: Double) {        pendingReload?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload(force: true) }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func publish(_ newState: StoreState) {
        state = newState
        onChange?(newState)
    }

    private func writeCache(_ report: Report) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(report) else { return }
        try? data.write(to: URL(fileURLWithPath: Paths.cacheFile))
    }

    // MARK: - 目录监听

    private func startWatching() {
        dirSource?.cancel()
        let fd = open(reportDir, O_EVTONLY)
        guard fd >= 0 else {
            Log.shared.error("无法监听目录：\(reportDir)")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in self?.scheduleReload() }
        source.setCancelHandler { close(fd) }
        source.resume()
        dirSource = source
        Log.shared.info("开始监听目录：\(reportDir)")
    }

    private func scheduleReload() {
        pendingReload?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Log.shared.info("检测到目录变化，重新加载")
            self?.reload(force: false)
        }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    // MARK: - 时间工具

    static func todayString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        return f.string(from: Date())
    }

    static func displayDate(_ yyyymmdd: String) -> String {
        guard yyyymmdd.count == 8 else { return yyyymmdd }
        let y = yyyymmdd.prefix(4)
        let m = yyyymmdd.dropFirst(4).prefix(2)
        let d = yyyymmdd.suffix(2)
        return "\(y)-\(m)-\(d)"
    }

    static func shortDisplayDate(_ yyyymmdd: String) -> String {
        guard yyyymmdd.count == 8 else { return yyyymmdd }
        return String(yyyymmdd.dropFirst(4).prefix(2)) + "-" + String(yyyymmdd.suffix(2))
    }

    static func daysBetween(_ from: String, _ to: String) -> Int {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.timeZone = TimeZone.current
        guard let a = f.date(from: from), let b = f.date(from: to) else { return 0 }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0
    }

    /// 距今天 09:00 已过去多少分钟，负数视为 0
    static func waitingMinutes() -> Int {
        let cal = Calendar.current
        let now = Date()
        var comps = cal.dateComponents([.year, .month, .day], from: now)
        comps.hour = 9
        comps.minute = 0
        guard let deadline = cal.date(from: comps) else { return 0 }
        return max(0, Int(now.timeIntervalSince(deadline) / 60))
    }

    // MARK: - 命令行导出

    static func load(path: String) -> Report? {
        let resolvedPath = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
        let name = (resolvedPath as NSString).lastPathComponent
        let digits: String = {
            let pattern = "^archaeology_daily_report_(\\d{8})(?:\\.md|\\.pending)$"
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: name, range: NSRange(location: 0, length: (name as NSString).length)),
                  match.numberOfRanges == 2 else { return "" }
            return (name as NSString).substring(with: match.range(at: 1))
        }()
        guard let content = try? String(contentsOfFile: resolvedPath, encoding: .utf8) else { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: resolvedPath)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let parsed = ReportParser.parse(text: content, fileDate: digits, path: resolvedPath, mtime: mtime)
        return LocalPaperResolver.enrich(report: parsed)
    }

    static func dump(dir: String, path: String?) -> Int32 {
        let target: FileInfo?
        if let path, FileManager.default.fileExists(atPath: path) {
            let name = (path as NSString).lastPathComponent
            let digits: String = {
                let pattern = "^archaeology_daily_report_(\\d{8})(?:\\.md|\\.pending)$"
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: name, range: NSRange(location: 0, length: (name as NSString).length)),
                      match.numberOfRanges == 2 else { return "" }
                return (name as NSString).substring(with: match.range(at: 1))
            }()
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = attrs?[.size] as? Int ?? 0
            target = FileInfo(path: path, date: String(digits), mtime: mtime, size: size)
        } else {
            target = latestFile(in: dir)
        }
        guard let info = target,
              let content = try? String(contentsOfFile: info.path, encoding: .utf8) else {
            FileHandle.standardError.write("未找到日报文件：\(dir)\n".data(using: .utf8)!)
            return 1
        }
        let report = ReportParser.parse(text: content,
                                        fileDate: info.date,
                                        path: info.path,
                                        mtime: info.mtime)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(report),
              let json = String(data: data, encoding: .utf8) else { return 2 }
        print(json)
        return 0
    }
}
