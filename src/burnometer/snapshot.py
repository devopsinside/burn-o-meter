"""The UI payload: everything a menu bar needs, computed once in Python.

The macOS app reads this file rather than querying SQLite itself. That decision
buys three things:

* **The UI cannot disagree with the CLI.** Both read the same numbers from
  :mod:`burnometer.analytics`; there is no second implementation of the
  aggregation rules in another language to drift out of sync.
* **No read-only WAL problem.** macOS's system SQLite will not open a
  WAL-mode database on a read-only connection (it cannot create the ``-shm``),
  while Python's bundled build will. Reading JSON sidesteps that entirely
  without weakening the read-only guarantee by opening the store read-write.
* **A shell for any platform is cheap.** A Windows or Linux tray app needs to
  parse one small JSON file, not reimplement SQL.

The file is written whenever a scan runs, so its freshness is exactly the scan
interval. ``generated_at`` is included so a UI can say how stale it is rather
than presenting old numbers as current.
"""

from __future__ import annotations

import json
import shutil
from collections.abc import Iterable
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

from .analytics import (
    Block,
    BlockReport,
    aggregate,
    blocks,
    cache_efficiency,
    reported_window,
    time_series,
)
from .clock import start_of_day, start_of_month
from .config import burn_home
from .models import CostBasis
from .safety import harden_path, secure_dir, secure_open_write
from .store import Store

__all__ = [
    "SNAPSHOT_SCHEMA",
    "snapshot_path",
    "engine_path",
    "build_snapshot",
    "current_window",
    "write_snapshot",
    "write_engine_pointer",
]

SNAPSHOT_SCHEMA = 2
SPARKLINE_DAYS = 14
TOP_MODELS = 6


def snapshot_path() -> Path:
    return burn_home() / "snapshot.json"


def engine_path() -> Path:
    """Where the executable's location is recorded for the UI to find.

    Kept separate from ``snapshot.json`` on purpose. The snapshot is the file a
    user is most likely to hand to someone while reporting a bug, so it stays
    free of filesystem paths; this one exists only so a GUI app — which launches
    with a minimal PATH and cannot otherwise find a venv or pipx install — can
    invoke the engine to refresh itself.
    """
    return burn_home() / "engine.json"


# Directories whose paths survive an upgrade. Homebrew installs into
# ``/opt/homebrew/Cellar/<formula>/<version>/`` and symlinks from ``bin``, so
# recording the Cellar path bakes in a version number that is wrong the moment the
# user runs ``brew upgrade`` -- and the app cannot re-derive it, because only the
# engine writes this file. Preferring the symlink keeps the pointer valid.
_STABLE_BIN_DIRS = (
    "/opt/homebrew/bin",
    "/usr/local/bin",
    str(Path.home() / ".local/bin"),
)


def _stable_path(executable: str) -> str:
    """Return a path to the same binary that will still be valid after an upgrade."""
    try:
        real = Path(executable).resolve()
    except OSError:
        return executable
    for directory in _STABLE_BIN_DIRS:
        candidate = Path(directory) / Path(executable).name
        try:
            if candidate.exists() and candidate.resolve() == real:
                return str(candidate)
        except OSError:
            continue
    return executable


def _window_already_reset(resets_at: str | None, observed_at: str | None) -> bool:
    """True when the window a reading describes has rolled over since it was taken.

    Both timestamps come from the provider's own logs, so an unparseable one means
    we cannot establish this - and we keep the reading rather than silently drop a
    figure the user may be relying on.
    """
    if not resets_at or not observed_at:
        return False
    try:
        resets = datetime.fromisoformat(resets_at.replace("Z", "+00:00"))
        observed = datetime.fromisoformat(observed_at.replace("Z", "+00:00"))
    except ValueError:
        return False
    return resets <= observed or resets <= datetime.now(UTC)


#: Which stored usage a provider's quota is consumed by. Claude's plan limits
#: are reported under "claude" (desktop app, status line) but the usage that
#: draws on them is recorded from Claude Code's transcripts.
_QUOTA_USAGE_PROVIDER = {"claude": "claude_code", "claude_code": "claude_code", "codex": "codex"}


