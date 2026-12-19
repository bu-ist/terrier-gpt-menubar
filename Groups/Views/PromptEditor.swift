import SwiftUI

/// Create, edit, reorder, and delete saved instructions. Built-in rows stay read-only.
struct PromptEditor: View {
    @ObservedObject var prompts: PromptLibrary
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var bodyText = ""
    @State private var editing: PromptLibrary.Prompt?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: TG.Space.regular) {
            Text("Instructions")
                .font(.system(size: 15, weight: .semibold))
            Text("Saved instructions appear in the Context tray. Built-in ones can be copied, not changed.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: TG.Space.tight) {
                    ForEach(prompts.prompts) { prompt in
                        promptRow(prompt)
                    }
                }
            }
            .frame(maxHeight: 220)

            VStack(alignment: .leading, spacing: TG.Space.tight) {
                Text(editing == nil ? "New instruction" : "Edit instruction")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("Title", text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(TG.Space.snug)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: TG.Radius.control, style: .continuous))
                TextField("What should TerrierChat do?", text: $bodyText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .lineLimit(3...6)
                    .padding(TG.Space.snug)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: TG.Radius.control, style: .continuous))
            }

            if let failure {
                Text(failure)
                    .font(.system(size: 11))
                    .foregroundStyle(TG.scarletSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if editing != nil {
                    Button("New") { clearEditor() }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Save" : "Update") { save() }
                    .buttonStyle(.glassPill(tint: TG.violet, prominent: true))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(TG.Space.loose)
        .frame(width: 420)
    }

    private func promptRow(_ prompt: PromptLibrary.Prompt) -> some View {
        HStack(alignment: .top, spacing: TG.Space.tight) {
            VStack(alignment: .leading, spacing: 2) {
                Text(prompt.title)
                    .font(.system(size: 12, weight: .semibold))
                Text(prompt.body)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: TG.Space.tight)
            if prompt.isBuiltIn {
                Button("Copy") {
                    editing = nil
                    title = prompt.title
                    bodyText = prompt.body
                    failure = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
            } else {
                Button("Edit") {
                    editing = prompt
                    title = prompt.title
                    bodyText = prompt.body
                    failure = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                Button("Up") { move(prompt, by: -1) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .disabled(!prompts.canMove(prompt, by: -1))
                Button("Down") { move(prompt, by: 1) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .disabled(!prompts.canMove(prompt, by: 1))
                Button("Delete", role: .destructive) { remove(prompt) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
            }
        }
        .padding(TG.Space.snug)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: TG.Radius.control, style: .continuous))
    }

    private func save() {
        do {
            if let editing {
                try prompts.update(editing, title: title, body: bodyText)
            } else {
                try prompts.add(title: title, body: bodyText)
            }
            clearEditor()
        } catch {
            failure = error.localizedDescription
        }
    }

    private func remove(_ prompt: PromptLibrary.Prompt) {
        do {
            try prompts.remove(prompt)
            if editing?.id == prompt.id { clearEditor() }
        } catch {
            failure = error.localizedDescription
        }
    }

    private func move(_ prompt: PromptLibrary.Prompt, by offset: Int) {
        do {
            try prompts.move(prompt, by: offset)
        } catch {
            failure = error.localizedDescription
        }
    }

    private func clearEditor() {
        editing = nil
        title = ""
        bodyText = ""
        failure = nil
    }
}
