#!/bin/bash
# Status-left summary: one · per working window and one ✳ per attention window,
# aggregated across every window in every session (state is now per-window).
# The window you are currently looking at is skipped.

# Resolve this script's real directory (follow one symlink level) so the
# reconciler is found via its real location regardless of how we were invoked.
SELF="${BASH_SOURCE[0]:-$0}"
[ -L "$SELF" ] && SELF="$(readlink "$SELF")"
DIR="$(cd "$(dirname "$SELF")" && pwd)"

# Reconcile stuck "working" windows (Claude idle but its Stop hook never fired).
# Backgrounded + self-throttled so it never blocks status rendering.
"$DIR/tmux-reconcile-state.sh" >/dev/null 2>&1 &

current=$(tmux display-message -p '#{session_name}')
cur_win=$(tmux display-message -p '#{window_id}')
notify_count=0
working_count=0
while IFS='|' read -r wid state notify; do
    [ "$wid" = "$cur_win" ] && continue
    [ "$state" = "working" ] && working_count=$((working_count + 1))
    [ "$notify" = "1" ] && notify_count=$((notify_count + 1))
done <<< "$(tmux list-windows -a -F '#{window_id}|#{@claude_state}|#{@claude_notify}')"

printf '#[fg=red,bold]▸ %s#[default]' "$current"
i=0
while [ $i -lt $working_count ]; do
    printf '#[default]·'
    i=$((i + 1))
done
i=0
while [ $i -lt $notify_count ]; do
    printf '#[default]✳'
    i=$((i + 1))
done
