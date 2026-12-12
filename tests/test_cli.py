"""CLI smoke tests — exit codes and the absence of leakage in output."""

from __future__ import annotations

from pathlib import Path

import pytest

from burnometer.cli import main


def test_version(capsys: pytest.CaptureFixture[str]) -> None:
    with pytest.raises(SystemExit) as exc:
        main(["--version"])
    assert exc.value.code == 0
    assert "burn-o-meter" in capsys.readouterr().out


def test_doctor_runs_with_no_database(burn_home: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert main(["doctor"]) == 0
    out = capsys.readouterr().out
    assert "Providers" in out
    assert "no database yet" in out


def test_doctor_says_how_to_turn_on_the_live_claude_source(
    burn_home: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """Absent until installed, which is not the same as broken."""
    burn_home.mkdir()
    assert main(["doctor"]) == 0
    # disclosed(): in a narrow terminal the hint wraps, with cell borders between
    # its words - joining the lines alone is what failed CI at 60 columns.
    assert "statuslineinstall" in disclosed(capsys.readouterr().out)


def flat(text: str) -> str:
    """Collapse rich's line wrapping so assertions do not depend on width.

    The doctor table wraps to the terminal, so a string that fits on one line at
    80 columns is split at 60 and joined differently at 120. Tests asserting on
    prose have to compare against the unwrapped text or they only pass at
    whatever width CI happens to use.
    """
    return " ".join(text.split())


#: Rich's box-drawing characters, stripped when checking that a value is present
#: somewhere in a table - a folded cell puts a border between the halves of a URL.
_BORDERS = str.maketrans("", "", "┏┓┗┛┡┩├┤┬┴┼─━│┃╇╈╪╡╞")


def disclosed(text: str) -> str:
    """Text with wrapping and table borders removed.

    ``https://models.dev/api.json`` renders as ``https://models.d`` on one row
    and ``ev/api.json`` on the next in a narrow pane, with a cell border between
    them. Asserting a value is *present* has to survive that.
    """
    return "".join(text.translate(_BORDERS).split())


def squeezed(text: str) -> str:
    """Remove *all* whitespace - for checking that something never appears.

    A path wrapped mid-token reads as ``/Users/fired`` + ``up``, which no
    substring check for the whole path would ever match. Absence has to be
    asserted against text that cannot hide a token in a line break.
    """
    return "".join(text.split())


def test_doctor_security_lists_every_guarantee(
    burn_home: Path, capsys: pytest.CaptureFixture[str], wide_console: None
) -> None:
    assert main(["doctor", "--security"]) == 0
    capsys_out = capsys.readouterr().out
    out = flat(capsys_out)
    for gid in ("G1", "G2", "G3", "G4", "G5", "G6", "G7"):
        assert gid in out, f"{gid} missing from security report"
    assert "https://models.dev/api.json" in disclosed(capsys_out), (
        "the single egress point must be disclosed in full, not elided to fit"
    )
    assert "No telemetry" in out


def test_doctor_output_does_not_leak_home_path(
    burn_home: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """G6: reports are safe to paste into a bug report."""
    main(["doctor"])
    out = capsys.readouterr().out
    # Squeezed, not raw: the table wraps, and a home path broken across two lines
    # would slip past a plain substring check while still being fully disclosed.
    assert squeezed(str(Path.home())) not in squeezed(out), (
        "absolute home path leaked into doctor output"
    )


def test_no_subcommand_exits_nonzero() -> None:
    with pytest.raises(SystemExit) as exc:
        main([])
    assert exc.value.code != 0


def _seed(burn_home: Path) -> None:
    """Scan the bundled fixtures into a temp store."""
    from burnometer.adapters.base import LogSource
    from burnometer.adapters.claude_code import ClaudeCodeAdapter
    from burnometer.scan import scan
    from burnometer.store import Store

    fixtures = Path(__file__).parent / "fixtures" / "claude_code"

    class Scoped(ClaudeCodeAdapter):
        def sources(self):
            return [LogSource(root=fixtures, glob="*.jsonl")]

    with Store.open(burn_home / "burn.db") as store:
        scan(store, adapters=[Scoped()])


@pytest.mark.parametrize(
    "argv",
    [
        ["today"],
        ["models"],
        ["daily"],
        ["projects"],
        ["sessions"],
        ["blocks"],
        ["models", "--since", "30d"],
        ["daily", "--since", "7d", "--limit", "3"],
    ],
)
def test_report_commands_run(burn_home: Path, argv: list[str]) -> None:
    _seed(burn_home)
    assert main(argv) == 0


def test_report_commands_without_a_database_exit_nonzero(burn_home: Path) -> None:
    """Better a clear 'run scan first' than an empty table implying zero usage."""
    assert main(["models"]) == 1


def test_cost_basis_is_always_explained(
    burn_home: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """A dollar figure must never appear without saying what kind of dollars."""
    _seed(burn_home)
    capsys.readouterr()
    assert main(["models"]) == 0
    out = capsys.readouterr().out
    assert "subscription" in out or "API key" in out or "unpriced" in out


def test_blocks_output_disclaims_the_missing_denominator(
    burn_home: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """The one place a user might expect a percentage — so the absence must be
    explained rather than silently omitted."""
    _seed(burn_home)
    capsys.readouterr()
    assert main(["blocks"]) == 0
    # flat(), not a newline replace: rich pads wrapped prose to justify it, so
    # "percent of limit" broken across lines rejoins with two spaces.
    out = flat(capsys.readouterr().out)
    assert "percent of limit" in out
    assert "invented" in out


def test_today_shows_claudes_own_percentage_with_its_age(
    burn_home: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """`today` showed only Codex's quota and told Claude users none was stored,
    while the menu bar showed Claude's. A reading from a window that has since
    reset describes nothing current and is left out, as the snapshot does."""
    from datetime import UTC, datetime, timedelta

    from burnometer.models import QuotaSnapshot, QuotaSource
    from burnometer.store import Store

    _seed(burn_home)
    now = datetime.now(UTC)

    def reading(window: str, percent: float, resets: datetime, minutes: int):
        return QuotaSnapshot(
            provider="claude",
            window_name=window,
            used_percent=percent,
            observed_at=now - timedelta(minutes=12),
            source=QuotaSource.EXACT,
            window_minutes=minutes,
            resets_at=resets,
        )

    with Store.open(burn_home / "burn.db") as store:
        store.record_quota(
            [
                reading("five_hour", 43, now + timedelta(hours=2, minutes=5), 300),
                reading("seven_day", 19, now + timedelta(days=3, hours=1), 10080),
            ]
        )
        # An older window, already rolled over: must not be shown as current.
        store.record_quota(
            [
                QuotaSnapshot(
                    provider="codex",
                    window_name="primary",
                    used_percent=97,
                    observed_at=now - timedelta(hours=9),
                    source=QuotaSource.EXACT,
                    window_minutes=300,
                    resets_at=now - timedelta(hours=4),
                )
            ]
        )
    capsys.readouterr()
    assert main(["today"]) == 0
    out = flat(capsys.readouterr().out)
    assert "claude five_hour 43% used of a 5-hour window · resets in ~2h0" in out
    assert "claude seven_day 19% used of a 7-day window · resets in ~3d" in out
    assert "as of 12m ago" in out
    assert "stores no quota" not in out
    assert "97%" not in out


def test_today_counts_the_window_its_percentage_describes(
    burn_home: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """`today` printed the window inferred from the transcripts ("~2h50m left",
    every request since the first one) above Claude's own reading of the same
    window ("resets in ~2h59m"). Both lines now describe Claude's window."""
    import json
    from datetime import UTC, datetime, timedelta

    from burnometer.models import CostBasis, QuotaSnapshot, QuotaSource, TokenCounts, UsageEvent
    from burnometer.store import Store

    now = datetime.now(UTC)

    def event(key: str, minutes: int, cost: float) -> UsageEvent:
        return UsageEvent(
            event_key=key,
            provider="claude_code",
            model="claude-opus-5",
            ts=now - timedelta(minutes=minutes),
            tokens=TokenCounts(input=100, output=200),
            project="demo",
            cost_usd=cost,
            cost_basis=CostBasis.API_EQUIVALENT,
            price_source="test",
        )

    burn_home.mkdir()
    with Store.open(burn_home / "burn.db") as store:
        store.upsert_events([event("before", 130, 300.0), event("in", 10, 5.0)])
        store.record_quota(
            [
                QuotaSnapshot(
                    provider="claude",
                    window_name="five_hour",
                    used_percent=28,
                    observed_at=now - timedelta(minutes=1),
                    source=QuotaSource.EXACT,
                    window_minutes=300,
                    resets_at=now + timedelta(hours=3),
                )
            ]
        )
    capsys.readouterr()
    assert main(["today"]) == 0
    out = flat(capsys.readouterr().out)
    assert "current 5h window ~$5.00 over 1 request · ~2h59m left" in out
    assert "resets in ~2h59m" in out

    assert main(["today", "--json"]) == 0
    window = json.loads(capsys.readouterr().out)["current_window"]
    assert window["requests"] == 1
    assert window["cost_usd"] == 5.0


def test_bad_since_value_is_reported_clearly(burn_home: Path) -> None:
    _seed(burn_home)
    with pytest.raises(ValueError, match="cannot read"):
        main(["models", "--since", "whenever"])


def test_readme_pins_the_current_version():
    """The README has gone stale on three separate releases.

    It names the version in prose and pins it inside install URLs that a reader will
    copy verbatim - a stale URL there does not merely read as out of date, it
    installs the wrong build.
    """
    import re
    from pathlib import Path

    from burnometer import __version__

    root = Path(__file__).resolve().parent.parent
    readme = (root / "README.md").read_text()

    status = re.search(r"Status: alpha \(v([0-9]+\.[0-9]+\.[0-9]+)\)", readme)
    assert status, "README no longer states a status version"
    assert status.group(1) == __version__, (
        f"README says v{status.group(1)}, package is {__version__}"
    )

    # Every doc, not just the README: install URLs moved to docs/install.md once,
    # which left this test passing against a file that no longer contained any.
    docs = [readme] + [f.read_text() for f in sorted(root.glob("docs/*.md"))]
    names = ["README.md"] + [f.name for f in sorted(root.glob("docs/*.md"))]
    for name, text in zip(names, docs, strict=True):
        pinned = set(re.findall(r"burn_o_meter-([0-9]+\.[0-9]+\.[0-9]+)\.tar\.gz", text))
        assert pinned <= {__version__}, (
            f"{name} pins {sorted(pinned - {__version__})} in an install URL, "
            f"package is {__version__}"
        )
    # And the guard must actually be guarding something.
    assert any("burn_o_meter-" in t for t in docs), "no install URL found to check"


def test_homebrew_formula_matches_the_package_version():
    """The formula shipped v0.2.0 while the package was 0.3.0.

    That is not merely untidy: the bottles workflow builds from the formula, so it
    produced 0.2.0 bottles and attached them to the v0.3.0 release. A stale formula
    silently ships the wrong software.
    """
    import re
    from pathlib import Path

    from burnometer import __version__

    formula = Path(__file__).resolve().parent.parent / "Formula" / "burn-o-meter.rb"
    if not formula.exists():  # pragma: no cover - formula is optional in a checkout
        return
    text = formula.read_text()

    # The source is the tag archive (.../archive/refs/tags/vX.Y.Z.tar.gz) rather than
    # a release asset, so the version lives in the tag, not a filename.
    url = re.search(r'^\s*url "([^"]+)"', text, re.MULTILINE)
    assert url, "formula has no source url"
    assert f"/v{__version__}.tar.gz" in url.group(1) or f"-{__version__}.tar.gz" in url.group(1), (
        f"formula url {url.group(1)!r} does not point at version {__version__}"
    )

    # A bottle block, when present, must be for the same version.
    root = re.search(r'root_url "([^"]+)"', text)
    if root:
        assert __version__ in root.group(1), (
            f"bottle root_url {root.group(1)!r} is not for version {__version__}"
        )


def test_install_and_uninstall_scripts_are_present_and_executable():
    """These are the first and last thing a user runs.

    A README that promises `./install.sh` and a repository that does not ship it,
    or ships it without the executable bit, fails at the worst possible moment.
    """
    from pathlib import Path

    root = Path(__file__).resolve().parent.parent
    for name in ("install.sh", "uninstall.sh"):
        script = root / name
        assert script.exists(), f"{name} is missing"
        assert script.stat().st_mode & 0o111, f"{name} is not executable"
        text = script.read_text()
        assert text.startswith("#!"), f"{name} has no shebang"
        assert "set -euo pipefail" in text, f"{name} does not fail fast"


def test_readme_documents_the_scripts_it_promises():
    """Every script the README tells someone to run must actually exist."""
    import re
    from pathlib import Path

    root = Path(__file__).resolve().parent.parent
    readme = (root / "README.md").read_text()

    for match in re.findall(r"(?:^|\s)\./([a-z0-9_-]+\.sh)", readme):
        assert (root / match).exists(), f"README references ./{match}, which does not exist"

    # The distinction that caused real confusion: package managers install the CLI
    # only, and the menu bar app is a separate build.
    assert "command line tool only" in readme, (
        "README must say plainly that brew/pipx/uv do not install the menu bar app"
    )


def test_docs_do_not_contradict_each_other_on_the_login_item():
    """The troubleshooting table once blamed a full menu bar for a missing icon.

    That is the rarer cause. The common one is that nothing starts the app, because
    macOS will not register a login item for an app outside /Applications — and a
    wrong first answer sends people to reorder their menu bar instead of fixing it.
    """
    from pathlib import Path

    faq = (Path(__file__).resolve().parent.parent / "docs" / "faq.md").read_text()
    assert "--enable-login-item" in faq, "troubleshooting must mention the login item fix"

    reboot = faq.index("missing after a reboot")
    full_bar = faq.index("ran out of room in the menu bar")
    assert reboot < full_bar, "the login-item cause must be listed before the full-menu-bar one"


def test_every_markdown_link_resolves():
    """Broken links are the quiet way documentation stops being trustworthy.

    Checks relative file links and heading anchors, in-file and across files, using
    GitHub's slug rules.
    """
    import re
    from pathlib import Path

    root = Path(__file__).resolve().parent.parent

    def slug(heading: str) -> str:
        s = re.sub(r"[^\w\s-]", "", heading.strip().lower())
        return re.sub(r"\s+", "-", s).strip("-")

    def headings(text: str) -> set[str]:
        return {slug(m) for m in re.findall(r"^#{1,6}\s+(.+)$", text, re.M)}

    problems = []
    for md in list(root.glob("*.md")) + list((root / "docs").glob("*.md")):
        text = md.read_text()
        own = headings(text)

        for anchor in re.findall(r"\]\(#([a-z0-9_-]+)\)", text):
            if anchor not in own:
                problems.append(f"{md.name}: #{anchor} matches no heading in the same file")

        for path in re.findall(r"\]\(([A-Za-z0-9_./-]+\.md)\)", text):
            if not (md.parent / path).exists():
                problems.append(f"{md.name}: {path} does not exist")

        for path, anchor in re.findall(r"\]\(([A-Za-z0-9_./-]+\.md)#([a-z0-9_-]+)\)", text):
            target = md.parent / path
            if not target.exists():
                problems.append(f"{md.name}: {path} does not exist")
            elif anchor not in headings(target.read_text()):
                problems.append(f"{md.name}: {path}#{anchor} matches no heading there")

    assert not problems, "broken documentation links:\n  " + "\n  ".join(problems)


def test_changelog_has_an_entry_for_the_current_version():
    """A release with no changelog entry is a release nobody can read.

    Checked here rather than remembered, because the version is bumped in five
    places and the changelog is the one with no other test holding it accountable.
    """
    import re
    from pathlib import Path

    from burnometer import __version__

    changelog = (Path(__file__).resolve().parent.parent / "CHANGELOG.md").read_text()
    assert f"## [{__version__}]" in changelog, f"CHANGELOG.md has no '## [{__version__}]' section"

    # And the link reference at the bottom must resolve to the matching tag.
    link = re.search(rf"^\[{re.escape(__version__)}\]:\s*(\S+)", changelog, re.M)
    assert link, f"no link reference for {__version__}"
    assert f"/v{__version__}" in link.group(1), (
        f"the {__version__} link points at {link.group(1)!r}"
    )


def test_doctor_billing_advice_actually_works(
    burn_home: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """Following doctor's own instruction must change what doctor reports.

    ``doctor`` prints ``set billing.<provider> = "api"`` for anything it priced
    as API-equivalent by assumption. It resolved the provider with
    ``getattr(cfg.billing, provider)``, which returns the default for every
    provider the dataclass does not name — so the advice was a no-op and the
    label never changed.

    Deliberately exercised with **opencode**, not claude_code: the broken lookup
    worked fine for the two providers that have their own dataclass field, and a
    test using one of those passes with the bug fully present.
    """
    from burnometer.adapters.base import LogSource
    from burnometer.adapters.opencode import OpenCodeAdapter
    from burnometer.scan import scan
    from burnometer.store import Store

    fixtures = Path(__file__).parent / "fixtures" / "opencode"

    class Scoped(OpenCodeAdapter):
        def sources(self):
            return [LogSource(root=fixtures, glob="opencode.db")]

    burn_home.mkdir(parents=True, exist_ok=True)
    with Store.open(burn_home / "burn.db") as store:
        scan(store, adapters=[Scoped()])

    # flat(), because rich wraps the table to the terminal width - CI runs at 80
    # columns and this assertion passed only on a wide terminal when written.
    def doctor_output() -> str:
        capsys.readouterr()
        assert main(["doctor"]) == 0
        return flat(capsys.readouterr().out)

    assert 'set billing.opencode = "api"' in doctor_output()

    (burn_home / "config.toml").write_text('[billing]\nopencode = "api"\n')
    out = doctor_output()
    assert "opencode: real spend (set in config)" in out, out


def test_every_shipped_adapter_is_documented() -> None:
    """A supported agent nobody can find is not supported.

    OpenCode shipped in v0.5.0 and reached v0.6.0 without appearing in
    SECURITY.md at all — while keeping OAuth tokens in the same database file the
    adapter opens. That is the one document where an omission matters most, and
    nothing was checking it.
    """
    from pathlib import Path

    from burnometer.adapters import get_adapters

    root = Path(__file__).resolve().parent.parent
    readme = (root / "README.md").read_text()
    security = (root / "SECURITY.md").read_text()

    for adapter in get_adapters():
        if not adapter.implemented:
            continue
        name = adapter.display_name
        assert name in readme, f"{name} is not in the README's supported-agents section"

        # Matched on the adapter's own name, not on the roots it resolves at
        # runtime: `sources()` yields only roots that exist, so on a bare CI
        # runner with no ~/.claude it returns an empty list and the assertion
        # silently had nothing to check. Naming each agent is also the clearer
        # document — the table cited paths and never said "Claude Code".
        assert name in security, (
            f"SECURITY.md never mentions {name}, though every adapter so far has "
            "had credentials or prompt text inside the tree it reads"
        )


def test_every_relocation_variable_is_documented() -> None:
    """`doctor` names the variable when a location is missing; the docs must too."""
    import re
    from pathlib import Path

    root = Path(__file__).resolve().parent.parent
    docs = (root / "README.md").read_text() + (root / "docs" / "faq.md").read_text()

    # Read out of the adapter modules rather than from `sources()`, which yields
    # only roots that exist: on a runner with no agent trees it returns nothing
    # and this test quietly checked nothing at all.
    adapters_dir = root / "src" / "burnometer" / "adapters"
    declared = set(
        re.findall(
            r'^\s*ENV_VAR\s*=\s*"([A-Z0-9_]+)"',
            "\n".join(f.read_text() for f in adapters_dir.glob("*.py")),
            re.M,
        )
    )
    assert len(declared) >= 4, f"expected one env var per relocatable adapter, found {declared}"

    for env_var in sorted(declared):
        assert env_var in docs, (
            f"{env_var} relocates an agent's data but appears in neither the README nor the FAQ"
        )


def test_the_app_knows_every_cost_basis_the_engine_can_write() -> None:
    """The two enums have to agree, and nothing made them.

    `SnapshotFile` decodes with `CostBasis(rawValue:) ?? .unpriced`, so a basis the
    app has not been taught does not render as unknown — it renders as "no
    published rate for these models", which is a specific and wrong claim about
    someone's money. `not_metered` was added to the engine precisely because
    "unpriced" was the wrong thing to say.

    Checked from the Python side because that is where the values originate and
    where the test suite lives.
    """
    import re
    from pathlib import Path

    from burnometer.models import CostBasis

    swift = (
        Path(__file__).resolve().parent.parent
        / "macos/burn-o-meter/Sources/burn-o-meter/Models.swift"
    ).read_text()
    known = set(re.findall(r'case \w+ = "([a-z_]+)"', swift))
    engine = {b.value for b in CostBasis}

    missing = engine - known
    assert not missing, (
        f"the macOS app has no case for {sorted(missing)}, so it would label "
        "those events 'no published rate' — teach Models.swift about them"
    )


def test_the_pypi_page_has_no_link_that_breaks_on_pypi() -> None:
    """PyPI renders the package's readme as the project page, where a relative
    link or image resolves against pypi.org and breaks. That is why the page is
    its own short file - and every link in it has to stay absolute."""
    import re
    import tomllib

    root = Path(__file__).resolve().parent.parent
    meta = tomllib.loads((root / "pyproject.toml").read_text())["project"]
    assert meta["readme"] == "docs/pypi.md"

    page = (root / "docs" / "pypi.md").read_text()
    targets = re.findall(r"\]\(([^)]+)\)", page) + re.findall(r'src="([^"]+)"', page)
    assert targets, "the page lost its links entirely"
    relative = [t for t in targets if not t.startswith("https://")]
    assert not relative, f"relative links break on pypi.org: {relative}"
    assert "pipx install burn-o-meter" in page


@pytest.mark.parametrize(("minutes_ago", "silent"), [(10, False), (6 * 24 * 60, True)])
def test_doctor_flags_a_plan_usage_file_that_stopped(
    burn_home: Path,
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    minutes_ago: int,
    silent: bool,
) -> None:
    """The Claude app can keep running and stop writing: since an October 2026
    update it polls only if its menu bar icon was opened recently. doctor said
    "ready" for a file six days silent, and the percentage froze undiagnosed."""
    import json
    import time

    home = tmp_path / "home"
    claude = home / "Library" / "Application Support" / "Claude"
    claude.mkdir(parents=True)
    t = int((time.time() - minutes_ago * 60) * 1000)
    (claude / "plan-usage-history.json").write_text(
        json.dumps({"version": 2, "samples": [{"t": t, "org": None, "u": {"fh": 5, "sd": 9}}]})
    )
    monkeypatch.setenv("HOME", str(home))
    burn_home.mkdir()

    assert main(["doctor"]) == 0
    out = disclosed(capsys.readouterr().out)
    assert ("silentsince" in out) is silent
    assert ("menubariconhasbeenopenedrecently" in out) is silent


def test_doctor_says_when_macos_has_been_hiding_the_icon(
    burn_home: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    """The app keeps running while macOS parks its icon under the notch, so it
    looks like an app that keeps disappearing. The app logs each time it finds
    itself out of sight; doctor turns that into an explanation."""
    from datetime import UTC, datetime, timedelta

    burn_home.mkdir()
    now = datetime.now(UTC)
    old = (now - timedelta(days=30)).isoformat().replace("+00:00", "Z")
    recent = (now - timedelta(hours=3)).isoformat().replace("+00:00", "Z")
    (burn_home / "menubar.log").write_text(
        f"{old} hidden x 679 w 80 on 1280pt display notch-edge 718\n"
        f"{recent} hidden x 679 w 80 on 1280pt display notch-edge 718\n"
        f"{recent} visible-as-glyph x 730 w 34 on 1280pt display notch-edge 718\n"
        "not a log line at all\n"
    )
    assert main(["doctor"]) == 0
    out = disclosed(capsys.readouterr().out)
    assert "hidthemenubaricon1timeinthelast7days" in out, "only the recent hide counts"
    assert "⌘-dragburn-o-meter" in out


def test_doctor_is_quiet_about_the_menu_bar_when_nothing_was_hidden(
    burn_home: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    burn_home.mkdir()
    (burn_home / "menubar.log").write_text("2026-10-19T10:00:00Z visible x 900 w 80\n")
    assert main(["doctor"]) == 0
    assert "hidthemenubaricon" not in disclosed(capsys.readouterr().out)


def test_no_script_pipes_into_grep_q() -> None:
    """`cmd | grep -q` under `set -o pipefail` fails with SIGPIPE when grep exits at
    its first match. In the smoke test that turned a found credential leak into a
    pass - shown with a key at the start of a 4 MB file - and in an end-to-end
    script it failed checks whose text was there. Capture, then match."""
    import re
    from pathlib import Path

    root = Path(__file__).resolve().parent.parent
    scripts = [*root.glob("*.sh"), *root.glob("scripts/*.sh"), *root.glob("macos/*.sh")]
    offenders = [
        f"{path.relative_to(root)}:{n}"
        for path in scripts
        if "pipefail" in path.read_text()
        for n, line in enumerate(path.read_text().splitlines(), 1)
        if re.search(r"\|\s*grep\s+-[A-Za-z]*q", line) and not line.lstrip().startswith("#")
    ]
    assert not offenders, f"pipes into grep -q under pipefail: {offenders}"
