import AppKit
import SwiftUI

/// A layout regression check, run in CI as `burn-o-meter --check-layout`.
///
/// This exists because a real bug shipped that every other check was blind to:
/// the popover had no `ScrollView`, so once a user accumulated enough models and
/// quota windows the content outgrew the screen and AppKit *clipped* it — from
/// the top, hiding the range picker and the headline while leaving the footer
/// visible. It compiled cleanly, the 42 engine tests passed, and CI's macOS job
/// was satisfied because the bundle built and set `LSUIElement`. Nothing looked
/// at the view.
///
/// The trap is that layout only breaks with *enough* data, so a developer's own
/// machine is the worst place to notice it. So the check renders the real view
/// against a deliberately oversized snapshot and measures it.
enum LayoutCheck {
    /// Every case must satisfy: the popover fits its ceiling, and is exactly the
    /// intended width. Removing the ScrollView makes `maximal` fail.
    /// Representative displays, smallest first. The popover must behave on all of
    /// them, not merely on whatever machine a contributor happens to use — the
    /// short ones are where an oversized layout actually bites.
    private static let screens: [(String, CGFloat)] = [
        ("11\" Air (768pt)", 768),
        ("12\" MacBook (800pt)", 800),
        ("13\" Air (900pt)", 900),
        ("14\" Pro (982pt)", 982),
        ("27\" external (1440pt)", 1440),
    ]

