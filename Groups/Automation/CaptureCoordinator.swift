import Foundation
import SwiftUI
import AppKit
import Combine
import OSLog

/// A transient message shown in the panel's glass toast.
struct Toast: Identifiable, Equatable {

    enum Kind: Equatable {
        case success, failure, info

        var symbol: String {
            switch self {
            case .success: return "checkmark.circle.fill"
            case .failure: return "exclamationmark.triangle.fill"
            case .info: return "info.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .success: return TG.online
            case .failure: return TG.scarletSoft
            case .info: return .secondary
            }
        }
    }

    /// A follow-up the toast can offer. Modelled as data rather than a closure so `Toast`
    /// stays `Equatable` and can drive SwiftUI transitions.
    enum Action: Equatable {
        case none
        case openAutomationSettings
        case openPrivacyPane(String)
        case reveal(URL)
        case openApp(URL)
        case undoClear

        var title: String? {
            switch self {
            case .none: return nil
            case .openAutomationSettings, .openPrivacyPane: return "Open Settings"
            case .reveal: return "Show in Finder"
            case .openApp: return "Open"
            case .undoClear: return "Undo"
            }
        }
    }

    let id = UUID()
    let kind: Kind
    let title: String
    var detail: String?
    var action: Action = .none
}

/// The app's capture-and-file brain.
///
/// Holds whatever context the user has pulled in from other apps, composes it into a prompt,
/// and files results back out to Notes, Reminders, and Calendar. The views stay dumb.
@MainActor
final class CaptureCoordinator: ObservableObject {

    static let shared = CaptureCoordinator()

    @Published var contexts: [CapturedContext] = []
    /// Only persist a person's choice. Automatic suggestions follow the included captures.
    @Published private var chosenInstruction: String?
    @Published var toast: Toast?
    /// Set while an Apple Event is in flight, so the UI can show the shimmer instead of
    /// looking frozen for the second or two a cold browser takes to answer.
    @Published private(set) var isWorking = false
    @Published var isTrayExpanded = false
    /// True while the pointer rests on the toast, so it never times out under the reader.
    var isToastHovered = false
    private var recentlyCleared: [CapturedContext] = []

    /// Set by `ContentView` once the web view exists.
    weak var webModel: WebViewModel?

    private var toastToken = UUID()
    private let log = Logger(subsystem: "com.brianmatute.TerrierGPTMenu", category: "capture")

    private init() {}

    // MARK: - Derived

    var enabledContexts: [CapturedContext] { contexts.filter(\.isEnabled) }

    var instruction: String {
        get { chosenInstruction ?? PromptComposer.suggestedInstruction(for: contexts) }
        set { chosenInstruction = newValue.isEmpty || newValue == PromptComposer.defaultInstruction ? nil : newValue }
    }

    var composedPrompt: String {
        PromptComposer.compose(instruction: instruction, contexts: contexts)
    }

    var hasContext: Bool { !contexts.isEmpty }

    /// The browser we'd capture from right now, for labelling the capture button.
    var frontmostBrowserName: String? { BrowserBridge.frontmostBrowser()?.name }

    // MARK: - Capturing

    func captureBrowser(_ target: BrowserTarget? = nil, mode: BrowserBridge.CaptureMode = .selection, ticket: TicketRef? = nil) async {
        await perform {
            guard let resolved = target ?? BrowserBridge.frontmostBrowser() else {
                throw AutomationError.notRunning(app: "a supported browser")
            }
            let context: CapturedContext
            let usedCompanion: Bool
            if let ticket {
                var companionHit = false
                guard let ready = try await TicketCapture.wait(for: ticket, read: {
                    let page = try await self.readBrowser(resolved, mode: mode, requirePageText: true)
                    companionHit = page?.companion == true
                    return page?.context
                }) else {
                    return Toast(
                        kind: .info,
                        title: "Couldn't confirm \(ticket.display). Nothing captured.",
                        detail: "Finish signing in if ServiceNow asked, then open the ticket in \(resolved.name) and choose Capture → Full page."
                    )
                }
                context = ready
                usedCompanion = companionHit
            } else if let companion = await CompanionBridge.capture(from: resolved, mode: mode) {
                context = companion
                usedCompanion = true
            } else {
                context = try await BrowserBridge.capture(from: resolved, mode: mode)
                usedCompanion = false
            }
            self.add(context)
            self.replaceSiteCard(for: context.body)
            let modeLabel = mode == .fullPage ? "Full page · " : ""
            // Say why the richer companion capture was skipped, instead of falling back silently.
            let bridgeHint = CompanionBridge.supports(resolved) && !CompanionBridge.pythonIsAvailable
                ? " · To enable Companion, run xcode-select --install."
                : (usedCompanion ? " · Companion" : "")
            return Toast(
                kind: context.partial == nil ? .success : .info,
                title: "Captured from \(context.source.label)",
                detail: (context.partial ?? "\(modeLabel)\(context.title)") + bridgeHint
            )
        }
    }

