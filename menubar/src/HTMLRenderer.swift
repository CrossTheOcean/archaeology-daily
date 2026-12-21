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
        <style>\(pdfLinkCSS)</style>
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
        let archiveRoot = LocalPaperResolver.archiveRoot(for: report)
        for (offset, entry) in report.visibleEntries.enumerated() {
            out += card(entry: entry, copy: copy, config: config, density: density, ordinal: offset + 1, archiveRoot: archiveRoot)
        }
        return out
    }

    private static func card(entry: Entry, copy: Copy, config: Config, density: String, ordinal: Int, archiveRoot: String) -> String {
        let link = LocalPaperResolver.validWebLinks(entry.links).first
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

        html += readOriginalLink(entry: entry, copy: copy, webLink: link, archiveRoot: archiveRoot)
        html += "</article>\n"
        return html
    }

    /// 「阅读原文」四态输出。卡片标题始终打开网页原文，只有这里优先走本地 PDF。
    /// 已定口径：有本地 PDF 显示「阅读原文 · 本地 PDF →」；无本地 PDF（论文回退或新闻网页）
    /// 统一显示「阅读原文 · 网页原文 →」。class / data-pdf-state / data-pdf-kind 供视觉徽标挂载。
    private static func readOriginalLink(entry: Entry, copy: Copy, webLink: String?, archiveRoot: String) -> String {
        switch LocalPaperResolver.state(for: entry, archiveRoot: archiveRoot) {
        case .local(let filename):
            let title = "打开本地 PDF：papers/\(filename)"
            return "<a class=\"more pdf-link pdf-local\" data-pdf-state=\"local\""
                + " data-pdf-file=\"\(escapeAttr(filename))\" href=\"app://open-pdf/\(entry.index)\""
                + " title=\"\(escapeAttr(title))\">\(escape(copy.readOriginal + copy.readLocalPdfSuffix)) →</a>\n"
        case .webFallback(let reason, let isArxiv):
            guard let webLink else { return unavailableLink(copy) }
            let title = isArxiv
                ? "本地未存 arXiv PDF（\(reason)），点击打开 arXiv 页面"
                : "未获取本地 PDF（\(reason)），点击打开网页原文"
            let kind = isArxiv ? "arxiv" : "journal"
            return "<a class=\"more pdf-link pdf-web-fallback\" data-pdf-state=\"web-fallback\""
                + " data-pdf-kind=\"\(kind)\" href=\"\(escape(webLink))\""
                + " title=\"\(escapeAttr(title))\">\(escape(copy.readOriginal + copy.readWebFallbackSuffix)) →</a>\n"
        case .webOnly:
            guard let webLink else { return unavailableLink(copy) }
            return "<a class=\"more pdf-link pdf-web-only\" data-pdf-state=\"web-only\""
                + " href=\"\(escape(webLink))\">\(escape(copy.readOriginal + copy.readWebFallbackSuffix)) →</a>\n"
        case .none:
            return unavailableLink(copy)
        }
    }

    private static func unavailableLink(_ copy: Copy) -> String {
        "<span class=\"more pdf-link pdf-none\" data-pdf-state=\"none\""
            + " aria-disabled=\"true\">\(escape(copy.readUnavailable))</span>\n"
    }

    /// 三态视觉细化（T3）。徽标与胶囊全部走伪元素和 CSS 变量：
    /// T1 的 class / data-pdf-state / data-pdf-kind / title 一个字都没动，
    /// 所以 tests/test_menubar.py 里按整串文案匹配的断言不受影响。
    /// 不改 theme.css 里 `.card > .more` 的 opacity / hover 显现规则。
    /// tooltip 仍用原生 title（WKWebView 不允许脚本，CSS 浮层会和原生提示叠成两层）。
    static let pdfLinkCSS = """
    :root{
      --pdf-reserve:220px;
      --pdf-local-fg:#B7CFFA;
      --pdf-local-bg:rgba(157,184,232,.13);
      --pdf-local-bg-hover:rgba(157,184,232,.22);
      --pdf-local-line:rgba(157,184,232,.34);
      --pdf-local-line-hover:rgba(157,184,232,.56);
      --pdf-badge-bg:rgba(157,184,232,.24);
      --pdf-badge-fg:#D3E2FF;
      --pdf-dim:var(--dim,#8E8E98);
      --pdf-dim-line:rgba(142,142,152,.55);
    }
    @media (prefers-color-scheme: light){
      :root{
        --pdf-local-fg:#1D4ED8;
        --pdf-local-bg:rgba(29,78,216,.08);
        --pdf-local-bg-hover:rgba(29,78,216,.15);
        --pdf-local-line:rgba(29,78,216,.28);
        --pdf-local-line-hover:rgba(29,78,216,.48);
        --pdf-badge-bg:rgba(29,78,216,.14);
        --pdf-badge-fg:#1E3A8A;
        --pdf-dim:var(--dim,#71717A);
        --pdf-dim-line:rgba(113,113,122,.55);
      }
    }
    /* 与 .cardtop 的标签行垂直居中：普通卡 17px、头条卡 19px（各自的上内边距） */
    .card > .more.pdf-link{white-space:nowrap;top:17px}
    .card.headline > .more.pdf-link{top:19px}
    /* 右上角按钮占位：标签过长时省略，不与按钮叠字 */
    .card:has(> .more.pdf-link) > .cardtop{padding-right:var(--pdf-reserve)}
    .card:has(> .more.pdf-link) > .cardtop > .tag{
      flex:0 1 auto;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;
    }
    /* 1 本地 PDF：胶囊 + PDF 徽标，卡片悬停时点亮 */
    .card > .more.pdf-local{
      padding:2px 9px 2px 5px;border-radius:999px;line-height:1.4;
      color:var(--pdf-local-fg);background:var(--pdf-local-bg);
      box-shadow:inset 0 0 0 .5px var(--pdf-local-line);
      transition:opacity .15s ease,background-color .15s ease,box-shadow .15s ease,color .15s ease;
    }
    .card > .more.pdf-local::before{
      content:"PDF";display:inline-block;margin-right:6px;padding:0 5px;border-radius:5px;
      font-size:9.5px;font-weight:700;letter-spacing:.06em;line-height:1.6;vertical-align:1px;
      color:var(--pdf-badge-fg);background:var(--pdf-badge-bg);
    }
    .card:hover > .more.pdf-local{
      background:var(--pdf-local-bg-hover);
      box-shadow:inset 0 0 0 .5px var(--pdf-local-line-hover);
    }
    /* 2 网页回退：弱化色 + 点状下划线，提示 title 里有缺失原因 */
    .card > .more.pdf-web-fallback{
      color:var(--pdf-dim);
      text-decoration:underline dotted var(--pdf-dim-line);
      text-underline-offset:3px;text-decoration-thickness:1px;
    }
    .card:hover > .more.pdf-web-fallback{color:var(--link,#9DB8E8);text-decoration-color:currentColor}
    /* 4 本地与网页都没有：保持弱化，不给可点暗示 */
    .card > .more.pdf-none{color:var(--pdf-dim);cursor:default;text-decoration:none}
    /* 占位 = 实测按钮宽 + 约 9px 间隙：440/13px/12px 三档分别是 211.6/195.0/150.9 */
    @media (max-width:420px){
      :root{--pdf-reserve:204px}
      .card > .more.pdf-link{font-size:13px}
    }
    @media (max-width:360px){
      :root{--pdf-reserve:160px}
      .card > .more.pdf-link{font-size:12px}
      .card > .more.pdf-local{padding-left:9px}
      .card > .more.pdf-local::before{display:none}
    }
    """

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

    static func escapeAttr(_ text: String) -> String {
        let flat = text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return flat
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
