import Foundation

enum Theme {

    static func css() -> String {
        if let user = try? String(contentsOfFile: Paths.themeFile, encoding: .utf8), isSane(user) {
            return user
        }
        if let url = Bundle.main.url(forResource: "theme", withExtension: "css"),
           let bundled = try? String(contentsOf: url, encoding: .utf8), isSane(bundled) {
            return bundled
        }
        Log.shared.warn("主题样式不可用，使用内置极简样式")
        return minimal
    }

    private static func isSane(_ css: String) -> Bool {
        guard css.count > 200 else { return false }
        let open = css.filter { $0 == "{" }.count
        let close = css.filter { $0 == "}" }.count
        return open == close
    }

    private static let minimal = """
    html,body{margin:0;background:transparent;font-family:"PingFang SC",-apple-system,sans-serif;color:#C6CDD7}
    .wrap{background:rgba(23,25,30,.96);border-radius:18px;min-height:100vh;padding:0 12px 8px}
    .card{background:rgba(255,255,255,.05);border-radius:12px;padding:10px;margin-bottom:8px;border:1px solid rgba(255,255,255,.08)}
    h2{font-size:13px;margin:2px 0 4px;color:#F2F4F7}
    .meta,.idx,.fold{color:#868E9C;font-size:10.5px}
    .more{color:#77B4FF;font-size:11px}
    ul.points{list-style:none;margin:0;padding:0;font-size:11.5px}
    ul.points li{margin-bottom:2px}
    .banner{background:rgba(227,177,92,.12);color:#E9C27F;padding:7px 9px;border-radius:10px;font-size:11px;margin-bottom:8px}
    header{padding:9px 2px 7px}.headtitle{font-size:12.5px;font-weight:600;color:#F2F4F7}
    .headmeta{font-size:10.5px;color:#868E9C}
    """
}

enum HTMLRenderer {