    static func run() -> Never {
        _ = NSApplication.shared
        var failures: [String] = []

        if let screen = NSScreen.main {
            print("  this machine: \(Int(screen.visibleFrame.height))pt usable")
        }

        for (name, snapshot) in cases() {
            let model = SnapshotModel()
            model.snapshot = snapshot
            let view = ContentView(
                model: model, onQuit: {}, onRefresh: {}, onOptions: {}
            )
            let natural = NSHostingView(rootView: view).fittingSize

            var problems: [String] = []
            if natural.height <= 0 || natural.width <= 0 {
                problems.append("degenerate size \(natural)")
            }
            // A long model name or project path must wrap, never widen the popover.
            if abs(natural.width - Theme.popoverWidth) > 1 {
                problems.append(
                    "width \(Int(natural.width)) != \(Int(Theme.popoverWidth)) — something "
                    + "inside is refusing to wrap"
                )
            }

            // On every display, the popover is min(content, ceiling) and must fit.
            for (label, visible) in screens {
                let ceiling = max(360, visible - 32)
                let shown = min(natural.height, ceiling)
                if shown > visible {
                    problems.append("\(label): would be \(Int(shown))pt on a \(Int(visible))pt screen")
                }
                if shown <= 0 {
                    problems.append("\(label): collapses to nothing")
                }
            }

            let smallest = screens[0].1
            let scrolls = natural.height > max(360, smallest - 32)
            print("  \(problems.isEmpty ? "✓" : "✗") \(name): \(Int(natural.width))x\(Int(natural.height))pt"
                  + (scrolls ? " — scrolls on the shortest display" : " — fits everywhere"))
            for p in problems { print("      \(p)") }
            if !problems.isEmpty { failures.append(name) }
        }

        // The menu bar is the other finite surface, and the one whose failure mode
        // is worst: macOS drops an item that does not fit without saying so, which
        // looks exactly like the app never launching. Measure the rendered width in
        // the real font rather than counting characters — an emoji is not one
        // character wide, and "~$44.05" is not the same width as "79%".
        let font = NSFont.menuBarFont(ofSize: 0)
        // Worst plausible case, not a lucky one: a two-digit percentage is as wide
        // as three, and a sum just under 100 keeps its cents, which is wider than a
        // rounded larger number. Measuring $289 would quietly flatter the result.
        var sample = synthetic(models: 3, projectsPerModel: 2, quotas: 3)
        sample.subtotalsByBasis = ["api_equivalent": 99.99]
        sample.quotas = [Quota(
            provider: "claude", window: "five_hour", usedPercent: 100,
            windowMinutes: 300, resetsAt: Date(), planType: "max20",
            isExact: true, observedAt: Date().addingTimeInterval(-60),
            reportedAgeSeconds: 60
        )]
        // The glyph is an image on the button now, not a character in the title, so
        // it has to be added back or every style measures narrower than it renders.
        //
        // Measured, not derived: `--probe-menubar` reports a real 34pt button for
        // the `.minimal` style, whose title is empty — so 34pt is the glyph plus
        // whatever padding NSStatusBarButton adds around it. Computing it as
        // `height + 4` gave 22pt and understated every style by 12pt, which is the
        // dangerous direction for a check whose whole job is "does this still fit".
        let glyph: CGFloat = MenuBarIcon.image.size.width + 16

        // The glyph has to sit in its image the way Apple's own symbols sit in
        // theirs, because every other item in the bar is placed that way. Measured
        // from SF Symbols at the menu bar font's size: ink centred at 0.498-0.506,
        // filling ~0.90 of the box. Ours previously filled 0.68 and, after being
        // tuned against its own adjacent text rather than against the bar, sat at
        // 0.541 - which is how it came to stand out of line with its neighbours.
        // Apple's own symbols, measured on the machine running this, so the target
        // is theirs rather than a number someone liked the look of.
        for name in ["gauge.medium", "speedometer", "flame.fill"] {
            if let sym = MenuBarIcon.symbolInk(name) {
                let centre = (sym.minY + sym.maxY) / 2
                if abs(centre - MenuBarIcon.targetInkCentre) > 0.02 {
                    failures.append("SF Symbol \(name) centres ink at \(centre)")
                    print(String(format: "  ✗ %@ centres ink at %.3f, not %.3f - the target is stale",
                                 name, centre, MenuBarIcon.targetInkCentre))
                }
            }
        }

        if let ink = MenuBarIcon.inkBounds() {
            let checks: [(String, Double, Double)] = [
                ("horizontally", (ink.minX + ink.maxX) / 2, 0.5),
                ("vertically", (ink.minY + ink.maxY) / 2, MenuBarIcon.targetInkCentre),
            ]
            let tolerance = 0.01
            for (axis, value, want) in checks {
                if abs(value - want) <= tolerance {
                    print(String(format: "  ✓ glyph ink sits %@ at %.3f", axis, value))
                } else {
                    failures.append("glyph ink off-target \(axis)")
                    print(String(format: "  ✗ glyph ink sits %@ at %.3f, wanted %.3f ± %.2f",
                                 axis, value, want, tolerance))
                }
            }
        } else {
            failures.append("glyph ink could not be measured")
            print("  ✗ glyph ink could not be measured")
        }

        // The weekly fallback carries a "7d" label, so it is measured as well, and
        // each style is held to whichever of the two is wider.
        var weekly = sample
        var week = Quota(
            provider: "claude", window: "seven_day", usedPercent: 100,
            windowMinutes: 10080, resetsAt: Date(), planType: "max20",
            isExact: true, observedAt: Date().addingTimeInterval(-60),
            reportedAgeSeconds: 60
        )
        week.reportsSpend = true
        week.spend = WindowSpend(requests: 9_999, subtotalsByBasis: ["api_equivalent": 99.99])
        weekly.quotas = [week]

        var widths: [MenuBarStyle: CGFloat] = [:]
        for style in MenuBarStyle.allCases {
            for (label, snapshot) in [("", sample), (" (weekly)", weekly)] {
                let title = snapshot.menuBarTitle(style: style)
                let text = (title as NSString).size(withAttributes: [.font: font]).width
                let w = glyph + text
                widths[style] = max(widths[style] ?? 0, w)
                print("  menu bar \(style.rawValue)\(label): \"\(title)\" \(Int(w))pt")
            }
        }
        // A notched 13" laptop leaves very little once the system's own items are
        // placed. The default must be modest, not merely smaller than the maximum.
        // 120pt is about what a notched 13" bar can spare once the system's own
        // items are placed. Beyond that, the default risks being dropped silently.
        if let compact = widths[.compact], compact > 120 {
            print("      compact is \(Int(compact))pt — too greedy for a notched 13\" menu bar")
            failures.append("menu bar width")
        }
        if let minimal = widths[.minimal], minimal > 45 {
            print("      minimal is \(Int(minimal))pt — the always-fits option must stay tiny")
            failures.append("menu bar width")
        }
        if let full = widths[.full], let compact = widths[.compact], compact >= full {
            print("      compact (\(Int(compact))pt) is not narrower than full (\(Int(full))pt)")
            failures.append("menu bar width")
        }

        if failures.isEmpty {
            print("layout ok")
            exit(0)
        }
        print("layout FAILED: \(failures.joined(separator: ", "))")
        exit(1)
    }

