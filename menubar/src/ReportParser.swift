import Foundation

enum ReportParser {

    private enum Slot {
        case none
        case point(Int)
        case source
        case method
        case note
    }

    static let sectionRules: [(String, [String])] = [
        ("incremental", ["增量", "互证"]),
        ("excluded", ["排除"]),
        ("watch", ["备查"]),
        ("brief", ["简讯", "题录"]),
        ("attachments", ["PDF", "附件"]),
        ("meta", ["质量", "质检", "自查", "自检", "检索覆盖", "下期跟踪", "执行摘要", "核心结论"])
    ]

    static let sourceLabels: Set<String> = ["来源", "来源与链接", "出处", "文献来源", "来源期刊", "信息来源", "资料来源"]
    static let linkLabels: Set<String> = ["链接", "原文链接", "相关链接", "网址", "原文网址", "DOI"]
    static let dateLabels: Set<String> = ["发表日期", "发布日期", "日期", "发表时间", "发布时间"]
    static let methodLabels: Set<String> = ["方法提示", "方法提示与阅读角度", "方法"]
    static let noteLabels: Set<String> = ["说明", "备注", "与上期的关系"]
    static let pdfLabels: Set<String> = ["本地PDF", "本地 PDF", "本地附件"]
    static let dropLabels: Set<String> = ["作者", "关键词", "机构", "原文标题", "期刊", "卷期", "页码", "分类号"]
    static let genericLabels: Set<String> = ["核心内容", "内容", "学术内容", "关键结论", "主要发现",
                                             "主要结论", "研究发现", "核心发现", "学术价值",
                                              "研究意义", "看点", "要点", "检索结果", "判断"]
    static let contentLabels: Set<String> = ["研究方法", "内容要点", "核心发现", "为什么值得读"]

    // MARK: - 入口