    static func render(state: StoreState, copy: Copy, config: Config, density: String) -> String {
        let report = state.report
        let css = Theme.css()
        var body = ""

        body += header(report: report, density: density)
        if let banner = bannerText(state: state, copy: copy) {
            let style = isBad(state) ? "banner bad" : "banner"
            body += "<div class=\"\(style)\">\(escape(banner))</div>\n"
        }

        if let report {
            if report.parseConfidence == "raw", let raw = report.rawTextFallback {
                body += "<div class=\"emptybox\"><span class=\"big\">格式解析失败</span>以下为原文，请照常阅读</div>\n"
                body += "<pre class=\"raw\">\(escape(String(raw.prefix(12000))))</pre>\n"
            } else if report.parseConfidence == "empty" && report.visibleEntries.isEmpty {
                body += "<div class=\"emptybox\"><span class=\"big\">本期无新增收录</span>"
                body += escape(summaryText(report) ?? "当天检索未发现符合日期要求的内容。")
                body += "</div>\n"
            } else {
                body += cards(report: report, copy: copy, config: config, density: density)
            }
            body += footerLink(copy: copy)
        } else {
            body += "<div class=\"emptybox\"><span class=\"big\">\(escape(copy.emptyTitle))</span>还没有找到任何一期日报</div>\n"
        }

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="color-scheme" content="dark">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:;">
        <style>:root { color-scheme: dark; }</style>
        <style>\(css)</style>
        </head>
        <body class="density-\(density)">
        <div class="wrap">
        \(body)
        </div>
        </body>
        </html>
        """
    }

    // MARK: - 区块

    private static func header(report: Report?, density: String) -> String {
        let menuButton = "<a class=\"menubtn\" href=\"app:menu\" title=\"更多操作\">⋯</a>"
        // 收起按钮只在桌面卡片里出现；popover 里没有折叠这回事，点了也不该有反应
        let collapseButton = density == "panel"
            ? "<a class=\"menubtn collapsebtn\" href=\"app:collapse\" title=\"收起\">⌃</a>"
            : ""
        let buttons = collapseButton + menuButton
        guard let report else {
            return "<header><div class=\"headtext\"><div class=\"headtitle\">考古日报</div></div>\(buttons)</header>\n"
        }
        let short = ReportStore.shortDisplayDate(report.fileDate)
        let weekday = report.weekday.isEmpty ? "" : " \(report.weekday)"
        let title = short + weekday

        // 顶栏只留日期范围：不显示条数，也不带补录说明
        var metaParts: [String] = []
        if let window = report.monitorWindow, let range = dateRange(in: window) {
            metaParts.append(range)
        }
        let meta = metaParts.joined(separator: " · ")

        return "<header><div class=\"headtext\"><div class=\"headtitle\">\(escape(title))</div>"
            + (meta.isEmpty ? "" : "<div class=\"headmeta\">\(escape(meta))</div>")
            + "</div>\(buttons)</header>\n"
    }

    /// 从监控窗口里取「YYYY-MM-DD 至 YYYY-MM-DD」，取不到就返回 nil
    private static func dateRange(in window: String) -> String? {
        let pattern = "\\d{4}-\\d{1,2}-\\d{1,2}\\s*(?:至|到|~|～)\\s*\\d{4}-\\d{1,2}-\\d{1,2}"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: window, range: NSRange(window.startIndex..., in: window)),
              let range = Range(match.range, in: window) else { return nil }
        return String(window[range]).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    private static func cards(report: Report, copy: Copy, config: Config, density: String) -> String {
        var out = ""
        for (offset, entry) in report.visibleEntries.enumerated() {
            out += card(entry: entry, copy: copy, config: config, density: density, ordinal: offset + 1)
        }
        return out
    }

    private static func card(entry: Entry, copy: Copy, config: Config, density: String, ordinal: Int) -> String {
        let link = entry.links.first
        var html = "<article class=\"card\(entry.isHeadline ? " headline" : "")\">\n"

        html += "<div class=\"cardtop\"><span class=\"idx\">\(String(format: "%02d", ordinal))</span>"
        if let tag = entry.tag, !tag.isEmpty, tag.count <= 8 {
            html += "<span class=\"tag\">\(escape(tag))</span>"
        }
        html += "</div>\n"

        let titleHTML = escape(entry.title)
        if let link, let url = URL(string: link), url.scheme == "http" || url.scheme == "https" {
            html += "<h2><a href=\"\(escape(link))\">\(titleHTML)</a></h2>\n"
        } else {
            html += "<h2>\(titleHTML)</h2>\n"
        }

        var metaParts: [String] = []
        if let date = entry.publishedDate {
            metaParts.append(date)
        } else {
            metaParts.append(copy.dateUnknown)
        }
        if let source = entry.source, !source.isEmpty {
            metaParts.append(shortSource(source))
        }
        html += "<div class=\"meta\">\(escape(metaParts.joined(separator: " · ")))</div>\n"

        let limit = entry.isHeadline ? config.pointsPerHeadlineCard : config.pointsPerCard

        if entry.points.isEmpty {
            if !entry.narrative.isEmpty {
                html += "<p class=\"lead wide\">\(escape(String(entry.narrative.prefix(320))))</p>\n"
            }
        } else {
            if !entry.narrative.isEmpty, entry.narrative.count < 160 {
                html += "<p class=\"lead\">\(escape(entry.narrative))</p>\n"
            }
            html += "<ul class=\"points\">\n"
            for point in entry.points.prefix(limit) {
                if point.label.isEmpty {
                    html += "<li>\(escape(point.detail))</li>\n"
                } else {
                    html += "<li><b>\(escape(point.label))</b>：\(escape(point.detail))</li>\n"
                }
            }
            html += "</ul>\n"
        }

        if let link, let url = URL(string: link), url.scheme == "http" || url.scheme == "https" {
            html += "<a class=\"more\" href=\"\(escape(link))\">\(escape(copy.readOriginal)) →</a>\n"
        }
        html += "</article>\n"
        return html
    }

    private static func footerLink(copy: Copy) -> String {
        "<div class=\"fold\"><a class=\"more\" href=\"app://open-report\">\(escape(copy.openFull))</a></div>\n"
    }

    // MARK: - 折叠条

    struct BarSpec {
        var dot: Bool          // 亮不亮小红点
        var lead: String       // 左侧文字：日期，或「今日尚未生成」这类状态
        var leadTone: String   // "" / "dim" / "bad"
        var tail: String       // 右侧文字：条数，或「无新增」
        var tailTone: String   // "" / "warn"
    }

    /// 红点判定与菜单栏图标共用，避免两处打架
    static func shouldShowUnreadDot(state: StoreState) -> Bool {
        if case .today(let report) = state {
            return Prefs.shared.isUnread(report.fileDate)
        }
        return false
    }

    /// 折叠条上显示什么，只有这一处定义。硬规则：任何情况下都不出现「0 条」。
    static func barSpec(state: StoreState, copy: Copy) -> BarSpec {
        switch state {
        case .today(let report):
            let date = ReportStore.shortDisplayDate(report.fileDate)
            if report.parseConfidence == "raw" {
                return BarSpec(dot: false, lead: date, leadTone: "",
                               tail: copy.barFailedLabel, tailTone: "warn")
            }
            if report.visibleEntries.isEmpty {
                return BarSpec(dot: false, lead: date, leadTone: "",
                               tail: copy.barEmptyLabel, tailTone: "warn")
            }
            let count = report.visibleEntries.count
            return BarSpec(dot: shouldShowUnreadDot(state: state), lead: date, leadTone: "",
                           tail: "\(count) \(copy.barUnit)", tailTone: "")
        case .stale(let report, _):
            let date = ReportStore.shortDisplayDate(report.fileDate)
            let count = report.visibleEntries.count
            return BarSpec(dot: false, lead: "\(copy.barStalePrefix) \(date)", leadTone: "dim",
                           tail: count > 0 ? "\(count) \(copy.barUnit)" : "", tailTone: "")
        case .generating(let report, _):
            let date = ReportStore.shortDisplayDate(report.fileDate)
            let count = report.visibleEntries.count
            return BarSpec(dot: false, lead: "生成中 · 最近 \(date)", leadTone: "dim",
                           tail: count > 0 ? "\(count) \(copy.barUnit)" : "", tailTone: "")
        case .preview(let report):
            let date = ReportStore.shortDisplayDate(report.fileDate)
            let count = report.visibleEntries.count
            return BarSpec(dot: false, lead: "\(copy.barPreviewPrefix) \(date)", leadTone: "dim",
                           tail: count > 0 ? "\(count) \(copy.barUnit)" : "", tailTone: "")
        case .none:
            return BarSpec(dot: false, lead: copy.barWaiting, leadTone: "dim", tail: "", tailTone: "")
        case .failed:
            return BarSpec(dot: false, lead: copy.barFailedLabel, leadTone: "bad", tail: "", tailTone: "")
        }
    }

    /// 给 --selftest 用的纯文本摘要
    static func barSummary(state: StoreState, copy: Copy) -> String {
        let spec = barSpec(state: state, copy: copy)
        let dot = spec.dot ? "● " : "○ "
        return (dot + spec.lead + " " + spec.tail).trimmingCharacters(in: .whitespaces)
    }

    static func renderBar(state: StoreState, copy: Copy, config: Config) -> String {
        _ = config
        let spec = barSpec(state: state, copy: copy)
        let dateClass = spec.leadTone.isEmpty ? "bar-date" : "bar-date \(spec.leadTone)"
        let countClass = spec.tailTone.isEmpty ? "bar-count" : "bar-count \(spec.tailTone)"
        let dotClass = spec.dot ? "dot" : "dot off"
        let tailHTML = spec.tail.isEmpty ? "" : "<span class=\"\(countClass)\">\(escape(spec.tail))</span>"

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:;">
        <style>\(Theme.css())</style>
        <style>\(barCSS)</style>
        </head>
        <body class="density-panel mode-bar">
        <div class="wrap bar">
        <span class="\(dotClass)"></span><span class="\(dateClass)">\(escape(spec.lead))</span><span class="bar-meta">\(tailHTML)<span class="bar-chev">⌄</span></span>
        </div>
        </body>
        </html>
        """
    }

