#!/bin/bash
# test-markers.sh — fast, deterministic tests for the tmux Claude marker system.
#
# Does NOT launch Claude. It fabricates tmux state (window options, pane content)
# and invokes the scripts directly, then asserts on the OBSERVABLE marker via
# marker_of() — not on internal option names — so these tests survive a change in
# how state is stored/rendered.
#
# A throwaway tmux session is created and a background pty client is attached to
# it, so that `session_attached` is 1 and we can exercise the "viewed" branch.
#
# Run:  ./test-markers.sh        (needs python3 for the pty attach)
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../markers" && pwd)"
S=__test_markers__

RED='\033[31m'; GREEN='\033[32m'; YELLOW='\033[33m'; DIM='\033[2m'; RESET='\033[0m'
PASS=0; FAIL=0; ATTACH_PID=""

pass() { printf "${GREEN}  PASS${RESET} %s\n" "$1"; PASS=$((PASS+1)); }
fail() { printf "${RED}  FAIL${RESET} %s — %s\n" "$1" "$2"; FAIL=$((FAIL+1)); }
assert_eq() { [[ "$2" == "$3" ]] && pass "$1" || fail "$1" "got [$2] expected [$3]"; }

# Observable marker for a window: ·, ✳, or empty — what the tab strip shows.
# Mirrors tmux rendering: the current window of an attached session uses
# window-status-current-format (#W, no marker); every other window uses
# window-status-format (the ·/✳ conditional). So this is the single source of
# truth the tests assert against, independent of how state is stored.
marker_of() {
  local win="$1" viewed
  viewed=$(tmux display-message -t "$win" -p '#{?#{&&:#{window_active},#{session_attached}},1,0}' 2>/dev/null)
  [ "$viewed" = 1 ] && { printf ''; return; }
  tmux display-message -t "$win" -p '#{?#{==:#{@claude_state},working},·,#{?#{==:#{@claude_notify},1},✳,}}'
}

viewed_of(){ tmux display-message -t "$1" -p '#{?#{&&:#{window_active},#{session_attached}},1,0}' 2>/dev/null; }
new_win()  { tmux new-window -d -t "$S" -n "$1" -P -F '#{window_id}'; }   # -d: stays non-active
clear_opts(){ for o in @claude_state @claude_notify @claude_hash; do tmux set-option -wu -t "$1" "$o" 2>/dev/null; done; }
dots()  { "$DIR/tmux-session-list.sh" | grep -o '·' | wc -l | tr -d ' '; }
stars() { "$DIR/tmux-session-list.sh" | grep -o '✳' | wc -l | tr -d ' '; }

setup() {
  tmux kill-session -t "$S" 2>/dev/null || true
  tmux new-session -d -s "$S" -x 100 -y 30
  # Attach a real (pty) client so session_attached=1 → "viewed" is testable.
  python3 -c 'import pty;pty.spawn(["tmux","attach-session","-t","'"$S"'"])' >/dev/null 2>&1 &
  ATTACH_PID=$!
  disown "$ATTACH_PID" 2>/dev/null || true   # silence job-control "Terminated" notice
  sleep 1
  [ "$(tmux display-message -t "$S:0" -p '#{session_attached}')" = "1" ] \
    || printf "${YELLOW}  warn: session not attached; viewed tests may be unreliable${RESET}\n"
}
teardown() {
  [ -n "$ATTACH_PID" ] && kill "$ATTACH_PID" 2>/dev/null
  tmux kill-session -t "$S" 2>/dev/null || true
}
trap teardown EXIT

command -v python3 >/dev/null || { printf "${RED}python3 required for pty attach${RESET}\n"; exit 1; }
printf "${YELLOW}Setting up attached test session...${RESET}\n"
setup

# ── A. window-state rendering (non-viewed) ───────────────────────────────────
printf "${YELLOW}[A] render: state → marker (non-viewed)${RESET}\n"
A=$(new_win wa)
tmux set-option -w -t "$A" @claude_state working
assert_eq "working → ·" "$(marker_of "$A")" "·"
tmux set-option -w -t "$A" @claude_state idle; tmux set-option -w -t "$A" @claude_notify 1
assert_eq "idle+notify → ✳" "$(marker_of "$A")" "✳"
clear_opts "$A"
assert_eq "no state → no marker" "$(marker_of "$A")" ""
# working takes priority over a stale notify
tmux set-option -w -t "$A" @claude_state working; tmux set-option -w -t "$A" @claude_notify 1
assert_eq "working+notify → · (working wins)" "$(marker_of "$A")" "·"
echo

# ── B. viewed suppression ────────────────────────────────────────────────────
printf "${YELLOW}[B] viewed window shows no marker${RESET}\n"
B=$(new_win wb)
tmux set-option -w -t "$B" @claude_state working
tmux select-window -t "$B"; sleep 0.3          # make it active (+attached ⇒ viewed)
assert_eq "precondition viewed=1" "$(viewed_of "$B")" "1"
assert_eq "viewed + working → no marker" "$(marker_of "$B")" ""
tmux set-option -w -t "$B" @claude_state idle; tmux set-option -w -t "$B" @claude_notify 1
assert_eq "viewed + notify → no marker" "$(marker_of "$B")" ""
tmux select-window -t "$S:0"; sleep 0.3        # un-view it
assert_eq "un-viewed → marker reappears (✳)" "$(marker_of "$B")" "✳"
echo