def current_window(
    store: Store, report: BlockReport, readings: Iterable[Any], now: datetime
) -> Block | None:
    """The five-hour window that usage is being counted against now.

    A reading of Claude's five-hour limit says when that window resets, and so
    exactly when it opened. While that window is still open it is the window, and
    nothing else may stand in for it: every surface pairs this with the
    percentage, and an inferred window beside it once read "~13m left" next to
    "resets in ~7m", over a different set of requests. If nothing on this machine
    has used the reported window, there is no current window here - an inferred
    one would be describing a window Claude has already closed.

    Without such a reading, the window inferred from the transcripts is the best
    there is.
    """
    for reading in readings:
        if (
            reading["provider"] != "claude"
            or reading["window_name"] != "five_hour"
            or reading["source"] != "exact"
            or not reading["resets_at"]
        ):
            continue
        try:
            resets = datetime.fromisoformat(str(reading["resets_at"]).replace("Z", "+00:00"))
        except ValueError:
            continue
        if resets - timedelta(hours=report.window_hours) <= now < resets:
            return reported_window(store, resets, now=now, window_hours=report.window_hours)
    return report.current


def _window_spend(
    store: Store,
    quota: dict[str, Any],
    local_block: Any,
    now: datetime,
) -> dict[str, Any] | None:
    """What this machine's usage cost inside the window a quota reading covers.

    A percentage and a dollar figure side by side are read as describing the same
    thing. The menu bar used to pair the five-hour window's percentage with
    today's spend, and the two diverge as soon as a window straddles midnight:
    at 01:57 it read "76% ~$2.9" - the $2.9 since midnight, beside a window that
    had opened at 23:21 and held $31.66 of usage. This is that window's own figure.

    The window opened ``window_minutes`` before it resets. Without a reset time
    the five-hour window falls back to the one found in the local transcripts;
    anything else has no known start, and None says so rather than guessing.
    Only usage on this machine is counted - the percentage is account-wide.
    """
    usage_provider = _QUOTA_USAGE_PROVIDER.get(quota["provider"])
    if usage_provider is None:
        return None
    start: datetime | None = None
    resets_at, minutes = quota.get("resets_at"), quota.get("window_minutes")
    if resets_at and minutes:
        try:
            resets = datetime.fromisoformat(str(resets_at).replace("Z", "+00:00"))
        except ValueError:
            resets = None
        if resets is not None:
            start = resets - timedelta(minutes=int(minutes))
    elif (
        quota["window_name"] == "five_hour"
        and usage_provider == "claude_code"
        and local_block is not None
        and local_block.is_active(now)
    ):
        start = local_block.start
    if start is None:
        return None

    report = aggregate(store, "provider", since=start, until=now, provider=usage_provider)
    return {
        "since": start.isoformat(),
        "requests": report.total_requests,
        # Keyed by basis with no combined total, like today's subtotals.
        "subtotals": {
            basis.value: _money(totals.cost_usd)
            for basis, totals in report.subtotals.items()
            if totals.cost_usd is not None
        },
    }


def engine_argv() -> list[str]:
    """How to invoke this engine from outside it, in a form that survives upgrades."""
    import sys

    executable = shutil.which("burnometer")
    if executable:
        return [_stable_path(executable)]
    # The menu bar app launches the engine with a GUI app's minimal PATH, so this
    # fallback is the usual case there - and under Homebrew it finds the Cellar
    # copy, whose path names a version that `brew upgrade` deletes. It goes
    # through the same mapping, or the app loses its engine on the next upgrade.
    candidate = Path(sys.executable).parent / "burnometer"
    if candidate.exists():
        return [_stable_path(str(candidate))]
    return [sys.executable, "-m", "burnometer"]


def write_engine_pointer(path: Path | None = None) -> Path:
    """Record how to invoke this engine, so the menu bar can trigger a scan."""
    target = path or engine_path()
    secure_dir(target.parent)

    argv = engine_argv()
    with secure_open_write(target) as fh:
        fh.write(json.dumps({"argv": argv}, indent=1).encode("utf-8"))
    harden_path(target)
    return target


def _money(value: float | None) -> float | None:
    return None if value is None else round(value, 6)


