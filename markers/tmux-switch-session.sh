#!/bin/bash
# Usage: tmux-switch-session.sh <index|next>
# index: switch to session by index (0-9)
# next: switch to next session with notification

if [ "$1" = "next" ]; then
    # Jump to the first window flagged for attention (per-window @claude_notify)
    target=$(tmux list-windows -a -F '#{session_name}:#{window_index}|#{@claude_notify}' 2>/dev/null \
        | awk -F'|' '$2=="1"{print $1; exit}')
    [ -n "$target" ] && tmux switch-client -t "$target"
else
    target=$(tmux list-sessions -F '#{session_name}' | sed -n "$((${1} + 1))p")
    if [ -n "$target" ]; then
        tmux switch-client -t "$target"
    fi
fi