# ── C. focus clears attention ────────────────────────────────────────────────
printf "${YELLOW}[C] window-focus.sh clears ✳${RESET}\n"
C=$(new_win wc)
tmux set-option -w -t "$C" @claude_state idle; tmux set-option -w -t "$C" @claude_notify 1
assert_eq "precondition ✳" "$(marker_of "$C")" "✳"
"$DIR/window-focus.sh" "$C"                    # simulate after-select-window
assert_eq "focus → @claude_notify cleared" "$(tmux show-options -wqv -t "$C" @claude_notify)" ""
assert_eq "focus → marker gone" "$(marker_of "$C")" ""
echo

# ── D. status-left counts (delta, current window excluded) ───────────────────
printf "${YELLOW}[D] tmux-session-list.sh counts${RESET}\n"
D=$(new_win wd)
d0=$(dots); s0=$(stars)
tmux set-option -w -t "$D" @claude_state working
assert_eq "working window adds one ·" "$(( $(dots) - d0 ))" "1"
d1=$(dots); s1=$(stars)
tmux set-option -w -t "$D" @claude_state idle; tmux set-option -w -t "$D" @claude_notify 1
assert_eq "switch to notify: · −1" "$(( $(dots) - d1 ))" "-1"
assert_eq "switch to notify: ✳ +1" "$(( $(stars) - s1 ))" "1"
# Note: "exclude the window you're viewing" depends on the rendering client's
# context (#{window_id} resolved per-client), so it can't be asserted by invoking
# the script headlessly — it's covered by the e2e/manual path instead.
echo

# ── E. reconciler: static working → ✳ ; changing working → stays ─────────────
# Use explicit static / changing command panes (a bare shell prompt may carry a
# live clock and look "changing"; a real idle Claude pane is byte-static).
printf "${YELLOW}[E] reconciler (scoped to test session)${RESET}\n"
E=$(tmux new-window -d -t "$S" -n we -P -F '#{window_id}' 'clear; printf STATIC-PANE; sleep 600')
sleep 0.3
tmux set-option -w -t "$E" @claude_state working
"$DIR/tmux-reconcile-state.sh" 0 "$S"; sleep 1   # pass 1: record hash (pane static)
"$DIR/tmux-reconcile-state.sh" 0 "$S"            # pass 2: unchanged → flip
assert_eq "static working → idle" "$(tmux show-options -wqv -t "$E" @claude_state)" "idle"
assert_eq "static working → ✳" "$(marker_of "$E")" "✳"

F=$(tmux new-window -d -t "$S" -n wf -P -F '#{window_id}' 'while :; do date +%s.%N; sleep 0.2; done')
sleep 0.3
tmux set-option -w -t "$F" @claude_state working
"$DIR/tmux-reconcile-state.sh" 0 "$S"; sleep 1   # record
"$DIR/tmux-reconcile-state.sh" 0 "$S"            # pane keeps changing → must NOT flip
assert_eq "changing working → stays working" "$(tmux show-options -wqv -t "$F" @claude_state)" "working"
echo

# ── F. multiple windows track independently ──────────────────────────────────
printf "${YELLOW}[F] per-window independence${RESET}\n"
G=$(new_win wg); H=$(new_win wh)
tmux set-option -w -t "$G" @claude_state working
tmux set-option -w -t "$H" @claude_state idle; tmux set-option -w -t "$H" @claude_notify 1
assert_eq "window G independent (·)" "$(marker_of "$G")" "·"
assert_eq "window H independent (✳)" "$(marker_of "$H")" "✳"
echo

# ── G. hooks set the options they claim to ───────────────────────────────────
printf "${YELLOW}[G] hook scripts${RESET}\n"
I=$(new_win wi)
tmux set-option -w -t "$I" @claude_notify 1                  # stale unread
TMUX_PANE="$I" "$DIR/prompt-submit-hook.sh"
assert_eq "UserPromptSubmit → ·" "$(marker_of "$I")" "·"
assert_eq "UserPromptSubmit clears notify" "$(tmux show-options -wqv -t "$I" @claude_notify)" ""
TMUX_PANE="$I" "$DIR/stop-hook.sh" < /dev/null
assert_eq "Stop → ✳ (not viewed)" "$(marker_of "$I")" "✳"
J=$(new_win wj)
TMUX_PANE="$J" "$DIR/notification-hook.sh"
assert_eq "Notification → ✳ (not viewed)" "$(marker_of "$J")" "✳"
K=$(new_win wk)
tmux set-option -w -t "$K" @claude_state working
CLAUDE_MARKER_SKIP=1 TMUX_PANE="$K" "$DIR/stop-hook.sh" < /dev/null
assert_eq "CLAUDE_MARKER_SKIP → hook is a no-op" "$(tmux show-options -wqv -t "$K" @claude_state)" "working"
echo

# ── Summary ──────────────────────────────────────────────────────────────────
printf "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
if [ "$FAIL" -eq 0 ]; then printf "${GREEN}All %d passed${RESET}\n" "$PASS"
else printf "${RED}%d failed${RESET}, ${GREEN}%d passed${RESET}\n" "$FAIL" "$PASS"; fi
exit "$FAIL"
