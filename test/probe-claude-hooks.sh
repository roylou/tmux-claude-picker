#!/bin/bash
# probe-claude-hooks.sh — launch REAL Claude Code and observe how its hooks fire.
#
# Doubles as (1) an e2e test of the happy path and (2) a behavior record that
# answers "does Stop always fire?". Standard depth:
#   - short prompt        → expect UserPromptSubmit(working) then Stop(idle/✳)
#   - kill mid-task       → Stop never fires (state stuck working) → reconciler recovers
# The Claude-side hook firings are captured via CLAUDE_HOOK_TRACE and printed.
#
# Requires the hooks to be INSTALLED (registered in your Claude settings.json) —
# it launches a real `claude` and watches what your installed hooks do.
#
# Costs a little Claude (haiku) usage and ~1-2 min. Run:  ./probe-claude-hooks.sh
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../markers" && pwd)"
S=__probe_claude__
TRACE="${TMPDIR:-/tmp}/claude-hook-trace.$$.log"
TIMEOUT=60

RED='\033[31m'; GREEN='\033[32m'; YELLOW='\033[33m'; DIM='\033[2m'; RESET='\033[0m'
PASS=0; FAIL=0
pass() { printf "${GREEN}  PASS${RESET} %s\n" "$1"; PASS=$((PASS+1)); }
fail() { printf "${RED}  FAIL${RESET} %s — %s\n" "$1" "$2"; FAIL=$((FAIL+1)); }
assert_eq() { [[ "$2" == "$3" ]] && pass "$1" || fail "$1" "got [$2] expected [$3]"; }
assert_in() { local l="$1" a="$2"; shift 2; for v in "$@"; do [[ "$a" == "$v" ]] && { pass "$l"; return; }; done; fail "$l" "got [$a] expected one of: $*"; }

WIN=""   # set after launch
state()  { tmux show-options -wqv -t "$WIN" @claude_state  2>/dev/null; }
notify() { tmux show-options -wqv -t "$WIN" @claude_notify 2>/dev/null; }
marker() {  # what the tab strip shows: ·/✳/empty (live from window-status-format)
  local v; v=$(tmux display-message -t "$WIN" -p '#{?#{&&:#{window_active},#{session_attached}},1,0}' 2>/dev/null)
  [ "$v" = 1 ] && { echo; return; }
  tmux display-message -t "$WIN" -p '#{?#{==:#{@claude_state},working},·,#{?#{==:#{@claude_notify},1},✳,}}'
}

# wait_for <timeout> <desc> <expr...>
wait_for() {
  local t="$1" desc="$2"; shift 2; local e=0
  printf "${DIM}  wait: %s (≤%ds)${RESET}" "$desc" "$t"
  while (( e < t )); do eval "$@" 2>/dev/null && { printf " ${GREEN}ok %ds${RESET}\n" "$e"; return 0; }; sleep 1; e=$((e+1)); done
  printf " ${RED}timeout${RESET}\n"; return 1
}

cleanup() { tmux kill-session -t "$S" 2>/dev/null || true; rm -f "$TRACE"; }
trap cleanup EXIT
command -v claude >/dev/null || { printf "${RED}claude CLI not found${RESET}\n"; exit 1; }

launch_claude() {   # starts claude in the test pane with hook tracing on
  tmux send-keys -t "$S" "CLAUDE_HOOK_TRACE=$TRACE claude --model haiku" Enter
  wait_for "$TIMEOUT" "Claude starts" \
    "tmux capture-pane -t '$S' -p | grep -qiE '(haiku|claude|❯|>)'" && sleep 2
}

kill_claude() {     # hard-kill the claude child of the pane shell (no graceful Stop)
  local sp cp
  sp=$(tmux display-message -t "$WIN" -p '#{pane_pid}' 2>/dev/null)
  cp=$(pgrep -P "$sp" 2>/dev/null | head -1)
  [ -n "$cp" ] && kill -9 "$cp" 2>/dev/null
  echo "$cp"
}
reset_win() { for o in @claude_state @claude_notify @claude_hash; do tmux set-option -wu -t "$WIN" "$o" 2>/dev/null; done; }