    static func parse(text: String, fileDate: String, path: String, mtime: Double) -> Report {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let structuredDaily = normalized.contains("## 一、智能考古与重要论文")
            || normalized.contains("## 八、执行自检")

        var titleRaw = ""
        var quote: [String: String] = [:]
        var entries: [Entry] = []
        var incremental: [BriefItem] = []
        var excluded: [BriefItem] = []
        var watch: [BriefItem] = []

        var sectionName = ""
        var sectionKind = "primary"
        var pending: [String] = []
        var openHeader: (index: Int, title: String, date: String?, note: String?)?
        var openSection = ("", "primary")
        var sawSection = false
        var sections: [String] = []
        var misplacedEntryHeadings: [String] = []

        func flushPending() {
            if let header = openHeader {
                let entry = buildEntry(index: header.index,
                                       title: header.title,
                                       note: header.note,
                                       titleDate: header.date,
                                       sectionName: openSection.0,
                                       sectionKind: openSection.1,
                                       body: pending)
                entries.append(entry)
                openHeader = nil
            } else if sectionKind == "incremental" || sectionKind == "excluded" || sectionKind == "watch" {
                let items = briefItems(from: pending)
                switch sectionKind {
                case "incremental": incremental.append(contentsOf: items)
                case "excluded": excluded.append(contentsOf: items)
                default: watch.append(contentsOf: items)
                }
            }
            pending = []
        }

        for line in lines {
            if line.hasPrefix("# ") {
                if titleRaw.isEmpty { titleRaw = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
                continue
            }
            if line.hasPrefix("### ") {
                if let header = parseEntryHeader(line) {
                    if structuredDaily && sectionKind != "primary" {
                        flushPending()
                        misplacedEntryHeadings.append(line)
                    } else {
                        flushPending()
                        openSection = (sectionName, sectionKind)
                        openHeader = header
                    }
                } else {
                    pending.append(String(line.dropFirst(4)))
                }
                continue
            }
            if line.hasPrefix("## ") {
                flushPending()
                sawSection = true
                sectionName = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                sectionKind = classify(sectionName)
                sections.append(sectionName)
                continue
            }
            if line.hasPrefix("> ") || line == ">" {
                let body = String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces)
                if let pair = keyValue(body), quote[pair.0] == nil { quote[pair.0] = pair.1 }
                continue
            }
            if !sawSection, !line.trimmingCharacters(in: .whitespaces).isEmpty {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.hasPrefix("---"), let pair = keyValue(trimmed), quote[pair.0] == nil {
                    quote[pair.0] = pair.1
                    continue
                }
            }
            if line.hasPrefix("---") && line.trimmingCharacters(in: CharacterSet(charactersIn: "- ")).isEmpty {
                continue
            }
            pending.append(line)
        }
        flushPending()

        entries.sort { $0.index < $1.index }

        let looksLikeReport = normalized.hasPrefix("# ") && normalized.contains("\n## ")
        let declared = declaredNumbers(quote["本期收录"])
        let visible = entries.filter { $0.sectionKind == "primary" || $0.sectionKind == "supplement" }
        var issues: [String] = []
        if structuredDaily {
            issues = validateStructuredDaily(normalized: normalized,
                                             sections: sections,
                                             declared: declared,
                                             visible: visible,
                                             allEntries: entries,
                                             incrementalCount: incremental.count,
                                             excludedCount: excluded.count,
                                             watchCount: watch.count,
                                             misplacedHeadings: misplacedEntryHeadings)
        }
        let confidence: String
        if structuredDaily {
            if !issues.isEmpty {
                confidence = "partial"
            } else if visible.isEmpty {
                confidence = "empty"
            } else {
                confidence = "good"
            }
        } else if !entries.isEmpty {
            confidence = entries.contains { $0.publishedDate != nil } ? "good" : "partial"
        } else {
            confidence = looksLikeReport ? "empty" : "raw"
        }

        let fallback: String? = confidence == "raw" ? String(normalized.prefix(20000)) : nil

        return Report(fileDate: fileDate,
                      weekday: weekday(from: titleRaw),
                      titleRaw: titleRaw,
                      monitorWindow: quote["监控窗口"] ?? quote["监控范围"],
                      previousDate: dateFromText(quote["上期日报"] ?? ""),
                      summaryLine: quote["说明"] ?? quote["执行摘要"],
                      declared: declared,
                      entries: entries,
                      incremental: incremental,
                      excluded: excluded,
                      watch: watch,
                      parseConfidence: confidence,
                      validationIssues: issues,
                      rawTextFallback: fallback,
                      sourcePath: path,
                      mtime: mtime,
                      parsedAt: Date().timeIntervalSince1970)
    }

    // MARK: - 小节分类

    static func classify(_ name: String) -> String {
        for (kind, keys) in sectionRules {
            for key in keys where name.contains(key) { return kind }
        }
        return "primary"
    }

    // MARK: - 条目头

    static func parseEntryHeader(_ line: String) -> (index: Int, title: String, date: String?, note: String?)? {
        let body = String(line.dropFirst(4))
        guard let groups = firstGroups("^(\\d+)\\s*[.、．]\\s*(.+)$", body),
              let index = Int(groups[1]) else { return nil }
        var title = groups[2]

        var date: String?
        if let range = title.range(of: "【\\s*\\d{4}-\\d{1,2}-\\d{1,2}\\s*】", options: .regularExpression) {
            date = normalizeDate(String(title[range]))
            title.removeSubrange(range)
        }

        var note: String?
        if let range = title.range(of: "（[^（）]{1,26}）\\s*$", options: .regularExpression)
            ?? title.range(of: "\\([^()]{1,26}\\)\\s*$", options: .regularExpression) {
            note = String(title[range]).trimmingCharacters(in: CharacterSet(charactersIn: "（）() "))
            title.removeSubrange(range)
        }

        title = title.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (index, title, date, note)
    }

    // MARK: - 条目正文

