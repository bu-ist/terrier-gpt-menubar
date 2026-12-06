import Foundation

/// One CTS site card for a page the analyst is already reading.
///
/// The books stay in `ask-cts/catalog.json` on this Mac. This matches and trims.
/// It does not invent a printer, a drive, or a contact the catalog does not list.
///
/// `buildSiteCapture` in terrier-gpt-companion must produce the same title, detail,
/// and body. `tools/fixtures/site-card.json` is the contract.
nonisolated enum SiteCard {

    struct Match: Equatable {
        var title: String
        var detail: String
        var body: String
    }

    private static let scoreMin = 12
    private static let ambiguousGap = 4
    private static let pageLimit = 20_000
    private static let stop: Set<String> = [
        "INC", "RITM", "SCTASK", "CHG", "PRB", "KB", "HIPAA", "CTS", "IST", "BU",
        "PR", "HR", "IT", "AD", "OS", "PC", "IP", "ID", "OK", "AM", "PM", "PDF",
        "USB", "NAS", "VPN", "SSO", "MAC", "WIN",
    ]
    private static let stopwords: Set<String> = [
        "about", "after", "again", "being", "could", "every", "first", "from", "have",
        "here", "issue", "need", "please", "problem", "should", "thanks", "their",
        "there", "these", "thing", "ticket", "update", "user", "using", "which",
        "while", "with", "would", "working", "client", "computer", "windows",
        "machine", "device",
    ]
    private static let secretHeading = try! NSRegularExpression(
        pattern: "password|passcode|passwd|credential|secret|\\bpin\\b|vault",
        options: [.caseInsensitive]
    )

    static var catalogURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TerrierGPTMenu/ask-cts/catalog.json")
    }

    /// Reads the catalog from this Mac. A missing file is no card, not an error.
    static func matchFile(in pageText: String) -> Match? {
        guard
            let data = try? Data(contentsOf: catalogURL),
            let catalog = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return match(in: pageText, catalog: catalog)
    }

    static func match(in pageText: String, catalog: [String: Any]) -> Match? {
        guard let sites = catalog["sites"] as? [[String: Any]], !sites.isEmpty else { return nil }
        let text = String(pageText.prefix(pageLimit))
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let ranked = collapse(sites
            .map { (site: $0, score: scoreSite($0, text: text)) }
            .filter { $0.score >= scoreMin })
        guard let top = ranked.first else { return nil }
        let close = ranked.filter { top.score - $0.score <= ambiguousGap }
        if close.count > 1 {
            let chosen = close.map(\.site)
            return Match(
                title: "\(chosen.count) sites",
                detail: chosen.map { string($0["code"]) }.joined(separator: " or "),
                body: ambiguousBody(chosen)
            )
        }
        let site = top.site
        if !flag(site["hasPage"]) {
            let code = string(site["code"])
            let pr = string(site["pr"])
            return Match(
                title: "\(code) · no page",
                detail: pr.isEmpty ? "Ask the site PR" : "Ask \(pr)",
                body: missingBody(site, built: string(catalog["built"]))
            )
        }
        return Match(
            title: string(site["code"]),
            detail: "HIPAA \(yesNo(flag(site["hipaa"]))) · \(string(site["pr"]).isEmpty ? "no PR" : string(site["pr"]))",
            body: pageBody(site, sections: matchingSections(site, text: text))
        )
    }

    // MARK: - Scoring

    private static func scoreSite(_ site: [String: Any], text: String) -> Int {
        var score = 0
        for code in codes(of: site) {
            let upper = code.uppercased()
            if matches(code + "-", in: text, trailing: false) {
                score += 20
                continue
            }
            if stop.contains(upper) { continue }
            let hits = allMatches(code, in: text)
            if hits.isEmpty { continue }
            let allCaps = hits.contains { $0 == $0.uppercased() && $0.range(of: "[A-Z]", options: .regularExpression) != nil }
            if code.count >= 4 || (code.count == 3 && allCaps) { score += 12 }
            else if code.count == 3 { score += 4 }
            else if allCaps { score += 6 }
        }
        let phrases = ([string(site["title"])] + strings(site["aliases"]))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 12 }
        let lower = text.lowercased()
        if phrases.contains(where: { lower.contains($0.lowercased()) }) { score += 15 }
        return score
    }

    /// Hostname prefix when `trailing` is false (`CODE-`). Whole token when `trailing` is true.
    private static func matches(_ token: String, in text: String, trailing: Bool) -> Bool {
        let pattern = "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: token) + (trailing ? "(?![A-Za-z0-9])" : "")
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func allMatches(_ code: String, in text: String) -> [String] {
        let pattern = "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: code) + "(?![A-Za-z0-9])"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return re.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }

    private static func codes(of site: [String: Any]) -> [String] {
        let listed = strings(site["codes"])
        let source = listed.isEmpty ? [string(site["code"])] : listed
        return source.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 2 }
    }

    private static func tokens(_ text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: "[a-z][a-z0-9]{4,}") else { return [] }
        let lower = text.lowercased()
        let range = NSRange(lower.startIndex..., in: lower)
        return re.matches(in: lower, range: range).compactMap { match in
            Range(match.range, in: lower).map { String(lower[$0]) }
        }
    }

    private static func pageWords(_ text: String) -> [String] {
        var seen = Set<String>()
        var words: [String] = []
        for word in tokens(text) where !stopwords.contains(word) && !seen.contains(word) {
            seen.insert(word)
            words.append(word)
        }
        return words
    }

    private static func matchingSections(_ site: [String: Any], text: String) -> [[String: Any]] {
        let words = pageWords(text)
        let sections = site["sections"] as? [[String: Any]] ?? []
        return sections
            .map { (section: $0, score: sectionScore($0, words: words, code: string(site["code"]))) }
            .filter { $0.score > 0 }
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return string($0.section["heading"]) < string($1.section["heading"])
            }
            .prefix(2)
            .map(\.section)
    }

    private static func sectionScore(_ section: [String: Any], words: [String], code: String) -> Int {
        let heading = string(section["heading"])
        let range = NSRange(heading.startIndex..., in: heading)
        if secretHeading.firstMatch(in: heading, range: range) != nil { return 0 }
        let blob = (heading + " " + string(section["text"])).lowercased()
        let headingWords = tokens(heading)
        var score = 0
        var headingHit = false
        for word in words {
            let inBlob = blob.contains(word)
            let inHeading = heading.lowercased().contains(word)
                || (word.count >= 5 && headingWords.contains { $0.hasPrefix(word) })
            if inBlob { score += 1 }
            else if inHeading { score += 2 }
            if inHeading { headingHit = true }
        }
        if !(score >= 2 || (score >= 1 && headingHit)) { return 0 }
        if !code.isEmpty && heading.lowercased().contains(code.lowercased()) { score += 3 }
        return score
    }

    /// One row per site code. Several matrix rows for one code are still one site.
    private static func collapse(_ ranked: [(site: [String: Any], score: Int)]) -> [(site: [String: Any], score: Int)] {
        var byCode: [String: (site: [String: Any], score: Int)] = [:]
        var order: [String] = []
        for item in ranked {
            let code = string(item.site["code"])
            if let prev = byCode[code] {
                let better = (flag(item.site["hasPage"]) && !flag(prev.site["hasPage"]))
                    || (flag(item.site["hasPage"]) == flag(prev.site["hasPage"]) && item.score > prev.score)
                if better { byCode[code] = item }
            } else {
                byCode[code] = item
                order.append(code)
            }
        }
        return order.compactMap { byCode[$0] }.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return string($0.site["code"]) < string($1.site["code"])
        }
    }

    // MARK: - Body

    private static func pageBody(_ site: [String: Any], sections: [[String: Any]]) -> String {
        let exported = string(site["exported"])
        var lines = [
            "Site card for \(string(site["code"])). Exported \(exported.isEmpty ? "an unknown date" : exported) from \(string(site["file"])).",
            "HIPAA: \(yesNo(flag(site["hipaa"]))). Confirmed: \(yesNo(flag(site["confirmed"]))).",
            "Cite this file. If a fact is not written below, say it is not in the CTS site page.",
            "",
            whoBlock(site),
        ]
        if sections.isEmpty {
            lines.append("")
            lines.append("No section of this page mentions the ticket's printers, drives, or equipment. Do not invent them.")
        } else {
            lines.append("")
            lines.append("Notes from the page that match this ticket:")
            for section in sections {
                lines.append("")
                lines.append("## \(string(section["heading"]))")
                lines.append(string(section["text"]).trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func missingBody(_ site: [String: Any], built: String) -> String {
        let when = built.isEmpty ? "" : ", as of the last sync on \(built)"
        let pr = string(site["pr"])
        var lines = [
            "\(siteLabel(site)) has no Site Info page in the CTS books\(when).",
            pr.isEmpty ? "Ask the site PR." : "Ask the PR: \(pr).",
            "Do not invent printers, drives, groups, or contacts.",
        ]
        let gaps = string(site["gaps"])
        if !gaps.isEmpty { lines.append("Gaps: \(gaps)") }
        return lines.joined(separator: "\n")
    }

    private static func ambiguousBody(_ sites: [[String: Any]]) -> String {
        var lines = [
            "This page names more than one CTS site. Turn this on only to show the list. Do not treat either page as the one this ticket is about until the site is clear.",
            "",
        ]
        for site in sites {
            let exported = string(site["exported"])
            let page = flag(site["hasPage"])
                ? "page exported \(exported.isEmpty ? "an unknown date" : exported)"
                : "no Site Info page"
            let pr = string(site["pr"])
            lines.append("- \(string(site["code"])) · \(pr.isEmpty ? "no PR" : pr) · \(page)")
        }
        return lines.joined(separator: "\n")
    }

    private static func siteLabel(_ site: [String: Any]) -> String {
        let code = string(site["code"])
        let title = string(site["title"])
        let name = title.isEmpty ? code : title
        if code.isEmpty || name == code || name.contains("(\(code))") { return name }
        return "\(name) (\(code))"
    }

    private static func whoBlock(_ site: [String: Any]) -> String {
        var lines = ["Who supports this site", "Site: \(string(site["title"]))"]
        let client = string(site["clientRep"])
        let pr = string(site["pr"])
        let secondary = string(site["secondary"])
        if !client.isEmpty { lines.append("Client rep: \(client)") }
        if !pr.isEmpty { lines.append("CTS primary (PR): \(pr)") }
        if !secondary.isEmpty { lines.append("Secondary: \(secondary)") }
        lines.append("HIPAA: \(yesNo(flag(site["hipaa"])))")
        lines.append("Confirmed: \(yesNo(flag(site["confirmed"])))")
        return lines.joined(separator: "\n")
    }

    // MARK: - JSON values

    private static func string(_ value: Any?) -> String {
        value as? String ?? ""
    }

    private static func strings(_ value: Any?) -> [String] {
        (value as? [Any])?.compactMap { $0 as? String } ?? []
    }

    private static func flag(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String {
            let lower = text.lowercased()
            return lower == "yes" || lower == "true"
        }
        return false
    }

    private static func yesNo(_ value: Bool) -> String { value ? "yes" : "no" }
}
