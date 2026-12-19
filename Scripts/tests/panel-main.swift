import AppKit
import Foundation
import WebKit

@main
struct PanelTests {
    static func main() async throws {
        _ = NSApplication.shared
        try await checkAnswers()
        await checkNavigation()
        checkCaptures()
        try await checkTicketWait()
        checkHandoffPreview()
        try checkPromptLibrary()
        checkScheduling()
        checkReminderBatch()
        print("All panel tests passed.")
    }

    static func checkNavigation() async {
        let suite = "TerrierNavigationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let auth = AuthManager(defaults: defaults)
        let production = TerrierInstance.production.homeURL.appendingPathComponent("c/first")
        let test = TerrierInstance.nonprod.homeURL.appendingPathComponent("c/second")
        auth.updateFromNavigation(url: production, committed: true)
        auth.setInstance(.nonprod)
        let token = auth.loadHomeToken
        auth.updateFromNavigation(url: test, committed: true)
        auth.updateFromNavigation(url: production, committed: false)
        precondition(auth.instance.badge == "TEST")
        auth.updateFromNavigation(url: production, committed: true)
        precondition(auth.instance == .production && auth.instance.badge == nil && auth.browserURL == production)
        precondition(AuthManager(defaults: defaults).instance == .production)
        auth.updateFromNavigation(url: URL(string: "https://test.terriergpt-nonprod.bu.edu/"), committed: true)
        precondition(auth.instance == .nonprod)
        auth.updateFromNavigation(url: URL(string: "https://login.microsoftonline.com/"), committed: true)
        precondition(auth.instance == .nonprod && auth.phase == .authenticating)
        auth.updateFromNavigation(url: test, committed: true)
        precondition(auth.loadHomeToken == token && auth.browserURL == test)
        await auth.logout(clearing: .nonPersistent())
        precondition(auth.lastNavigationURL == nil && auth.browserURL == TerrierInstance.nonprod.homeURL)
        print("ok    Navigation: Production/Test history, redirects, SSO, no forced reload and signed-out browser URL")
    }