    func captureFinder() async {
        await perform {
            let context = try await FinderBridge.captureSelection()
            self.add(context)
            return Toast(
                kind: .success,
                title: "Captured \(context.title)",
                detail: context.partial
            )
        }
    }

    func captureMail() async {
        await perform {
            let context = try await MailBridge.captureSelection()
            self.add(context)
            return Toast(kind: .success, title: "Captured from Mail", detail: context.title)
        }
    }

    func captureOutlook() async {
        await perform {
            let context = try await OutlookBridge.captureSelection()
            self.add(context)
            return Toast(kind: .success, title: "Captured from Outlook", detail: context.title)
        }
    }

    func captureClipboard() {
        guard let context = ClipboardPrompt.captureFromPasteboard() else {
            show(Toast(kind: .info, title: "No text on the clipboard", detail: "Copy some text, then try again."))
            return
        }
        add(context)
        show(Toast(kind: .success, title: "Added clipboard text", detail: context.detail))
    }

    /// Opens a ServiceNow record in the default browser, waits for the tab, then captures it.
    func openTicketAndCapture(from text: String? = nil) async {
        let source = text
            ?? NSPasteboard.general.string(forType: .string)
            ?? ""
        guard let ticket = SiteKind.ticketNumber(in: source) else {
            show(Toast(
                kind: .info,
                title: "No ticket number found",
                detail: "Copy an INC, RITM, SCTASK, CHG, PRB, or KB number, then try again."
            ))
            return
        }
        let url = ticket.openURL()
        guard NSWorkspace.shared.open(url) else {
            show(Toast(kind: .failure, title: "Couldn't open \(ticket.display)", detail: "Check your default browser and try again."))
            return
        }
        show(Toast(
            kind: .info,
            title: "Opening \(ticket.display)",
            detail: "Waiting for the ServiceNow page to load…"
        ))
        // Never substitute a different running browser for the one that opened the ticket.
        guard let defaultBrowser = NSWorkspace.shared.urlForApplication(toOpen: url)
            .flatMap({ Bundle(url: $0)?.bundleIdentifier })
            .flatMap(BrowserTarget.matching(bundleID:)) else {
            show(Toast(kind: .info, title: "Ticket opened without a capture", detail: "Copy the ticket text and choose Capture → Clipboard."))
            return
        }
        await captureBrowser(defaultBrowser, mode: .fullPage, ticket: ticket)
    }

    /// Captures whatever the user has selected inside the TerrierChat page.
    func captureAnswer() async {
        guard let webModel else { return }
        let text = await webModel.selectedText()
        guard !text.isEmpty else {
            show(Toast(kind: .info, title: "Nothing selected", detail: "Select text in the chat first."))
            return
        }
        add(CapturedContext(
            source: .answer,
            title: webModel.pageTitle.isEmpty ? "TerrierChat answer" : webModel.pageTitle,
            detail: "\(text.count) characters",
            url: webModel.currentURL(),
            body: text
        ))
        show(Toast(kind: .success, title: "Captured selection"))
    }

    // MARK: - Managing captures

    /// Replaces the site chip for this page. The chip starts off, and stays off
    /// across a recapture of the same card until the analyst turns it on.
    /// A page that names no site clears the previous chip.
    func replaceSiteCard(for body: String) {
        let match = SiteCard.matchFile(in: body)
        TG.animate(TG.Motion.morph) {
            guard let match else {
                contexts.removeAll { $0.source == .site }
                return
            }
            let context = CapturedContext(
                source: .site,
                title: match.title,
                detail: match.detail,
                body: match.body,
                isEnabled: false
            )
            if let existing = contexts.firstIndex(where: { $0.source == .site }) {
                var next = context
                if contexts[existing].body == context.body {
                    next.isEnabled = contexts[existing].isEnabled
                }
                contexts[existing] = next
            } else {
                contexts.append(context)
            }
        }
    }