    /// 小条样式写在这里而不是 theme.css：Theme.css() 优先读用户目录那份外部文件，
    /// build.sh 又只在文件不存在时才拷贝，写在外部的改动到不了已经在跑的机器上。
    private static let barCSS = """
    html,body{margin:0;padding:0;height:100%;overflow:hidden;background:transparent}
    .wrap.bar{position:relative;height:100vh;min-height:0;box-sizing:border-box;
      padding:0 11px 0 14px;border-radius:20px;
      display:flex;align-items:center;
      background:var(--bg);border:.5px solid var(--line)}
    .dot{position:absolute;left:5px;top:50%;margin-top:-3px;width:6px;height:6px;
      border-radius:3px;background:var(--dot,#FF453A);
      box-shadow:0 0 0 2px var(--bg),0 0 6px rgba(255,69,58,.55)}
    .dot.off{background:transparent;box-shadow:none}
    .bar-date{font-size:12px;font-weight:600;color:var(--title);
      font-variant-numeric:tabular-nums;white-space:nowrap}
    .bar-date.dim{color:var(--dim);font-weight:500}
    .bar-date.bad{color:var(--bad-fg);font-weight:500}
    .bar-meta{margin-left:auto;display:flex;align-items:center;gap:7px;flex:none}
    .bar-count{font-size:11px;color:var(--dim);
      font-variant-numeric:tabular-nums;white-space:nowrap}
    .bar-count.warn{color:var(--warn-fg)}
    .bar-chev{width:10px;flex:none;text-align:center;font-size:11px;color:var(--dim);line-height:1}
    """

