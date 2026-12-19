import Foundation
import SwiftUI

/// One piece of context the user pulled in from somewhere else on the Mac.
///
/// A capture is inert data: it carries the text that will go into the prompt plus enough
/// provenance to render an honest chip ("Safari · BU Libraries") and to build a citation
/// line when the user files it into Notes.
nonisolated struct CapturedContext: Identifiable, Equatable, Hashable {

    nonisolated enum Source: Equatable, Hashable {
        case browser(app: String)
        case finder
        case clipboard
        case answer
        case mail
        case outlook
        case site

        var symbol: String {
            switch self {
            case .browser: return "safari"
            case .finder: return "folder"
            case .clipboard: return "doc.on.clipboard"
            case .answer: return "text.quote"
            case .mail: return "envelope"
            case .outlook: return "envelope.badge"
            case .site: return "building.2"
            }
        }

        var label: String {
            switch self {
            case .browser(let app): return app
            case .finder: return "Finder"
            case .clipboard: return "Clipboard"
            case .answer: return "TerrierChat"
            case .mail: return "Mail"
            case .outlook: return "Outlook"
            case .site: return "Site"
            }
        }

        var tint: Color {
            switch self {
            case .browser: return .blue
            case .finder: return .cyan
            case .clipboard: return .purple
            case .answer: return TG.scarlet
            case .mail: return .blue
            case .outlook: return TG.azure
            case .site: return TG.gold
            }
        }
    }

    let id: UUID
    let source: Source
    /// Human label for the chip, e.g. a page title or "3 items".
    var title: String
    /// Secondary label, e.g. a host name or a folder name.
    var detail: String?
    /// The page or file this came from, when there is one.
    var url: URL?
    /// The text handed to the model.
    var body: String
    /// Whether this capture is currently folded into the prompt.
    var isEnabled: Bool
    /// Set when we could read the page but not its selection, so the UI can explain why.
    var partial: String?
    /// ServiceNow / TECTools / generic — drives chip labelling and suggested instructions.
    var siteKind: SiteKind

    let capturedAt: Date

    init(
        id: UUID = UUID(),
        source: Source,
        title: String,
        detail: String? = nil,
        url: URL? = nil,
        body: String,
        isEnabled: Bool = true,
        partial: String? = nil,
        siteKind: SiteKind? = nil,
        capturedAt: Date = Date()
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.url = url
        self.body = body
        self.isEnabled = isEnabled
        self.partial = partial
        let resolvedKind = siteKind ?? SiteKind.detect(url: url)
        self.siteKind = resolvedKind
        // Prefer an explicit site label when the caller didn't pass a richer detail.
        if let prefix = resolvedKind.chipDetailPrefix {
            if let detail, !detail.isEmpty, !detail.localizedCaseInsensitiveContains(prefix) {
                self.detail = "\(prefix) · \(detail)"
            } else if detail == nil || detail?.isEmpty == true {
                self.detail = prefix
            } else {
                self.detail = detail
            }
        } else {
            self.detail = detail
        }
        self.capturedAt = capturedAt
    }

    /// Rough size indicator shown on the chip so the user can see what they're about to send.
    var characterCount: Int { body.count }

    /// The block this capture contributes to the composed prompt.
    var promptBlock: String {
        var header = "--- \(source.label)"
        if !title.isEmpty { header += ": \(title)" }
        header += " ---"

        var lines = [header]
        if let url { lines.append("Source: \(url.absoluteString)") }
        lines.append("")
        lines.append(body)
        return lines.joined(separator: "\n")
    }
}

extension TicketRef {
    /// A login redirect or a tab switch can happen while the new record loads.
    nonisolated func matches(_ context: CapturedContext) -> Bool {
        guard context.url?.host?.lowercased() == Self.productionHost else { return false }
        return (Self.parse(context.title) ?? Self.parse(context.body)) == self
    }
}

// MARK: - Prompt composition

nonisolated enum PromptComposer {

    /// The instruction placed above captured context.
    ///
    /// Kept in English to match the rest of the UI. `ClipboardPrompt` used to hard-code a
    /// Spanish instruction, which produced Spanish answers for an English-language app.
    static let defaultInstruction = "Help me with the following content."

    static func suggestedInstruction(for contexts: [CapturedContext]) -> String {
        contexts.lazy.filter(\.isEnabled).compactMap(\.siteKind.suggestedInstruction).first ?? defaultInstruction
    }

    /// Builds the final prompt from an instruction plus whichever captures are switched on.
    static func compose(instruction: String, contexts: [CapturedContext]) -> String {
        let enabled = contexts.filter(\.isEnabled).filter { !$0.body.isEmpty }
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let lead = trimmedInstruction.isEmpty ? defaultInstruction : trimmedInstruction

        guard !enabled.isEmpty else { return lead }

        return ([lead, ""] + enabled.map(\.promptBlock)).joined(separator: "\n")
    }
}
