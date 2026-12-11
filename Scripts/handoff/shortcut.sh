#!/bin/zsh
# Trigger: Shortcuts from the shell. The only trigger that returns the value directly.
# One-time setup: in Shortcuts, make a shortcut named "TerrierChat Handoff" containing the
# single action "Export TerrierChat Answer as Handoff" (set Contract / Return as you like).
exec shortcuts run "${1:-TerrierChat Handoff}" --output-path - </dev/null