printf "${YELLOW}Setting up detached test session (viewed=0 so ✳ is set)...${RESET}\n"
cleanup
tmux new-session -d -s "$S" -x 120 -y 40
WIN=$(tmux list-windows -t "$S" -F '#{window_id}' | head -1)
sleep 1
: > "$TRACE"

# ── 1. Short prompt: working → Stop fires → idle + ✳ ─────────────────────────
# Asserted via the trace (an append-only history), so a fast follow-up event
# can't race the assertion out from under us.
printf "${YELLOW}[1] short prompt — happy path (does Stop fire?)${RESET}\n"
: > "$TRACE"
if launch_claude; then
  tmux send-keys -t "$S" 'reply with just the word pong' Enter
  if wait_for "$TIMEOUT" "UserPromptSubmit → working" 'grep -q "UserPromptSubmit pane=.* state=working" "'"$TRACE"'"'; then
    pass "UserPromptSubmit fired → working"
  else
    fail "UserPromptSubmit" "no working trace; state=[$(state)]"
  fi
  if wait_for "$TIMEOUT" "Stop fires (idle+notify)" 'grep -q "Stop .*state=idle notify=1" "'"$TRACE"'"'; then
    pass "Stop fired → idle + notify=1"
    sleep 1
    assert_eq "after Stop → marker ✳ (not viewed)" "$(marker)" "✳"
  else
    fail "Stop fires" "no Stop in trace; state=[$(state)]"
  fi
  kill_claude >/dev/null; sleep 2
else
  fail "launch" "Claude did not start"
fi
echo

# ── 2. Kill mid-task: Stop never fires → stuck working → reconciler recovers ──
printf "${YELLOW}[2] kill mid-task — Stop never fires${RESET}\n"
reset_win
: > "$TRACE"
if launch_claude; then
  # a long generation task → wide window to kill while genuinely working
  tmux send-keys -t "$S" 'write a detailed 400-word essay about the history of tea' Enter
  if wait_for "$TIMEOUT" "task running → working" 'grep -q "UserPromptSubmit pane=.* state=working" "'"$TRACE"'"'; then
    cpid=$(kill_claude)              # kill ASAP, while still generating
    [ -n "$cpid" ] && pass "killed claude pid $cpid mid-task" || fail "kill" "no claude child found"
    sleep 3                          # let the pane settle to a static shell prompt
    assert_eq "after kill → state stuck working (no Stop)" "$(state)" "working"
    if grep -q "Stop " "$TRACE"; then fail "no Stop after kill" "a Stop was traced"; else pass "no Stop fired after kill (confirms hooks can't catch kills)"; fi
    # reconciler should detect the now-static pane and recover it
    "$DIR/tmux-reconcile-state.sh" 0 "$S"; sleep 1.5
    "$DIR/tmux-reconcile-state.sh" 0 "$S"
    assert_eq "reconciler recovers → idle" "$(state)" "idle"
    assert_eq "reconciler recovers → ✳"   "$(marker)" "✳"
  else
    fail "task start" "never went working"
  fi
else
  fail "launch (2)" "Claude did not start"
fi
echo

# ── Behavior record ──────────────────────────────────────────────────────────
printf "${YELLOW}[trace] Claude hook firings captured this run${RESET}\n"
if [ -s "$TRACE" ]; then sed 's/^/  /' "$TRACE"; else printf "${DIM}  (no hook firings recorded)${RESET}\n"; fi
echo

printf "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
if [ "$FAIL" -eq 0 ]; then printf "${GREEN}All %d passed${RESET}\n" "$PASS"
else printf "${RED}%d failed${RESET}, ${GREEN}%d passed${RESET}\n" "$FAIL" "$PASS"; fi
exit "$FAIL"
