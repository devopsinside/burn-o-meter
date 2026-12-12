# FAQ

### Does it track the Claude and ChatGPT desktop apps, or only the CLIs?

Mostly the CLIs, and the reason is the same for both apps.

| Surface | What you get |
|---|---|
| Claude Code (CLI) | Everything — tokens, cost, per-model, cache |
| Codex (CLI) | Everything, plus exact quota from its own logs |
| Claude desktop app | Quota only — no tokens, no cost |
| ChatGPT desktop app | Nothing |

The **Claude desktop app** does contribute something real: the 5-hour and 7-day
percentages come from a file it writes, and those are plan-wide, so chats you have
in the app already move that bar. But each sample records only a timestamp and two
percentages — there is no per-surface split, so burn-o-meter cannot tell you how
much of your window went to app chats versus Claude Code, and will not guess. No
tokens are recorded either, which is why app usage never appears as dollars.

The **ChatGPT desktop app** stores conversations as opaque files and nothing that
looks like usage, quota or billing. The only ways to get numbers out would be to
read conversation contents — which burn-o-meter refuses to do, see
[SECURITY.md](../SECURITY.md) — or to call an account API with your login, which the
providers' terms do not allow. So it reports nothing rather than guessing.

The pattern: burn-o-meter measures agents that write their own token accounting to
disk. Coding CLIs do; chat GUIs do not.

### Can it measure local models?

Yes, through Codex, OpenCode, Kimi Code or Claude Code. Ollama and the others report token counts per
request and then discard them — nothing is written to disk, and there is no history
endpoint to ask — so a local model is measurable only through a harness that records
it.

One thing to know before comparing the numbers to what you typed: Ollama truncates a
prompt larger than `num_ctx` and reports the tokens it actually *processed*. Around
8,000 tokens against the default 4,096-token window are reported as 2,050. The figure
is honest — it is what the model read — but the overflow was silently dropped, and no
agent can report what its provider never told it. Raise `num_ctx` if you need the
whole prompt to reach the model.

```bash
brew install ollama && brew services start ollama
ollama pull qwen3:0.6b
```

Then add it to `~/.config/opencode/opencode.jsonc`:

```json
{
  "provider": {
    "ollama": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Ollama (local)",
      "options": { "baseURL": "http://localhost:11434/v1" },
      "models": { "qwen3:0.6b": {} }
    }
  }
}
```

Run anything with `opencode run --model ollama/qwen3:0.6b …` and `burn-o-meter scan`
picks it up. Tokens are counted exactly as for a hosted model; cost shows as `—`,
because no one is charging you per token.

**Codex** needs no configuration: `codex exec --oss --local-provider ollama -m
qwen3:0.6b …` records which provider served the session, so its turns are marked
*not metered* just like OpenCode's.

**Claude Code** can be pointed at Ollama too (`ANTHROPIC_BASE_URL=http://localhost:11434`),
and its tokens are counted exactly — they reconcile with Claude Code's own
per-model totals. But its transcript does not say which server answered, so
burn-o-meter cannot tell a local `qwen3:0.6b` from a hosted model it has no rate
for, and shows it as *unpriced*. It will not guess. Say so once, in
`~/.burn-o-meter/pricing.toml`, and it becomes *not metered*:

```toml
[models."qwen3:0.6b"]
input = 0
output = 0
```

then `burn-o-meter reprice`.

### A provider I do not use is showing up. Why?

It is only listed if it left evidence on disk. A quota card appears when that
provider's own logs contained a rate-limit reading, and a model row appears when
its logs contained token usage — so a tool you never installed cannot appear at
all. If Codex is showing, its logs exist and were read; `burn-o-meter models` will
show what it actually consumed.

# Troubleshooting

`burn-o-meter doctor` answers most of it. It prints where the data lives, which
agents were found, how many files were read, which models had no price, and where
every price came from — without printing anything from your conversations.

