# tmux-claude-picker

An interactive tmux session picker with live AI summaries, plus an optional
marker system that shows — at a glance, across every session — which of your
Claude Code windows are **still working**, which are **done and unread**, and
which you've **already seen**.

繁體中文說明：[README.zh-TW.md](README.zh-TW.md)

> Unofficial. Not affiliated with or endorsed by Anthropic.

---

## The problem

Once you have a dozen tmux sessions each running Claude Code, `tmux ls` tells
you nothing useful. You can't see which agent is mid-task, which one finished
ten minutes ago, or which one is sitting at a permission prompt waiting for you.
So you cycle through sessions by hand.

This fixes that with two independent pieces:

**1. The picker** (`bin/tmux-claude-picker`) — a popup that lists every session
with a one-line AI summary of what's happening in it, and lets you attach,
rename (with an AI-suggested name), kill, or create sessions.

**2. The marker system** (`markers/`) — three Claude Code hooks plus a
reconciler that track per-window state and surface it as a `·` / `✳` marker in
your tab strip, your status line, and the picker.

They're separable. The picker works on its own — without the markers, sessions
just never light up. Install with `--picker-only` if that's all you want.

---

## Requirements

| | |
|---|---|
| Required | `tmux`, `bash` 3.2+ (macOS's system bash is fine) |
| Optional | `claude` CLI — for AI summaries. Without it, everything else still works |
| Optional | `jq` or `python3` — JSON parsing; there's a pure-bash fallback |
| For markers | Claude Code, with hooks you can register in `settings.json` |
| For the test suite | `python3` (used to attach a pty client) |

Tested on macOS and Linux.

---

## Install

```sh
git clone https://github.com/roylou/tmux-claude-picker.git
cd tmux-claude-picker
./install.sh                # or: ./install.sh --picker-only
```

`install.sh` symlinks (never copies — so `git pull` updates your install):

```
$PREFIX/tmux-claude-picker        -> bin/tmux-claude-picker
$PREFIX/tmux-session-list.sh      -> markers/tmux-session-list.sh
$PREFIX/tmux-switch-session.sh    -> markers/tmux-switch-session.sh
~/.claude/hooks/prompt-submit-hook.sh -> markers/prompt-submit-hook.sh
~/.claude/hooks/stop-hook.sh          -> markers/stop-hook.sh
~/.claude/hooks/notification-hook.sh  -> markers/notification-hook.sh
~/.claude/hooks/window-focus.sh       -> markers/window-focus.sh
```

`$PREFIX` defaults to `~/.local/bin`; override with `--prefix DIR`. Existing
files are left alone unless you pass `--force`.

It will **not** edit your `tmux.conf` or your Claude `settings.json` — it prints
what to paste, with your real paths filled in. The same snippets live in
[`examples/`](examples/).

Then:

```sh
tmux source-file ~/.tmux.conf
./test/test-markers.sh       # verify
```

To uninstall: delete those symlinks and remove the config you pasted. The only
other thing on disk is the cache at `~/.cache/tmux-claude-picker/`.

---

## The picker

Bind it to a popup (`install.sh` prints this line for you):

```tmux
bind s display-popup -E -w 90% -h 90% "tmux-claude-picker"
```

Or auto-start it on SSH login, so remote logins land in a session chooser:

```sh
[[ -z "$TMUX" && -n "$SSH_CONNECTION" ]] && exec tmux-claude-picker
```

### Keys

| Key | Action |
|---|---|
| `j` / `k` / `↑` / `↓` | Move (wraps) |
| `g` / `G` | First / last session |
| `Enter` | Attach (and clear that session's unread flags) |
| `r` | Rename — `Enter` on an empty prompt accepts the AI-suggested name |
| `d` / `x` | Kill session (confirms first) |
| `n` | New session |
| `R` | Re-fetch all AI summaries |
| `l` / `Ctrl-L` | Reload the session list |
| `Esc` | Quit |

### Configuration

| Variable | Default | Meaning |
|---|---|---|
| `TCP_MODEL` | `haiku` | Model used for summaries |
| `TCP_CAPTURE_LINES` | `150` | Pane lines captured per session |
| `TCP_PREVIEW_LINES` | `20` | Pane lines shown in the preview area |
| `TCP_CACHE_TTL` | `3600` | Summary cache lifetime, seconds |
| `TCP_DEBUG` | unset | Set to `1` to log to `$CACHE_DIR/picker.log` |

Summaries are cached under `~/.cache/tmux-claude-picker/` (honours
`XDG_CACHE_HOME`), so reopening the picker within the TTL costs nothing.
Fetches run detached, batched, and rate-limited — the popup never blocks on
them, and a summary that isn't ready yet lands in the cache for next time.

### Cost and privacy

Each summary sends that session's captured pane text (default 150 lines) to the
`claude` CLI, which means it leaves your machine. It runs on `haiku` by default
and is cached for an hour, so the ongoing cost is small — but if your panes
contain anything that must not be sent to a model API, don't install the
`claude` CLI, or don't use this.

---

## The marker system

Three places, one vocabulary — no colour is used, so it survives any theme:

| Marker | Meaning |
|---|---|
| `·` | Claude is working in that window |
| `✳` | Claude finished (or wants you) and you haven't looked yet |
| *(nothing)* | Idle and already seen, or no live Claude |

1. **Tab strip** — the marker is prefixed to each window's tab.
2. **Status line** — one `·` per working window and one `✳` per unread window,
   totalled across every session.
3. **Picker** — at most one lamp per session.

The governing rule: **markers only describe windows you are not looking at.**
The window on your screen never shows one — you can already see what it's doing.

### State model

State lives in per-window tmux options, so a session with several Claude windows
tracks each one independently. Window options vanish when the window closes, so
dead sessions can't leave residue.

| Option | Values | Meaning |
|---|---|---|
| `@claude_state` | `working` / `idle` | Is that window's Claude running |
| `@claude_notify` | `1` / unset | Finished or wants attention, and unread |
| `@claude_hash` | pane checksum | Reconciler baseline (internal) |

### Rendering

Markers are **never written into window names**. tmux computes them live from
the options every time it draws the status line:

```
window-status-format          (any window you're not on):
  if   @claude_state == working -> "·" + #W
  elif @claude_notify == 1      -> "✳" + #W
  else                          ->        #W

window-status-current-format  (the window you're on): #W    <- never marked
```

`working` beats `notify`, so starting a new turn clears a stale `✳`. Because
rendering is live there is no "redraw" step and no stale markers — a hook sets
an option, and the next draw is correct. It also makes viewed-suppression free:
the window you're on is drawn by `current-format`, which has no marker in it.

### Event flow

```
UserPromptSubmit  -> prompt-submit-hook.sh  -> state=working            (·)
Stop              -> stop-hook.sh           -> state=idle  (+notify)    (✳)
Notification      -> notification-hook.sh   -> state=idle  (+notify)    (✳)
focus a window    -> window-focus.sh        -> clear its notify — you've seen it
every ~15s        -> tmux-session-list.sh   -> tmux-reconcile-state.sh
every draw        -> window-status-format   -> options become ·/✳ live
```

### When the picker lights a session

At most one lamp per session:

```
if   alive && notify==1  ->  ✳     done, unread
elif alive && working    ->  ·     working
else                     ->  blank
```

`alive` means the aggregate state is non-empty **or** `notify==1`, **and** the
session has a non-shell foreground process (a Claude really is running). The
aggregate skips the window you're looking at.

So a session shows **no lamp** when:

1. There's no live Claude — just a shell.
2. Its only Claude window is the one you're looking at.
3. Claude just started and hasn't been given a prompt yet.
4. Claude finished and you've already read it.
5. State is stale but Claude is gone — the picker clears the leftover options
   on the spot.

Not every session gets a marker. That's the point.

### Why a reconciler

`Stop` doesn't always fire for a window's final state, which would strand it on
`·` forever:

- **Killed or crashed Claude** — no clean exit, so no `Stop`. Verified by the
  e2e probe.
- **Long-lived `/loop` sessions** — the turn lifecycle between iterations
  doesn't reliably emit `Stop`.

So the hooks can't be fully trusted. And you can't tell `working` from `idle` by
looking at pane *content*: a session running a tool looks exactly like one
sitting at its prompt. But there is one reliable signal:

> A Claude that is generating or running a tool **repaints its pane every
> second** (spinner, elapsed timer). An idle Claude at its prompt is
> byte-for-byte **static**.

The reconciler checksums each `working` pane into `@claude_hash`. If the
checksum hasn't moved one status-interval later (~15s), that pane was static the
whole time, so it's really idle — flip it to `idle` + `✳`. It's driven from the
status-line renderer, backgrounded and self-throttled so it never blocks a draw.

The cost: a window recovered this way takes one or two intervals to turn `✳`.
Hook-driven transitions stay instant. A known edge case: a window parked on a
permission prompt is static, so it reconciles to `✳` — which is correct, it does
want you.

### `CLAUDE_MARKER_SKIP`

Every hook bails out immediately if `CLAUDE_MARKER_SKIP` is set. If you have
anything that spawns a nested `claude -p` from inside a hook (an auto-namer, a
summarizer), that child inherits `TMUX_PANE` and will otherwise re-stamp the
pane it was spawned from — flipping a just-finished `✳` back to `·`. Set
`CLAUDE_MARKER_SKIP=1` in the environment of any such helper.

---

## Tests

**`test/test-markers.sh`** — 24 assertions, fast, deterministic, no Claude
launched. It fabricates tmux state and calls the scripts directly, asserting on
the *observable marker* (`·` / `✳` / nothing) via a `marker_of()` helper that
mirrors tmux's own format rules — so the tests don't encode internal option
names and survive a change of representation. A background pty client is
attached to the throwaway test session so `session_attached=1` and the viewed
branch is exercised. The reconciler is invoked scoped to the test session, so
it never touches your real windows.

```sh
./test/test-markers.sh        # needs python3
```

**`test/probe-claude-hooks.sh`** — 8 assertions against a real `claude --model
haiku`. Covers the happy path (prompt → `working` → `Stop` → a `✳` that
persists) and the kill path (killed mid-task → no `Stop` → reconciler recovers
it). Requires the hooks to already be installed and registered, costs a little
haiku usage, and takes 1–2 minutes.

```sh
./test/probe-claude-hooks.sh
```

Every hook appends a `time / event / pane / state` line when
`CLAUDE_HOOK_TRACE` points at a file, and the probe prints the trace at the end.
Unset, it costs nothing. This is what caught the nested-`claude -p` recursion
that `CLAUDE_MARKER_SKIP` now guards against.

### Invariants these pin down

- A tab marker is exactly one of `·`, `✳`, or nothing.
- The window you're looking at (active **and** attached) never shows a marker.
- `working` and focus both clear `@claude_notify`; `Stop` / `Notification` set
  it only when the window is *not* being viewed.
- Status-line and picker counts exclude the window you're on.
- A `working` window whose pane is static for one interval reconciles to `idle`
  + `✳`; one that keeps changing stays `working`.
- Multiple Claude windows in one session track independently, and closing a
  window leaves no orphan state.

---

## Notes

The picker's implementation comments are in Traditional Chinese; its public
interface (header docs, help text, this README) is in English. PRs translating
the internals are welcome.

## License

MIT — see [LICENSE](LICENSE).
