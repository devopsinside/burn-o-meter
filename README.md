# burn-o-meter (One meter for every agent in both GUI and CLI)

**See what your AI coding agents really cost.** Tokens, spend, cache efficiency
and rate limits — all read from files already on your machine. No account, no
telemetry, nothing sent anywhere.

> **Status: alpha (v0.6.10).** The CLI and the macOS menu bar app both work end to
> end for Claude Code, Codex, OpenCode and Kimi Code. Built for macOS 14+, tested in
> CI on macOS 15 and 26; the CLI is portable but Windows and Linux are not yet verified.

## Install

### On a Mac — the menu bar app and the command line (recommended)

**One command installs everything:** the menu bar app, the `burn-o-meter` command,
background scanning, and starting at login. The meter appears in your menu bar as
soon as it finishes.

```bash
git clone https://github.com/devopsinside/burn-o-meter
cd burn-o-meter && ./install.sh
```

You need macOS 14+, Python 3.11+, Apple's developer tools
(`xcode-select --install` — full Xcode on macOS 27), and Homebrew, pipx or uv. Safe to
re-run; `./uninstall.sh` removes all of it (`--purge` deletes your data too), and
your agents' own logs are never touched either way.

<details>
<summary>Already have the command line tool? Add just the menu bar app</summary>

```bash
git clone https://github.com/devopsinside/burn-o-meter
cd burn-o-meter
macos/make-app.sh --install             # builds, installs to /Applications
open /Applications/burn-o-meter.app     # the meter glyph appears now

# so it comes back by itself after a reboot
/Applications/burn-o-meter.app/Contents/MacOS/burn-o-meter --enable-login-item
```

**Both of those last two lines matter.** macOS will not register a login item for an
app outside `/Applications`, which is what `--install` is for; and until you register
one, nothing starts the app at login. Skip either and the app works until your next
reboot, after which the icon is gone. The gear menu's **Launch at Login** does the
same as that final line.

</details>

### The command line only — no menu bar app

```bash
pipx install burn-o-meter          # or: uv tool install burn-o-meter
burn-o-meter scan                  # read your logs (first run takes ~150ms)
burn-o-meter today                 # what today cost, and where your limits stand
```

> **This installs no app.** `pipx`, `uv` and Homebrew install the
> command line tool only — nothing appears in your menu bar. For the app, use
> `./install.sh` above.

Homebrew works too, and pours a prebuilt bottle:

```bash
brew tap devopsinside/burn-o-meter https://github.com/devopsinside/burn-o-meter
brew install devopsinside/burn-o-meter/burn-o-meter
```

The app is built on your own Mac rather than downloaded because it is not yet
signed with an Apple Developer ID, and macOS trusts an app you compiled yourself.
There is deliberately no `curl | sh` one-liner either: cloning first means
`install.sh` is on your disk and readable before it runs.
[docs/install.md](docs/install.md) covers the rest — Homebrew tap trust, machines
without developer tools, and uninstalling.

`burn-o-meter` reads the logs your agents already write to disk and tells you what
they actually cost — tokens, dollars, cache efficiency, and how much of your rate
limit is gone — in your menu bar and on the command line.

```
$ burn-o-meter models --since 30d
Usage by model
  model             reqs      cost   share   cache hit   eff $/Mtok
  claude-opus-5      787  ~$129.33   56.4%       96.9%         1.01
  claude-opus-4-8    361   ~$63.27   36.7%       98.9%         0.71
  claude-fable-5      57   ~$11.88    6.9%       97.7%         2.03
                          ---------
  subtotal                ~$204.48   subscription — not billed per token
```

## What it looks like

<p align="center">
  <img src="docs/demo.gif" alt="The burn-o-meter menu bar popover: spend for the day, a per-hour chart, Claude and Codex rate limits with reset times, cache efficiency, and a per-model breakdown that expands to show projects." width="440">
</p>

The menu bar shows the number that matters at a glance; the popover has the rest.
Beside a rate-limit percentage, the spend is for that same window — `76%  ~$31.66`
is the five-hour window, not the day — and without one it is today's spend. Between
five-hour windows the weekly limit is shown instead, labelled `7d 42%`. The popover
shows the menu bar's figure again under the window's percentage, opens on today's
total, and hovering over the menu bar says which is which.
Every figure carries its provenance — `~` means API-equivalent rather than billed,
`exact` means the provider reported it, and a model with no known price shows `—`
rather than `$0.00`.

The CLI reports the same numbers:

