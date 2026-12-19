# TerrierChat Menu Bar App

Developed by bmatute@bu.edu for BU-IST-CTS.
Author: Brian Matute Diaz.

A macOS menu-bar shell around [TerrierChat](https://terriergpt.bu.edu) (campus) and
[TerrierChat Test](https://test.terrierchat-nonprod.bu.edu/) (AIDA; `test.terriergpt-nonprod.bu.edu` redirects here) — the chat, plus the two
things a browser tab can't do: pull in what you're looking at elsewhere on the Mac, and put the
answer somewhere it still exists tomorrow.

## What it does

- Lives in the menu bar (sparkles icon); click for the full TerrierChat interface
- **Production | Test** under **⋯ → TerrierChat environment** (remembered between launches). Test is
  `https://test.terrierchat-nonprod.bu.edu/` — use it for CTS Ticket Search Desk / KB Desk / Morning Brief.
  The amber **TEST** badge and environment picker follow the loaded chat, including Back and Forward.
- **Capture context** from the frontmost browser tab (selection or full page), Mail / Outlook
  messages, the Finder selection, the clipboard, or your own selection inside the chat — each
  one shows up as a chip you can switch in or out of the prompt
- **File answers out** to Apple Notes, Reminders, Calendar, or a **Mail / Outlook draft**
  (never sends — you hit Send in the mail app)
- **Instructions** (Draft a knowledge base article, Write a ServiceNow work note, Draft a client reply) next to Copy prompt. **Manage instructions** lets you add, edit, reorder, and delete your own. Built-in instructions can be copied, not changed.
- **⌥Space** global hotkey to summon the panel; optional watch on a Reminders list named
  *TerrierChat* that turns new items into prompts
- **Open and capture ticket from clipboard**: copy a ticket number, then choose this action.
  It opens `bu.service-now.com` in the default browser and waits until that tab shows the same
  record twice, with page text beyond a loading or sign-in screen, before adding a capture.
  If the record never appears, nothing is captured. Finish signing in and capture the page manually.
- **Services menu** entries (*Ask / Summarize / Explain with TerrierChat*) in every app that can
  put text on a pasteboard
- **Shortcuts & Spotlight** actions via App Intents
- External links open in your default browser; BU/SSO navigation stays in the panel
- No Dock icon (`LSUIElement`), optional Launch at Login

## The panel

Built against the macOS 27 SDK using Liquid Glass.

| Piece | What it does |
|---|---|
| Header | Name, a status dot, and three controls: Back/Forward (only once there's history), Capture, and ⋯. Reload, Open in Browser, the Production/Test environment, Launch at Login, and **Automation** (JSON handoffs, Send to CTS Recipes, folders) live in ⋯ |
| Session status | A green dot when signed in; a labelled pill (Connecting / Signing in / Signed out / Offline) only when something needs attention; offline also covers the page with *Try Again* |
| Context tray | Click captures to include or exclude them. **Instructions** lets you choose or manage saved instructions. **Copy prompt** (⇧⌘C) requires at least one included capture. Paste into chat with ⌘V. |
| Action dock | Save the selected text or latest answer to Notes, Reminders, or Calendar, open a Mail or Outlook draft, or choose **Hand off**. Hand off first shows the brief. Nothing is saved, copied, or opened until you confirm. If the answer can't be identified, select the text manually. |
| Toast | Floating glass, replacing the old inline status strip that reflowed the page every time it appeared. Stays while hovered, longer for failures and actions; × to dismiss; read aloud by VoiceOver |
| Backdrop | A very faint animated `MeshGradient`. Glass is a lensing material — it has nothing to show unless something moves behind it |

Motion comes from one vocabulary in `TG.Motion` (`snap` / `morph` / `drift` / `ambient`) so
nothing moves differently from anything else. **Every animated surface routes through
`.tgAnimation`, which drops to no animation under Reduce Motion**, and the mesh backdrop stops
entirely.

## Safari extension

The app carries **TerrierChat Companion** for Safari as an app extension (`SafariExtension/`). Its web
half is the Chrome companion (`../terrier-gpt-companion`) built for Safari: the panel docks inside
the tab because Safari has no side panel. `SafariWebExtensionHandler` replaces the Chrome native host
for Safari and writes the same handoff envelopes, `latest.json`, and inbox drops, and serves
CTS Recipes' `browser-actions.json`. The extension is sandboxed with one exception:
`~/Library/Application Support/TerrierGPTMenu/`.

- The web half is not copied into this repo. The target's **Build web extension** phase runs
  `Scripts/build-safari-extension.sh`, which tests and builds `../terrier-gpt-companion` for Safari on
  every build. Fix web bugs in the companion, press Run here, and Safari has the fix. It needs Node and
  the companion cloned next to this repo (`TERRIERGPT_COMPANION_DIR` overrides the path).
- Work here only for the native side: `SafariExtension/Sources`, signing, and entitlements.
- Bridge tests without Safari: `Scripts/tests/test-safari-handler.sh`.
- Panel tests: `Scripts/tests/test-panel.sh` checks local WebKit fixtures, environment changes, sign-out, ticket captures, handoff previews, saved instructions, reminder processing and scheduling without a BU login. Run `Scripts/tests/test-site-card.sh` for site matching.
- GitHub Actions runs those three scripts on every push and pull request. The job does not build the signed app, because that needs the private DropDoc package and a local signing team.
- Turn it on: Safari → Settings → Extensions → TerrierChat Companion. Debug builds that aren't
  distributed through the App Store also need Develop → *Allow Unsigned Extensions*.

## Integrations, and why each one works the way it does

| Target | Mechanism | Why |
|---|---|---|
| Safari, Chrome, Edge, Brave, Arc, Dia, Vivaldi, Opera, Orion, Safari TP | AppleScript, and the companion when it is connected | AppleScript reads the tab title, URL, selection, or full-page text. Chrome, Edge, Brave, Vivaldi, and Arc ask the TerrierChat Companion extension first, which can read a ServiceNow form, and use AppleScript when that bridge is down |
| Mail / Outlook | AppleScript | Capture the selected message; open a reply or new-message **draft** only (never Send) |
| Finder | AppleScript | Same |
| Notes | AppleScript | Notes has no public framework API |
| Reminders | **EventKit** | Save an answer or watch the *TerrierChat* list for prompts. The watcher tracks processed IDs locally on this Mac and leaves reminder links untouched. |
| Calendar | **EventKit** | Same |
| ServiceNow / TECTools tabs | Capture + chip label | Automatic instructions follow included captures. Excluding or removing a site removes its suggestion. Explicitly chosen instructions take precedence. Writes stay in the Companion. |
| Any app with selectable text | **Services menu** | No scripting, no Automation permission, works everywhere |
| Shortcuts / Spotlight | **App Intents** | Typed parameters, no `.sdef`, no Automation prompt to script *this* app |

Two details worth knowing:

- **Selected text in a browser needs one extra opt-in.** Reading the tab's title and URL works
  out of the box; reading the *selection* runs `getSelection()` through AppleScript, which
  Safari and the Chromium browsers both gate behind "Allow JavaScript from Apple Events"
  (Safari: Develop → Developer Settings; Chromium: View → Developer). Without it the capture
  still succeeds with the link, and the chip tells you exactly which menu item to turn on.
- **Nothing types into the chat box.** That would mean injecting JavaScript into markup we
  don't control, and one redesign upstream would break it silently. Captures compose into a
  prompt on the clipboard; you paste with ⌘V. Boring, but it keeps working.
- **Chrome capture prefers the companion.** The first launch registers a native-messaging
  host for the Chromium browsers already installed. While that host is connected, capturing
  the front tab asks the extension for the page text (a ServiceNow form, not only the
  selection) and falls back to AppleScript when it isn't. An answer the extension sends
  lands in `handoffs/` as `latest.json`, and To Recipes also drops it in the inbox.
  CTS Recipes writes `browser-actions.json` in this same support folder. The host
  only reads that file when the companion asks for its catalog.

### Permissions

On first use macOS will ask for:

- **Automation** → Safari / Chrome / Finder / Notes / Mail / Outlook, per app, on first use
- **Reminders** and **Calendars** → on first file-out (and again if you turn on the Reminders watch)

If you deny one by accident, the failure toast has an *Open Settings* button that goes to the
exact pane. `AUTOMATION_APPLE_EVENTS = YES` is set on the target, which is required for Apple
Events under the hardened runtime.

## Keyboard

| Shortcut | Action |
|---|---|
| ⌥Space | Summon the panel (toggle in ⋯ ▸ Automation) |
| ⌘R | Reload |
| ⌘[ / ⌘] | Back / forward |
| ⇧⌘B | Capture the frontmost browser page |
| ⇧⌘F | Capture the Finder selection |
| ⇧⌘V | Capture the clipboard |
| ⇧⌘C | Copy the composed prompt |
| ⇧⌘J | Hand off the answer to Claude, Gemini, or Grok (then ↩ to preview the last one used) |
| ⌘L | Focus the chat |
| ⌘Q | Quit |

## Hand off to Claude, Gemini, or Grok

**Hand off** (or ⇧⌘J) asks where the answer should go, then shows the brief before anything is shared:

1. Builds a Markdown **brief** with the task, the latest question and answer (or just the
   selected text), any included captures, code examples, JSON when present, and the
   conversation title, link, and time. Cancel or Back leaves the clipboard and handoff folder unchanged.
2. After you confirm, puts that exact brief on the clipboard and saves it next to the JSON envelope
   in the handoffs folder (`<stamp>-….md` and `latest.md`; `latest.json` is still written for recipes).
3. Opens the assistant — the desktop app when installed (Claude, Gemini, a Grok web app in
   `~/Applications`), else claude.ai / gemini.google.com / grok.com. The link does not include the
   brief unless you check *Include the brief in the link*. Claude and Grok can take it through `?q=`
   when the encoded query is at most 16,000 bytes. Gemini always needs a paste with ⌘V.

The picker has a *What should the assistant do next?* field (empty means "pick up where TerrierChat left off")
with one-click suggestions: Fact-check, Go deeper, Draft a reply, Summarize. Included captures start
checked. The last assistant you chose is remembered, and ↩ opens its preview.

## Recipes moved to CTS Recipes

Skill chains, schedules, run history, and the inbox now live in **CTS Recipes**, a separate
macOS app (`../cts-recipes`). That keeps TerrierChat Menu open to everyone at BU, not just CTS.
The two apps work together through links and a shared handoffs folder:

| From | To | How |
|---|---|---|
| CTS Recipes | TerrierChat | `terriergpt://ask?prompt=…&instance=nonprod`: switches instance, copies the prompt, shows the panel, focuses the chat |
| CTS Recipes | TerrierChat's answer | `terriergpt://handoff?contract=…` or `?text=1`; CTS Recipes then reads `handoffs/latest.json` |
| TerrierChat | CTS Recipes | **⋯ ▸ Automation ▸ Send answer to CTS Recipes**: drops the answer into the shared inbox and wakes CTS Recipes with `ctsrecipes://inbox` |
| Old links | CTS Recipes | `terriergpt://run?recipe=…` and `terriergpt://inbox` forward to `ctsrecipes://`, so existing Shortcuts and scripts keep working |

Shared code is compiled into both apps from this repo rather than copied:
`TGDesign.swift`, `AmbientBackdrop.swift`, `HandoffStore.swift`, `HandoffExtractor.swift`,
`BuiltInContracts.swift`, `AITarget.swift`, and `Inbox.swift`.

## Handoffs to scripts and agents (phase 1)

A TerrierChat answer can end in a fenced ```json block that follows a contract from
`cts-ai-working-group/docs/contracts/` (`kb-gap-verdict`, …). **Handoff** pulls that block out
and writes it to a file that Claude, Grok, or a script can pick up — no copy and paste.

1. **⋯ ▸ Automation ▸ Copy JSON request ▸ *contract*** puts the instruction (schema included) on the
   clipboard. Paste it at the end of your prompt.
2. After TerrierChat answers, trigger a handoff (see below). The app reads the selection if
   there is one. Otherwise it searches only the latest assistant reply for JSON, checks
   the payload against the schema, and writes:

```
~/Library/Application Support/TerrierGPTMenu/handoffs/
    2026-09-28T14-03-11Z-kb-gap-verdict.json
    latest.json
```

```json
{ "handoff": 1, "id": "…", "created_at": "…", "contract": "kb-gap-verdict",
  "source": { "agent": "terriergpt", "url": "…", "title": "…", "extracted_from": "code-block" },
  "validation": { "status": "valid | invalid | unchecked", "schema": "…", "issues": [] },
  "payload": { … } }
```

A payload that fails the check is still written, with the problems listed under `issues`, so
you can see what TerrierChat got wrong. The downstream agent decides whether to refuse it.
The contracts folder can be moved with
`defaults write com.brianmatute.TerrierGPTMenu ContractsDirectory <path>`.

### Triggers — try each, keep the one that fits

Every trigger calls the same `HandoffService`, so they only differ in how they're launched.
Test scripts are in `Scripts/handoff/`.

| Trigger | How | Returns |
|---|---|---|
| Panel menu | **⋯ ▸ Automation ▸ Save answer as JSON** | Toast + file |
| Shortcuts | Action *Export TerrierChat Answer as Handoff* (Contract, Return: envelope / payload / path) | The value directly |
| Shell via Shortcuts | `Scripts/handoff/shortcut.sh` (needs a shortcut named *TerrierChat Handoff* wrapping that action) | stdout |
| JXA | `osascript -l JavaScript Scripts/handoff/handoff-jxa.js` (same shortcut) | The value directly |
| URL scheme | `open -g "terriergpt://handoff?contract=kb-gap-verdict&copy=1"`, or `Scripts/handoff/url.sh kb-gap-verdict`. Works the same from Raycast or a Shortcut's *Open URL* | `latest.json` |
| AppleScript | `osascript Scripts/handoff/handoff.applescript kb-gap-verdict` (runs `open location`) | `latest.json`, returned by the script |
| Folder watch | `Scripts/handoff/watch.sh ./pipe.sh claude`, which fires on every new handoff from any trigger | Whatever the consumer does |

End-to-end check, headless and read-only:
`Scripts/handoff/url.sh kb-gap-verdict | Scripts/handoff/pipe.sh claude` (or `grok`).

**Ticket Search Desk (CTS):** after TerrierChat emits `ticket-search-report`, run the
`ticket-search-html` recipe in CTS Recipes or
`Scripts/handoff/ticket-search-html.sh` against `handoffs/latest.json`. That fills the WG
`servicenow-search-report` HTML template into `~/Downloads`. Same pattern as KB Desk, different
contract. Presentation notes live in the WG clone:
`docs/orchestration/examples/handoff-ticket-search.md`.

The panel has to have been opened on the conversation. The web view is what gets read, and a
closed-and-dismantled panel has no page, which gives the error *TerrierChat isn't open*.

### JSON by default, and answers without it

Saving a JSON handoff doesn't need a JSON block anymore:

1. **The newest block in the latest reply that names a contract** is used if there is one (`kb-gap-verdict`,
   `terriergpt-answer`, …). The answer's prose goes along in the envelope's `text`.
2. **Otherwise the answer text** is saved as a `terriergpt-answer` with
   `generated_by: "app-fallback"` and the text in `payload.answer` and `text`. The text comes
   from the selection or the newest assistant message. CTS Recipes treats it like any other `terriergpt-answer`.

A bare JSON block with no `contract` is skipped, because it's usually an example
in the answer. `terriergpt://handoff?strict=1` (or the intent with
*Use the answer text* off) keeps the old JSON-or-nothing behaviour.

**To get JSON in every answer**, use **⋯ ▸ Automation ▸ Copy standing
instruction** and paste it into your agent's *Instructions* in the TerrierChat Agent Builder. Each
answer then ends in a `terriergpt-answer` block (title, summary, key points, action items,
entities, sources, open questions, suggested next step). It defers to a skill's own block, so
an agent running `kb-gap-check` still emits only `kb-gap-verdict`.

The `terriergpt-answer` schema ships with the app
(`~/Library/Application Support/TerrierGPTMenu/contracts/`). A schema of the same name in the
working-group `docs/contracts/` takes precedence, so it can be contributed there unchanged.
The example recipe `answer-to-claude` takes any `terriergpt-answer` and has Claude draft the
next step.

"Newest assistant message" is detected from chat markup (`[data-testid="assistant-message"]`,
`[data-message-author-role="assistant"]`, `.agent-turn`, `.markdown`). If a new question is
pending or the reply isn't recognized, wait for the answer or select text explicitly.
The app won't substitute the entire conversation, an earlier JSON block, or a clipboard prompt.

## Chains, inbox, and history

They moved to CTS Recipes; see its README. TerrierChat Menu still writes the handoff files those
features read.

## Bugs fixed in this pass

**Build / project**
- `Groups/Intents/` was never referenced by the Xcode project and `Groups/Auth`, `Groups/Views`
  and `Groups/MenuBar` were declared as synchronized folders but left out of the target's
  `fileSystemSynchronizedGroups`, with per-file membership exception sets on top. All four are
  now one synchronized `Groups` folder that the target builds, so new subfolders are picked up
  without touching the project file again.

**Web view**
- JavaScript `alert()`, `confirm()` and `prompt()` did nothing — `WKUIDelegate` has no default
  implementations, so any page flow waiting on one stalled silently
- `<input type="file">` did nothing: no open-panel delegate, so attaching a file was impossible
- Downloads were handed to the default browser, which had no session and usually just landed on
  a login page. They now download in-app, to `~/Downloads`, without clobbering existing files
- The web view kept loading (and playing audio) after its panel went away
- Microphone requests from the page were never answered
- `msauth.net` / `msftauth.net` were missing from the SSO allow-list, so parts of the Microsoft
  login flow could get bounced out to the browser mid-sign-in

**Session**
- "Open in Browser" always opened the bare home page, discarding whatever conversation you were
  reading
- `showPanel()` matched *any* window ≥600pt tall and claimed success unconditionally; it now
  goes through the status item and reports honestly when it couldn't open anything
- A private `isCampusSSOHost(_:)` shadowed the static method it wrapped
- `isLoading` could stay stuck on after a navigation that never re-settled the phase

**Prompt**
- `ClipboardPrompt.wrap` hard-coded a Spanish instruction ("Analiza el siguiente contenido…")
  in an otherwise English app, so wrapped clipboard text came back answered in Spanish

**UI**
- The Launch at Login toggle was only read on `onAppear`, so it drifted out of sync with System
  Settings, and a failed toggle left the switch showing a state the system had rejected
- The status strip pushed the page down a row and reflowed the chat whenever it appeared

**Automation (new code, built to avoid the obvious traps)**
- AppleScript runs off the main thread with a per-script `with timeout`, so a wedged target app
  can't freeze the panel
- Page titles and selections are escaped before interpolation into AppleScript literals
- Finder captures cap inlined file contents at 120 KB and only read text-ish UTIs, rather than
  silently truncating a large binary into a prompt

## Who does what

| Job | Where |
|---|---|
| Capture Mac context, panel chat, Notes / Reminders / Calendar / email **drafts** | This menu-bar app |
| Read ServiceNow DOM, Post reply / work note (with your click) | TerrierChat Companion |
| Skill chains, inbox, `browser-actions.json` | CTS Recipes |

## Proposed next steps

Still open (lower priority — intentionally not in this app):

1. **Quick Look–style transient panel** for the Services entries, so *Ask TerrierChat* on selected
   text can answer inline without opening the full panel.
2. **Messages capture**, if Mail/Outlook aren't enough for a given workflow.
3. **A `.sdef` scripting dictionary** — only if an existing AppleScript-only workflow needs it;
   App Intents already cover Shortcuts and Spotlight.

## Requirements

- macOS 26.6 or later (deployment target); built and verified against the **macOS 27 SDK / Xcode 27**
- Xcode with a free or paid Apple Developer account for local signing

## How to build & run

1. Clone this repository.
2. Open `TerrierGPTMenu.xcodeproj` in Xcode.
3. Set your signing team once, outside the project file:
   ```bash
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   # edit it: DEVELOPMENT_TEAM = <your Team ID>   (Xcode → Settings → Accounts)
   ```
   `Config/Local.xcconfig` is gitignored. Don't pick a team in **Signing & Capabilities**:
   that writes your Team ID into `project.pbxproj`, which is shared.
   If needed, change the **Bundle Identifier** to something unique.
4. Choose **My Mac** as the run destination.
5. Press **Run** (⌘R).

The app appears in the menu bar (not the Dock). Click the sparkles icon to open TerrierChat.

> Services menu entries can take a moment to appear in other apps the first time. The app calls
> `NSUpdateDynamicServices()` at launch to hurry that along; logging out and back in is the
> reliable fallback.

### Install for daily use

1. Product → Archive (or build Release), then put `TerrierGPTMenu.app` in **Applications**.
2. Enable **Launch at Login** from the ⋯ menu.

> Launch at Login is most reliable when the app lives in Applications, not only in the Xcode
> build folder.

## Signing note

Signing is automatic. The team comes from `Config/Signing.xcconfig`, which is committed with an
empty `DEVELOPMENT_TEAM` and includes your gitignored `Config/Local.xcconfig` when it exists.
The app and the Safari extension must sign with the same team. If Xcode says your certificate is
revoked or expired, make a new one: Xcode → Settings → Accounts → Manage Certificates → + Apple Development.

There are no API keys or server secrets in this project: it only loads the public TerrierChat
website and talks to apps already on your Mac.

## Project layout

```
TerrierGPTMenu/
├── Groups/
│   ├── Auth/AuthManager.swift            # Session phases, clipboard prompt, shared actions
│   ├── Automation/
│   │   ├── AppleScriptRunner.swift       # Off-main AppleScript, permissions, escaping
│   │   ├── BrowserBridge.swift           # Frontmost tab across 14 browsers (+ full page)
│   │   ├── MailBridge.swift / OutlookBridge.swift  # Capture + draft (never send)
│   │   ├── FinderBridge.swift            # Finder selection + safe file inlining
│   │   ├── AppleAppsBridge.swift         # Notes (AppleScript) + Reminders/Calendar (EventKit)
│   │   ├── SiteKind.swift                # ServiceNow / TECTools detection + ticket URLs
│   │   ├── PromptLibrary.swift           # Saved instructions
│   │   ├── GlobalHotKey.swift            # ⌥Space summons the panel
│   │   ├── ReminderPromptWatcher.swift   # TerrierChat Reminders list → prompt
│   │   ├── CapturedContext.swift         # Capture model + prompt composition
│   │   ├── CaptureCoordinator.swift      # Capture/file state machine, toasts
│   │   └── FrontmostAppTracker.swift     # "Which app was I in before this panel opened?"
│   ├── Design/TGDesign.swift             # Glass tokens, button styles, motion, Reduce Motion
│   ├── Handoff/
│   │   ├── HandoffExtractor.swift        # Find the answer's JSON block (pure, testable)
│   │   ├── HandoffStore.swift            # Envelope + files, contract check, JSON request text
│   │   └── HandoffService.swift          # The one entry point every trigger uses; URL route
│   ├── Intents/TerrierGPTIntents.swift   # Shortcuts / Spotlight
│   ├── MenuBar/MenuBarPanel.swift        # Programmatic panel open
│   ├── Services/TerrierServices.swift    # Services menu provider
│   └── Views/
│       ├── WebView.swift                 # WKWebView, navigation policy, dialogs, downloads
│       ├── PanelHeader.swift             # Capture menu (browser, mail, ticket…)
│       ├── ContextTray.swift             # Chips + Prompt library + Copy prompt
│       ├── ActionDock.swift              # Notes / Reminders / Calendar / Draft / Hand off
│       ├── SessionPill.swift
│       ├── ToastView.swift
│       └── AmbientBackdrop.swift
├── MyApp/
│   ├── TerrierGPTMenuApp.swift           # Scene + AppDelegate
│   ├── ContentView.swift                 # Panel layout
│   ├── LaunchAtLogin.swift
│   └── Assets.xcassets/
├── TerrierGPTMenu.xcodeproj/
├── Scripts/handoff/                      # Trigger test scripts, run.sh, drop.sh, pipe.sh
├── TerrierGPTMenu-Info.plist             # NSServices, terriergpt:// URL scheme
└── README.md
```

## License / sharing

Share freely with teammates. TerrierChat itself is Boston University's service; this app is only
a native shell around the public web UI.
