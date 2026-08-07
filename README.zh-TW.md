# tmux-claude-picker

互動式 tmux session picker，附即時 AI 摘要；外加一套選用的標記系統，讓你一眼看
出跨所有 session 中，哪些 Claude Code window 正在**執行中**、哪些**跑完了／需要
你處理**、哪些**你已經看過**。

English: [README.md](README.md)

> 非官方專案，與 Anthropic 無關。

---

## 這在解什麼問題

當你有十幾個 tmux session 各自跑著 Claude Code，`tmux ls` 完全幫不上忙——你看不
出哪個 agent 還在做事、哪個十分鐘前就跑完了、哪個卡在權限確認等你。於是只能一個
一個切過去看。

這個專案用兩塊獨立的東西解決它：

**1. Picker**（`bin/tmux-claude-picker`）— 一個彈出視窗，列出每個 session 並附上
一行 AI 摘要說明裡面正在幹嘛，可以直接 attach、改名（可用 AI 建議的名字）、砍
掉、或開新的。

**2. 標記系統**（`markers/`）— 三個 Claude Code hook 加上一個 reconciler，追蹤
per-window 狀態，並在 tab 條、狀態列、picker 三個地方顯示成 `·` / `✳`。

兩者可以拆開。Picker 自己就能用——沒裝標記系統的話，只是 session 不會亮燈而已。
只想要 picker 的話用 `./install.sh --picker-only`。

---

## 需求

| | |
|---|---|
| 必要 | `tmux`、`bash` 3.2+（macOS 內建的就可以） |
| 選用 | `claude` CLI — AI 摘要用。沒有的話其他功能照常 |
| 選用 | `jq` 或 `python3` — JSON 解析；沒有也有純 bash fallback |
| 標記系統 | Claude Code，且能在 `settings.json` 註冊 hook |
| 測試 | `python3`（用來 attach 一個 pty client） |

macOS 與 Linux 都測過。

---

## 安裝

```sh
git clone https://github.com/roylou/tmux-claude-picker.git
cd tmux-claude-picker
./install.sh                # 或 ./install.sh --picker-only
```

`install.sh` 用 symlink（不是複製，所以之後 `git pull` 就等於更新）：

```
$PREFIX/tmux-claude-picker        -> bin/tmux-claude-picker
$PREFIX/tmux-session-list.sh      -> markers/tmux-session-list.sh
$PREFIX/tmux-switch-session.sh    -> markers/tmux-switch-session.sh
~/.claude/hooks/prompt-submit-hook.sh -> markers/prompt-submit-hook.sh
~/.claude/hooks/stop-hook.sh          -> markers/stop-hook.sh
~/.claude/hooks/notification-hook.sh  -> markers/notification-hook.sh
~/.claude/hooks/window-focus.sh       -> markers/window-focus.sh
```

`$PREFIX` 預設 `~/.local/bin`，可用 `--prefix DIR` 改。目標已存在的檔案會跳過不
動，除非加 `--force`。

它**不會**去改你的 `tmux.conf` 或 Claude `settings.json`——只會把該貼的設定連同
實際路徑印出來給你。同樣的片段也放在 [`examples/`](examples/)。

接著：

```sh
tmux source-file ~/.tmux.conf
./test/test-markers.sh       # 驗證
```

移除：刪掉那些 symlink、拿掉貼進去的設定即可。磁碟上剩下的只有
`~/.cache/tmux-claude-picker/` 這個快取目錄。

---

## Picker

綁成彈出視窗（`install.sh` 會把這行印給你）：

```tmux
bind s display-popup -E -w 90% -h 90% "tmux-claude-picker"
```

或讓 SSH 登入時自動啟動，遠端連進來就直接是選單：

```sh
[[ -z "$TMUX" && -n "$SSH_CONNECTION" ]] && exec tmux-claude-picker
```

### 按鍵

| 按鍵 | 動作 |
|---|---|
| `j` / `k` / `↑` / `↓` | 移動（會繞回） |
| `g` / `G` | 跳到第一個 / 最後一個 |
| `Enter` | Attach（同時清掉該 session 的未讀旗標） |
| `r` | 改名——提示空白時直接按 `Enter` 就採用 AI 建議的名字 |
| `d` / `x` | 砍掉 session（會先確認） |
| `n` | 開新 session |
| `R` | 重新抓所有 AI 摘要 |
| `l` / `Ctrl-L` | 重新載入 session 列表 |
| `Esc` | 離開 |