    static func buildEntry(index: Int,
                           title: String,
                           note: String?,
                           titleDate: String?,
                           sectionName: String,
                           sectionKind: String,
                           body: [String]) -> Entry {
        var narrative = ""
        var points: [Point] = []
        var source: String?
        var links: [String] = []
        var method: String?
        var noteField: String?
        var localPdf: String?
        var entryDate = titleDate
        var paragraph: [String] = []
        var slot: Slot = .none

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let text = paragraph.joined()
            paragraph = []
            if narrative.isEmpty {
                narrative = text
            } else {
                narrative += "\n" + text
            }
        }

        func appendPoint(_ label: String, _ detail: String) {
            points.append(Point(id: points.count, label: label, detail: detail))
            slot = .point(points.count - 1)
        }

        func splitLabel(_ content: String) -> (String, String) {
            // 冒号写在加粗内部的写法：**发表日期：** 2026-06-25
            if let g = firstGroups("^\\*\\*(.+?)[：:]\\*\\*\\s*(.*)$", content) {
                return (g[1].trimmingCharacters(in: .whitespaces), g[2])
            }
            if let g = firstGroups("^\\*\\*(.+?)\\*\\*\\s*[：:]\\s?(.*)$", content) {
                return (g[1].trimmingCharacters(in: .whitespaces), g[2])
            }
            if let g = firstGroups("^\\*\\*(.+?)\\*\\*\\s+(.*)$", content) {
                return (g[1].trimmingCharacters(in: .whitespaces), g[2])
            }
            // 加粗后面直接跟括号或正文，没有冒号
            if let g = firstGroups("^\\*\\*(.+?)\\*\\*(.+)$", content) {
                return (g[1].trimmingCharacters(in: .whitespaces), g[2])
            }
            if let g = firstGroups("^([^：:]{1,14})[：:]\\s?(.*)$", content) {
                let label = g[1].trimmingCharacters(in: .whitespaces)
                if !label.contains("*") && !label.contains("[") {
                    return (label, g[2])
                }
            }
            return ("", content)
        }

        func normalizeKey(_ label: String) -> String {
            label.trimmingCharacters(in: CharacterSet(charactersIn: " 　*：:"))
        }

        func handleTop(_ content: String) {
            let (label, detail) = splitLabel(content)
            let key = normalizeKey(label)
            if key.isEmpty {
                appendPoint("", detail)
                return
            }
            if sourceLabels.contains(key) || key.contains("来源") || key == "出处" {
                source = appendText(source, detail)
                slot = .source
                return
            }
            if linkLabels.contains(key) || key.contains("链接") || key == "网址" || key == "DOI" || key == "doi" {
                if let url = firstURL(detail) ?? (detail.hasPrefix("http") ? detail : nil) {
                    links.append(url)
                }
                slot = .none
                return
            }
            if dateLabels.contains(key) || key.contains("日期") || key.contains("发表时间") || key.contains("发布时间") {
                if entryDate == nil { entryDate = dateFromText(detail) }
                slot = .none
                return
            }
            if methodLabels.contains(key) {
                method = appendText(method, detail)
                slot = .method
                return
            }
            if noteLabels.contains(key) {
                noteField = appendText(noteField, detail)
                slot = .note
                return
            }
            if pdfLabels.contains(key) {
                if let name = safePDFBasename(detail) {
                    localPdf = name
                }
                slot = .none
                return
            }
            if dropLabels.contains(key) {
                slot = .none
                return
            }
            if contentLabels.contains(key) {
                appendPoint(key, detail)
                return
            }
            if genericLabels.contains(key) {
                appendPoint("", detail)
                return
            }
            appendPoint(key, detail)
        }

        func handleNested(_ content: String) {
            let (label, detail) = splitLabel(content)
            switch slot {
            case .point:
                let key = genericLabels.contains(normalizeKey(label)) ? "" : normalizeKey(label)
                appendPoint(key, detail)
            case .source:
                source = appendText(source, content)
            case .method:
                method = appendText(method, content)
            case .note:
                noteField = appendText(noteField, content)
            case .none:
                appendPoint(label, detail)
            }
        }

