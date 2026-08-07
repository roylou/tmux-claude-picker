#!/bin/bash
# Claude Code Notification hook: Claude wants attention mid-task. Mark the window
# idle and raise ✳ (unless you're already looking at it), then nudge every
# client to redraw its status line. State is per-window.

# Skip when invoked by a nested helper Claude (e.g. auto-name-window.sh's
# `claude -p`), which inherits TMUX_PANE and would otherwise re-stamp this pane.
[ -n "${CLAUDE_MARKER_SKIP:-}" ] && exit 0

PANE="${TMUX_PANE:-}"
[ -z "$PANE" ] && exit 0

tmux set-option -w -t "$PANE" @claude_state idle 2>/dev/null
viewed=$(tmux display-message -t "$PANE" -p '#{?#{&&:#{window_active},#{session_attached}},1,0}' 2>/dev/null)
[ "$viewed" != "1" ] && tmux set-option -w -t "$PANE" @claude_notify 1 2>/dev/null

# Redraw status on every attached client so the ✳ updates immediately
for tty in $(tmux list-clients -F '#{client_tty}'); do
  tmux refresh-client -t "$tty" -S 2>/dev/null
done

# Optional behavior trace (set CLAUDE_HOOK_TRACE to a file; zero cost otherwise)
[ -n "${CLAUDE_HOOK_TRACE:-}" ] && printf '[%s] %-16s pane=%s state=%s notify=%s\n' "$(date '+%H:%M:%S')" Notification "$PANE" "$(tmux show-options -wqv -t "$PANE" @claude_state 2>/dev/null)" "$(tmux show-options -wqv -t "$PANE" @claude_notify 2>/dev/null)" >> "$CLAUDE_HOOK_TRACE" 2>/dev/null

exit 0   # never let the trailing conditional set a non-zero exit (hook error)
