import Foundation
import AppKit
import OSLog

/// The one entry point every handoff trigger goes through — the dock button, the App Intent
/// (Shortcuts, `shortcuts run`, JXA), and the `terriergpt://` URL (AppleScript, `open`,
/// Raycast). Same extraction, same file, same errors, whichever one the user settles on.
@MainActor
enum HandoffService {

    private static let log = Logger(subsystem: "com.brianmatute.TerrierGPTMenu", category: "handoff")

    /// How strict an export is about finding JSON.
    enum Mode {
        /// The newest block that names a contract; if there's none, the answer text wrapped
        /// as `terriergpt-answer`. What the Handoff button does, and the default everywhere a
        /// contract isn't required.
        case smart
        /// JSON or nothing. Bare JSON blocks count; text never does.
        case jsonOnly
    }

    /// Reads the TerrierChat page, extracts the payload, and writes the handoff file.
    ///
    /// - Parameters:
    ///   - contract: Only accept a payload with this `contract`. In `.smart` mode, asking for
    ///     `terriergpt-answer` still falls back to text, because that contract is the fallback.
    ///   - copyToClipboard: Also put the envelope JSON on the clipboard, for pasting by hand.
    static func export(contract: String?, copyToClipboard: Bool, mode: Mode = .smart) async throws -> HandoffStore.Saved {
        let contract = contract?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        guard let webModel = CaptureCoordinator.shared.webModel else { throw HandoffError.noPage }
        let sources = try await webModel.handoffSources()
        let canFallBack = mode == .smart && (contract == nil || contract == BuiltInContracts.answer)

        let saved: HandoffStore.Saved
        if let match = HandoffExtractor.extract(from: sources, contract: contract, untypedBlocks: !canFallBack) {
            saved = try HandoffStore.save(
                match,
                requestedContract: contract,
                text: sources.prose(for: match),
                pageURL: webModel.currentURL(),
                pageTitle: webModel.pageTitle
            )
            log.info("Handoff \(saved.url.lastPathComponent, privacy: .public) from \(match.origin.rawValue, privacy: .public), \(saved.validation.status.rawValue, privacy: .public)")
        } else if canFallBack {
            saved = try saveAnswerText(from: sources, webModel: webModel)
        } else {
            throw HandoffError.nothingFound(contract: contract, hadSelection: !sources.selection.isEmpty)
        }

        if copyToClipboard { ClipboardPrompt.write(saved.json) }
        return saved
    }

    /// Saves the selection or newest assistant message as text.
    static func exportText() async throws -> HandoffStore.Saved {
        guard let webModel = CaptureCoordinator.shared.webModel else { throw HandoffError.noPage }
        let sources = try await webModel.handoffSources()
        return try saveAnswerText(from: sources, webModel: webModel)
    }

    /// A brief ready to paste into an assistant, plus the files it was saved as.
    struct Prepared {
        let brief: String
        let briefURL: URL
        let saved: HandoffStore.Saved
    }

    /// Reads the page once and writes both forms of the handoff: the JSON envelope (for
    /// recipes, the inbox, and `latest.json`) and the Markdown brief (for a person-facing
    /// assistant, saved as `latest.md`).
    static func prepareBrief(task: String, contexts: [CapturedContext]) async throws -> Prepared {
        guard let webModel = CaptureCoordinator.shared.webModel else { throw HandoffError.noPage }
        let sources = try await webModel.handoffSources()

        let match = HandoffExtractor.extract(from: sources, contract: nil, untypedBlocks: false)
        let saved: HandoffStore.Saved
        let prose = match.flatMap { sources.prose(for: $0) }
        if let match {
            saved = try HandoffStore.save(match, requestedContract: nil, text: prose, pageURL: webModel.currentURL(), pageTitle: webModel.pageTitle)
        } else {
            saved = try saveAnswerText(from: sources, webModel: webModel)
        }

        // Inline JSON and JSON-only replies are already present in the answer.
        let structured = match.flatMap { match -> (String?, String)? in
            guard let prose, prose != sources.answer, let json = try? HandoffStore.encode(match.payload) else { return nil }
            return (match.contract, json)
        }

        let brief = HandoffBrief(
            task: task,
            question: sources.lastUserMessage,
            contexts: contexts,
            answer: structured == nil ? sources.answer : (prose ?? sources.answer),
            structured: structured.map { (contract: $0.0, json: $0.1) },
            conversationTitle: webModel.pageTitle,
            conversationURL: webModel.currentURL()
        ).markdown

        let briefURL = saved.url.deletingPathExtension().appendingPathExtension("md")
        try Data(brief.utf8).write(to: briefURL, options: .atomic)
        try Data(brief.utf8).write(to: HandoffStore.directory.appendingPathComponent("latest.md"), options: .atomic)
        log.info("Handoff brief \(briefURL.lastPathComponent, privacy: .public), \(brief.count) chars")
        return Prepared(brief: brief, briefURL: briefURL, saved: saved)
    }