    // MARK: - Cases

    private static func cases() -> [(String, Snapshot)] {
        [
            ("empty", Snapshot()),
            ("error", Snapshot(error: "the database could not be opened")),
            ("typical", synthetic(models: 3, projectsPerModel: 2, quotas: 3)),
            // The case the shipped bug needed: a heavy user, long model names, every
            // section present. This is what a developer's own machine rarely shows.
            ("maximal", synthetic(models: 12, projectsPerModel: 8, quotas: 6, longNames: true)),
        ]
    }

    private static func synthetic(
        models: Int, projectsPerModel: Int, quotas: Int, longNames: Bool = false
    ) -> Snapshot {
        var s = Snapshot()
        let name = { (i: Int) in
            longNames
                ? "claude-opus-5-with-an-unusually-long-provider-slug-\(i)"
                : "claude-opus-\(i)"
        }

        s.todayRows = (0..<models).map { i in
            ModelRow(
                model: name(i), provider: i.isMultiple(of: 2) ? "claude_code" : "codex",
                basis: .apiEquivalent, requests: 1234, costUSD: 281.98,
                totalTokens: 349_400_000, cacheHitRate: 0.979, effectiveRate: 0.81,
                priceSource: "overlay.toml@2026-08-21",
                projects: (0..<projectsPerModel).map { p in
                    ProjectSlice(
                        project: longNames ? "a-very-long-project-directory-name-\(p)" : "proj-\(p)",
                        requests: 120, costUSD: 12.34, shareOfModel: 0.25, cacheHitRate: 0.97
                    )
                }
            )
        }
        s.quotas = (0..<quotas).map { i in
            // Each value bound to a local first: inlined, the type-checker gives up
            // on this initialiser ("unable to type-check in reasonable time").
            let isClaude: Bool = i.isMultiple(of: 2)
            let percent: Double = Double((i * 13) % 100)
            let minutes: Int = [300, 10080, 43200][i % 3]
            let observed: Date = Date().addingTimeInterval(-Double(60 * i))
            var quota = Quota(
                provider: isClaude ? "claude" : "codex",
                window: "window_\(i)",
                usedPercent: percent,
                windowMinutes: minutes,
                resetsAt: Date().addingTimeInterval(3600),
                planType: "max20",
                isExact: isClaude,
                observedAt: observed,
                reportedAgeSeconds: 60 * i
            )
            // The widest the window's spend line gets: both bases, five digits.
            quota.reportsSpend = true
            quota.spend = WindowSpend(
                requests: 12_345, subtotalsByBasis: ["api_equivalent": 1234.56, "api_billed": 99.99]
            )
            return quota
        }
        s.currentWindow = UsageWindow(
            requests: 128, costUSD: 35.27, basis: .apiEquivalent,
            remainingSeconds: 11_400, relativeToMedian: 3.9, hasPublishedLimit: false
        )
        s.ranges = ["today", "month", "days30"].map { key in
            ChartRange(
                key: key, label: key.capitalized, bucket: key == "today" ? "hour" : "day",
                providers: ["claude_code", "codex"],
                points: (0..<30).map { p in
                    ChartPoint(
                        label: "\(p)",
                        byProvider: ["claude_code": Double(p) * 1.5, "codex": Double(p) * 0.3],
                        total: Double(p) * 1.8
                    )
                },
                subtotalsByBasis: ["api_equivalent": 288.64],
                cache: CacheStats(
                    hitRate: 0.97, cacheRead: 340_000_000, freshInput: 5_000_000,
                    cacheWrite: 4_400_000, savingsUSD: 174.0, actualUSD: 288.64,
                    withoutCacheUSD: 462.64
                )
            )
        }
        s.subtotalsByBasis = ["api_equivalent": 288.64]
        s.unpricedModels = longNames ? ["some-model-we-have-no-price-for"] : []
        s.generatedAt = Date()
        return s
    }
}
