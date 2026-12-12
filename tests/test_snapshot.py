"""The UI payload: shape, permissions, and the honesty rules it must carry.

The menu bar renders this file and computes nothing itself, so any rule the CLI
enforces has to survive the trip through JSON or the two surfaces will disagree.
"""

from __future__ import annotations

import json
import stat
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

from burnometer.models import CostBasis, QuotaSnapshot, QuotaSource, TokenCounts, UsageEvent
from burnometer.snapshot import SNAPSHOT_SCHEMA, build_snapshot, snapshot_path, write_snapshot
from burnometer.store import Store

NOW = datetime.now(UTC)


def _ev(
    key: str,
    *,
    model="claude-opus-5",
    cost=1.0,
    basis=CostBasis.API_BILLED,
    minutes=0,
    provider="claude_code",
    tokens=None,
) -> UsageEvent:
    return UsageEvent(
        event_key=key,
        provider=provider,
        model=model,
        ts=NOW - timedelta(minutes=minutes),
        tokens=tokens or TokenCounts(input=100, output=200, cache_read=700, cache_write_1h=50),
        project="demo",
        cost_usd=cost,
        cost_basis=basis,
        price_source="test",
    )


def test_snapshot_has_everything_the_ui_needs(store: Store) -> None:
    store.upsert_events([_ev("a"), _ev("b", minutes=5)])
    payload = build_snapshot(store)
    for key in ("schema", "generated_at", "today", "sparkline", "current_window", "quotas"):
        assert key in payload, f"missing {key}"
    assert payload["schema"] == SNAPSHOT_SCHEMA
    assert payload["today"]["rows"][0]["model"] == "claude-opus-5"


def test_subtotals_stay_keyed_by_basis(store: Store) -> None:
    """The no-fusing rule must survive serialisation, or the UI reinvents it."""
    store.upsert_events(
        [
            _ev("a", cost=10.0, basis=CostBasis.API_BILLED),
            _ev("b", cost=5.0, basis=CostBasis.API_EQUIVALENT, minutes=1),
        ]
    )
    today = build_snapshot(store)["today"]
    assert set(today["subtotals"]) == {"api_billed", "api_equivalent"}
    assert today["subtotals"]["api_billed"]["cost_usd"] == 10.0
    assert "total_cost_usd" not in today, "no fused total may be exposed to the UI"


def test_each_basis_carries_its_explanation(store: Store) -> None:
    """A dollar figure must never reach a screen without saying what kind."""
    store.upsert_events([_ev("a", basis=CostBasis.API_EQUIVALENT)])
    notes = build_snapshot(store)["today"]["cost_basis_notes"]
    assert "subscription" in notes["api_equivalent"]


def test_unpriced_is_null_and_listed(store: Store) -> None:
    store.upsert_events(
        [
            _ev("a", cost=2.0),
            _ev("u", model="mystery", cost=None, basis=CostBasis.UNPRICED, minutes=1),
        ]
    )
    today = build_snapshot(store)["today"]
    row = next(r for r in today["rows"] if r["model"] == "mystery")
    assert row["cost_usd"] is None, "0.0 would claim it was free"
    assert row["total_tokens"] > 0
    assert "mystery" in today["unpriced_models"]


def test_window_states_that_no_limit_is_published(store: Store) -> None:
    """The absence of a percentage must read as a decision, not an oversight."""
    store.upsert_events([_ev("a")])
    window = build_snapshot(store)["current_window"]
    assert window is not None
    assert window["has_published_limit"] is False
    assert "used_percent" not in window
    assert window["remaining_seconds"] > 0


def test_quota_marks_provider_reported_readings_as_exact(store: Store) -> None:
    store.upsert_events([_ev("a", provider="codex", model="gpt-5.5")])
    store.record_quota(
        [
            QuotaSnapshot(
                provider="codex",
                window_name="primary",
                used_percent=44.0,
                observed_at=NOW,
                source=QuotaSource.EXACT,
                window_minutes=10080,
                plan_type="go",
            )
        ]
    )
    quota = build_snapshot(store)["quotas"][0]
    assert quota["exact"] is True
    assert quota["used_percent"] == 44.0