### 設定

| 變數 | 預設 | 意義 |
|---|---|---|
| `TCP_MODEL` | `haiku` | 摘要用的模型 |
| `TCP_CAPTURE_LINES` | `150` | 每個 session 捕捉幾行 pane |
| `TCP_PREVIEW_LINES` | `20` | 預覽區顯示幾行 |
| `TCP_CACHE_TTL` | `3600` | 摘要快取秒數 |
| `TCP_DEBUG` | 未設 | 設成 `1` 會寫 log 到 `$CACHE_DIR/picker.log` |

摘要快取在 `~/.cache/tmux-claude-picker/`（會尊重 `XDG_CACHE_HOME`），所以 TTL
內重開 picker 幾乎零成本。抓取是 detach + 分批 + 限流跑的，foreground 永遠不會被
它 block；來不及跑完的摘要會寫進快取，下次開就有。

### 花費與隱私

每產生一次摘要，會把該 session 捕捉到的 pane 內容（預設 150 行）送給 `claude`
CLI，也就是會離開你的機器。預設用 `haiku` 且快取一小時，所以持續成本很低——但如
果你的 pane 內容不該送到模型 API，就別裝 `claude` CLI，或別用這個功能。

---

## 標記系統

三個顯示面、同一套語意，**不使用顏色**，所以不受配色主題影響：

| 標記 | 意義 |
|---|---|
| `·` | 該 window 的 Claude 執行中 |
| `✳` | 跑完了（或需要你），而且你還沒看 |
| *(無)* | 已讀的閒置，或沒有活著的 Claude |

1. **tab 條** — 標記顯示在該 window 的 tab 前面。
2. **狀態列** — 每個執行中的 window 一個 `·`、每個未讀的一個 `✳`，統計所有
   session。
3. **Picker** — 每個 session 最多一顆燈。

核心原則：**標記只服務「你沒在看」的 window。** 你螢幕上正在看的那個永遠不顯示
標記——你都看得到它在幹嘛了。

### 狀態模型

狀態存在**每個 window 各自的 tmux option** 裡，所以一個 session 開很多 Claude
window 時每個都獨立追蹤。Window option 會在 window 關閉時自動消失，不會留下死
session 的殘留狀態。

| option | 值 | 意義 |
|---|---|---|
| `@claude_state` | `working` / `idle` | 這個 window 的 Claude 在不在跑 |
| `@claude_notify` | `1` / 未設 | 跑完或需要注意，且尚未被看過 |
| `@claude_hash` | pane checksum | reconciler 的基準值（內部用） |

### 渲染

標記**不會寫進 window 名稱**。tmux 每次畫狀態列時即時從 option 算出來：

```
window-status-format          (你沒在看的 window):
  if   @claude_state == working -> "·" + #W
  elif @claude_notify == 1      -> "✳" + #W
  else                          ->        #W

window-status-current-format  (你正在看的那格): #W    ← 永遠無標記
```

`working` 優先於 `notify`，所以重新開始執行會蓋掉殘留的 `✳`。因為是即時算的，
所以沒有「需要重繪」這回事，也不會有過時的標記——hook 設好 option，下次畫就對
了。**viewed 抑制也因此是免費的**：你正在看的那格本來就用 `current-format` 畫，
而那個 format 裡根本沒有標記。

### 事件流程

```
UserPromptSubmit  -> prompt-submit-hook.sh  -> state=working            (·)
Stop              -> stop-hook.sh           -> state=idle  (+notify)    (✳)
Notification      -> notification-hook.sh   -> state=idle  (+notify)    (✳)
focus 某個 window -> window-focus.sh         -> 清掉它的 notify（你看過了）
每約 15 秒         -> tmux-session-list.sh   -> tmux-reconcile-state.sh
每次畫狀態列      -> window-status-format    -> 即時把 option 變成 ·/✳
```

### Picker 什麼時候亮燈

每個 session 最多一顆：

```
if   alive 且 notify==1  ->  ✳     執行完且未讀
elif alive 且 working    ->  ·     執行中
else                     ->  空白
```

`alive` 的條件：聚合後 state 非空**或** `notify==1`，**且**該 session 有非 shell
的前景程序（真的有 Claude 在跑）。聚合會略過你正在看的 window。

所以一個 session **不亮燈**的情況是：

1. 沒有活著的 Claude，只有 shell。
2. 它唯一的 Claude window 就是你正在看的那個。
3. Claude 剛啟動、還沒送過任何 prompt。
4. Claude 已執行完且已讀。
5. 狀態有殘留但 Claude 已結束 → picker 順手清掉殘留 option。

