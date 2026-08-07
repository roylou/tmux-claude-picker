#!/bin/bash
# Claude Code UserPromptSubmit hook: mark this window's Claude as working (·).
# Clears any stale attention flag and resets the reconciler's pane baseline so a
# fresh work cycle is judged on its own activity. State is per-window; the marker
# is rendered live by tmux's window-status-format, so we only set options here.

# Skip when invoked by a nested helper Claude (e.g. auto-name-window.sh's
# `claude -p`), which inherits TMUX_PANE and would otherwise re-stamp this pane.
[ -n "${CLAUDE_MARKER_SKIP:-}" ] && exit 0

PANE="${TMUX_PANE:-}"
[ -z "$PANE" ] && exit 0

tmux set-option -w  -t "$PANE" @claude_state working 2>/dev/null
tmux set-option -wu -t "$PANE" @claude_notify 2>/dev/null   # new prompt -> not unread
tmux set-option -wu -t "$PANE" @claude_hash 2>/dev/null     # reset reconciler baseline
tmux refresh-client -S 2>/dev/null                          # redraw the marker now

# Optional behavior trace (set CLAUDE_HOOK_TRACE to a file; zero cost otherwise)
[ -n "${CLAUDE_HOOK_TRACE:-}" ] && printf '[%s] %-16s pane=%s state=%s notify=%s\n' "$(date '+%H:%M:%S')" UserPromptSubmit "$PANE" "$(tmux show-options -wqv -t "$PANE" @claude_state 2>/dev/null)" "$(tmux show-options -wqv -t "$PANE" @claude_notify 2>/dev/null)" >> "$CLAUDE_HOOK_TRACE" 2>/dev/null

exit 0   # never let the trailing conditional set a non-zero exit (hook error)