def test_price_source_travels_with_every_row(store: Store) -> None:
    """Provenance has to reach the UI, or the menu bar shows unattributable money."""
    store.upsert_events([_ev("a")])
    assert build_snapshot(store)["today"]["rows"][0]["price_source"] == "test"


def test_sparkline_is_oldest_first(store: Store) -> None:
    store.upsert_events(
        [
            _ev("a", minutes=60 * 24 * 3),
            _ev("b", minutes=60 * 24 * 1),
            _ev("c", minutes=5),
        ]
    )
    days = [row["day"] for row in build_snapshot(store)["sparkline"]]
    assert days == sorted(days), "a UI must be able to draw it left to right as-is"


def test_written_file_is_owner_only_and_valid_json(store: Store, burn_home: Path) -> None:
    store.upsert_events([_ev("a")])
    path = write_snapshot(store)
    assert path == snapshot_path()
    assert stat.S_IMODE(path.stat().st_mode) == 0o600
    assert json.loads(path.read_text())["schema"] == SNAPSHOT_SCHEMA


def test_write_is_atomic(store: Store, burn_home: Path) -> None:
    """A UI polling this must never catch a half-written document."""
    store.upsert_events([_ev("a")])
    write_snapshot(store)
    write_snapshot(store)
    leftovers = list(burn_home.glob("*.tmp"))
    assert not leftovers, f"temp file left behind: {leftovers}"
    assert json.loads(snapshot_path().read_text())


def test_empty_store_still_produces_a_valid_snapshot(store: Store) -> None:
    """A fresh install must render an empty state, not crash the menu bar."""
    payload = build_snapshot(store)
    assert payload["today"]["rows"] == []
    assert payload["today"]["subtotals"] == {}
    assert payload["current_window"] is None


def test_each_model_carries_its_project_breakdown(store: Store) -> None:
    """The app renders numbers but never derives them, so the drill-down has to
    arrive precomputed."""
    store.upsert_events(
        [
            _ev("a", cost=30.0),
            _ev("b", cost=10.0, minutes=1),
        ]
    )
    row = build_snapshot(store)["today"]["rows"][0]
    assert "projects" in row
    assert row["projects"][0]["project"] == "demo"
    assert row["projects"][0]["requests"] == 2


def test_project_shares_are_of_the_model_not_the_day(store: Store) -> None:
    """An expanded row answers "of this model's spend", which is the question
    expanding it asked."""
    events = [
        _ev("a", model="claude-opus-5", cost=30.0),
        _ev("b", model="claude-opus-5", cost=10.0, minutes=1),
        _ev("c", model="claude-fable-5", cost=960.0, minutes=2),
    ]
    for e, proj in zip(events, ("alpha", "beta", "alpha"), strict=True):
        e.project = proj
    store.upsert_events(events)

    opus = next(r for r in build_snapshot(store)["today"]["rows"] if r["model"] == "claude-opus-5")
    shares = {p["project"]: p["share_of_model"] for p in opus["projects"]}
    assert shares["alpha"] == pytest.approx(0.75), "30 of the model's own 40"
    assert shares["beta"] == pytest.approx(0.25)


def test_cache_payload_carries_the_counterfactual(store: Store) -> None:
    """The info panel explains the headline number with it, so it has to arrive
    precomputed — the app renders numbers, it never derives them."""
    store.upsert_events([_ev("a", tokens=TokenCounts(input=0, output=0, cache_read=1_000_000))])
    cache = build_snapshot(store)["ranges"][0]["cache"]
    assert cache["without_cache_usd"] is not None
    assert cache["actual_usd"] is not None
    assert cache["without_cache_usd"] > cache["actual_usd"]


