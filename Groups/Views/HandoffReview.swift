import SwiftUI

/// Shows the brief before anything is written, copied, or opened.
struct HandoffReview: View {
    let target: AITarget
    let task: String
    let contexts: [CapturedContext]
    let back: () -> Void
    let cancel: () -> Void
    let confirm: (HandoffPreview, Bool) -> Void

    @State private var preview: HandoffPreview?
    @State private var failure: String?
    @State private var prefill = false

    var body: some View {
        VStack(alignment: .leading, spacing: TG.Space.regular) {
            HStack {
                Label("Review for \(target.name)", systemImage: target.symbol)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(target.destinationLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if let preview {
                Text("Check this brief for sensitive details. Confirming saves a local copy and puts the same text on your clipboard.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ScrollView {
                    Text(verbatim: preview.brief)
                        .font(.system(size: 11))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(TG.Space.snug)
                }
                .frame(height: 240)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: TG.Radius.control, style: .continuous))

                if target.prefillQuery(for: preview.brief) != nil {
                    Toggle("Include the brief in the link to \(target.name)", isOn: $prefill)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .font(.system(size: 11))
                }

                Text(linkNote(for: preview))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView("Preparing preview…")
                    .frame(maxWidth: .infinity)
            }

            HStack {
                Button("Back", systemImage: "chevron.left", action: back)
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                if let preview {
                    Button("Copy & Open \(target.name)") { confirm(preview, prefill) }
                        .buttonStyle(.glassPill(tint: TG.jade, prominent: true))
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .padding(TG.Space.loose)
        .frame(width: 460)
        .task {
            do {
                let result = try await HandoffService.preview(task: task, contexts: contexts)
                guard !Task.isCancelled else { return }
                preview = result
            } catch {
                failure = [error.localizedDescription, (error as? LocalizedError)?.recoverySuggestion]
                    .compactMap { $0 }
                    .joined(separator: ". ")
            }
        }
    }

    private func linkNote(for preview: HandoffPreview) -> String {
        if target.prefillQuery(for: preview.brief) == nil {
            return "\(target.name) opens without the brief in the link. Paste with ⌘V when you're ready."
        }
        if prefill {
            return "The link may appear in browser history. Include it only if this content can be shared that way."
        }
        return "The link will not contain the brief. Paste with ⌘V when you're ready."
    }
}
