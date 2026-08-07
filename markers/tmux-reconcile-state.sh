#!/bin/bash
# Reconcile stuck @claude_state=working windows back to idle.
#
# Some Claude sessions never fire a Stop hook for their final state — long-lived
# sessions running a /loop, or sessions that loaded stale inline hooks. Their tab
# is left marked · (working) forever. We can't trust those hooks, so instead we
# use a reliable external signal: a Claude that is actually generating (or running
# a tool) updates its pane every second (spinner / elapsed timer), whereas an idle
# Claude sitting at its prompt is byte-for-byte STATIC.
#
# Each invocation snapshots a checksum of every working window's pane into the
# @claude_hash window option. If the checksum is unchanged since the previous
# invocation (~one status-interval ago), the window has been static the whole
# time → it's idle, so flip it to idle and raise ✳ (unless you're looking at it).
#
# Driven from the status-left renderer (~every 15s), throttled so rapid redraws
# don't re-run it. The marker itself is rendered live by window-status-format, so
# we only flip the options here.
STALE_SECS="${1:-12}"
SCOPE="${2:-}"   # optional: limit to one session (for tests); default scans all

# Throttle stamp lives in the per-user cache dir, not a shared /tmp path, so
# several users on one machine can't collide (or be squatted on).
STAMP_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/tmux-claude-picker"
mkdir -p "$STAMP_DIR" 2>/dev/null
if [ -n "$SCOPE" ]; then
  STAMP="$STAMP_DIR/reconcile.${SCOPE//[^A-Za-z0-9_]/_}.stamp"
else
  STAMP="$STAMP_DIR/reconcile.stamp"
fi

now=$(date +%s)
if [ -f "$STAMP" ]; then
  last=$(cat "$STAMP" 2>/dev/null || echo 0)
  [ $(( now - last )) -lt "$STALE_SECS" ] && exit 0
fi
echo "$now" > "$STAMP"

# Portable pane checksum (cksum is POSIX; present on macOS and Linux)
pane_sum() { tmux capture-pane -t "$1" -p 2>/dev/null | cksum; }

# Window list: one session if scoped (tests), else every window.
if [ -n "$SCOPE" ]; then
  win_list=$(tmux list-windows -t "$SCOPE" -F '#{window_id}|#{@claude_state}' 2>/dev/null)
else
  win_list=$(tmux list-windows -a -F '#{window_id}|#{@claude_state}' 2>/dev/null)
fi

while IFS='|' read -r wid st; do
  [ "$st" = "working" ] || continue
  cur=$(pane_sum "$wid")
  prev=$(tmux show-options -wqv -t "$wid" @claude_hash 2>/dev/null)
  tmux set-option -w -t "$wid" @claude_hash "$cur" 2>/dev/null
  # Need a previous sample to compare against; first pass just records it.
  [ -z "$prev" ] && continue
  if [ "$cur" = "$prev" ]; then
    # Pane unchanged across the whole interval -> Claude is idle, not working.
    tmux set-option -w -t "$wid" @claude_state idle 2>/dev/null
    viewed=$(tmux display-message -t "$wid" -p '#{?#{&&:#{window_active},#{session_attached}},1,0}' 2>/dev/null)
    [ "$viewed" != "1" ] && tmux set-option -w -t "$wid" @claude_notify 1 2>/dev/null
    flipped=1
  fi
done <<< "$win_list"

[ -n "${flipped:-}" ] && tmux refresh-client -S 2>/dev/null   # redraw markers if any changed
exit 0