    static func checkAnswers() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 720), configuration: config)
        func snapshot(_ html: String) async throws -> HandoffSources {
            let result = try await view.callAsyncJavaScript("""
                document.body.innerHTML = html;
                const selected = document.querySelector('mark');
                window.getSelection().removeAllRanges();
                if (selected) window.getSelection().selectAllChildren(selected);
                return \(ChatPage.snapshot);
                """, arguments: ["html": html], in: nil, contentWorld: .page)
            guard let raw = result as? String else { fatalError("No WebKit snapshot") }
            return try JSONDecoder().decode(HandoffSources.self, from: Data(raw.utf8))
        }

        let history = """
        <div data-message-author-role="assistant"><pre>{"contract":"old"}</pre></div>
        <div data-message-author-role="user"><span class="markdown">New question</span></div>
        """
        let pending = try await snapshot(history)
        precondition(pending.answer.isEmpty && pending.blocks.isEmpty)
        let waiting = try await snapshot(history + "<div class='agent-turn'></div>")
        precondition(waiting.answer.isEmpty)
        let latest = try await snapshot(history + "<div class='agent-turn'>Latest answer</div>")
        precondition(latest.answer == "Latest answer" && latest.lastUserMessage == "New question")
        precondition(HandoffExtractor.extract(from: latest, contract: nil) == nil)
        precondition(HandoffExtractor.extract(from: latest, contract: "old") == nil)
        let libreChat = try await snapshot("""
            <div data-testid="user-message"><span class="markdown">Question</span></div>
            <div data-testid="assistant-message">Answer</div>
            """)
        precondition(libreChat.lastUserMessage == "Question" && libreChat.answer == "Answer")
        let empty = try await snapshot("<main>Welcome to TerrierChat</main>")
        precondition(empty.answer.isEmpty)
        let selected = try await snapshot("<mark>My selection</mark>" + history)
        precondition(selected.answer == "My selection" && selected.lastUserMessage == nil)
        precondition(HandoffExtractor.extract(from: selected, contract: nil) == nil)
        let code = try await snapshot("""
            <main><div class="markdown">Run this:<pre>sw_vers</pre>
            <pre>{"contract":"current","value":12}</pre></div></main>
            """)
        guard let match = HandoffExtractor.extract(from: code, contract: "current"),
              let prose = code.prose(for: match) else { fatalError("Missing JSON or prose") }
        precondition(match.origin == .codeBlock && prose.contains("sw_vers") && !prose.contains("current"))
        print("ok    WebKit: selected text, latest reply, pending turns, JSON scope and code samples")
    }

    static func checkCaptures() {
        let ticket = TicketRef.parse("INC1234567")!
        var capture = CapturedContext(source: .browser(app: "Safari"), title: ticket.number,
                                      url: ticket.openURL(), body: "Ticket details")
        precondition(ticket.matches(capture))
        precondition(PromptComposer.suggestedInstruction(for: [capture]) == SiteKind.serviceNow.suggestedInstruction)
        capture.isEnabled = false
        precondition(PromptComposer.suggestedInstruction(for: [capture]) == PromptComposer.defaultInstruction)
        capture.title = "INC12345678"
        precondition(!ticket.matches(capture))
        capture.title = ticket.number
        capture.url = URL(string: "https://example.org/")
        precondition(!ticket.matches(capture))
        print("ok    Captures: ticket number, browser host and excluded site instructions")
    }

    static func checkTicketWait() async throws {
        let ticket = TicketRef.parse("INC1234567")!
        let ready = CapturedContext(source: .browser(app: "Safari"), title: ticket.number,
                                    url: ticket.openURL(), body: "INC1234567\nPrinter offline in the lab")
        let loading = CapturedContext(source: .browser(app: "Safari"), title: ticket.number,
                                      url: ticket.openURL(), body: "Loading")
        var reads = 0
        let confirmed = try await TicketCapture.wait(for: ticket, timeout: .seconds(2), interval: .milliseconds(10)) {
            reads += 1
            return reads == 1 ? loading : ready
        }
        precondition(confirmed?.body == ready.body && reads >= 3)

        reads = 0
        let timedOut = try await TicketCapture.wait(for: ticket, timeout: .milliseconds(40), interval: .milliseconds(10)) {
            reads += 1
            return loading
        }
        precondition(timedOut == nil && reads > 0)
        print("ok    Ticket wait: ignores a loading shell and confirms the same record twice")
    }

    static func checkHandoffPreview() {
        let sources = HandoffSources(
            selection: "",
            blocks: ["{\"contract\":\"current\",\"value\":12}"],
            text: "Run this:\nsw_vers\n{\"contract\":\"current\",\"value\":12}",
            lastUserMessage: "How do I check the OS?"
        )
        let context = CapturedContext(source: .clipboard, title: "Note", body: "Lab printer")
        let preview = HandoffPreview(sources: sources, pageTitle: "Chat", pageURL: URL(string: "https://terriergpt.bu.edu/c/1"),
                                     task: "Fact-check", contexts: [context])
        precondition(preview.brief.contains("Fact-check"))
        precondition(preview.brief.contains("sw_vers"))
        precondition(preview.brief.contains("Lab printer"))
        precondition(preview.brief.contains("How do I check the OS?"))
        precondition(preview.match?.contract == "current")
        print("ok    Handoff preview: task, question, capture, code sample and JSON stay in the brief")
    }

    static func checkPromptLibrary() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prompt-library-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let library = PromptLibrary(customURL: url)
        let builtInCount = library.prompts.filter(\.isBuiltIn).count
        precondition(builtInCount > 0)
        try library.add(title: "  First  ", body: " Do the first thing ")
        try library.add(title: "Second", body: "Do the second thing")
        let custom = library.prompts.filter { !$0.isBuiltIn }
        precondition(custom.map(\.title) == ["First", "Second"])
        try library.move(custom[1], by: -1)
        precondition(library.prompts.filter { !$0.isBuiltIn }.map(\.title) == ["Second", "First"])
        let first = library.prompts.first { $0.title == "First" }!
        try library.update(first, title: "First edited", body: "Updated")
        precondition(library.prompts.contains { $0.title == "First edited" && $0.body == "Updated" })
        do {
            try library.add(title: " ", body: "Missing title")
            preconditionFailure("Empty titles must be rejected")
        } catch PromptLibrary.LibraryError.empty {}
        do {
            try library.remove(library.prompts.first { $0.isBuiltIn }!)
            preconditionFailure("Built-in instructions must stay")
        } catch PromptLibrary.LibraryError.builtIn {}
        let reloaded = PromptLibrary(customURL: url)
        precondition(reloaded.prompts.filter { !$0.isBuiltIn }.map(\.title) == ["Second", "First edited"])
        print("ok    Instructions: add, edit, reorder, reject blanks and keep built-ins")
    }

    static func checkReminderBatch() {
        let suite = "TerrierPanelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let link = URL(string: "https://bu.service-now.com/incident.do")!
        var batch = ReminderPromptBatch(defaults: defaults)
        batch.add(id: "old", url: URL(string: "terriergpt-queued://old"), title: "Legacy", notes: nil)
        batch.add(id: "a", url: link, title: "Follow up", notes: "Check status")
        batch.add(id: "a", url: link, title: "Duplicate", notes: nil)
        batch.add(id: "b", url: nil, title: " ", notes: nil)
        precondition(batch.commit() == "Follow up\n\nCheck status")
        precondition(defaults.persistentDomain(forName: suite) as? [String: [String]] ==
                     ["ReminderPromptWatcherProcessedIDs": ["a"]])
        var next = ReminderPromptBatch(defaults: defaults)
        next.add(id: "a", url: link, title: "Already processed", notes: nil)
        precondition(next.commit() == nil)
        next.add(id: "b", url: link, title: nil, notes: "New details")
        precondition(next.commit() == "New details")
        print("ok    Reminders: linked items, legacy markers, duplicates, empty items and restart")
    }

    static func checkScheduling() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let iso = ISO8601DateFormatter()
        for (start, expected) in [
            ("2025-01-01T17:08:51Z", "2025-01-01T17:15:00Z"),
            ("2025-01-01T17:15:00Z", "2025-01-01T17:30:00Z"),
            ("2025-01-02T04:59:59Z", "2025-01-02T05:00:00Z"),
            ("2025-03-09T06:59:59Z", "2025-03-09T07:00:00Z"),
            ("2025-11-02T05:59:59Z", "2025-11-02T06:00:00Z")
        ] {
            let actual = iso.date(from: start)!.nextQuarterHour(in: calendar)
            precondition(iso.string(from: actual) == expected, "Unexpected next quarter hour for \(start)")
        }
        print("ok    Scheduling: seconds, exact quarter, midnight and both daylight saving transitions")
    }
}