    private static func saveAnswerText(from sources: HandoffSources, webModel: WebViewModel) throws -> HandoffStore.Saved {
        let origin: HandoffExtractor.Origin = sources.selection.isEmpty ? .lastMessage : .selection
        let saved = try HandoffStore.saveAnswerText(
            sources.answer,
            origin: origin.rawValue,
            pageURL: webModel.currentURL(),
            pageTitle: webModel.pageTitle
        )
        log.info("Handoff \(saved.url.lastPathComponent, privacy: .public): answer text from \(origin.rawValue, privacy: .public)")
        return saved
    }

    /// Handles `terriergpt://` links.
    ///
    /// - `handoff?contract=kb-gap-verdict&copy=1&strict=1` — save the answer's block.
    /// - `handoff?text=1` — save the answer as plain text.
    /// - `ask?prompt=…&instance=nonprod` — put a prompt in the chat (CTS Recipes uses this).
    /// - `run?recipe=…` and `inbox` — recipes moved to CTS Recipes; these forward there, so old
    ///   Shortcuts and scripts keep working.
    ///
    /// A link can't return a value, so results go where every trigger's do — `latest.json` —
    /// and the panel toast says what happened.
    static func handle(_ url: URL) {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = components?.queryItems ?? []
        guard url.scheme?.lowercased() == "terriergpt" else { return }
        let value = { (name: String) in query.first { $0.name == name }?.value }
        let flag = { (name: String) in
            value(name).map { ["1", "true", "yes"].contains($0.lowercased()) } ?? false
        }

        switch url.host?.lowercased() {
        case "run", "inbox":
            var forward = components ?? URLComponents()
            forward.scheme = "ctsrecipes"
            guard CTSRecipesApp.isInstalled, let target = forward.url else {
                CaptureCoordinator.shared.show(Toast(
                    kind: .info,
                    title: "Recipes live in CTS Recipes now",
                    detail: "Install CTS Recipes to run \(value("recipe").map { "\"\($0)\"" } ?? "recipes")."
                ))
                return
            }
            CTSRecipesApp.open(target)

        case "ask":
            guard let prompt = value("prompt"), !prompt.isEmpty else { return }
            CaptureCoordinator.shared.ask(prompt: prompt, instance: value("instance"))

        case "companion":
            // The native host saved a file and is only announcing it. The body stays in the file.
            let title = value("title")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let recipes = flag("recipes")
            CaptureCoordinator.shared.show(Toast(
                kind: .success,
                title: recipes ? "Companion sent this to CTS Recipes" : "Companion saved a handoff",
                detail: title.isEmpty ? "latest.json" : title
            ))

        case "handoff":
            Task {
                if flag("text") {
                    await CaptureCoordinator.shared.exportAnswerText()
                } else {
                    await CaptureCoordinator.shared.exportHandoff(
                        contract: value("contract"),
                        copyToClipboard: flag("copy"),
                        mode: flag("strict") ? .jsonOnly : .smart
                    )
                }
            }

        default:
            CaptureCoordinator.shared.show(Toast(kind: .failure, title: "Unknown link", detail: url.absoluteString))
        }
    }
}

/// The companion app that runs recipes.
@MainActor
enum CTSRecipesApp {
    static let bundleID = "com.brianmatute.CTSRecipes"

    static var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    static var isInstalled: Bool { url != nil }

    /// Without bringing it forward: it works in the background.
    static func open(_ link: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(link, configuration: configuration, completionHandler: nil)
    }

    static func show() {
        guard let url else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
}

enum HandoffError: LocalizedError {
    case noPage
    case notSignedIn
    case emptyPage
    case nothingFound(contract: String?, hadSelection: Bool)

    var errorDescription: String? {
        switch self {
        case .noPage:
            return "TerrierChat isn't open"
        case .notSignedIn:
            return "Sign in to TerrierChat first"
        case .emptyPage:
            return "No answer found"
        case .nothingFound(let contract, let hadSelection):
            let scope = hadSelection ? "selection" : "latest answer"
            return "No \(contract.map { "\($0) " } ?? "")JSON in the \(scope)"
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .notSignedIn:
            return "Sign in with your BU account and open the conversation."
        case .noPage:
            return "Open TerrierChat from the menu bar and choose a conversation."
        case .emptyPage:
            return "Wait for TerrierChat to finish replying or select the text you want to use."
        case .nothingFound(_, true):
            return "Select the JSON block or clear your selection to use the latest answer."
        case .nothingFound(let contract, false):
            return contract.map { "Choose ⋯ → Automation → Copy JSON request → \($0), then paste it into the chat." }
                ?? "Ask TerrierChat for a JSON block or select one in the conversation."
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