**並非每個 session 都會有燈**，這是刻意的。

### 為什麼需要 reconciler

有些情況 `Stop` 不會為一個 window 最後的狀態觸發，那它就會永遠卡在 `·`：

- **被 kill／crash 的 Claude**：非正常結束，不會有 `Stop`（e2e 探針已驗證）。
- **`/loop` 的長命 session**：等待下一輪時的 turn 生命週期不一定乾淨地發出
  `Stop`。

所以不能完全信任 hook。而且**單看畫面內容無法區分 working 與 idle**——一個正在
跑*工具*的 session，看起來跟停在 prompt 的 idle session 一模一樣。但有一個可靠訊
號：

> 正在生成或跑工具的 Claude，畫面**每秒都在更新**（spinner／計時器）。閒置、停
> 在 prompt 的 Claude 則是**逐字不變**。

所以 reconciler 把每個 `working` window 的畫面 checksum 存進 `@claude_hash`；若
一個狀態間隔（約 15 秒）後 checksum 沒變，代表這段時間畫面全程靜止 → 它其實
idle → 翻成 `idle` + `✳`。它由狀態列的渲染觸發，背景執行且自我節流，永遠不會卡
住畫面。

代價：被 reconciler 修正的 window 最多需要一到兩個間隔才會翻成 `✳`；hook 驅動的
轉換仍是即時。已知邊界：停在**權限提示**的 window 是靜止的 → 會被翻成 `✳`——這
是預期的，它確實需要你。

### `CLAUDE_MARKER_SKIP`

每個 hook 開頭都會在 `CLAUDE_MARKER_SKIP` 有值時直接跳出。如果你有任何東西會從
hook 裡面 spawn 一個 nested `claude -p`（自動命名、摘要之類），那個子行程會繼承
`TMUX_PANE`，否則就會把它被 spawn 出來的那個 pane 重新蓋章——把剛變成 `✳` 的
window 又改回 `·`。請在那類 helper 的環境裡設 `CLAUDE_MARKER_SKIP=1`。

---

## 測試

**`test/test-markers.sh`** — 24 項斷言，快、確定性、不啟動 Claude。捏造 tmux 狀
態直接呼叫腳本，並用 `marker_of()` helper 對著**畫面上看得到的標記**（`·` /
`✳` / 無）做斷言——那個 helper 鏡像 tmux 自己的 format 規則，所以測試不綁內部
option 名稱，之後改變狀態表示法也不會壞。測試會 attach 一個背景 pty client 讓
`session_attached=1`，好測 viewed 分支。Reconciler 是用 scoped 參數只掃測試
session，不會碰到你真正的 window。

```sh
./test/test-markers.sh        # 需要 python3
```

**`test/probe-claude-hooks.sh`** — 8 項斷言，對真的 `claude --model haiku` 跑。涵
蓋 happy path（送 prompt → `working` → `Stop` → `✳` 且持久）與 kill path（中途
kill → 沒有 `Stop` → reconciler 收尾）。需要 hook 已經安裝並註冊好，會花一點
haiku 用量，約 1–2 分鐘。

```sh
./test/probe-claude-hooks.sh
```

每個 hook 在環境變數 `CLAUDE_HOOK_TRACE` 指向某檔時會記一行「時間／事件／pane／
state」，探針跑完會把 trace 印出來；未設時零開銷。當初就是它抓到那個
nested `claude -p` 遞迴，才有了 `CLAUDE_MARKER_SKIP`。

### 這兩支釘住的不變量

- tab 上的標記恰好是 `·`、`✳`、或空（三選一）。
- 你正在看的 window（active **且** attached）不顯示標記，不論狀態。
- `working` 與 focus 都會清掉 `@claude_notify`；`Stop` / `Notification` 只在
  **非** viewed 時才設 `@claude_notify`。
- 狀態列與 picker 的計數排除你正在看的 window。
- `working` window 畫面靜止一個間隔 → 翻成 `idle` + `✳`；畫面有變 → 維持
  `working`。
- 同一 session 多個 Claude window 各自獨立；關窗不留孤兒狀態。

---

## 說明

Picker 的實作註解是繁體中文，對外介面（檔頭說明、help、README）是英文。歡迎 PR
翻譯內部註解。

## 授權

MIT — 見 [LICENSE](LICENSE)。