    func add(_ context: CapturedContext) {
        TG.animate(TG.Motion.morph) {
            // Re-capturing the same page replaces the old chip instead of stacking duplicates.
            //
            // Keyed on the URL, and only when there is one. Matching on `source` alone meant
            // every clipboard capture (which never has a URL) collided with the previous one,
            // so pasting a second snippet silently threw the first away.
            let existing = context.url.flatMap { url in
                contexts.firstIndex { $0.source == context.source && $0.url == url }
            }
            if let existing {
                contexts[existing] = context
            } else {
                contexts.append(context)
            }
            isTrayExpanded = true
        }
    }

    func toggle(_ context: CapturedContext) {
        guard let index = contexts.firstIndex(where: { $0.id == context.id }) else { return }
        TG.animate(TG.Motion.snap) { contexts[index].isEnabled.toggle() }
    }

    func remove(_ context: CapturedContext) {
        TG.animate(TG.Motion.morph) {
            contexts.removeAll { $0.id == context.id }
            if contexts.isEmpty { isTrayExpanded = false }
        }
    }

    func clearContexts() {
        guard !contexts.isEmpty else { return }
        recentlyCleared = contexts
        let count = contexts.count
        TG.animate(TG.Motion.morph) {
            contexts.removeAll()
            isTrayExpanded = false
        }
        show(Toast(kind: .info, title: count == 1 ? "Removed 1 capture" : "Removed \(count) captures", action: .undoClear))
    }

    // MARK: - Using the prompt

    /// Puts the composed prompt on the clipboard so the user can paste it into the chat.
    ///
    /// Typing straight into TerrierChat's composer would mean injecting JavaScript into markup
    /// we don't control; one redesign upstream and it breaks silently. Clipboard-and-paste is
    /// boring, but it keeps working.
    func copyPrompt() {
        guard !enabledContexts.isEmpty else {
            show(Toast(kind: .info, title: "Select a capture first", detail: "Click a capture to include it in the prompt."))
            return
        }
        let prompt = composedPrompt
        guard !prompt.isEmpty else { return }
        ClipboardPrompt.write(prompt)
        show(Toast(kind: .success, title: "Prompt copied", detail: "Paste into the chat with ⌘V"))
    }

    // MARK: - Filing results

    /// Never substitute the prompt or chat history for a missing answer.
    private func materialToFile() async throws -> (title: String, body: String, url: URL?) {
        guard let webModel else { throw HandoffError.noPage }
        let sources = try await webModel.handoffSources()
        let title = webModel.pageTitle.isEmpty ? "TerrierChat" : webModel.pageTitle
        return (title, sources.answer, webModel.currentURL())
    }

    /// Opens a Mail reply draft to the selected message. Never sends.
    func draftMailReply() async {
        await perform {
            let material = try await self.materialToFile()
            try await MailBridge.draftReply(body: material.body)
            return Toast(
                kind: .success,
                title: "Mail draft opened",
                detail: "Review it, then send from Mail.",
                action: .openApp(URL(string: "message://")!)
            )
        }
    }

    /// Opens a new Mail message draft (not a reply). Never sends.
    func draftMailNew() async {
        await perform {
            let material = try await self.materialToFile()
            try await MailBridge.draftNewMessage(
                subject: Self.shortTitle(from: material.title, fallbackBody: material.body),
                body: material.body
            )
            return Toast(
                kind: .success,
                title: "Mail draft opened",
                detail: "Review it, then send from Mail.",
                action: .openApp(URL(string: "message://")!)
            )
        }
    }

    func draftOutlookReply() async {
        await perform {
            let material = try await self.materialToFile()
            try await OutlookBridge.draftReply(body: material.body)
            return Toast(
                kind: .success,
                title: "Outlook draft opened",
                detail: "Review it, then send from Outlook."
            )
        }
    }