        for line in body {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            let isBullet = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ")
            let numbered = firstGroups("^\\d+\\s*[.、．)]\\s+(.+)$", trimmed)

            if isBullet || numbered != nil {
                flushParagraph()
                let content = (numbered?[1] ?? String(trimmed.dropFirst(2))).trimmingCharacters(in: .whitespaces)
                if content.hasPrefix("[ ]") || content.hasPrefix("[x]") || content.hasPrefix("[X]") { continue }
                if indent >= 2 {
                    handleNested(content)
                } else {
                    handleTop(content)
                }
            } else {
                paragraph.append(trimmed)
                slot = .none
            }
        }
        flushParagraph()

        // 日期兜底：标题【】 → 发表日期字段 → 来源句 → 首段
        let rawNarrative = narrative.trimmingCharacters(in: .whitespacesAndNewlines)
        if entryDate == nil, let source { entryDate = dateFromText(source) }
        if entryDate == nil { entryDate = dateFromText(rawNarrative) }

        // 链接：显式链接字段优先，其次从任意文本里抓
        var harvested: [String] = []
        func harvest(_ text: String?) {
            guard let text, !text.isEmpty else { return }
            var rest = Substring(text)
            while let r = rest.range(of: "https?://[^\\s）)】\"'>\\]]+", options: .regularExpression) {
                let url = String(rest[r]).trimmingCharacters(in: CharacterSet(charactersIn: "。，；、,.);"))
                if !harvested.contains(url) { harvested.append(url) }
                rest = rest[r.upperBound...]
            }
        }
        harvest(source)
        harvest(rawNarrative)
        for point in points { harvest(point.detail) }
        harvest(method)

        var allLinks = links
        for url in harvested where !allLinks.contains(url) { allLinks.append(url) }

        let cleanTitle = cleanInline(title)
        let cleaned = points.map {
            Point(id: $0.id, label: cleanInline($0.label), detail: cleanInline($0.detail))
        }

        let isHeadline = (note?.contains("头条") ?? false) || sectionName.contains("头条")

