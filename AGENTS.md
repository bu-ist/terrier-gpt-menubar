# Agent conventions — terrier-gpt-menubar

TerrierChat Menu: a macOS menu-bar app (SwiftUI, Liquid Glass, macOS 27 SDK, deployment target
macOS 26.6) around TerrierChat. It captures context from other apps, files answers into Notes,
Reminders, and Calendar, hands off JSON to CTS Recipes, and carries the Safari build of
TerrierChat Companion.

## Layout

| Path | What lives there |
|------|------------------|
| `MyApp/` | App entry, root view, launch at login, Chrome native-messaging host |
| `Groups/` | Feature code: Auth, Automation, Design, Handoff, Intents, MenuBar, Services, Views |
| `SafariExtension/` | Native side of the Safari extension only |
| `Scripts/build-safari-extension.sh` | Builds `../terrier-gpt-companion` for Safari on every Xcode build |
| `Scripts/handoff/` | Trigger scripts for handoffs (URL scheme, JXA, AppleScript, folder watch) |
| `Scripts/tests/` | Safari handler, site card, and panel tests that run without a BU login |
| `TerrierGPTMenu-Info.plist` | `NSServices`, `terriergpt://` URL scheme |

## Build and checks

```bash
xcodebuild -project TerrierGPTMenu.xcodeproj -scheme TerrierGPTMenu -configuration Debug build
Scripts/tests/test-safari-handler.sh
Scripts/tests/test-site-card.sh
Scripts/tests/test-panel.sh
```

GitHub Actions (`.github/workflows/tests.yml`) runs those scripts on `xcode-27`. It does not
build the app: DropDocKit is a private sibling package, and signing stays local.

The Safari phase needs Node and the companion cloned next to this repo
(`TERRIERGPT_COMPANION_DIR` overrides the path).

## Rules

1. **Web half lives in the companion.** Fix extension web bugs in `../terrier-gpt-companion`.
   Work here only on `SafariExtension/Sources`, signing, and entitlements.
2. **Siblings are found under `~/Developer/GitHub`** (`terrier-gpt-companion`, `cts-recipes`).
   Do not hardcode another user's home path.
3. **Handoff envelopes are a contract** shared with CTS Recipes and the Chrome companion.
   Change all sides together.
4. **Motion goes through `TG.Motion`**: `.tgAnimation` in views, `TG.animate {}` for state changes
   outside a view. Both honor Reduce Motion. No raw `withAnimation`.
5. **Never type into the chat box over AppleScript.** Context goes to the clipboard or a handoff.
6. **Mail / Outlook drafts only — never Send.** ServiceNow writes stay in the Companion (user click).
7. **Signing:** do not commit a personal Team ID, provisioning profiles, or `xcuserdata/`.
   The Team ID lives in gitignored `Config/Local.xcconfig` (see `Config/Signing.xcconfig`).
   The Safari extension's sandbox exception is only `~/Library/Application Support/TerrierGPTMenu/`;
   do not widen it.
8. Recipe chains belong in `cts-recipes`, not in this app.

## Workflow

Team repo (`bu-ist`): work on a branch and open a PR. Keep the README's panel and integration
tables in sync with behavior changes.

## Lessons

- Single-page apps (LibreChat) change the URL without any `WKNavigationDelegate` callback. Anything
  that must track the current page (session state, "Open in Browser") observes `WKWebView.url`.
