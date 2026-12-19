import Foundation
import Combine

/// Named instructions the user can drop onto a capture before pasting into chat.
///
/// Seeded CTS-flavoured prompts ship with the app; custom ones live in Application Support
/// so they survive rebuilds. The dock stays one Menu — no extra chrome.
@MainActor
final class PromptLibrary: ObservableObject {

    static let shared = PromptLibrary()

    enum LibraryError: LocalizedError {
        case empty
        case builtIn
        case missing

        var errorDescription: String? {
            switch self {
            case .empty: return "An instruction needs a title and the text to use."
            case .builtIn: return "Built-in instructions stay as they are. Copy one to make your own."
            case .missing: return "That instruction is no longer saved."
            }
        }
    }

    struct Prompt: Identifiable, Codable, Equatable, Hashable {
        var id: UUID
        var title: String
        var body: String
        /// Built-in rows the user can copy but not edit or delete.
        var isBuiltIn: Bool

        init(id: UUID = UUID(), title: String, body: String, isBuiltIn: Bool = false) {
            self.id = id
            self.title = title
            self.body = body
            self.isBuiltIn = isBuiltIn
        }
    }

    @Published private(set) var prompts: [Prompt] = []

    private let customURL: URL

    private init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("TerrierGPTMenu", isDirectory: true)
        customURL = root.appendingPathComponent("prompt-library.json")
        reload()
    }

    /// Tests write to a temporary file instead of the real library.
    init(customURL: URL) {
        self.customURL = customURL
        reload()
    }

    func reload() {
        let custom = (try? loadCustom()) ?? []
        // Built-ins first, then custom — menu order stays predictable.
        prompts = Self.builtIns + custom
    }

    func add(title: String, body: String) throws {
        let cleaned = try cleaned(title: title, body: body)
        var custom = try loadCustom()
        custom.append(Prompt(title: cleaned.title, body: cleaned.body))
        try saveCustom(custom)
    }

    func update(_ prompt: Prompt, title: String, body: String) throws {
        guard !prompt.isBuiltIn else { throw LibraryError.builtIn }
        let cleaned = try cleaned(title: title, body: body)
        var custom = try loadCustom()
        guard let index = custom.firstIndex(where: { $0.id == prompt.id }) else { throw LibraryError.missing }
        custom[index].title = cleaned.title
        custom[index].body = cleaned.body
        try saveCustom(custom)
    }

    func remove(_ prompt: Prompt) throws {
        guard !prompt.isBuiltIn else { throw LibraryError.builtIn }
        var custom = try loadCustom()
        custom.removeAll { $0.id == prompt.id }
        try saveCustom(custom)
    }

    func canMove(_ prompt: Prompt, by offset: Int) -> Bool {
        guard !prompt.isBuiltIn, offset != 0 else { return false }
        let custom = prompts.filter { !$0.isBuiltIn }
        guard let index = custom.firstIndex(where: { $0.id == prompt.id }) else { return false }
        return custom.indices.contains(index + offset)
    }

    func move(_ prompt: Prompt, by offset: Int) throws {
        guard canMove(prompt, by: offset) else { return }
        var custom = try loadCustom()
        guard let index = custom.firstIndex(where: { $0.id == prompt.id }) else { throw LibraryError.missing }
        let destination = index + offset
        custom.swapAt(index, destination)
        try saveCustom(custom)
    }

    private func cleaned(title: String, body: String) throws -> (title: String, body: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !body.isEmpty else { throw LibraryError.empty }
        return (title, body)
    }

    // MARK: - Persistence

    private func loadCustom() throws -> [Prompt] {
        let data: Data
        do { data = try Data(contentsOf: customURL) }
        catch CocoaError.fileReadNoSuchFile { return [] }
        let decoded = try JSONDecoder().decode([Prompt].self, from: data)
        return decoded.map {
            var copy = $0
            copy.isBuiltIn = false
            return copy
        }
    }

    private func saveCustom(_ prompts: [Prompt]) throws {
        let root = customURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let writable = prompts.map {
            Prompt(id: $0.id, title: $0.title, body: $0.body, isBuiltIn: false)
        }
        try JSONEncoder().encode(writable).write(to: customURL, options: .atomic)
        self.prompts = Self.builtIns + writable
    }

    /// CTS day-to-day instructions. Kept short so the menu stays scannable.
    private static let builtIns: [Prompt] = [
        Prompt(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111101")!,
            title: "Draft a knowledge base article",
            body: "Draft a short BU Knowledge Base article. Describe the issue in the client's words, then give numbered steps to resolve it. Use plain language.",
            isBuiltIn: true
        ),
        Prompt(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111102")!,
            title: "Write a ServiceNow work note",
            body: "Write a concise internal ServiceNow work note. Include what was tried, what changed, and what still needs attention.",
            isBuiltIn: true
        ),
        Prompt(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111103")!,
            title: "Draft a client reply",
            body: "Draft a friendly reply in plain language. Start with the answer or current status, then give the client one or two clear next steps.",
            isBuiltIn: true
        ),
        Prompt(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111104")!,
            title: "Draft an escalation note",
            body: "Draft an escalation for another support team. Include the symptoms, what we've ruled out, any access or logs needed, and the action requested. Flag any assignment group that needs verification in ServiceNow.",
            isBuiltIn: true
        ),
        Prompt(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111105")!,
            title: "Triage a ServiceNow ticket",
            body: "Summarize this ServiceNow ticket in three short points: the issue, who needs to act, and the next step.",
            isBuiltIn: true
        ),
        Prompt(
            id: UUID(uuidString: "A1111111-1111-1111-1111-111111111106")!,
            title: "Summarize for a manager",
            body: "Summarize this for a manager check-in. One headline, three bullets max, and any decision still open.",
            isBuiltIn: true
        ),
    ]
}
