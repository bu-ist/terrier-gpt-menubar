import SwiftUI

/// The floating glass dock along the bottom of the panel.
///
/// One primary action — hand the answer to another assistant — and three quiet "save to"
/// instruments beside it. Everything else (chains, the inbox, raw JSON exports) lives in the
/// header's ⋯ ▸ Automation menu, because it's set up once and rarely touched.
///
/// The save actions are icon-only on purpose: four labelled pills didn't fit at the panel's
/// narrower widths and their words got cut off. Each icon keeps its own tint, a tooltip, and
/// an accessibility label, so nothing is lost but the clutter.
struct ActionDock: View {

    @ObservedObject var coordinator: CaptureCoordinator
    /// Passed in rather than read off `coordinator.webModel`, which is an unobserved weak
    /// reference — the "Append to …" label never refreshed when the page title changed.
    let pageTitle: String

    @Namespace private var glass

    /// At most one dock popover is open at a time.
    private enum DockPopover { case reminder, event, handoff }
    @State private var popover: DockPopover?

    private func isShowing(_ kind: DockPopover) -> Binding<Bool> {
        Binding(
            get: { popover == kind },
            set: { open in
                if open { popover = kind } else if popover == kind { popover = nil }
            }
        )
    }

    var body: some View {
        GlassEffectContainer(spacing: TG.Space.merge) {
            HStack(spacing: TG.Space.controlGap) {
                Text("Save to")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .padding(.trailing, 2)

                notesButton

                Button {
                    popover = .reminder
                } label: {
                    Image(systemName: "checklist")
                }
                .buttonStyle(.glassCircle(tint: TG.ember, id: "reminder", in: glass))
                .popover(isPresented: isShowing(.reminder), arrowEdge: .top) {
                    ReminderComposer(coordinator: coordinator, isPresented: isShowing(.reminder))
                }
                .help("Reminders — turn the answer into a reminder")
                .accessibilityLabel("Save to Reminders")

                Button {
                    popover = .event
                } label: {
                    Image(systemName: "calendar.badge.plus")
                }
                .buttonStyle(.glassCircle(tint: TG.scarlet, id: "event", in: glass))
                .popover(isPresented: isShowing(.event), arrowEdge: .top) {
                    EventComposer(coordinator: coordinator, isPresented: isShowing(.event))
                }
                .help("Calendar — turn the answer into an event")
                .accessibilityLabel("Save to Calendar")

                draftMenu

                Spacer(minLength: TG.Space.snug)

                Button {
                    popover = .handoff
                } label: {
                    Label("Hand off", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.glassPill(tint: TG.jade, prominent: true, id: "handoff", in: glass))
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .help("Send TerrierChat's answer, with its context, to Claude, Gemini, or Grok (⇧⌘J)")
                .popover(isPresented: isShowing(.handoff), arrowEdge: .top) {
                    HandoffPicker(coordinator: coordinator, isPresented: isShowing(.handoff))
                }
            }
            .padding(.leading, TG.Space.regular + 2)
            .padding(.trailing, TG.Space.snug)
            .padding(.vertical, TG.Space.snug - 2)
        }
        .labelStyle(.titleAndIcon)
        .background {
            // The floor the controls stand on. Recessed: it catches a rim but casts nothing,
            // so the controls above it are unambiguously the raised layer.
            Color.clear.tgGlassTray(.capsule)
        }
        .disabled(coordinator.isWorking)
        .opacity(coordinator.isWorking ? 0.6 : 1)
        .tgAnimation(TG.Motion.snap, value: coordinator.isWorking)
    }

    private var notesButton: some View {
        Menu {
            Button("New note") {
                Task { await coordinator.sendToNotes(append: false) }
            }
            Button("Add to \u{201C}\(noteTitleHint)\u{201D}") {
                Task { await coordinator.sendToNotes(append: true) }
            }
        } label: {
            Image(systemName: "note.text")
        } primaryAction: {
            Task { await coordinator.sendToNotes(append: false) }
        }
        .menuStyle(.button)
        .buttonStyle(.glassCircle(tint: TG.gold, id: "notes", in: glass))
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Notes — click to save as a new note, hold for more")
        .accessibilityLabel("Save to Notes")
    }

    /// Notes appends by title, so show the user which note they'd be appending to.
    private var noteTitleHint: String {
        let resolved = pageTitle.isEmpty ? "TerrierChat" : pageTitle
        return resolved.count > 28 ? String(resolved.prefix(28)) + "…" : resolved
    }

    /// Drafts only — Mail / Outlook open a compose window; the person hits Send there.
    private var draftMenu: some View {
        Menu {
            Section("Mail") {
                Button("Reply draft") {
                    Task { await coordinator.draftMailReply() }
                }
                Button("New message draft") {
                    Task { await coordinator.draftMailNew() }
                }
            }
            Section("Outlook") {
                Button("Reply draft") {
                    Task { await coordinator.draftOutlookReply() }
                }
                Button("New message draft") {
                    Task { await coordinator.draftOutlookNew() }
                }
            }
        } label: {
            Image(systemName: "envelope")
        }
        .menuStyle(.button)
        .buttonStyle(.glassCircle(tint: TG.azure, id: "draft", in: glass))
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Draft in Mail or Outlook — never sends")
        .accessibilityLabel("Draft email")
    }
}

// MARK: - Handoff picker

/// Asks where the answer should go, then does everything in one click: writes the brief,
/// copies it, and opens the assistant.
///
/// The last choice is remembered and answers to Return, so a habitual handoff is ⇧⌘J, ↩.
private struct HandoffPicker: View {

