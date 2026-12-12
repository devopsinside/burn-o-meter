# Changelog

Notable changes per release. Dates are the release date; the format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[semantic versioning](https://semver.org/spec/v2.0.0.html) with the caveat that
this is alpha software and the `0.x` line may still move things.

Findings are recorded with the evidence that produced them, because a number
without provenance is the thing this project exists to avoid.

## [0.6.10] — 2026-12-13

### Fixed

- **The menu bar's figure could not be found in the popover.** The bar pairs the
  five-hour percentage with that window's spend (`28% ~$11`), while the popover
  opens on today's total (`~$58.17`), and the window's figure appeared nowhere in
  it. Each rate-limit row now shows what this Mac spent inside that window, and
  hovering over the menu bar says what each figure covers.
- **Between five-hour windows the menu bar showed the weekly limit unlabelled.**
  At 02:43, with no window open, it read `42% ~$123`: the weekly percentage and
  a week's spend, looking like the five-hour figure, above a popover saying
  nothing had been used that day. A window longer than five hours is now
  labelled (`7d 42%`), and the compact style leaves its spend out to stay within
  its width; the week's spend is in the popover and the hover text.
- **"This window" counted a different window from Claude's.** The popover card
  and the `current 5h window` line of `burn-o-meter today` used a window inferred
  from the transcripts, which can open minutes away from Claude's own: it read
  `~13m left` beside `resets in ~7m`, over different requests. While Claude has
  reported its five-hour window, both use that window exactly.
- **The snapshot's `sparkline` listed a day twice** when the day had any unpriced
  usage, the second time at `$0`. It now has one entry per day, and a day with
  nothing priced is `null`, never `0`.
- **`macos/make-app.sh --install` left the menu bar empty after an upgrade.** It
  quit the running app to replace it and never started the new one, so the icon
  stayed gone until the next login. A copy that was running is now restarted.

## [0.6.9] — 2026-11-11

### Fixed

- **The spend in the menu bar described a different span from the percentage
  beside it.** The percentage is the rate-limit window; the spend was the day's,
  since midnight. Whenever a window began before midnight the pair was false: at
  01:57 the title read "76% ~$2.9" while that five-hour window held $31.66 of
  usage. Each quota reading now carries the spend inside its own window, and the
  title shows that beside the percentage — today's spend only when no percentage
  is shown. The percentage covers the whole account; the spend counts this
  machine's agents. The end-to-end menu bar check now asserts the pairing, and
  fails against 0.6.8 in every zone it runs.
- **Claude Haiku 5.5, Sonnet 5.5 and Fable 5.2 were unpriced**, leaving their
  usage out of every total. The packaged rates are regenerated, and each of the
  three was checked against Anthropic's pricing page, with their 1-hour
  cache-write rates added to the overlay.
- **Haiku 5.5's long-prompt rates were dropped.** It costs five times as much once
  a prompt passes 100,000 tokens (cache reads and writes included), and models.dev
  publishes that only as a `tiers` list, which the refresh did not read. Every step
  of such a list is now kept — some models have three — and the highest one a
  prompt exceeds applies.
- **Stored usage kept the rates it was read with.** A model unpriced at scan time
  stayed unpriced after its rate shipped, unless someone ran `reprice`. A scan now
  notices when the rates or billing settings change and reprices the store once.
- **A reseller's rate could replace a model maker's own.** When several vendors
  list the same model name, the price refresh kept whichever came last;
  minimax-m3 had taken a reseller's rate. The model's maker now wins.

## [0.6.8] — 2026-10-28

### Fixed

- **Other icons were drawn over the menu bar title.** 0.6.7 dropped to the glyph
  alone whenever macOS hid the item, and restored the title on every app switch.
  macOS widened the item to the right, over icons it had already packed into the
  space the glyph had freed, then pushed it back under the notch — the app's own
  log shows it flipping every few seconds, and a screenshot shows two other icons
  across "100% ~$302". The automatic shrinking is gone; hidden spells are still
  logged and reported by `doctor`.
- **The title was re-applied every two seconds even when unchanged**, each time an
  invitation to lay the menu bar out again. It is now set only when it changes.
- **The item's width changes as rarely as the text allows.** It grows at once,
  since the text must fit, and shrinks only once a narrower title has lasted ten
  minutes, so a percentage falling at a window reset does not reshuffle the bar.
  Checked on a real menu bar with the new `--probe-width` (84 → 118 → held at 118;
  the old behaviour sprang back to 84), which also runs in CI.

## [0.6.7] — 2026-10-19

### Fixed

- **The menu bar icon kept disappearing.** On a MacBook, macOS places menu bar
  icons that do not fit *under the notch*, where nothing is drawn — the app keeps
  running and its window still reports itself visible, so it looks like a crash.
  The room changes with the frontmost app's menus and with which display's menu
  bar is active, so the icon came and went. The app now checks where it actually
  is on every poll (under or left of the notch, or past a display's edge), drops to
  the glyph alone when the full title does not fit, and tries the full title again
  when you switch apps or displays. Verified on a real menu bar: an over-wide title
  placed 415pt past the display edge was detected, and the 34pt glyph that
  replaced it was back on screen.
- **A position you dragged the icon to was forgotten on every launch.** The status
  item had no autosave name, so macOS returned it to the leftmost spot — the first
  one hidden. ⌘-dragging it toward Control Center now sticks.
- **`--probe-menubar` changed your menu bar style and left it changed.** It wrote
  each style to the preference to measure it; it now restores yours.

- **The smoke test could pass a real credential leak.** Its privacy checks piped
  `strings` into `grep -q` under `pipefail`; grep exiting at its first match made
  the pipeline fail with SIGPIPE, which the `if` read as "nothing found". Shown
  with a key-shaped string at the start of a 4 MB file: reported clean. Every
  script now captures, then matches, and a test rejects the pattern anywhere.

### Added

- **`scripts/hook-e2e.sh`**, now in the repository and in CI: the status line hook
  installed into a real settings file, run through the exact command Claude Code
  runs, then uninstalled; subagent and local-model accounting; and the snapshot
  the menu bar reads. It refuses to report a pass unless every check ran.
- **`doctor` says when macOS has been hiding the icon**, from a short log the app
  keeps of the transitions (positions and display widths only), and how to stop it.
- **`--probe-fit`** forces an over-wide title on the real menu bar and reports
  whether the app detected it and whether the glyph then fit.

- **`doctor` called a stopped source "ready".** The Claude desktop app changed in
  October 2026: it now fetches your usage at launch and keeps polling only if its
  menu bar icon was opened within a server-set number of hours. On the machine
  this was found on, its record stopped at the app's launch and stayed silent for
  six days, while `doctor` reported it ready and the Claude percentage froze.
  `doctor` now shows **silent since …** for a plan-usage file with no sample in
  two hours, and says how to resume it.

## [0.6.6] — 2026-10-02

### Fixed

- **"Today" began at UTC midnight, so the menu bar could show nothing.** Every
  day boundary — today, yesterday, this month, the daily report and the hourly
  chart — was cut in UTC. In India that put midnight at 05:30: usage at 01:21 was
  filed under yesterday, and at 13:30 the menu bar showed `—` for a day with real
  usage. The hourly chart's bars were labelled in UTC too, five and a half hours
  off. All of them now follow your own time zone, including on clock-change days.
- **A few cents of spend showed as `$0.0`.** The compact menu bar title rounded to
  one decimal, so a light day read as nothing spent. Amounts under a dollar keep
  their cents, and anything above zero that would still round to zero shows as
  `<$0.01`.
- **The menu bar app could lose its engine on `brew upgrade`.** The app runs the
  engine with a GUI app's minimal PATH, so the engine recorded its own Homebrew
  Cellar path — one naming a version `brew upgrade` deletes. It now records the
  stable `/opt/homebrew/bin` path, as it already did from a terminal.

### Added

- **Tests that run the engine in other time zones**, and CI runs the whole suite
  under Asia/Kolkata and Pacific/Kiritimati as well as UTC — the one zone where
  this bug could not show.
- **`scripts/menubar-e2e.sh`**: a transcript on disk, a real scan and the title
  the compiled app computes, in four zones and both title styles. It runs in CI
  against every build, and fails on 0.6.5. The smoke test now also checks that
  "today" starts at the machine's own midnight.

### Changed

- **The README leads with the install that gives you the menu bar app.** It now
  opens with `./install.sh` — app, command line, background scanning and login
  item in one command — and puts `pipx install burn-o-meter` second, labelled as
  the command line only. A reader who took the one-liner and waited for a menu bar
  icon that could never appear was the likeliest first experience.

### Fixed

- **`install.sh` told you to look for 🔥 in the menu bar.** The status item has
  shown the meter-and-flame glyph since 0.6.2, so the one thing it said to look for
  was not there.

## [0.6.5] — 2026-09-29

### Added

- **On PyPI.** `pipx install burn-o-meter` (or `uv tool install burn-o-meter`) is
  now the whole install for the CLI, needing neither git nor a compiler. Published
  through Trusted Publishing — PyPI trusts this repository's workflow directly, so
  no upload token exists — and the files on PyPI are the ones attached to the
  GitHub release, not a separate build. PyPI gets a short project page of its own,
  because the README's relative links and images all break there.

### Fixed

- **`statusline install` said it took effect only in new Claude Code sessions.**
  Running sessions pick it up on their next turn, as observed twice while
  releasing 0.6.4; the message now says so.

## [0.6.4] — 2026-09-29

### Added

- **Claude's rate-limit percentage, live from Claude Code.** Claude Code receives
  the service's own 5-hour and weekly figures on every response and passes them to
  its status line command; `burn-o-meter statusline install` makes that command
  burn-o-meter, which keeps the two percentages and their reset times, discards the
  rest of the payload (working directory, transcript path, session id), and prints
  `5h 43% · 7d 19%` as the status line. An existing status line is kept and still
  shown; `uninstall` restores it, and so does `./uninstall.sh`, so removing
  burn-o-meter never leaves Claude Code calling a deleted binary. Opt-in:
  `./install.sh` suggests it rather than editing Claude Code's settings for you.
  The reset time is the service's own rather than derived. Found because the menu bar read **0%** on a window Claude Code had taken
  to **43%**: the desktop app's last sample predated the window, and it wrote no
  other for over half an hour.
- **`today` shows Claude's percentage**, with its age and reset time, alongside
  Codex's. It had shown only Codex's, and told Claude users no quota was stored.

### Fixed

- **Subagent usage was never counted.** Claude Code writes a subagent's turns to
  `<session>/subagents/agent-<id>.jsonl`, not to the session's transcript — none of
  their messages appear in the parent file — and the adapter read only the latter.
  Found by comparing stored totals against Claude Code's own per-session figures.
  The pattern names the transcript exactly, so the `.meta.json`, tool output and
  notes beside it stay unread.
- **…and a subagent message kept its first, partial copy.** Unlike a session's
  transcript, a subagent's is written while a message streams, so the first copy
  carries a fraction of the output: across real sessions, 49 output tokens in
  first copies against 17,686 in the finished ones. The copy with the most output
  now wins, within a scan and across scans, and a later copy with less never
  lowers a stored figure.
- **Codex pointed at a local model was reported as unpriced.** Codex records who
  served a session (`model_provider`) and the adapter did not read it, so a model
  on Ollama or LM Studio said "rate unknown" where the truth is "no rate exists".
  It is now *not metered*, like the same model through OpenCode or Kimi Code.
  Verified by running Codex 0.156 against Ollama; sessions already scanned are
  re-read once on upgrade and corrected in place.
- **Any unrecognised option started a second copy of the app.** The app treated
  a flag it did not know as no flag at all, so `burn-o-meter.app/…/burn-o-meter
  --help` put a second meter in the menu bar and never returned. `--help` now
  lists the options, and an unknown one exits with an error.
- **A reset time was claimed for a window nobody had opened.** With the five-hour
  figure at 0%, the gap between two idle desktop samples was taken for first use,
  and a reset five hours after it was reported for a window that did not exist.
  A 0% reading now carries no reset time.
- **`python -m burnometer` did not run**, though the engine records it as the
  fallback way to invoke itself when no `burnometer` executable is on the PATH.

## [0.6.3] — 2026-09-24

### Added

- **The menu bar warns before a limit runs out.** The rate-limit reading turns the
  nearly-exhausted colour at 90% — the colour, and the threshold, its row in the
  popover already used, now read from one constant so the two cannot disagree. On by
  default: a colour needs no permission and cannot interrupt, so there is nothing to
  opt into; *Menu Bar Shows → Colour the Limit at 90%* turns it off. Only the
  percentage is coloured, never the spend beside it.

  90% was measured, not chosen. Against a month of real plan-usage history it
  flagged every window that went on to run out, with the fewest false alarms of the
  rules tried — including one projecting "will this run out before the reset?",
  which did no better. No rule can warn more than about fifteen minutes ahead,
  because Claude records usage only that often. See
  [docs/design-budgets-and-alerts.md](docs/design-budgets-and-alerts.md).
- `macos/make-app.sh` recognises the failure you get building on macOS 27 with only
  the Command Line Tools selected — SwiftUI's macros ship only with Xcode — and
  prints the two commands that fix it, instead of a wall of compiler errors.

- A check that every Claude cache-read rate matches one of Anthropic's published
  multipliers — 0.1×, 0.05× on Opus 5.5, 0.025× on Fable and Mythos 5.1. Cache reads
  are most of a Claude Code bill at a 97–99% hit rate, and until now nothing
  checked them: the overlay check covered writes only.
- The packaged snapshot carries 329 models, up from 287.

### Fixed

- **Claude Opus 5.5 was unpriced.** Five turns on its first day showed as an em
  dash, and every subsequent one would have. It is now priced exactly as Anthropic
  publishes it — $4 input, $5 / $8 for 5-minute / 1-hour cache writes, $0.20 cache
  reads, $20 output — as is Claude Fable 5.1. Opus 5.5's cache-read rate is 0.05×
  input rather than the usual 0.1×, which looked enough like a data error that it
  was checked against Anthropic's own page before being trusted. It is not one:
  Anthropic states it in a footnote. All twelve current Claude models now match
  that page exactly, cache reads included.
- **An upgrade shipping fresher rates did not reach anyone who had ever refreshed.**
  A usable refreshed snapshot won simply by existing, so a release adding a model
  changed nothing on a machine that had run `pricing refresh`: its older file,
  lacking the model, kept shadowing the new one. Found on the machine this was
  fixed on, where it would have left Opus 5.5 unpriced after upgrading. The more
  recently generated snapshot now wins.
- **Regenerating the pricing snapshot would have unpriced retired models.**
  Moonshot retired its K2 generation and models.dev stopped listing ten models. A
  model leaving the catalogue does not change what its tokens cost while it was
  sold, so dropping those rates would have retroactively unpriced history genuinely
  billed at them. A refresh now keeps the rate of any model it no longer sees,
  marked `retained_since`, and draws on both the file it replaces and the packaged
  snapshot — so a refresh can never price less than the install it replaces. The
  empty-response floor still counts only what upstream returned, before anything is
  retained; retaining first would have let an empty response pass by carrying the
  old file forward.

### Changed

- A rate-limit reading is classified by the number as displayed. 89.6% shows as
  "90%", and was coloured as though it were below 90 — the figure and its colour
  disagreeing about the same reading. The popover had the same edge.

## [0.6.2] — 2026-09-16

### Fixed

- **A pricing refresh that returned nothing was saved, silently unpricing every
  model.** A refreshed snapshot shadows the packaged one completely, so a file
  written with zero models left the machine unable to price anything — the model
  carrying 97% of one user's spend rendered as an em dash, with no error anywhere
  and no symptom but a cost that had stopped existing. Upstream was healthy when
  checked, so the bad response was transient and we persisted it. `refresh_snapshot`
  now refuses a result below a plausibility floor and leaves the existing file
  alone, and a refreshed snapshot has to *earn* its precedence on every read —
  because refusing to write only helps machines that do not already have a bad
  file. An empty, truncated or wrong-shaped file now falls back rather than
  raising, since that check runs on the path of every command.
- **`reprice` relabelled locally-served events as `unpriced`.** It made the pricing
  decision itself instead of calling the function the scan path calls, and never
  learned about `not_metered` — so one `burn-o-meter reprice` turned "there is no
  rate, it ran on your own hardware" into "we do not know the rate". Invisible,
  because both render as an em dash. `iter_priceable` did not even select
  `upstream_provider`. The decision now lives in one function, `decide_cost`, that
  both callers use; the duplication was what let them drift.
- The menu bar's `·` between percentage and spend read as a stray full stop at
  that size. Replaced with a wider gap, which is also narrower than `" · "` was.
- **The menu bar glyph did not line up with the rest of the bar.** Three attempts
  at this treated it as an offset to tune, and each made it worse in a new way,
  because the reference was wrong: the glyph was being aligned to its own adjacent
  text rather than to the bar. Measuring Apple's SF Symbols at the menu bar font's
  size settles it — `gauge.medium`, `speedometer` and `flame.fill` all centre their
  ink at 0.498–0.500 and fill ~0.90 of their box, where ours sat at 0.541 filling
  0.68. The image is now built *from* the shape: the drawing is rasterised, its ink
  measured, and the image sized and placed so that ink fills it and is centred,
  which is what every other item in the bar does.

  The title was then what sat high, as originally reported. Digits, a percent sign
  and a currency amount have no descender, so the text's ink fills only the upper
  part of the font box AppKit centres — rows 5…15 of a 22pt button against the
  glyph's 5…17. A one-point baseline offset on the title brings both bounding-box
  centres to 11.0. Corrected on the text rather than the icon on purpose: raising
  the icon to meet its own text is what put it out of line with its neighbours.

  `--check-layout` now measures Apple's symbols too, so the target fails if their
  convention ever moves rather than silently going stale.
- **The menu bar glyph sat low against the number beside it.** The dial's lower
  ends reach further below its centre than the apex reaches above, so the shape
  drawn from those proportions was not centred in its own box — measured margins
  of 0.117 at the bottom against 0.201 at the top, putting the ink's centre at
  0.458. AppKit centres an image's *frame*, not what is drawn inside it, so that
  margin became a visible drop.

  Centring the ink in its frame was necessary and **not sufficient** — it was still
  visibly low. The frame's centre is not where the text's ink sits: a title of
  digits and a percent sign has no descender, so it rides high in the font box
  AppKit centres. Aligning to the text means sitting slightly *above* the frame's
  centre, at 0.514.

  That number is measured rather than reasoned. `--probe-alignment` renders the
  real status-bar button and compares the alpha-weighted centroid of the glyph's
  ink against the title's; sweeping the offset put the crossing at 0.083, leaving
  0.003pt of residual against 0.194pt. `--check-layout` fails if the ink moves off
  that target, and rejects every earlier value.

  It took three wrong measurements to get one right, and two of them reported
  perfect alignment for an icon that visibly was not: taking the midpoint of the
  ink's extremes, which at these sizes rounds every candidate to the same pixel;
  rendering the button into a hand-built bitmap, which draws nothing for a
  status-bar button and left the measurements reading uninitialised memory; and
  splitting glyph from title at a hardcoded column, which sliced into the digits
  and contaminated the centroid. The probe now uses the rep AppKit provides, an
  alpha-weighted centroid, and a split found by locating the blank gutter between
  the two.
- **The rate-limit rows hid the one thing needed to read them.** A quota's age was
  shown only once the reading had aged past its sampling interval, and the note
  explaining that Claude records these about every 15 minutes was suppressed on
  exactly the same condition. So when the figure looked fresh — which is when
  someone is most likely to be comparing it against the Claude app — the popover
  said "healthy" and offered nothing to explain a one-point difference. The age now
  shows for a periodically-sampled source whenever it is a minute or more old, and
  the note shows whenever such a source is present, because the caveat is a
  property of the source rather than an occasional condition.

### Changed

- **The status item shows the meter-and-flame glyph** from the app icon and the org
  avatar, in place of the flame emoji. It is a template image, so macOS tints it for
  the bar it lands in and inverts it while the item is clicked; the brand orange
  stays with the app icon and popover, where there is a background to own it.
  `--preview-menubar-icon` renders it at 1x/2x/3x on both a light and a dark bar,
  because a template is only ever seen tinted.
- **Every GitHub Action is pinned to a commit SHA.** A tag can be repointed by its
  owner, which is how the trivy-action and kics-github-action compromises reached
  their users. Versions already in use are unchanged — this pins, it does not
  upgrade — and Dependabot keeps the pins current, now with a seven-day cooldown so
  a freshly published release is not proposed within hours of appearing.
- Workflow inputs reach shell scripts through `env` rather than `${{ }}`
  interpolation, which is substituted before the shell sees the text at all.
- **The pricing refresh pins both scheme and host.** SECURITY.md has always said
  there is exactly one egress; it is now a property of the code rather than a
  statement of intent, enforced by tests. Without it the one function allowed to
  open a socket would also open `file:///etc/passwd`.
- A test asserts the macOS app knows every cost basis the engine can write. It
  decodes with `?? .unpriced`, so an unknown basis would not render as unknown — it
  would claim "no published rate", which is a specific and wrong statement.

## [0.6.1] — 2026-09-10

### Fixed

- **The menu bar only updated when you clicked it.** The poll timer re-read the
  payload every two seconds but nothing regenerated it: the only code path that
  scans ran on launch, on opening the popover, and from *Scan now*. The design
  assumed the background agent kept the file current, and that agent is optional
  and off by default — so on most machines the number moved only when looked at.
  The timer now scans for itself whenever the payload is older than a minute,
  which is skipped entirely when the agent *is* running, so the two never
  duplicate work. Verified by watching the payload regenerate on a 60-second
  cadence with the popover never opened.
- **A stale quota reading was presented as current, so the percentage could sit
  at an old value after usage had moved on** — reported as being stuck at 85%
  after the limit was actually reached. A reading's age came from the payload's
  own `age_seconds`, which the writer computes once and never revises, so with
  nothing rewriting the payload that number stayed frozen: a four-hour-old
  reading still classified as `current`, kept leading the menu bar, and kept
  showing its percentage as a statement about now. Age is now derived from
  `observed_at` against the clock, so it grows, and a reading that ages out is
  drawn back instead of being trusted. The "as of X ago" labels and the stale
  banner were reading the same frozen number and are fixed by the same change.
- `--check-freshness` joins `--check-layout` as a CI self-check on the app
  binary. It asserts the classification boundaries, that a stale reading never
  reaches the menu bar, that 100% does, and that a payload without `observed_at`
  still falls back cleanly. Reintroducing either bug fails it.

### Changed

- The FAQ's "numbers look frozen" row documented the first bug as expected
  behaviour and told users to install the background agent to work around it. It
  now says that only applies to the CLI.

## [0.6.0] — 2026-08-29

### Added

- **Kimi Code**, read from `~/.kimi-code/sessions/*/*/agents/*/wire.jsonl`. Like
  OpenCode it routes to any provider, so it covers Moonshot's own models and
  anything you run locally. Relocatable via `KIMI_CODE_HOME`.
- **The packaged pricing snapshot now carries 287 models from 16 vendors, not 132
  from 6.** `DEFAULT_VENDORS` had been extended with Moonshot, Zhipu, Alibaba,
  MiniMax and the inference hosts, but the file was never regenerated — so a
  fresh install could not price Kimi, GLM, Qwen or MiniMax at all, while every
  test that touched the catalog passed on a machine holding a refreshed copy.
  Two tests now hold the file to the vendor list and to pricing one model per
  supported agent, and a third holds the documented model count to what actually
  ships (the docs said 290; the file had 132).
- **`billing.<provider>` now works for every agent, not two.** `BillingConfig`
  named `claude_code` and `codex` as fields and resolved with `getattr`, so a
  setting for any adapter added since parsed, validated, and was then discarded —
  while `doctor` printed advice telling users to set exactly that.

### Verified

- **Kimi's usage is per turn, not cumulative.** `usageScope` reads `turn` and a
  three-turn session recorded outputs of 276, 239 and 202 — falling, so not a
  running total. Checked because Codex looked identical and was cumulative.
- **Its two `token_counting` records restate the usage record rather than adding
  to it.** Across 6/6 real turns, `tokens == inputOther + output` exactly. Summing
  them would have roughly doubled every figure. The identity ships as this
  adapter's integrity check.
- **Ollama truncates a prompt larger than `num_ctx` and reports what it actually
  processed.** 8,000 tokens sent against the default 4,096-token window are
  reported as 2,050; at `num_ctx=16384` the same prompt reports 8,011. The figure
  is honest — it is what the model read — and Kimi records it faithfully. It is
  just not the size of what you typed.

### Removed

- `deepseek-chat` and `deepseek-reasoner` no longer carry a rate. models.dev
  dropped both when regenerating the snapshot, in favour of versioned names like
  `deepseek-v4-flash`. No rate was carried forward for them: the last figure we
  held was 8 days old and could not be re-verified without adding a second
  network destination, and a stale price shown as current is the failure mode
  this project exists to avoid. Set your own in `~/.burn-o-meter/pricing.toml`
  if you need them.

### Fixed

- **A `config.toml` that omitted any key could not be loaded at all.**
  `load_config` read its fallbacks off the dataclasses themselves, but those use
  `slots=True`, so the class attribute is a slot descriptor rather than the
  default value. All five defaults were affected, and the only file that loaded
  was one setting every key — which is the one the docs show and nobody writes.
- **`doctor` advised a setting that did nothing.** It printed
  `set billing.<provider> = "api"` while resolving the mode with its own copy of
  the broken lookup. A test now asserts that following the instruction changes
  what `doctor` reports.
- **The network-egress table let rich elide the destination**, so in a narrow
  pane the single opt-in egress rendered as `https://models.dev/api…` — a
  disclosure table dropping the thing it discloses. The column folds now.
- `across 1 requests`, and three more counts that read `file(s)` / `model(s)`.

### Changed

- Report tests no longer depend on the width of the terminal running them. One
  assertion was green locally at 120 columns and red on CI at 80; sweeping 30 to
  400 found two more that passed only at CI's width. CI now runs the suite at 60
  and 200 as well. The G6 test mattered most: it asserts the home path never
  appears in `doctor` output, and a path wrapped mid-token would have slipped
  past a plain substring check while being fully disclosed.

## [0.5.0] — 2026-08-29

### Verified

- **Local models are measurable through OpenCode**, end to end: Ollama running
  `qwen3:0.6b` on this machine, OpenCode pointed at `localhost:11434`, and the
  session read, reconciled and reported like any other.
- **Ollama persists nothing**, confirmed on a real install rather than cited. It
  returns `prompt_eval_count` and `eval_count` per request and keeps none of it;
  `~/.ollama` holds an SSH keypair and a cache, and `/api/history` and `/api/usage`
  are both 404.

### Added

- **Local models report `not_metered` rather than `unpriced`.** The first means "we
  do not know the rate"; the second, "there is no rate" — your own hardware served
  the tokens. Both show no dollar figure, but only one explains why. `doctor` and
  the scan summary count them apart.
- `usage_events.upstream_provider` records who actually served the tokens, since a
  router like OpenCode reports OpenAI, DeepSeek and a local model through one
  adapter and only this distinguishes them.

### Fixed

- **The OpenCode test fixture was never committed.** `.gitignore` carries `*.db` to
  keep the user's own database out of the repository, and it caught the fixture too
  — so those tests passed locally and errored on every CI run. Fixtures are source,
  not user data; a test now asserts this one is tracked.
- **Six tests decayed with the calendar.** The Claude plan-usage fixture carried
  absolute timestamps while the adapter drops samples older than seven days, so
  they were always going to expire, and did, exactly a week later. The fixture is
  now shifted to end at "now", preserving the spacing the tests rely on.

### Changed

- **Schema version 2, with the project's first migration.** `CREATE TABLE IF NOT
  EXISTS` never alters an existing table, so an upgrade would silently keep the old
  shape and fail on the first insert. Existing OpenCode rows are dropped so the next
  scan rebuilds them with the new field — they cannot be repaired in place, because
  `upsert_events` is `DO NOTHING` by design. Nothing is lost: every row derives from
  logs the provider still holds. Scan offsets are left alone.

## [0.4.0] — 2026-08-25

### Added

- **OpenCode adapter.** One adapter reaches DeepSeek, Kimi, GLM, Qwen and MiniMax —
  whatever OpenCode is pointed at is measured the same way — and it is the only
  route to **local models**, which record nothing themselves. Its own per-session
  totals are used as an integrity check, the way Codex's running total is.
- `OPENCODE_DATA` relocates OpenCode's data directory, alongside the existing
  `CLAUDE_CONFIG_DIR` and `CODEX_HOME`.

### Fixed

- **Reasoning tokens were being dropped for OpenCode.** Its `output` field excludes
  reasoning, but reasoning is billed at the output rate — the opposite of both
  existing adapters. Our price for a real billed session came out **1.87% under**
  the figure OpenCode recorded for itself, and the gap was exactly its reasoning
  count at the output rate. Folding reasoning into output makes the two agree to
  the cent.
- **OpenCode's `cost` column is not trusted at zero.** The same model produced
  `0.0` on a ChatGPT subscription and `0.00457125` on an API key, so zero means
  either "free" or "not billed per token". Reading it as money spent would
  reproduce the `$0.00` failure this project exists to avoid; tokens are priced
  from our own catalog instead.

### Verified

- **The reasoning assumption in the shipped adapters**, before porting anything.
  Codex counts reasoning *inside* output — 174 of 174 real blocks with non-zero
  reasoning satisfy `input + output == total`. Claude Code has no reasoning field
  at all, and its `output_tokens_details.thinking_tokens` is a breakdown *within*
  output across 2,444 blocks. Both are correct as shipped; OpenCode is the outlier.
  All three semantics are now pinned by tests.
- **Cursor cannot be supported honestly.** `ai-code-tracking.db` sounds exactly
  right and has no token, cost or cache column anywhere — it measures how much of
  your code was AI-written, not what it cost.
- **Gemini CLI** records no usage-shaped keys in its session files; the only
  `token` fields in `~/.gemini` are OAuth credentials.

### Security

- The OpenCode database holds `account`, `control_account` and `credential` tables
  with access tokens, and `part` with conversation text, in the same file as the
  usage. A filename deny-list cannot help when the secret is a column in the next
  table, so every query names its columns, the readable tables are declared in
  code, and a test asserts the declaration matches what is actually queried.

## [0.3.4] — 2026-08-24

### Fixed

- **The menu bar app could not start itself.** macOS refuses to register a login
  item for an app outside `/Applications`, so one built in place worked until the
  first reboot — after which the icon was gone and Spotlight was the only way back.
  `macos/make-app.sh --install` builds and installs in one step.
- Builds from before the repository moved pointed their update check at a
  repository that is now private.

### Added

- `--enable-login-item` / `--disable-login-item`, so setup is scriptable and, more
  usefully, verifiable.
- `./install.sh` and `./uninstall.sh` — one command for the CLI, the app, the login
  item and background scanning. Deliberately not a `curl | sh` one-liner.

### Changed

- The docs now say plainly that `brew`, `pipx` and `uv` install the **command line
  tool only**; the menu bar app is a separate, optional build.
- Bottles build from the tag's source archive rather than a release asset, so one
  release can hold everything. GitHub releases are immutable: assets attach only at
  creation, and a tag consumed by one can never be reused.

## [0.3.1] — 2026-08-23

### Added

- `burn-o-meter pricing refresh`, which was documented in three places and did not
  exist.
- Manual **Check for Updates** in the popover and gear menu, with an **Upgrade Now**
  that runs your own package manager. Nothing checks automatically.

### Fixed

- The app labelled itself `0.1.0` for three releases, from a hardcoded fallback.
- The Homebrew formula installed v0.2.0 while the package was 0.3.0 — which meant
  the bottles workflow built 0.2.0 bottles for the v0.3.0 release.

## [0.3.0] — 2026-08-23

### Added

- Homebrew tap with prebuilt bottles for arm64 Tahoe, Sequoia and Sonoma.
- macOS app icon; popover sized to the display it opens on; four menu bar title
  widths.
- Per-project drill-down, cache efficiency panel, rate-limit reset countdowns.

### Fixed

- The popover clipped its own content once there was enough data — AppKit clips an
  oversized popover rather than scrolling it, and it clips the top.
- Quota readings whose window has already reset are dropped rather than shown.

## [0.2.0] — 2026-08-23

### Added

- 290 priced models, including a 1-hour cache-write rate no public database carries.
- `models`, `projects` and `blocks` reports; `--json` on every report.

### Fixed

- A published rate of `0` means "included in your plan", not "free".

## [0.1.0] — 2026-08-22

First alpha. Claude Code and Codex adapters, TTL-aware pricing, SQLite storage,
the macOS menu bar app, and the security guarantees with their enforcing tests.

[0.6.10]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.10
[0.6.9]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.9
[0.6.8]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.8
[0.6.7]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.7
[0.6.6]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.6
[0.6.5]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.5
[0.6.4]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.4
[0.6.3]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.3
[0.6.2]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.2
[0.6.1]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.1
[0.6.0]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.6.0
[0.5.0]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.5.0
[0.4.0]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.4.0
[0.3.4]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.3.4
[0.3.1]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.3.1
[0.3.0]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.3.0
[0.2.0]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.2.0
[0.1.0]: https://github.com/devopsinside/burn-o-meter/releases/tag/v0.1.0
