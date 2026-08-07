#!/bin/bash
# Clear the attention marker on the window the user just focused. Bound to the
# after-select-window / client-session-changed tmux hooks (passed #{pane_id}).
#
# Rendering is live (window-status-format), so we don't re-render anything — the
# focused window already shows clean via window-status-current-format. We only
# drop its @claude_notify so the ✳ doesn't reappear once you switch away (you've
# now seen it). A still-working window keeps @claude_state=working → regains · in
# the strip when it's no longer the current window.
PANE="${1:-}"
[ -z "$PANE" ] && PANE=$(tmux display-message -p '#{pane_id}' 2>/dev/null)
[ -z "$PANE" ] && exit 0

tmux set-option -wu -t "$PANE" @claude_notify 2>/dev/null
tmux refresh-client -S 2>/dev/null
exit 0