    @ObservedObject var coordinator: CaptureCoordinator
    @Binding var isPresented: Bool

    @State private var task = ""
    @State private var includeContext = true
    @FocusState private var taskFocused: Bool

    private let last = AITarget.last

    var body: some View {
        VStack(alignment: .leading, spacing: TG.Space.regular) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Hand off to…")
                    .font(.system(size: 15, weight: .semibold))
                Text("Your question, context, and TerrierChat's answer — copied and ready.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: TG.Space.snug) {
                ForEach(AITarget.allCases) { target in
                    TargetCard(target: target, isDefault: target == last) {
                        send(to: target)
                    }
                }
            }

            VStack(alignment: .leading, spacing: TG.Space.tight) {
                Text("What should it do?")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                TextField(HandoffBrief.defaultTask, text: $task, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .lineLimit(2...4)
                    .focused($taskFocused)
                    .padding(TG.Space.snug)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: TG.Radius.control, style: .continuous))

                HStack(spacing: TG.Space.tight) {
                    ForEach(HandoffBrief.suggestions.dropFirst(), id: \.label) { suggestion in
                        SuggestionChip(title: suggestion.label, isOn: task == suggestion.task) {
                            task = task == suggestion.task ? "" : suggestion.task
                        }
                    }
                }
            }

