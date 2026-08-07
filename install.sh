#!/usr/bin/env bash
# install.sh — symlink tmux-claude-picker (and optionally the marker system)
# into place, then print the config you still have to merge by hand.
#
# Symlinks, not copies: `git pull` in this repo updates what you installed.
# Nothing here edits your tmux.conf or your Claude settings.json — those are
# yours, so the snippets are printed for you to paste.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${PREFIX:-$HOME/.local/bin}"
HOOKS_DIR="${CLAUDE_HOOKS_DIR:-$HOME/.claude/hooks}"
WITH_MARKERS=1
FORCE=0

RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; DIM=$'\033[2m'; RESET=$'\033[0m'
ok()   { printf "  ${GREEN}✓${RESET} %s\n" "$*"; }
skip() { printf "  ${YELLOW}·${RESET} %s\n" "$*"; }
err()  { printf "  ${RED}✗${RESET} %s\n" "$*"; }

usage() {
  cat <<EOF
Usage: ./install.sh [options]

  --picker-only        Install just the session picker, not the marker system.
                       (The picker works fine without markers — sessions simply
                       never light up.)
  --prefix DIR         Where to symlink executables. Default: \$HOME/.local/bin
  --hooks-dir DIR      Where to symlink the Claude hooks.
                       Default: \$HOME/.claude/hooks
  --force              Replace existing files at the target paths.
  -h, --help           Show this.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --picker-only) WITH_MARKERS=0 ;;
    --prefix)      PREFIX="${2:?--prefix needs a directory}"; shift ;;
    --hooks-dir)   HOOKS_DIR="${2:?--hooks-dir needs a directory}"; shift ;;
    --force)       FORCE=1 ;;
    -h|--help)     usage; exit 0 ;;
    *) err "unknown option: $1"; usage; exit 1 ;;
  esac
  shift
done

# link <source> <target>
link() {
  local src="$1" dst="$2" name
  name="$(basename "$dst")"
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    ok "$name (already linked)"
    return
  fi
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    if [ "$FORCE" -eq 1 ]; then
      rm -f "$dst"
    else
      skip "$name — $dst exists, left alone (use --force to replace)"
      return
    fi
  fi
  ln -s "$src" "$dst"
  ok "$name -> $dst"
}

# ── Dependencies ─────────────────────────────────────────────────────────────
printf "${YELLOW}Dependencies${RESET}\n"
if command -v tmux >/dev/null; then ok "tmux $(tmux -V | awk '{print $2}')"
else err "tmux not found — required"; exit 1; fi
command -v claude >/dev/null \
  && ok "claude CLI (AI summaries enabled)" \
  || skip "claude CLI not found — the picker works, summaries will be blank"
if command -v jq >/dev/null; then ok "jq (JSON parsing)"
elif command -v python3 >/dev/null; then ok "python3 (JSON parsing)"
else skip "neither jq nor python3 — falling back to bash JSON parsing"; fi
echo

# ── Executables ──────────────────────────────────────────────────────────────
printf "${YELLOW}Executables -> %s${RESET}\n" "$PREFIX"
mkdir -p "$PREFIX"
link "$REPO/bin/tmux-claude-picker" "$PREFIX/tmux-claude-picker"
if [ "$WITH_MARKERS" -eq 1 ]; then
  # tmux-session-list.sh resolves its own directory through one symlink level,
  # so it finds tmux-reconcile-state.sh back in the repo without linking it.
  link "$REPO/markers/tmux-session-list.sh"   "$PREFIX/tmux-session-list.sh"
  link "$REPO/markers/tmux-switch-session.sh" "$PREFIX/tmux-switch-session.sh"
fi
case ":$PATH:" in
  *":$PREFIX:"*) ;;
  *) printf "  ${YELLOW}!${RESET} %s is not on your PATH — add it, or use absolute paths in tmux.conf\n" "$PREFIX" ;;
esac
echo

# ── Claude hooks ─────────────────────────────────────────────────────────────
if [ "$WITH_MARKERS" -eq 1 ]; then
  printf "${YELLOW}Claude hooks -> %s${RESET}\n" "$HOOKS_DIR"
  mkdir -p "$HOOKS_DIR"
  for h in prompt-submit-hook.sh stop-hook.sh notification-hook.sh window-focus.sh; do
    link "$REPO/markers/$h" "$HOOKS_DIR/$h"
  done
  echo
fi

# ── What's left for you ──────────────────────────────────────────────────────
printf "${YELLOW}Still to do by hand${RESET}\n"
printf "${DIM}(these are your config files, so this script won't touch them)${RESET}\n\n"

printf "1. Add to ~/.tmux.conf:\n\n"
cat <<EOF
   bind s display-popup -E -w 90% -h 90% "$PREFIX/tmux-claude-picker"
EOF
if [ "$WITH_MARKERS" -eq 1 ]; then
cat <<EOF
   set-window-option -g window-status-format '#{?#{==:#{@claude_state},working},·,#{?#{==:#{@claude_notify},1},✳,}}#W'
   set-window-option -g window-status-current-format '#W'
   set -g status-left '#($PREFIX/tmux-session-list.sh)#[fg=white]║ '
   set -g status-left-length 80
   set -g status-interval 15
   set-hook -g client-session-changed 'run-shell "$HOOKS_DIR/window-focus.sh #{pane_id}"'
   set-hook -g after-select-window     'run-shell "$HOOKS_DIR/window-focus.sh #{pane_id}"'
EOF
fi
printf "\n   then: tmux source-file ~/.tmux.conf\n\n"

if [ "$WITH_MARKERS" -eq 1 ]; then
  printf "2. Merge the hooks block from examples/claude-settings.json into\n"
  printf "   ~/.claude/settings.json (append to existing arrays, don't replace).\n\n"
  printf "3. Verify:  ./test/test-markers.sh\n\n"
fi

ok "done"
