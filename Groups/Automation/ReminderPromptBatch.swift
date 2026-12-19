import Foundation

/// Keep only local EventKit identifiers between sweeps. Never write to the reminder
/// or store its contents, and still recognize markers written by older versions.
struct ReminderPromptBatch {
    private static let processedKey = "ReminderPromptWatcherProcessedIDs"
    private let defaults: UserDefaults
    private var processed: Set<String>
    private var prompts: [String] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        processed = Set(defaults.stringArray(forKey: Self.processedKey) ?? [])
    }

    mutating func add(id: String, url: URL?, title: String?, notes: String?) {
        guard !id.isEmpty, !processed.contains(id), url?.scheme?.lowercased() != "terriergpt-queued" else { return }
        let prompt = [title, notes]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        guard !prompt.isEmpty else { return }
        processed.insert(id)
        prompts.append(prompt)
    }

    func commit() -> String? {
        guard !prompts.isEmpty else { return nil }
        defaults.set(Array(processed), forKey: Self.processedKey)
        return prompts.joined(separator: "\n\n---\n\n")
    }
}