            if coordinator.hasContext {
                Toggle(isOn: $includeContext) {
                    Text("Include captured context (\(coordinator.enabledContexts.count))")
                        .font(.system(size: 11))
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }

            HStack(spacing: 4) {
                Image(systemName: "return")
                Text("sends to \(last.name)")
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(TG.Space.loose)
        .frame(width: 400)
        .background {
            // Return goes to the remembered assistant even while typing in the field.
            Button("") { send(to: last) }
                .keyboardShortcut(.defaultAction)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    private func send(to target: AITarget) {
        isPresented = false
        let contexts = includeContext ? coordinator.contexts : []
        let task = task
        Task { await coordinator.handOff(to: target, task: task, contexts: contexts) }
    }
}

private struct TargetCard: View {
    let target: AITarget
    let isDefault: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: TG.Space.tight) {
                Image(systemName: target.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(target.tint.gradient, in: .circle)
                    .shadow(color: target.tint.opacity(0.5), radius: hovering ? 8 : 4, y: 2)

                Text(target.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(target.destinationLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, TG.Space.regular)
            .contentShape(.rect(cornerRadius: TG.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .tgGlass(.rect(cornerRadius: TG.Radius.card, style: .continuous), tint: hovering || isDefault ? target.tint : nil)
        .overlay {
            if isDefault {
                RoundedRectangle(cornerRadius: TG.Radius.card, style: .continuous)
                    .strokeBorder(target.tint.opacity(0.8), lineWidth: 1.5)
            }
        }
        .scaleEffect(hovering ? 1.03 : 1)
        .onHover { hovering = $0 }
        .tgAnimation(TG.Motion.snap, value: hovering)
        .help("Copy the handoff and open \(target.name)")
        .accessibilityLabel("Hand off to \(target.name)")
    }
}

private struct SuggestionChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, TG.Space.snug)
                .padding(.vertical, 4)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(isOn ? AnyShapeStyle(TG.jade.gradient) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Automation menu

/// Raw handoff files and the way into CTS Recipes. Lives under the header's ⋯ menu so the
/// dock can stay about the answer in front of you.
struct AutomationMenu: View {

    @ObservedObject var coordinator: CaptureCoordinator

    /// Says when the chord is on but another app holds it, instead of claiming it works.
    static var hotKeyMenuTitle: String {
        let hotKey = GlobalHotKey.shared
        if !hotKey.isEnabled { return "Enable ⌥Space hotkey" }
        return hotKey.isRegistered ? "Disable ⌥Space hotkey" : "Disable ⌥Space hotkey (in use by another app)"
    }

    var body: some View {
        Menu {
            Section("CTS Recipes") {
                if CTSRecipesApp.isInstalled {
                    Button("Open CTS Recipes") { CTSRecipesApp.show() }
                }
                Button("Send answer to CTS Recipes") {
                    Task { await coordinator.sendHandoffToInbox() }
                }
            }

            Section("JSON handoff") {
                Button("Save answer as JSON") {
                    Task { await coordinator.exportHandoff(contract: nil, copyToClipboard: false) }
                }
                Button("Save and copy JSON") {
                    Task { await coordinator.exportHandoff(contract: nil, copyToClipboard: true) }
                }
                Button("Copy standing instruction") {
                    coordinator.copyStandingInstruction()
                }
                let contracts = HandoffStore.availableContracts()
                if !contracts.isEmpty {
                    Menu("Save a specific contract") {
                        ForEach(contracts, id: \.self) { contract in
                            Button(contract) {
                                Task { await coordinator.exportHandoff(contract: contract, copyToClipboard: false) }
                            }
                        }
                    }
                    Menu("Copy JSON request") {
                        ForEach(contracts, id: \.self) { contract in
                            Button(contract) { coordinator.copyHandoffRequest(contract: contract) }
                        }
                    }
                }
            }

            Section("Mac") {
                Button(Self.hotKeyMenuTitle) {
                    GlobalHotKey.shared.setEnabled(!GlobalHotKey.shared.isEnabled)
                }
                Button(
                    ReminderPromptWatcher.shared.isEnabled
                        ? "Stop watching Reminders “TerrierChat”"
                        : "Watch Reminders “TerrierChat” list"
                ) {
                    ReminderPromptWatcher.shared.setEnabled(!ReminderPromptWatcher.shared.isEnabled)
                }
            }

            Section("Folders") {
                Button("Handoffs") {
                    try? FileManager.default.createDirectory(at: HandoffStore.directory, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(HandoffStore.directory)
                }
                Button("Inbox") {
                    try? Inbox.prepare()
                    NSWorkspace.shared.open(Inbox.directory)
                }
            }
        } label: {
            Label("Automation", systemImage: "gearshape.2")
        }
    }
}

// MARK: - Reminder composer

private struct ReminderComposer: View {

    @ObservedObject var coordinator: CaptureCoordinator
    @Binding var isPresented: Bool

    @State private var hasDueDate = true
    @State private var due = Date.nextQuarterHour
    @State private var listName: String = ""
    @State private var lists: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: TG.Space.regular) {
            Text("New reminder")
                .font(.system(size: 13, weight: .semibold))

            Toggle("Remind me", isOn: $hasDueDate.animation(TG.Motion.snap))
                .toggleStyle(.switch)
                .controlSize(.small)

            if hasDueDate {
                DatePicker("", selection: $due, displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .transition(.blurReplace)
            }

            if !lists.isEmpty {
                Picker("List", selection: $listName) {
                    Text("Default").tag("")
                    ForEach(lists, id: \.self) { Text($0).tag($0) }
                }
                .controlSize(.small)
            }

            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    isPresented = false
                    Task { await coordinator.sendToReminders(due: hasDueDate ? due : nil, listName: listName.isEmpty ? nil : listName) }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
            }
        }
        .padding(TG.Space.loose)
        .frame(width: 280)
        .task { lists = EventKitBridge.shared.reminderListNames() }
    }
}

// MARK: - Event composer

private struct EventComposer: View {

    @ObservedObject var coordinator: CaptureCoordinator
    @Binding var isPresented: Bool

    @State private var start = Date.nextQuarterHour
    @State private var duration = 30
    @State private var calendarName: String = ""
    @State private var calendars: [String] = []

    private let durations = [15, 30, 45, 60, 90]

    var body: some View {
        VStack(alignment: .leading, spacing: TG.Space.regular) {
            Text("New event")
                .font(.system(size: 13, weight: .semibold))

            DatePicker("Starts", selection: $start, displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.compact)
                .controlSize(.small)

            Picker("Length", selection: $duration) {
                ForEach(durations, id: \.self) { Text("\($0) min").tag($0) }
            }
            .controlSize(.small)

            if !calendars.isEmpty {
                Picker("Calendar", selection: $calendarName) {
                    Text("Default").tag("")
                    ForEach(calendars, id: \.self) { Text($0).tag($0) }
                }
                .controlSize(.small)
            }

            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Create") {
                    isPresented = false
                    Task {
                        await coordinator.sendToCalendar(
                            start: start,
                            durationMinutes: duration,
                            calendarName: calendarName.isEmpty ? nil : calendarName
                        )
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
            }
        }
        .padding(TG.Space.loose)
        .frame(width: 300)
        .task { calendars = EventKitBridge.shared.calendarNames() }
    }
}

extension Date {
    /// Rounds forward to the next quarter hour — a saner default than "right now" for
    /// something the user is about to schedule.
    static var nextQuarterHour: Date {
        let calendar = Calendar.current
        let now = Date()
        let minute = calendar.component(.minute, from: now)
        let bump = 15 - (minute % 15)
        return calendar.date(
            bySetting: .second, value: 0,
            of: calendar.date(byAdding: .minute, value: bump, to: now) ?? now
        ) ?? now
    }
}