def test_engine_pointer_prefers_a_path_that_survives_upgrades(tmp_path, monkeypatch):
    """Homebrew's Cellar path contains the version, so it breaks on every upgrade.

    The app cannot repair it either, because only the engine writes this file - so
    recording the versioned path deadlocks the popover on "could not refresh".
    """
    from burnometer.snapshot import _stable_path

    cellar = tmp_path / "Cellar" / "burn-o-meter" / "0.2.0" / "libexec" / "bin"
    cellar.mkdir(parents=True)
    real = cellar / "burnometer"
    real.write_text("#!/bin/sh\n")
    real.chmod(0o755)

    stable_dir = tmp_path / "bin"
    stable_dir.mkdir()
    link = stable_dir / "burnometer"
    link.symlink_to(real)

    monkeypatch.setattr("burnometer.snapshot._STABLE_BIN_DIRS", (str(stable_dir),))
    assert _stable_path(str(real)) == str(link)


def test_engine_pointer_keeps_the_path_when_no_stable_one_exists(tmp_path, monkeypatch):
    """A venv install has no symlink to prefer; inventing one would be worse."""
    from burnometer.snapshot import _stable_path

    venv_bin = tmp_path / "venv" / "bin"
    venv_bin.mkdir(parents=True)
    exe = venv_bin / "burnometer"
    exe.write_text("#!/bin/sh\n")
    exe.chmod(0o755)

    monkeypatch.setattr("burnometer.snapshot._STABLE_BIN_DIRS", (str(tmp_path / "nope"),))
    assert _stable_path(str(exe)) == str(exe)


def test_quota_from_an_expired_window_is_dropped():
    """A reading taken before its window reset describes a window that is gone.

    Showing "0% used" from a rolled-over window is not merely stale, it is wrong:
    the current window could be at any figure, and we have no observation of it.
    """
    from datetime import UTC, datetime, timedelta

    from burnometer.snapshot import _window_already_reset

    now = datetime.now(UTC)
    past = (now - timedelta(hours=2)).isoformat()
    future = (now + timedelta(days=20)).isoformat()
    observed = (now - timedelta(hours=38)).isoformat()

    # Reset already happened -> the reading cannot describe the current window.
    assert _window_already_reset(past, observed) is True
    # Reset is still ahead -> the reading still describes the live window, however
    # old it is; the UI shows its age rather than hiding it.
    assert _window_already_reset(future, observed) is False
    # Unparseable or missing timestamps must not silently drop a real figure.
    assert _window_already_reset(None, observed) is False
    assert _window_already_reset("not-a-date", observed) is False