    func draftOutlookNew() async {
        await perform {
            let material = try await self.materialToFile()
            try await OutlookBridge.draftNewMessage(
                subject: Self.shortTitle(from: material.title, fallbackBody: material.body),
                body: material.body
            )
            return Toast(
                kind: .success,
                title: "Outlook draft opened",
                detail: "Review it, then send from Outlook."
            )
        }
    }

    /// Applies a saved (or site-suggested) instruction without wiping captures.
    func applyPrompt(_ body: String) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        instruction = trimmed
        show(Toast(kind: .success, title: "Instruction selected", detail: "Choose Copy prompt, then paste it into the chat with ⌘V."))
    }

    func sendToNotes(append: Bool = false) async {
        await perform {
            let material = try await self.materialToFile()

            let stamp = Self.stampFormatter.string(from: Date())
            let html = Self.notesHTML(body: material.body, url: material.url, stamp: stamp)

            if append {
                try await NotesBridge.appendToNote(title: material.title, html: html)
            } else {
                try await NotesBridge.createNote(title: material.title, html: html)
            }
            return Toast(
                kind: .success,
                title: append ? "Appended to note" : "Saved to Notes",
                detail: "\(NotesBridge.defaultFolder) → \(material.title)",
                action: .openApp(URL(string: "notes://")!)
            )
        }
    }

    func sendToReminders(due: Date?, listName: String? = nil) async {
        await perform {
            let material = try await self.materialToFile()

            let list = try await EventKitBridge.shared.createReminder(
                title: Self.shortTitle(from: material.title, fallbackBody: material.body),
                notes: material.body,
                due: due,
                url: material.url,
                listName: listName
            )
            return Toast(
                kind: .success,
                title: "Reminder added",
                detail: due.map { "\(list) · \(Self.dueFormatter.string(from: $0))" } ?? list,
                action: .openApp(URL(string: "x-apple-reminderkit://")!)
            )
        }
    }

    func sendToCalendar(start: Date, durationMinutes: Int, calendarName: String? = nil) async {
        await perform {
            let material = try await self.materialToFile()

            let calendar = try await EventKitBridge.shared.createEvent(
                title: Self.shortTitle(from: material.title, fallbackBody: material.body),
                notes: material.body,
                start: start,
                end: start.addingTimeInterval(TimeInterval(durationMinutes * 60)),
                url: material.url,
                calendarName: calendarName
            )
            return Toast(
                kind: .success,
                title: "Event created",
                detail: "\(calendar) · \(Self.dueFormatter.string(from: start))",
                action: .openApp(URL(string: "ical://")!)
            )
        }
    }

    // MARK: - Handing off to other agents

    /// Extracts the answer into a handoff file (see `HandoffService`): its JSON block, or in
    /// `.smart` mode the answer text when there isn't one.
    func exportHandoff(contract: String?, copyToClipboard: Bool, mode: HandoffService.Mode = .smart) async {
        await perform {
            let saved = try await HandoffService.export(contract: contract, copyToClipboard: copyToClipboard, mode: mode)
            return Self.handoffToast(saved, copied: copyToClipboard)
        }
    }

    /// Saves the brief the user already reviewed, copies that exact text, and opens the assistant.
    /// The link carries the brief only when `prefill` is on and the destination accepts it.
    func handOff(to target: AITarget, preview: HandoffPreview, prefill: Bool) async {
        AITarget.last = target
        await perform {
            let briefURL = try HandoffService.saveBrief(preview)
            ClipboardPrompt.write(preview.brief)
            let prefilled = target.open(with: prefill ? preview.brief : nil)
            return Toast(
                kind: .success,
                title: "Opening \(target.name)",
                detail: prefilled
                    ? "The reviewed brief is filled in and on your clipboard."
                    : "Reviewed brief copied. Paste it with ⌘V.",
                action: .reveal(briefURL)
            )
        }
    }

    /// One browser read for a ticket wait. A tab that is still opening is not a failure yet.
    private func readBrowser(_ target: BrowserTarget, mode: BrowserBridge.CaptureMode,
                             requirePageText: Bool) async throws -> (context: CapturedContext, companion: Bool)? {
        // Ticket polling already waits on the page. A four-second companion stall would
        // use up the wait before the record can be confirmed twice.
        if let companion = await CompanionBridge.capture(from: target, mode: mode, timeout: 1) {
            return (companion, true)
        }
        do {
            let context = try await BrowserBridge.capture(from: target, mode: mode, requirePageText: requirePageText)
            return (context, false)
        } catch let error as AutomationError {
            switch error {
            case .notRunning, .noResult, .scriptFailed:
                return nil
            case .permissionDenied, .permissionNotGranted, .javaScriptFromAppleEventsDisabled, .unsupported:
                throw error
            }
        }
    }

    // MARK: - Asked from outside

    /// `terriergpt://ask` — another app (CTS Recipes, a Shortcut) wants a prompt in the chat:
    /// switch instance if asked, open a fresh `/c/new` on that host, put the prompt (plus any
    /// captures) on the clipboard, show the panel, and focus the composer. Pasting stays with
    /// the person, as everywhere else.
    func ask(prompt: String, instance: String?) {
        let auth = AuthManager.shared
        if instance != nil {
            auth.prepareAsk(instance: instance)
        }
        // compose() trims the instruction, which would eat a template's trailing "- " — only
        // go through it when there are captures to append.
        let text = enabledContexts.isEmpty ? prompt : PromptComposer.compose(instruction: prompt, contexts: contexts)
        ClipboardPrompt.write(text)
        MenuBarPanel.show()
        // Let the WebView start the Test `/c/new` load before focusing.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            webModel?.focusContent()
        }
        let detail: String?
        switch TerrierInstance.resolve(instance) {
        case .nonprod: detail = "Test · \(TerrierInstance.nonprod.homeURL.host ?? "nonprod")"
        case .production: detail = "Production"
        case .none: detail = nil
        }
        show(Toast(kind: .success, title: "Prompt copied. Paste with ⌘V.", detail: detail))
    }

    /// `terriergpt://handoff?text=1` — the answer as plain text, no JSON needed.
    func exportAnswerText() async {
        await perform {
            let saved = try await HandoffService.exportText()
            return Self.handoffToast(saved, copied: false)
        }
    }

    private static func handoffToast(_ saved: HandoffStore.Saved, copied: Bool) -> Toast {
        let name = saved.url.lastPathComponent
        let verb = copied ? "saved and copied" : "saved"
        if saved.isTextFallback {
            return Toast(
                kind: .info,
                title: "Answer \(verb) as JSON",
                detail: "The JSON file contains the answer as plain text.",
                action: .reveal(saved.url)
            )
        }
        switch saved.validation.status {
        case .valid, .unchecked:
            return Toast(
                kind: saved.validation.status == .valid ? .success : .info,
                title: "Handoff \(verb)",
                detail: saved.validation.status == .valid ? name : "\(name) · not checked against a schema",
                action: .reveal(saved.url)
            )
        case .invalid:
            return Toast(
                kind: .failure,
                title: "Handoff saved, but it doesn't match the contract",
                detail: saved.validation.issues.prefix(2).joined(separator: " "),
                action: .reveal(saved.url)
            )
        }
    }

    /// Puts the standing instruction on the clipboard, for an agent's Instructions.
    func copyStandingInstruction() {
        ClipboardPrompt.write(BuiltInContracts.standingInstruction)
        show(Toast(
            kind: .success,
            title: "Standing instruction copied",
            detail: "Paste it into your TerrierChat agent's Instructions (Agent Builder)"
        ))
    }

    /// Saves the answer (its JSON block, else its text) and drops it into the shared inbox, where
    /// the CTS Recipes recipe that claims its contract picks it up.
    func sendHandoffToInbox() async {
        await perform {
            let saved = try await HandoffService.export(contract: nil, copyToClipboard: false)
            let dropped = try Inbox.drop(saved.url, from: "terriergpt", hops: 0)
            // CTS Recipes watches the inbox; the link wakes it if it isn't running.
            let recipes = CTSRecipesApp.isInstalled
            if recipes, let url = URL(string: "ctsrecipes://inbox") { CTSRecipesApp.open(url) }
            return Toast(
                kind: recipes ? .success : .info,
                title: recipes ? "Sent to CTS Recipes" : "Saved to the CTS Recipes inbox",
                detail: recipes ? dropped.lastPathComponent : "Install CTS Recipes to process the saved answer.",
                action: .reveal(dropped)
            )
        }
    }

    /// Puts the "end your answer with a JSON block" instruction on the clipboard.
    func copyHandoffRequest(contract: String) {
        ClipboardPrompt.write(HandoffPrompt.request(for: contract))
        show(Toast(kind: .success, title: "JSON request copied", detail: "Paste it at the end of your prompt (\(contract))"))
    }

    // MARK: - Toasts

    func show(_ toast: Toast) {
        let token = UUID()
        toastToken = token
        isToastHovered = false
        TG.animate(TG.Motion.drift) { self.toast = toast }
        let spoken = [toast.title, toast.detail].compactMap { $0 }.joined(separator: ". ")
        AccessibilityNotification.Announcement(spoken).post()

        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.readingTime(for: toast)))
            while let self, self.toastToken == token, self.isToastHovered {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard let self, self.toastToken == token else { return }
            TG.animate(TG.Motion.drift) { self.toast = nil }
        }
    }

    /// Long enough to read the detail and reach the button, not just to glimpse the title.
    private static func readingTime(for toast: Toast) -> Double {
        let base: Double = toast.kind == .failure ? 12 : 5
        let withAction = toast.action == .none ? base : max(base, 9)
        let words = Double((toast.title + " " + (toast.detail ?? "")).split(separator: " ").count)
        return max(withAction, words / 3.5)
    }

    func dismissToast() {
        toastToken = UUID()
        TG.animate(TG.Motion.drift) { toast = nil }
    }

    func run(_ action: Toast.Action) {
        switch action {
        case .none:
            break
        case .openAutomationSettings:
            AutomationPermission.openAutomationSettings()
        case .openPrivacyPane(let anchor):
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
            NSWorkspace.shared.open(url)
        case .reveal(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .openApp(let url):
            NSWorkspace.shared.open(url)
        case .undoClear:
            let restored = recentlyCleared
            recentlyCleared = []
            TG.animate(TG.Motion.morph) {
                contexts = restored + contexts
                isTrayExpanded = !contexts.isEmpty
            }
        }
        dismissToast()
    }

    // MARK: - Plumbing

    /// Runs an async job, turning any thrown error into a toast the user can act on.
    private func perform(_ job: @escaping () async throws -> Toast) async {
        // One Apple Event job at a time: a second click while Mail is still answering used to
        // clear the busy state early and could open the same draft twice.
        guard !isWorking else {
            show(Toast(kind: .info, title: "Still working on the last action", detail: "Try again in a moment."))
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            show(try await job())
        } catch {
            show(Self.toast(for: error))
            log.error("Capture action failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func toast(for error: Error) -> Toast {
        let detail = (error as? LocalizedError)?.recoverySuggestion
        let title = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription

        var action = Toast.Action.none
        if let automation = error as? AutomationError, automation.isPermissionProblem {
            action = .openAutomationSettings
        } else if let apps = error as? AppleAppsError {
            switch apps {
            case .accessDenied(let app) where app == "Reminders":
                action = .openPrivacyPane("Privacy_Reminders")
            case .accessDenied(let app) where app == "Calendar":
                action = .openPrivacyPane("Privacy_Calendars")
            default:
                break
            }
        }
        return Toast(kind: .failure, title: title, detail: detail, action: action)
    }

    // MARK: - Formatting

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let dueFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    /// Reminders and Calendar want a one-line title, not a page of text.
    private static func shortTitle(from title: String, fallbackBody: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.isEmpty
            ? (fallbackBody.split(separator: "\n").first.map(String.init) ?? "TerrierChat")
            : trimmed
        return candidate.count > 120 ? String(candidate.prefix(120)) + "…" : candidate
    }

    /// Notes takes HTML. Paragraph-per-line keeps line breaks that a single `<p>` would eat.
    private static func notesHTML(body: String, url: URL?, stamp: String) -> String {
        var html = "<p><i>Captured from TerrierChat — \(stamp.htmlEscaped)</i></p>\n"
        if let url {
            html += "<p><a href=\"\(url.absoluteString.htmlEscaped)\">\(url.absoluteString.htmlEscaped)</a></p>\n"
        }
        html += body
            .components(separatedBy: "\n")
            .map { $0.isEmpty ? "<br>" : "<p>\($0.htmlEscaped)</p>" }
            .joined(separator: "\n")
        return html
    }
}