```console
$ burn-o-meter today
Today
┏━━━━━━━━━━━━━━━┳━━━━━━┳━━━━━━━━━┳━━━━━━━┳━━━━━━━━┳━━━━━━━━━━━┳━━━━━━━━━━━━┓
┃ model         ┃ reqs ┃    cost ┃ share ┃ tokens ┃ cache hit ┃ eff $/Mtok ┃
┡━━━━━━━━━━━━━━━╇━━━━━━╇━━━━━━━━━╇━━━━━━━╇━━━━━━━━╇━━━━━━━━━━━╇━━━━━━━━━━━━┩
│ claude-opus-5 │  286 │ ~$68.88 │ 99.7% │  90.9M │     98.1% │       0.76 │
│ gpt-5.5       │    3 │  ~$0.17 │  0.3% │  56.4K │     55.9% │       3.09 │
└───────────────┴──────┴─────────┴───────┴────────┴───────────┴────────────┘

  ~$69.06 across 289 requests   subscription — not billed per token; this is
  API-equivalent value

  current 5h window  ~$18.14 over 69 requests · ~4h10m left
  1.8x your median window. Claude publishes no token limit for subscription
  plans and stores no quota locally, so this compares against your own history
  rather than inventing a percentage.

  codex primary  5% used of a 30-day window · plan go   exact (reported by Codex itself)
```

```console
$ burn-o-meter blocks
5-hour usage windows
┏━━━━━━━━━━━━━━┳━━━━━━┳━━━━━━━━┳━━━━━━━━━┳━━━━━━━━━━━━━━━━┳━━━━━━━━┓
┃ window start ┃ reqs ┃ tokens ┃    cost ┃ vs your median ┃ state  ┃
┡━━━━━━━━━━━━━━╇━━━━━━╇━━━━━━━━╇━━━━━━━━━╇━━━━━━━━━━━━━━━━╇━━━━━━━━┩
│ 08-21 00:02  │  248 │  40.0M │ ~$33.92 │           3.3x │ closed │
│ 08-21 13:49  │   84 │  28.2M │ ~$28.04 │           2.7x │ closed │
│ 08-21 18:58  │   61 │  31.6M │ ~$19.85 │           1.9x │ closed │
└──────────────┴──────┴────────┴─────────┴────────────────┴────────┘
```

## Why another usage tracker

**One meter for every agent.** Nobody runs just one — Claude Code here, Codex
there. Each vendor's dashboard sees only itself, so nothing answers "what is all of
this costing me?" burn-o-meter reads them into one ledger.

**A menu bar app and a CLI, showing the same numbers.** Glance at the menu bar for
spend and rate limits with their reset times, or run `burn-o-meter today`, `models`,
`daily` in a terminal and pipe `--json` anywhere.

**It measures the tool, not just the model.** Two tools running the same model bill
differently, because they cache and resend context differently.

**And it tells you the truth about what you owe.** Claude Max and ChatGPT plans
aren't billed per token, so "you spent $204" would be a lie. Subscription figures
are labelled API-equivalent. A model we have no price for shows `—`, never `$0.00`.

**The number that actually matters:** at a 97% cache-hit rate, list prices tell you
very little. Opus 5 lists at $5/Mtok input and lands near **$1/Mtok** all-in, so
`models` reports that effective rate per model alongside the list one.

Everything stays on your machine. No account, no telemetry, and no network traffic
unless you ask for it.

## Usage

```bash
burn-o-meter today                # today's cost, current window, rate limits
burn-o-meter models --since 30d   # per-model cost, cache hit rate, $/Mtok
burn-o-meter daily --since 14d    # per-day
burn-o-meter projects             # per-project
burn-o-meter blocks               # rolling 5-hour windows
burn-o-meter doctor               # what was detected, stored, and where prices came from
```

> **Tip:** `burnometer` is installed as an alias for every command, so
> `burnometer today` works too if you would rather skip the hyphens.

`--json` works on any report and carries the same rules: subtotals keyed by cost
basis with no fused total, `price_source` on every row, unpriced models listed
explicitly.

Everything is optional to configure. If you **pay per token against an API key**,
set `claude_code = "api"` in `~/.burn-o-meter/config.toml` so your spend is not
labelled API-equivalent — see [docs/configuration.md](docs/configuration.md) for
that, project-path privacy, custom rates and retention.

## Supported agents

| Agent | Tokens | Cost | Rate limits | Read from |
|---|:-:|:-:|:-:|---|
| **Claude Code** | ✅ | ✅ | via the rows below | `~/.claude/projects/*/*.jsonl`, and subagents' `*/*/subagents/agent-*.jsonl` |
| **Codex CLI** | ✅ | ✅ | **exact** — with reset time | `~/.codex/sessions/**/rollout-*.jsonl` |
| Claude (plan usage) | — | — | **exact** — 5-hour and weekly | `~/Library/Application Support/Claude/plan-usage-history.json` |
| Claude (live, via Claude Code) | — | — | **exact, live** — 5-hour and weekly, with reset time | Claude Code's status line, once `burn-o-meter statusline install` is run |
| **OpenCode** | ✅ | ✅ | — | `~/.local/share/opencode/opencode.db` |
| **Kimi Code** | ✅ | ✅ | — | `~/.kimi-code/sessions/*/*/agents/*/wire.jsonl` |

Claude Code's own transcripts carry no quota, so the 5-hour and weekly figures
come from two places, both Anthropic's own percentages rather than something we
derived, and both covering the whole account (the limit is shared with Claude
chat):

