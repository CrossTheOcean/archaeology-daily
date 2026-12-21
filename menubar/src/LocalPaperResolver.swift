import Foundation

enum PaperLinkState: Equatable {
    case local(filename: String)
    case webFallback(reason: String, isArxiv: Bool)
    case webOnly
    case none
}

enum PaperOpenAction {
    case local(URL)
    case web(URL, reason: String?, missingLocalFile: String?)
    case none
}

struct CandidatePaper {
    var urls: [String]
    var doi: String?
    var arxivID: String?
    var localFileNames: [String]
    var statusNote: String?
    var isNews: Bool
}

struct PaperResolution {
    var filename: String?
    var fileURL: URL?
    var webURL: URL?
    var isPaper: Bool
    var isArxiv: Bool
    var missingNote: String?
    var missingLocalFile: String?
}

final class LocalPaperResolver {

    static let shared = LocalPaperResolver()

    private var candidateCache: [String: (mtime: Double, records: [CandidatePaper])] = [:]
    private let cacheLock = NSLock()

    // MARK: - 资料库与日报 enrichment

    static func archiveRoot(for report: Report) -> String {
        guard !report.sourcePath.isEmpty else { return "" }
        let expanded = (report.sourcePath as NSString).expandingTildeInPath
        let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
        let reportDir = (standardized as NSString).deletingLastPathComponent
        return (reportDir as NSString).deletingLastPathComponent
    }

    static func enrich(report: Report) -> Report {
        let root = archiveRoot(for: report)
        let candidates = shared.loadCandidates(archiveRoot: root, fileDate: report.fileDate)
        var enriched = report
        enriched.entries = report.entries.map { entry in
            var copy = entry
            let result = resolve(entry: entry, archiveRoot: root, candidates: candidates)
            copy.localPdf = result.filename
            copy.localPdfMissingNote = result.filename == nil ? result.missingNote : nil
            return copy
        }
        return enriched
    }

    // MARK: - 渲染态（基于已 enrichment 的 Entry，可选复核磁盘）

    static func state(for entry: Entry, archiveRoot: String? = nil) -> PaperLinkState {
        var invalidExplicit: String?
        if let pdf = entry.localPdf, !pdf.isEmpty {
            if let root = archiveRoot {
                if validatePDF(filename: pdf, archiveRoot: root) != nil {
                    return .local(filename: pdf)
                }
                invalidExplicit = "声明的文件缺失或校验未通过：papers/\(pdf)"
            } else {
                return .local(filename: pdf)
            }
        }

        let webLinks = validWebLinks(entry.links)
        guard !webLinks.isEmpty else { return .none }

        let isArxiv = entry.links.contains { extractArxivID(from: $0) != nil }
        let hasDOI = entry.links.contains { extractDOI(from: $0) != nil }
        let isPaper = entry.localPdf != nil || isArxiv || hasDOI || entry.localPdfMissingNote != nil
        guard isPaper else { return .webOnly }

        let reason = invalidExplicit
            ?? entry.localPdfMissingNote
            ?? (isArxiv ? "未下载到 papers/" : "未获取开放 PDF")
        return .webFallback(reason: reason, isArxiv: isArxiv)
    }

    // MARK: - 点击态（实时重查候选与文件头）

    static func openAction(for entry: Entry, archiveRoot: String, fileDate: String) -> PaperOpenAction {
        let candidates = shared.loadCandidates(archiveRoot: archiveRoot, fileDate: fileDate)
        let result = resolve(entry: entry, archiveRoot: archiveRoot, candidates: candidates)
        if let fileURL = result.fileURL {
            return .local(fileURL)
        }
        if let webURL = result.webURL {
            return .web(webURL, reason: result.missingNote, missingLocalFile: result.missingLocalFile)
        }
        return .none
    }