| Symptom | Likely cause and fix |
| --- | --- |
| `command not found` | The install did not put it on PATH. A virtualenv only does that while activated — see [installing](install.md#the-cli). |
| `no agent logs found` | Logs are somewhere non-default. Set `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `OPENCODE_DATA` or `KIMI_CODE_HOME` and re-run `doctor` — it names the variable for whichever provider is missing. |
| CLI numbers look frozen | Nothing is scanning in the background. `burn-o-meter agent status`, then `agent install` if it is not loaded. The menu bar app does not need this — it scans for itself every minute. |
| Menu bar shows `—` | Nothing has been spent since your midnight and there is no current rate-limit reading — a quiet morning looks like this. If you *have* used an agent today, run `burn-o-meter scan` then `burn-o-meter today`: the CLI and the menu bar read the same numbers, so if `today` shows spend and the menu bar does not, that is a bug worth reporting. |
| Menu bar icon missing after a reboot | Almost always this: nothing is starting the app. macOS only registers a login item for an app in `/Applications`, so one built in place never comes back. Fix both at once with `macos/make-app.sh --install`, then `/Applications/burn-o-meter.app/Contents/MacOS/burn-o-meter --enable-login-item`. |
| Menu bar icon keeps disappearing, though the app is running | macOS ran out of room in the menu bar. It never removes an icon or tells the app — on a MacBook it keeps placing icons *under the notch*, where nothing is drawn, and how much room there is changes with the frontmost app's menus and with which display's menu bar is active, so the icon comes and goes. burn-o-meter notices when it is out of sight, and `burn-o-meter doctor` says how often it happened. It does not shrink itself to fit: that was tried, and on a crowded bar it made macOS draw the title over the icons beside it. The lasting fix is position: **⌘-drag the icon toward the right of the menu bar**, next to Control Center, where macOS hides items last — it now stays where you put it across restarts. Removing icons you do not need, or **Menu Bar Shows → Icon Only**, frees room too. |
| Not sure which of those it is | `pgrep -f burn-o-meter.app` — no output means the app is not running, so it is the first row. |
| A model shows `—` for cost | Genuinely unpriced. `doctor` lists these; burn-o-meter will not invent a rate or fall back to `$0.00`. |
| Menu bar spend is not today's spend | It is not meant to be, while a percentage is shown. The two figures describe the same window: `76%  ~$31.66` is 76% of the five-hour limit used and ~$31.66 of usage on this Mac inside that window. Until 0.6.9 the spend was the day's, which went wrong whenever a window began before midnight. The popover opens on the day (its headline, chart and model rows); the window's figure is under its percentage in **Rate limits**, as `~$31.66 · 106 requests from this Mac in this window`, and hovering over the menu bar lists both. The percentage covers your whole account — Claude chat, other machines and other macOS users included — while the spend counts only this machine's agents, so a high percentage beside a small spend usually means the rest was used elsewhere. |
| Menu bar shows `7d 42%` | No five-hour window is open — the last one reset and nothing has been used since — so the menu bar shows your weekly limit instead, and `7d` says so. It switches back to the five-hour figure on your next request. Up to 0.6.9 the label was missing, so the weekly reading looked like the five-hour one, with a week's spend beside it (`42% ~$123`) while the popover said nothing had been used today. **Percentage and Spend** now shows `7d 42%  ~$123`; **Percentage and Spend (Compact)** shows `7d 42%`, leaving the week's spend out so the title stays narrow enough for a notched menu bar. The week's spend is in the popover's **weekly** row and in the hover text. |
| "This window" disagreed with Claude's reset time | Up to 0.6.9 the popover's **This window** card, and the `current 5h window` line of `burn-o-meter today`, used a window inferred from your transcripts: it opens at the first request after a five-hour gap, which can be minutes away from where Claude's own window opened. The card could say `~13m left` beside `resets in ~7m`, and count different requests. While Claude has reported its five-hour window, both now use exactly that window. The inferred one is used only when there is no such report. |
| Menu bar % has turned red | That window is at 90% or more of its limit — the same colour, at the same threshold, as its row in the popover. Measured on real usage, 90% flagged every window that went on to run out, about a quarter of an hour ahead (which is as early as the source allows; see docs/design-budgets-and-alerts.md). Turn it off under **Menu Bar Shows → Colour the Limit at 90%**. |
| `make-app.sh` fails with *plugin for module 'SwiftUIMacros' not found* | The build is using the Command Line Tools, which lack SwiftUI's macros on macOS 27. Run `sudo xcode-select -s /Applications/Xcode.app` then `sudo xcodebuild -license accept`. The script prints this too. |
| Claude % froze, or vanished, while the Claude app is running | Since an October 2026 update the Claude desktop app polls your usage only if its menu bar icon was opened within the last few hours (a limit Anthropic sets remotely), so its record can stop at the moment it launched. `burn-o-meter doctor` shows it as **silent since …**. Click the Claude app's menu bar icon to restart its polling, or — better — run `burn-o-meter statusline install`, which takes the figure from Claude Code on every turn instead. |
| Menu bar % stays put while Claude Code's cost climbs | The percentage was coming from the Claude desktop app's samples, which it writes only when it fetches one — a window can read 0% for an hour while Claude Code works through it. Run `burn-o-meter statusline install` once: Claude Code then hands burn-o-meter the service's own figure on every turn, and the newest reading wins. `burn-o-meter statusline status` shows when it last reported. |
| Menu bar % differs from the Claude app | Both are right, at different moments. Without the status line hook, burn-o-meter reads the samples the Claude app writes to disk, so ours is the newest *sample* and theirs is *now*. With it (`burn-o-meter statusline install`), ours is as of your last Claude Code turn. The popover shows each reading's age either way. |
| Popover looks cut off | Run `--probe-popover` (below). It prints the size the popover actually became, the height its content needs, and the ceiling for your display — please include that in a report. |

Two commands worth knowing:

```bash
burn-o-meter doctor --security      # every file read, every network egress point
/Applications/burn-o-meter.app/Contents/MacOS/burn-o-meter --help          # every option
/Applications/burn-o-meter.app/Contents/MacOS/burn-o-meter --dump          # what the UI sees, as JSON
/Applications/burn-o-meter.app/Contents/MacOS/burn-o-meter --check-layout  # layout fits on 5 display sizes
/Applications/burn-o-meter.app/Contents/MacOS/burn-o-meter --probe-popover # shows the popover once, reports its real size
```

`--check-layout` measures the view against five representative displays, from an
11-inch Air up to a 27-inch external, so a layout that only fits a big screen fails
in CI rather than on someone's laptop. `--probe-popover` opens the real popover for
a moment and reports what it actually became — the two answer different questions,
and a bug report is far easier to act on with both.

Nothing here is destructive. If you want a clean slate, `rm -rf ~/.burn-o-meter`
loses nothing permanently — a rescan rebuilds it from your agents' own logs.

# Reporting a bug

Before anything else, `./install.sh` is safe to re-run and fixes most setup problems
in one step — it re-checks every part of the install rather than assuming.

Open an issue: **[github.com/devopsinside/burn-o-meter/issues](https://github.com/devopsinside/burn-o-meter/issues)**

Please paste the output of:

```bash
burn-o-meter doctor
burn-o-meter --version && sw_vers -productVersion
```

`doctor` is written to be safe to share — it reports counts, paths of directories
(not files), price sources and versions, never prompt or completion text. Still,
read it before pasting: if your project names are sensitive, set
`project_paths = "hash"` under `[privacy]` in `~/.burn-o-meter/config.toml` and
re-run, and they become stable but unreadable identifiers.

**Never paste a raw agent log.** Those contain your prompts, and often secrets
that were pasted into them. burn-o-meter never reads their content and neither
should an issue thread.

If a number looks wrong, that is the most valuable kind of report — say which
number, what you expected, and what `doctor` shows. Accuracy is the whole point of
this tool, so a disagreement with your bill is a bug worth chasing.

For anything security-related, do not open a public issue — see
[SECURITY.md](../SECURITY.md) for private disclosure.
