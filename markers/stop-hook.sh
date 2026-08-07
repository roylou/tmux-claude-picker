#!/bin/bash
# Claude Code Stop hook: mark this window's Claude as idle, and flag it for
# attention (✳) unless the user is already looking at it. State is per-window;
# the marker is rendered live by tmux's window-status-format.

# Skip when invoked by a nested helper Claude (e.g. auto-name-window.sh's
# `claude -p`), which inherits TMUX_PANE and would otherwise re-stamp this pane.
[ -n "${CLAUDE_MARKER_SKIP:-}" ] && exit 0

input=$(cat)

PANE="${TMUX_PANE:-}"
if [ -n "$PANE" ]; then
  tmux set-option -w -t "$PANE" @claude_state idle 2>/dev/null
  viewed=$(tmux display-message -t "$PANE" -p '#{?#{&&:#{window_active},#{session_attached}},1,0}' 2>/dev/null)
  [ "$viewed" != "1" ] && tmux set-option -w -t "$PANE" @claude_notify 1 2>/dev/null
  tmux refresh-client -S 2>/dev/null                        # redraw the marker now
fi

# Optional behavior trace (set CLAUDE_HOOK_TRACE to a file; zero cost otherwise)
[ -n "${CLAUDE_HOOK_TRACE:-}" ] && printf '[%s] %-16s pane=%s state=%s notify=%s\n' "$(date '+%H:%M:%S')" Stop "$PANE" "$(tmux show-options -wqv -t "$PANE" @claude_state 2>/dev/null)" "$(tmux show-options -wqv -t "$PANE" @claude_notify 2>/dev/null)" >> "$CLAUDE_HOOK_TRACE" 2>/dev/null

exit 0   # never let the trailing conditional set a non-zero exit (hook error)