        return Entry(id: "\(index)-\(cleanTitle.prefix(24))",
                     index: index,
                     title: cleanTitle,
                     note: note.map(cleanInline),
                     publishedDate: entryDate,
                     dateGuessed: entryDate == nil,
                     isHeadline: isHeadline,
                     tag: note.map(cleanInline),
                     sectionName: sectionName,
                     sectionKind: sectionKind,
                     narrative: cleanInline(rawNarrative),
                     points: cleaned,
                     source: source.map(cleanInline),
                     links: allLinks,
                     methodNote: method.map(cleanInline),
                     localPdf: localPdf)
    }

    // MARK: - 新版八段式发布校验

    private static func validateStructuredDaily(normalized: String,
                                                sections: [String],
                                                declared: Declared?,
                                                visible: [Entry],
                                                allEntries: [Entry],
                                                incrementalCount: Int,
                                                excludedCount: Int,
                                                watchCount: Int,
                                                misplacedHeadings: [String]) -> [String] {
        var issues: [String] = []
        let expected = [
            "一、智能考古与重要论文", "二、考古新闻与田野发现", "三、简讯",
            "四、增量互证", "五、排除登记", "六、备查", "七、PDF附件", "八、执行自检"
        ]
        let actual = sections.map { $0.replacingOccurrences(of: " ", with: "") }
        if actual != expected {
            issues.append("八段结构不完整、重复或顺序错误：\(actual.joined(separator: " / "))")
        }
        for heading in misplacedHeadings {
            issues.append("主条三级标题出现在非主条区：\(heading)")
        }
        guard let declared else {
            issues.append("缺少本期收录声明")
            return issues
        }
        guard let declaredCount = declared.entryCount else {
            issues.append("本期收录声明缺少主条数")
            return issues
        }
        if declaredCount != visible.count {
            issues.append("声明主条数 \(declaredCount) 与实得 \(visible.count) 不一致")
        }
        if allEntries.count != visible.count {
            issues.append("非主条区被解析出额外条目")
        }
        let expectedIndices = visible.isEmpty ? [] : Array(1...visible.count)
        if visible.map(\.index) != expectedIndices {
            issues.append("主条序号必须从 1 开始连续，实为 \(visible.map(\.index))")
        }
        let headlineCount = visible.filter(\.isHeadline).count
        if headlineCount > 2 { issues.append("头条超过 2 条") }

        func checkFold(_ declaredValue: Int?, _ actualValue: Int, _ name: String) {
            guard let declaredValue else {
                issues.append("本期收录声明缺少\(name)数")
                return
            }
            if declaredValue != actualValue {
                issues.append("声明\(name)数 \(declaredValue) 与实得 \(actualValue) 不一致")
            }
        }
        checkFold(declared.incrementalCount, incrementalCount, "增量互证")
        checkFold(declared.excludedCount, excludedCount, "排除")
        checkFold(declared.watchCount, watchCount, "备查")

        for entry in visible {
            let prefix = "第 \(entry.index) 条"
            if entry.source?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                issues.append("\(prefix)缺少来源")
            }
            if entry.publishedDate == nil { issues.append("\(prefix)缺少有效发表日期") }
            let hasHTTPS = entry.links.contains { link in
                link.hasPrefix("https://") && URL(string: link)?.host != nil
            }
            if !hasHTTPS { issues.append("\(prefix)缺少有效 https 原文链接") }
            if entry.isHeadline != (entry.note?.contains("头条") ?? false) {
                issues.append("\(prefix)头条标签与解析结果不一致")
            }
            for point in entry.points {
                if point.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.append("\(prefix)存在空要点标签")
                }
                if point.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || point.detail.trimmingCharacters(in: .whitespacesAndNewlines) == "要点" {
                    issues.append("\(prefix)存在空要点")
                }
            }
            let labels = Set(entry.points.map(\.label))
            if !labels.contains("核心发现") { issues.append("\(prefix)缺少核心发现") }
            if !labels.contains("为什么值得读") { issues.append("\(prefix)缺少为什么值得读") }
            if !labels.contains("研究方法") && !labels.contains("内容要点") {
                issues.append("\(prefix)缺少研究方法或内容要点")
            }
            if entry.points.filter({ contentLabels.contains($0.label) }).count < 3 {
                issues.append("\(prefix)三项内容要点不完整")
            }
            // 标为「新论文精读」的条目必须带五项精读：四项进要点，「方法」进 methodNote
            if entry.tag?.contains("新论文精读") == true {
                let deepLabels = Set(entry.points.map(\.label))
                for needed in ["研究问题", "数据或材料", "关键结果", "局限"] where !deepLabels.contains(needed) {
                    issues.append("\(prefix)标为新论文精读但缺少\(needed)")
                }
                if entry.methodNote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                    issues.append("\(prefix)标为新论文精读但缺少方法")
                }
            }
        }

        if visible.isEmpty {
            if declaredCount != 0 { issues.append("零新增日报的声明主条数不是 0") }
            if !allEntries.isEmpty { issues.append("零新增日报仍含主条") }
            if !normalized.contains("今日无新增内容") { issues.append("零新增日报缺少“今日无新增内容”明示") }
        }
        return issues
    }

    // MARK: - 折叠区条目

    static func briefItems(from lines: [String]) -> [BriefItem] {
        var items: [BriefItem] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            guard indent < 2 else { continue }
            var text: String
            if let g = firstGroups("^\\d+\\s*[.、．)]\\s+(.+)$", trimmed) {
                text = g[1]
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                text = String(trimmed.dropFirst(2))
            } else {
                continue
            }
            if text.hasPrefix("[ ]") || text.hasPrefix("[x]") || text.hasPrefix("[X]") { continue }
            text = cleanInline(text)
            guard !text.isEmpty, text != "本期无" else { continue }
            items.append(BriefItem(label: nil, text: String(text.prefix(240))))
        }
        return items
    }

    // MARK: - 文本工具

    static func keyValue(_ line: String) -> (String, String)? {
        let patterns = ["^\\*\\*(.+?)[：:]\\*\\*\\s*(.*)$",
                        "^\\*\\*(.+?)\\*\\*\\s*[：:]\\s*(.*)$",
                        "^([^：:]{1,14})[：:]\\s*(.*)$"]
        for pattern in patterns {
            if let g = firstGroups(pattern, line) {
                let key = g[1].trimmingCharacters(in: CharacterSet(charactersIn: " 　*"))
                let value = g[2].trimmingCharacters(in: .whitespaces)
                if !key.isEmpty { return (key, value) }
            }
        }
        return nil
    }

    static func declaredNumbers(_ value: String?) -> Declared? {
        guard let value else { return nil }
        var d = Declared()
        if let g = firstGroups("^\\s*(\\d+)\\s*条", value) { d.entryCount = Int(g[1]) }
        d.incrementalCount = count(after: "增量", in: value)
        d.excludedCount = count(after: "排除", in: value)
        d.watchCount = count(after: "备查", in: value)
        if d.entryCount == nil && d.incrementalCount == nil && d.excludedCount == nil && d.watchCount == nil {
            return nil
        }
        return d
    }

    private static func count(after keyword: String, in text: String) -> Int? {
        guard let g = firstGroups(keyword + "[^0-9]{0,8}(\\d+)\\s*条", text) else { return nil }
        return Int(g[1])
    }

    static func weekday(from title: String) -> String {
        if let g = firstGroups("[（(](周[一二三四五六日天])[）)]", title) { return g[1] }
        return ""
    }

    static func dateFromText(_ text: String) -> String? {
        if let g = firstGroups("(\\d{4})-(\\d{1,2})-(\\d{1,2})", text) {
            return normalizeDateComponents(g[1], g[2], g[3])
        }
        if let g = firstGroups("(\\d{4})\\s*年\\s*(\\d{1,2})\\s*月\\s*(\\d{1,2})\\s*日", text) {
            return normalizeDateComponents(g[1], g[2], g[3])
        }
        return nil
    }

    static func normalizeDate(_ raw: String) -> String? {
        dateFromText(raw)
    }

    private static func normalizeDateComponents(_ y: String, _ m: String, _ d: String) -> String? {
        guard let yi = Int(y), let mi = Int(m), let di = Int(d),
              (1...12).contains(mi), (1...31).contains(di) else { return nil }
        var components = DateComponents()
        components.year = yi
        components.month = mi
        components.day = di
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: components) else { return nil }
        let verified = calendar.dateComponents([.year, .month, .day], from: date)
        guard verified.year == yi, verified.month == mi, verified.day == di else { return nil }
        return String(format: "%04d-%02d-%02d", yi, mi, di)
    }

    static func firstURL(_ text: String) -> String? {
        if let g = firstGroups("(https?://[^\\s）)】\"'>\\]]+)", text) { return g[1] }
        return nil
    }

    static func safePDFBasename(_ raw: String) -> String? {
        let name = cleanInline(raw)
        guard !name.isEmpty, name.count <= 255 else { return nil }
        guard !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { return nil }
        guard name != ".", name != "..", !name.hasPrefix("~") else { return nil }
        guard (name as NSString).pathExtension.lowercased() == "pdf" else { return nil }
        return name
    }

    static func appendText(_ current: String?, _ addition: String) -> String {
        let piece = addition.trimmingCharacters(in: .whitespaces)
        guard !piece.isEmpty else { return current ?? "" }
        guard let current, !current.isEmpty else { return piece }
        return current + "；" + piece
    }

    /// 清掉 Markdown 标记，保留可读文字
    static func cleanInline(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1",
                                          options: .regularExpression)
        t = t.replacingOccurrences(of: "`", with: "")
        t = t.replacingOccurrences(of: "**", with: "")
        t = t.replacingOccurrences(of: "*", with: "")
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func firstGroups(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        var out: [String] = []
        for i in 0..<match.numberOfRanges {
            let range = match.range(at: i)
            out.append(range.location == NSNotFound ? "" : ns.substring(with: range))
        }
        return out
    }
}