    static func resolve(entry: Entry, archiveRoot: String, candidates: [CandidatePaper]) -> PaperResolution {
        let webLinks = validWebLinks(entry.links)
        var webURL = webLinks.first.flatMap { URL(string: $0) }

        let linkDOIs = entry.links.compactMap { extractDOI(from: $0) }
        let linkArxivIDs = entry.links.compactMap { extractArxivID(from: $0) }
        let linkURLs = entry.links.map { normalizeURL($0) }

        var matched: [CandidatePaper] = []
        for candidate in candidates {
            let doiHit = candidate.doi.map { linkDOIs.contains($0) } ?? false
            let arxivHit = candidate.arxivID.map { linkArxivIDs.contains($0) } ?? false
            let urlHit = !candidate.urls.isEmpty && candidate.urls.contains { linkURLs.contains($0) }
            if doiHit || arxivHit || urlHit {
                matched.append(candidate)
            }
        }

        let explicitName = entry.localPdf.flatMap { ReportParser.safePDFBasename($0) }
        let expectedNames = (explicitName.map { [$0] } ?? []) + matched.flatMap(\.localFileNames)
        let uniqueExpected = expectedNames.reduce(into: [String]()) { acc, name in
            if !acc.contains(name) { acc.append(name) }
        }

        for name in uniqueExpected {
            if let url = validatePDF(filename: name, archiveRoot: archiveRoot) {
                return PaperResolution(filename: name, fileURL: url, webURL: webURL,
                                       isPaper: true, isArxiv: !linkArxivIDs.isEmpty,
                                       missingNote: nil, missingLocalFile: nil)
            }
        }

        let arxivID = linkArxivIDs.first ?? matched.compactMap(\.arxivID).first
        if let arxivID {
            var legacyNames = ["\(arxivID).pdf"]
            for v in 1...5 { legacyNames.append("\(arxivID)v\(v).pdf") }
            for name in legacyNames where !uniqueExpected.contains(name) {
                if let url = validatePDF(filename: name, archiveRoot: archiveRoot) {
                    return PaperResolution(filename: name, fileURL: url, webURL: webURL,
                                           isPaper: true, isArxiv: true,
                                           missingNote: nil, missingLocalFile: nil)
                }
            }
            if !webLinks.contains(where: { $0.lowercased().contains("arxiv.org/") }) {
                webURL = URL(string: "https://arxiv.org/abs/\(arxivID)")
            }
        }

        let candidateDOI = matched.compactMap(\.doi).first
        let isNewsCandidate = !matched.isEmpty && matched.allSatisfy(\.isNews)
        let isPaper = explicitName != nil || arxivID != nil || !linkDOIs.isEmpty
            || (candidateDOI != nil && !isNewsCandidate)

        guard isPaper else {
            return PaperResolution(filename: nil, fileURL: nil, webURL: webURL,
                                   isPaper: false, isArxiv: false,
                                   missingNote: nil, missingLocalFile: nil)
        }

        let missingLocalFile = uniqueExpected.first
        let note: String
        if let explicitName, missingLocalFile == explicitName {
            note = "声明的文件缺失或校验未通过：papers/\(explicitName)"
        } else if let missingLocalFile {
            note = "本地文件缺失或校验未通过：papers/\(missingLocalFile)"
        } else if let status = matched.compactMap(\.statusNote).first {
            note = status
        } else {
            note = arxivID != nil ? "未下载到 papers/" : "未获取开放 PDF"
        }

        return PaperResolution(filename: nil, fileURL: nil, webURL: webURL,
                               isPaper: true, isArxiv: arxivID != nil,
                               missingNote: note, missingLocalFile: missingLocalFile)
    }

    // MARK: - 路径与 PDF 文件头安全校验

