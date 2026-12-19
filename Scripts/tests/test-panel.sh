#!/usr/bin/env bash
# Local WebKit fixtures only. No BU sign-in, clipboard writes, or calendar access.
set -euo pipefail
cd "$(dirname "$0")/../.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
xcrun swiftc -parse-as-library -default-isolation MainActor \
  -target "$(uname -m)-apple-macos26.6" -o "$WORK/panel-tests" \
  Groups/Auth/AuthManager.swift Groups/MenuBar/MenuBarPanel.swift \
  Groups/Automation/{CapturedContext,PromptLibrary,ReminderPromptBatch,Scheduling,SiteKind,TicketCapture}.swift \
  Groups/Design/TGDesign.swift \
  Groups/Handoff/{BuiltInContracts,HandoffBrief,HandoffExtractor,HandoffPreview,HandoffStore}.swift \
  Groups/Views/ChatPage.swift Scripts/tests/panel-main.swift
"$WORK/panel-tests"