def build_snapshot(store: Store, *, now: datetime | None = None) -> dict[str, Any]:
    """Assemble the payload. Contains only aggregates — never prompt content."""
    now = now or datetime.now(UTC)
    midnight = start_of_day(now)  # the user's, not UTC's - see clock.py

    today = aggregate(store, "model", since=midnight)
    window_report = blocks(store)
    readings = [
        q
        for provider in ("claude", "codex", "claude_code")
        for q in store.latest_quota(provider)
        # A reading taken before its own window reset describes a window that
        # no longer exists. Showing "0% used" from a window that has since
        # rolled over is not stale data, it is wrong data - the current window
        # could be at any figure at all, and we have no observation of it.
        if not _window_already_reset(q["resets_at"], q["observed_at"])
    ]
    current = current_window(store, window_report, readings, now)

    daily = aggregate(store, "day", since=start_of_day(now, days_back=SPARKLINE_DAYS - 1))
    # One point per day. The report has a row per day and basis, and listing
    # those rows as they come gave a day with any unpriced usage a second entry
    # at $0 - two values for one date, the second claiming nothing was spent.
    # Unpriced usage has no cost to add; it stays out rather than counting as $0,
    # and a day with nothing priced is null for the same reason.
    per_day: dict[str, float | None] = {}
    for row in daily.rows:
        cost = row.totals.cost_usd
        per_day[row.key] = (
            per_day.get(row.key) if cost is None else (per_day.get(row.key) or 0.0) + cost
        )
    # Oldest first, so a UI can draw it left to right without re-sorting.
    sparkline = [{"day": day, "cost_usd": _money(cost)} for day, cost in sorted(per_day.items())]
    ranges = _build_ranges(store, now)

    rows = [
        {
            "model": row.key,
            "provider": row.provider,
            "cost_basis": row.basis.value,
            "requests": row.totals.requests,
            "cost_usd": _money(row.totals.cost_usd),
            "total_tokens": row.totals.tokens.total,
            "cache_hit_rate": row.totals.cache_hit_rate,
            "effective_rate_usd_per_mtok": row.totals.effective_rate,
            "price_source": row.price_source,
            # Where this model's spend went. Precomputed so a UI can reveal it
            # without querying — the app renders numbers, it never derives them.
            "projects": _projects_for(store, row.key, midnight),
        }
        for row in today.rows[:TOP_MODELS]
    ]

    quotas = []
    for q in readings:
        observed = q["observed_at"]
        age = None
        if observed:
            try:
                age = int(
                    (now - datetime.fromisoformat(observed.replace("Z", "+00:00"))).total_seconds()
                )
            except ValueError:
                age = None
        quotas.append(
            {
                "provider": q["provider"],
                "window": q["window_name"],
                "used_percent": q["used_percent"],
                "window_minutes": q["window_minutes"],
                "resets_at": q["resets_at"],
                "plan_type": q["plan_type"],
                # 'exact' means the provider reported it. Anything else is
                # derived by us and every surface must say so.
                "exact": q["source"] == "exact",
                "observed_at": observed,
                # Claude's figures are only written while the desktop app is
                # running, so a reading can be hours old. The UI needs the
                # age to avoid presenting one as current.
                "age_seconds": age,
                "spend": _window_spend(store, dict(q), current, now),
            }
        )

    window: dict[str, Any] | None = None
    if current is not None:
        window = {
            "start": current.start.isoformat(),
            "expires_at": current.expires_at.isoformat(),
            "remaining_seconds": int(current.remaining(now).total_seconds()),
            "requests": current.requests,
            "cost_usd": _money(current.cost_usd),
            "cost_basis": current.basis.value,
            "relative_to_median": window_report.relative_to_history(current),
            # Whether the window's bounds are Claude's own or inferred from the
            # transcripts, so a reader knows how far to trust "resets in".
            "reset_reported": current is not window_report.current,
            # No percentage: Anthropic publishes no token limit for subscription
            # plans, so one could only be invented.
            "has_published_limit": False,
        }

    stats = store.stats()
    return {
        "schema": SNAPSHOT_SCHEMA,
        "generated_at": now.isoformat(timespec="seconds"),
        "last_scan_at": stats.get("latest"),
        "today": {
            "rows": rows,
            # Keyed by basis, with no combined total — the UI inherits the rule
            # rather than having to know about it.
            "subtotals": {
                basis.value: {
                    "cost_usd": _money(totals.cost_usd),
                    "requests": totals.requests,
                }
                for basis, totals in today.subtotals.items()
            },
            "cost_basis_notes": {
                basis.value: _BASIS_NOTES[basis]
                for basis in today.subtotals
                if basis in _BASIS_NOTES
            },
            "unpriced_models": sorted(today.unpriced_models),
        },
        "sparkline": sparkline,
        "ranges": ranges,
        "current_window": window,
        "quotas": quotas,
        "totals": {"events": stats.get("events", 0), "providers": stats.get("providers", [])},
    }