- **Claude Code's status line — live.** Claude Code receives the current figures
  on every response and hands them to its status line command. Run
  `burn-o-meter statusline install` once and that command is burn-o-meter: it
  keeps the two percentages and their reset times, discards the rest, and prints
  `5h 34% · 7d 15%` as your status line. An existing status line is kept and
  still shown. Remove it with `burn-o-meter statusline uninstall`.
- **The Claude desktop app's records — no setup, but not live.** The app records
  a sample only when it fetches one, so a reading can sit an hour or more behind
  while Claude Code works. Its **reset countdown** is derived from the series and
  marked `~`; none is claimed for the weekly cap.

The newest reading wins. Each carries its age, and the UI says so rather than
presenting an old number as current.

Agent data can be relocated (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`), and Claude Code
writes to `~/.claude` or `~/.config/claude` depending on install. Both are
checked; `burn-o-meter doctor` names the variable when a location is missing.

OpenCode routes to any provider, so that one adapter also covers DeepSeek, Kimi,
GLM, Qwen and MiniMax — whatever you point it at is measured the same way, and its
own per-session totals serve as an integrity check the way Codex's running total
does. It is also the only route to **local models**: Ollama does not persist token
usage at all, so local inference is measurable only through a harness that records
it.

Also relocatable via `OPENCODE_DATA`.

Kimi Code writes a wire log per session, and like OpenCode it can be pointed at any
provider — so it reaches both Moonshot's own models and anything you run locally.
Only its `usage.record` entries are billable: each turn also writes two
`token_counting` records restating the same figure, and adding those would roughly
double every number. Relocatable via `KIMI_CODE_HOME`.

**On the roadmap, in order:** Copilot CLI, then Amp, Droid, Goose and Kilo.

Each adapter is verified against real output from the tool before it ships, never
from documentation alone — Codex's per-turn accounting trap looked entirely
reasonable on paper. The contract is thin on purpose:
[docs/adding-an-agent.md](docs/adding-an-agent.md).

## Privacy and security

This tool reads conversation transcripts. It is built as though that matters.

- **Your prompts and completions are never read.** Adapters extract through a
  strict allowlist of numeric and metadata fields; message content is unreachable
  by construction. CI greps the entire output database, JSON and logs for planted
  canary strings on every commit.
- **Credentials are never opened.** `~/.codex/auth.json` lives inside a directory
  we scan. A filename deny-list, narrow globs, and symlink containment each
  independently prevent it.
- **No network unless you ask.** No telemetry, no analytics, no crash reporting,
  and nothing on a timer or at launch. Two requests exist in the whole codebase and
  both are manual: `burn-o-meter pricing refresh`, and **Check for Updates…** in the
  menu. Neither sends anything about you. The engine's test suite blocks sockets, so
  a green build is itself evidence.
- **No credentials, ever.** We do not read your Claude or OpenAI login, and we
  never will — Anthropic's terms prohibit automated access to their service using
  subscription credentials, and the cost of breaking that would land on your
  account, not ours.
- **Nothing leaves your machine.** There is no server. There is no account.

Run `burn-o-meter doctor --security` to audit these rather than trust them. Full
threat model: [SECURITY.md](SECURITY.md).

## More

- [FAQ and troubleshooting](docs/faq.md) — including what the desktop apps do and do not report
- [Installing in detail](docs/install.md) · [Configuration](docs/configuration.md)
- [Changelog](CHANGELOG.md) · [Roadmap](ROADMAP.md) · [Adding an agent](docs/adding-an-agent.md)
- [Contributing](CONTRIBUTING.md) · [Releasing](RELEASING.md)
- [Security](SECURITY.md) — threat model, guarantees, and how to report privately

## Development

```bash
python3 -m venv .venv
.venv/bin/pip install -e ".[dev]"
.venv/bin/pytest                  # the full suite, under a second
.venv/bin/ruff check src tests

swift build --package-path macos/burn-o-meter -c release
/Applications/burn-o-meter.app/Contents/MacOS/burn-o-meter --dump   # UI state as JSON
```

The `--dump` output must agree with `burn-o-meter today --json`; the app renders
numbers but never computes them, so a disagreement means something is wrong.

## Roadmap

Built one at a time, each verified against real output before it ships.
**Next up:** other providers through the agents we already support, then
OpenCode and Kimi Code — which reach DeepSeek, GLM, Qwen, MiniMax and local models in
a single adapter.

Full list, including what will *not* be built and why: **[ROADMAP.md](ROADMAP.md)**


## Who makes this

Built by **[DevOps Inside](https://github.com/devopsinside)** — more writing at
[devopsinside.com](https://devopsinside.com/).

## License

MIT — see [LICENSE](LICENSE). Bundled model pricing derives from
[models.dev](https://github.com/anomalyco/models.dev) (MIT); see [NOTICE](NOTICE).

No code is derived from other usage trackers. All log-format handling was written
from first-hand inspection of what Claude Code and the Codex CLI produce on disk.