def test_engine_pointer_survives_a_homebrew_upgrade(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """The menu bar app runs the engine with a GUI app's minimal PATH, so
    `which` finds nothing and the fallback - the interpreter's own directory -
    is what gets recorded. Under Homebrew that is a Cellar path naming a version
    `brew upgrade` deletes, after which the app could no longer scan at all.
    Found in a real engine.json pointing at .../Cellar/burn-o-meter/0.6.5/...."""
    import sys

    from burnometer import snapshot

    real_bin = tmp_path / "Cellar" / "burn-o-meter" / "0.6.5" / "libexec" / "bin"
    real_bin.mkdir(parents=True)
    (real_bin / "burnometer").write_text("#!/bin/sh\n")
    (real_bin / "python").write_text("")
    stable = tmp_path / "opt" / "homebrew" / "bin"
    stable.mkdir(parents=True)
    (stable / "burnometer").symlink_to(real_bin / "burnometer")

    monkeypatch.setattr(snapshot, "_STABLE_BIN_DIRS", (str(stable),))
    monkeypatch.setattr(snapshot.shutil, "which", lambda name: None)
    monkeypatch.setattr(sys, "executable", str(real_bin / "python"))

    assert snapshot.engine_argv() == [str(stable / "burnometer")]


def _five_hour(resets_in_minutes: float | None, percent: float = 76.0) -> QuotaSnapshot:
    return QuotaSnapshot(
        provider="claude",
        window_name="five_hour",
        used_percent=percent,
        observed_at=NOW - timedelta(seconds=30),
        source=QuotaSource.EXACT,
        window_minutes=300,
        resets_at=None if resets_in_minutes is None else NOW + timedelta(minutes=resets_in_minutes),
    )


def test_a_quota_carries_the_spend_inside_its_own_window(store: Store) -> None:
    """The figure beside a percentage must cover the same span.

    Reported at 01:57 in India: the menu bar read "76% ~$2.9". The five-hour
    window had opened at 23:21 and held $31.66; the $2.9 was today's, since
    midnight. Here the window opened two hours ago (it resets in three), and
    only what was used inside it counts.
    """
    store.upsert_events(
        [
            _ev("in-1", cost=20.0, basis=CostBasis.API_EQUIVALENT, minutes=100),
            _ev("in-2", cost=5.0, basis=CostBasis.API_EQUIVALENT, minutes=10),
            _ev("before", cost=300.0, basis=CostBasis.API_EQUIVALENT, minutes=130),
            _ev(
                "other-agent",
                cost=7.0,
                basis=CostBasis.API_EQUIVALENT,
                minutes=5,
                provider="codex",
                model="gpt-5.5",
            ),
        ]
    )
    store.record_quota([_five_hour(resets_in_minutes=180)])
    quota = next(q for q in build_snapshot(store)["quotas"] if q["window"] == "five_hour")
    spend = quota["spend"]
    assert spend["requests"] == 2
    assert spend["subtotals"] == {"api_equivalent": 25.0}
    assert datetime.fromisoformat(spend["since"]) == pytest.approx(
        NOW - timedelta(minutes=120), abs=timedelta(seconds=1)
    )


def test_window_spend_keeps_bases_apart_and_never_counts_unpriced_as_zero(store: Store) -> None:
    store.upsert_events(
        [
            _ev("a", cost=3.0, basis=CostBasis.API_EQUIVALENT, minutes=10),
            _ev("b", cost=2.0, basis=CostBasis.API_BILLED, minutes=11),
            _ev("u", model="mystery", cost=None, basis=CostBasis.UNPRICED, minutes=12),
        ]
    )
    store.record_quota([_five_hour(resets_in_minutes=180)])
    spend = build_snapshot(store)["quotas"][0]["spend"]
    assert spend["subtotals"] == {"api_equivalent": 3.0, "api_billed": 2.0}
    assert spend["requests"] == 3


def test_without_a_reset_time_the_five_hour_window_is_the_local_one(store: Store) -> None:
    """The desktop app's readings can lack a reset time; the window found in the
    transcripts then stands in, rather than the day."""
    store.upsert_events(
        [
            _ev("old", cost=50.0, basis=CostBasis.API_EQUIVALENT, minutes=60 * 7),
            _ev("w1", cost=4.0, basis=CostBasis.API_EQUIVALENT, minutes=90),
            _ev("w2", cost=1.0, basis=CostBasis.API_EQUIVALENT, minutes=2),
        ]
    )
    store.record_quota([_five_hour(resets_in_minutes=None)])
    spend = build_snapshot(store)["quotas"][0]["spend"]
    assert spend["subtotals"] == {"api_equivalent": 5.0}


def test_a_window_with_no_known_start_says_so(store: Store) -> None:
    """No reset time and no local window: None, never a guess and never the day."""
    store.upsert_events([_ev("old", cost=50.0, minutes=60 * 7)])
    store.record_quota([_five_hour(resets_in_minutes=None)])
    quota = build_snapshot(store)["quotas"][0]
    assert "spend" in quota and quota["spend"] is None


def test_the_current_window_is_claudes_own_when_it_reported_one(store: Store) -> None:
    """The popover once showed "~13m left" for the window inferred from the
    transcripts beside "resets in ~7m" for Claude's own, and the two counted
    different requests. While Claude's window is open, it is the window: same
    start, same reset, same requests and the same spend as beside the percentage.
    """
    store.upsert_events(
        [
            # Opens the inferred window 130 minutes ago - ten minutes before
            # Claude's own, which opened 120 minutes ago (it resets in 180).
            _ev("before", cost=300.0, basis=CostBasis.API_EQUIVALENT, minutes=130),
            _ev("in-1", cost=20.0, basis=CostBasis.API_EQUIVALENT, minutes=100),
            _ev("in-2", cost=5.0, basis=CostBasis.API_EQUIVALENT, minutes=10),
        ]
    )
    store.record_quota([_five_hour(resets_in_minutes=180)])
    snap = build_snapshot(store, now=NOW)
    window = snap["current_window"]
    spend = next(q for q in snap["quotas"] if q["window"] == "five_hour")["spend"]

    assert window["reset_reported"] is True
    assert datetime.fromisoformat(window["start"]) == datetime.fromisoformat(spend["since"])
    assert datetime.fromisoformat(window["expires_at"]) == pytest.approx(
        NOW + timedelta(minutes=180), abs=timedelta(seconds=1)
    )
    assert window["remaining_seconds"] == pytest.approx(180 * 60, abs=2)
    assert window["requests"] == spend["requests"] == 2
    assert window["cost_usd"] == spend["subtotals"]["api_equivalent"] == 25.0


def test_no_usage_in_claudes_open_window_means_no_current_window(store: Store) -> None:
    """The inferred window would still look open here, but Claude has already
    reset it - showing it would describe a window that no longer exists."""
    store.upsert_events([_ev("before", cost=300.0, basis=CostBasis.API_EQUIVALENT, minutes=130)])
    store.record_quota([_five_hour(resets_in_minutes=180)])
    assert build_snapshot(store, now=NOW)["current_window"] is None


def test_without_a_reported_reset_the_window_is_inferred(store: Store) -> None:
    store.upsert_events(
        [
            _ev("w1", cost=4.0, basis=CostBasis.API_EQUIVALENT, minutes=90),
            _ev("w2", cost=1.0, basis=CostBasis.API_EQUIVALENT, minutes=2),
        ]
    )
    store.record_quota([_five_hour(resets_in_minutes=None)])
    window = build_snapshot(store)["current_window"]
    assert window["reset_reported"] is False
    assert window["requests"] == 2
    assert datetime.fromisoformat(window["start"]) == pytest.approx(
        NOW - timedelta(minutes=90), abs=timedelta(seconds=1)
    )


def test_a_reported_window_is_not_compared_with_the_window_it_replaces(store: Store) -> None:
    """The inferred window overlaps Claude's; counting it as history would put
    the window's own usage into the median it is measured against."""
    day = 60 * 24
    store.upsert_events(
        [
            _ev("past-1", cost=10.0, basis=CostBasis.API_EQUIVALENT, minutes=3 * day),
            _ev("past-2", cost=10.0, basis=CostBasis.API_EQUIVALENT, minutes=2 * day),
            _ev("past-3", cost=40.0, basis=CostBasis.API_EQUIVALENT, minutes=1 * day),
            _ev("before", cost=300.0, basis=CostBasis.API_EQUIVALENT, minutes=130),
            _ev("in", cost=5.0, basis=CostBasis.API_EQUIVALENT, minutes=10),
        ]
    )
    store.record_quota([_five_hour(resets_in_minutes=180)])
    # Median of the three past windows is $10. With the overlapping $305 window
    # counted it would be $40, and the ratio 0.125.
    assert build_snapshot(store, now=NOW)["current_window"]["relative_to_median"] == 0.5


def test_sparkline_has_one_entry_per_day_and_never_a_false_zero(store: Store) -> None:
    """A day with any unpriced usage was listed twice, once at $0."""
    day = 60 * 24
    store.upsert_events(
        [
            _ev("priced", cost=3.0, basis=CostBasis.API_EQUIVALENT, minutes=2 * day),
            _ev("mixed", model="mystery", cost=None, basis=CostBasis.UNPRICED, minutes=2 * day),
            _ev("only", model="mystery", cost=None, basis=CostBasis.UNPRICED, minutes=1 * day),
        ]
    )
    sparkline = build_snapshot(store, now=NOW)["sparkline"]
    days = [row["day"] for row in sparkline]
    assert len(days) == len(set(days)) == 2
    assert [row["cost_usd"] for row in sparkline] == [3.0, None]