#: Chart ranges offered in the UI. Each is a label, a bucket size, and how far
#: back it starts. Hourly for a single day; daily beyond that, because 720
#: hourly bars in a popover is noise rather than detail.
RANGE_SPECS = (
    ("today", "Today", "hour"),
    ("month", "This month", "day"),
    ("days30", "30 days", "day"),
)


#: Projects shown when a model row is expanded. Enough to see where the money
#: went without turning a popover into a table.
TOP_PROJECTS = 5


def _projects_for(store: Store, model: str, since: datetime) -> list[dict[str, Any]]:
    """Per-project breakdown for one model.

    Shares are computed within the model rather than against the day's total, so
    an expanded row reads as "of this model's spend" — which is the question the
    reader just asked by expanding it.
    """
    report = aggregate(store, "project", since=since, model=model)
    total = sum((totals.cost_usd or 0.0) for totals in report.subtotals.values())
    out: list[dict[str, Any]] = []
    for row in report.rows[:TOP_PROJECTS]:
        cost = row.totals.cost_usd
        out.append(
            {
                "project": row.key,
                "requests": row.totals.requests,
                "cost_usd": _money(cost),
                "share_of_model": (cost / total) if (cost is not None and total) else None,
                "cache_hit_rate": row.totals.cache_hit_rate,
            }
        )
    return out


def _range_start(key: str, now: datetime) -> datetime:
    if key == "today":
        return start_of_day(now)
    if key == "month":
        return start_of_month(now)
    return start_of_day(now, days_back=29)


def _build_ranges(store: Store, now: datetime) -> list[dict[str, Any]]:
    """One chart series per selectable range, each with its own totals.

    Totals are recomputed per range rather than summed from the chart, so a
    range's headline figure obeys the same basis rules as everywhere else
    instead of being a chart artefact.
    """
    out: list[dict[str, Any]] = []
    for key, label, bucket in RANGE_SPECS:
        start = _range_start(key, now)
        series = time_series(store, bucket=bucket, since=start)
        report = aggregate(store, "model", since=start)
        cache = cache_efficiency(store, since=start)
        out.append(
            {
                "key": key,
                "label": label,
                "bucket": bucket,
                "providers": series.providers,
                "points": [
                    {
                        "label": point.label,
                        "by_provider": {
                            provider: _money(cost) for provider, cost in point.by_provider.items()
                        },
                        "total": _money(point.total),
                    }
                    for point in series.points
                ],
                "peak": _money(series.peak),
                "subtotals": {
                    basis.value: {
                        "cost_usd": _money(totals.cost_usd),
                        "requests": totals.requests,
                    }
                    for basis, totals in report.subtotals.items()
                },
                "cache": {
                    "hit_rate": cache.hit_rate,
                    "cache_read": cache.cache_read,
                    "fresh_input": cache.fresh_input,
                    "cache_write": cache.cache_write_5m + cache.cache_write_1h,
                    "savings_usd": _money(cache.savings_usd),
                    "actual_usd": _money(cache.actual_usd),
                    "without_cache_usd": _money(cache.without_cache_usd),
                    "output_tokens": None,
                },
            }
        )
    return out


_BASIS_NOTES = {
    CostBasis.API_BILLED: "billed per token against an API key",
    CostBasis.API_EQUIVALENT: "subscription — not billed per token; API-equivalent value",
    CostBasis.UNPRICED: "no published rate for these models",
    CostBasis.NOT_METERED: "not billed per token — self-hosted, or covered by a plan",
}


def write_snapshot(store: Store, path: Path | None = None) -> Path:
    """Write the payload atomically, owner-readable only."""
    target = path or snapshot_path()
    secure_dir(target.parent)
    payload = build_snapshot(store)

    # Write to a temp file and rename, so a UI polling this never sees a
    # half-written document.
    temp = target.with_suffix(".json.tmp")
    with secure_open_write(temp) as fh:
        fh.write(json.dumps(payload, indent=1, sort_keys=False).encode("utf-8"))
    temp.replace(target)
    harden_path(target)
    write_engine_pointer()
    return target