    static func validatePDF(filename: String, archiveRoot: String) -> URL? {
        guard !archiveRoot.isEmpty, let safe = ReportParser.safePDFBasename(filename) else { return nil }
        let papersRoot = URL(fileURLWithPath: archiveRoot + "/papers", isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath()
        let candidate = papersRoot.appendingPathComponent(safe, isDirectory: false)
            .standardizedFileURL.resolvingSymlinksInPath()
        let prefix = papersRoot.path.hasSuffix("/") ? papersRoot.path : papersRoot.path + "/"
        guard candidate.path.hasPrefix(prefix) else { return nil }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        guard let attrs = try? fm.attributesOfItem(atPath: candidate.path),
              let size = attrs[.size] as? Int, size > 5 else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: candidate) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 5),
              head.count == 5,
              head == Data("%PDF-".utf8) else { return nil }
        return candidate
    }

    // MARK: - 候选 JSON 加载与缓存（按 path + mtime）

    func loadCandidates(archiveRoot: String, fileDate: String) -> [CandidatePaper] {
        guard !archiveRoot.isEmpty, fileDate.count == 8, fileDate.allSatisfy({ $0.isNumber }) else { return [] }
        let path = archiveRoot + "/ingest/" + fileDate + "_candidates.json"
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 else { return [] }

        cacheLock.lock()
        if let cached = candidateCache[path], cached.mtime == mtime {
            let records = cached.records
            cacheLock.unlock()
            return records
        }
        cacheLock.unlock()

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let records = Self.parseCandidates(data: data) else { return [] }

        cacheLock.lock()
        candidateCache[path] = (mtime, records)
        cacheLock.unlock()
        return records
    }

    static func parseCandidates(data: Data) -> [CandidatePaper]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let rawList: [[String: Any]]
        if let dict = json as? [String: Any], let list = dict["candidates"] as? [[String: Any]] {
            rawList = list
        } else if let list = json as? [[String: Any]] {
            rawList = list
        } else {
            return nil
        }

        return rawList.map { item in
            var urlStrings: [String] = []
            for key in ["url", "doi_url"] {
                if let s = item[key] as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty {
                    urlStrings.append(s)
                }
            }
            let idString = (item["doi_or_arxiv_id"] as? String) ?? ""
            let doi = extractDOI(from: idString)
                ?? urlStrings.compactMap { extractDOI(from: $0) }.first
            let arxivID = extractArxivID(from: idString)
                ?? urlStrings.compactMap { extractArxivID(from: $0) }.first

            var names: [String] = []
            if let files = item["local_files"] as? [Any] {
                for file in files {
                    let rawPath: String?
                    if let s = file as? String {
                        rawPath = s
                    } else if let dict = file as? [String: Any] {
                        rawPath = dict["path"] as? String
                    } else {
                        rawPath = nil
                    }
                    if let rawPath, let safe = ReportParser.safePDFBasename((rawPath as NSString).lastPathComponent) {
                        if !names.contains(safe) { names.append(safe) }
                    }
                }
            }

            let status = (item["pdf_status"] as? String) ?? (item["download_status"] as? String)
            let type = ((item["type"] as? String) ?? "").lowercased()
            let isNews = type.hasPrefix("news") || (doi == nil && arxivID == nil)

            return CandidatePaper(urls: urlStrings.map { normalizeURL($0) },
                                  doi: doi,
                                  arxivID: arxivID,
                                  localFileNames: names,
                                  statusNote: summarize(status),
                                  isNews: isNews)
        }
    }

    // MARK: - 标识规范化

    static func validWebLinks(_ links: [String]) -> [String] {
        links.filter { link in
            guard let url = URL(string: link),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host, !host.isEmpty else { return false }
            return true
        }
    }

    static func normalizeURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed) else {
            return trimmed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        comps.scheme = comps.scheme?.lowercased()
        comps.host = comps.host?.lowercased()
        var result = comps.string ?? trimmed
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }

    static func extractDOI(from raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("doi:") {
            text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        }
        guard let groups = ReportParser.firstGroups("(?i)(10\\.\\d{4,9}/[^\\s\"'<>\\\\]+)", text) else {
            return nil
        }
        var doi = groups[1]
        if let decoded = doi.removingPercentEncoding, !decoded.isEmpty {
            doi = decoded
        }
        let trailing = CharacterSet(charactersIn: ".,;:!?)]}）】>、/ \t\n")
        doi = doi.trimmingCharacters(in: trailing).lowercased()
        return doi.contains("/") ? doi : nil
    }

    static func extractArxivID(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let g = ReportParser.firstGroups("(?i)arxiv(?:\\.org/(?:abs|pdf)/|\\s*:\\s*)(\\d{2}(?:0[1-9]|1[0-2])\\.\\d{4,5})(?:v\\d+)?(?!\\d)", trimmed) {
            return g[1].lowercased()
        }
        if let g = ReportParser.firstGroups("^(\\d{2}(?:0[1-9]|1[0-2])\\.\\d{4,5})(?:v\\d+)?$", trimmed) {
            return g[1].lowercased()
        }
        return nil
    }

    static func summarize(_ note: String?, limit: Int = 80) -> String? {
        guard let note else { return nil }
        let flat = note.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !flat.isEmpty else { return nil }
        if flat.count <= limit { return flat }
        return String(flat.prefix(limit - 1)) + "…"
    }

    // MARK: - 命令行点击解析自检（不启动外部 App）

    static func runCLI(arguments: [String], flagIndex: Int) -> Int32 {
        guard arguments.count > flagIndex + 1, let index = Int(arguments[flagIndex + 1]) else {
            FileHandle.standardError.write("用法：--pdf-action <条目序号> [日报路径]\n".data(using: .utf8)!)
            return 2
        }
        let explicitPath: String? = {
            guard arguments.count > flagIndex + 2 else { return nil }
            let candidate = arguments[flagIndex + 2]
            return candidate.hasPrefix("-") ? nil : candidate
        }()

        let report: Report?
        if let explicitPath {
            report = ReportStore.load(path: explicitPath)
        } else {
            let store = ReportStore(reportDir: Prefs.shared.config.reportDir)
            store.reload(force: true)
            report = store.state.report
        }
        guard let report else {
            FileHandle.standardError.write("未找到可用日报\n".data(using: .utf8)!)
            return 1
        }
        guard let entry = report.visibleEntries.first(where: { $0.index == index }) else {
            print("{\"action\":\"none\",\"index\":\(index)}")
            return 0
        }

        let root = archiveRoot(for: report)
        let candidates = shared.loadCandidates(archiveRoot: root, fileDate: report.fileDate)
        let result = resolve(entry: entry, archiveRoot: root, candidates: candidates)
        var payload: [String: Any] = ["index": index]
        if let fileURL = result.fileURL {
            payload["action"] = "local"
            payload["path"] = fileURL.path
            payload["filename"] = fileURL.lastPathComponent
        } else if let webURL = result.webURL {
            payload["action"] = "web"
            payload["url"] = webURL.absoluteString
            if let note = result.missingNote { payload["reason"] = note }
            if let missing = result.missingLocalFile { payload["missingLocalFile"] = missing }
        } else {
            payload["action"] = "none"
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return 2 }
        print(text)
        return 0
    }
}