    // MARK: - 状态文案

    private static func isBad(_ state: StoreState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    private static func bannerText(state: StoreState, copy: Copy) -> String? {
        switch state {
        case .today(let report):
            return report.parseConfidence == "partial" ? copy.partialBanner : nil
        case .stale(let report, let days):
            return copy.staleBanner
                .replacingOccurrences(of: "{last}", with: ReportStore.shortDisplayDate(report.fileDate))
                .replacingOccurrences(of: "{days}", with: "\(days)")
        case .generating(let report, _):
            return copy.generatingBanner
                .replacingOccurrences(of: "{last}", with: ReportStore.shortDisplayDate(report.fileDate))
        case .preview(let report):
            return "正在查看往期 \(ReportStore.shortDisplayDate(report.fileDate))，右键菜单可回到最新"
        case .none(let waiting):
            if let waiting, waiting > 0 {
                return copy.noneAvailable + "（距 09:00 已过 \(duration(waiting))）"
            }
            return copy.noneAvailable
        case .failed(let reason):
            return copy.parseFailed + "（\(reason)）"
        }
    }

    private static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分钟"
    }

    private static func summaryText(_ report: Report) -> String? {
        guard let s = report.summaryLine, !s.isEmpty else { return nil }
        return s
    }

    // MARK: - 转义

    /// 来源压缩成「第一作者 等」或「媒体名」：去掉括注、期刊信息和日期。
    /// 并列的作者或机构只留第一位，其余记作「等」，不再拦腰截断。
    static func shortSource(_ raw: String) -> String {
        var text = raw
        for separator in ["（", "(", "；", ";", "｜", "，", ",", " / ", "／"] {
            if let range = text.range(of: separator) {
                text = String(text[..<range.lowerBound])
            }
        }
        if let range = text.range(of: "\\s*\\d{4}-\\d{1,2}-\\d{1,2}.*$", options: .regularExpression) {
            text.removeSubrange(range)
        }
        text = text.trimmingCharacters(in: .whitespaces)
        // 书名号里的顿号是书名的一部分，不当作并列
        var hasMore = false
        if !text.contains("《"), let range = text.range(of: "、") {
            text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            hasMore = true
        }
        if text.count > 40 { text = String(text.prefix(39)) + "…" }
        return hasMore ? text + " 等" : text
    }

    static func escape(_ text: String) -> String {
        var out = text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        out = out.replacingOccurrences(of: "\n", with: "<br>")
        return out
    }
}
