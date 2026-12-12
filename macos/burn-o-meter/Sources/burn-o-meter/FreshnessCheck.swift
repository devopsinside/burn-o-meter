import AppKit
import Foundation
import SwiftUI

/// A freshness regression check, run in CI as `burn-o-meter --check-freshness`.
///
/// Both bugs this guards against shipped, and neither showed up in a build, a
/// layout check, or any engine test.
///
/// A quota's age used to be read straight out of the payload's `age_seconds`,
/// which the writer computes once and never revises. When nothing rewrote the
/// snapshot — the normal case, since the background agent is optional and off by
/// default — that number stayed frozen, so a reading hours past its sampling
/// interval still classified as `current` and its percentage kept being shown as
/// a statement about now. Real usage moved on; the menu bar did not.
///
/// The paired failure was that nothing on the poll timer regenerated the payload
/// at all, so the only thing that advanced the number was opening the popover.
/// That part is asserted in `AppDelegate.tick()`; what is checked here is that
/// age tracks the wall clock, and that the classification degrades as it grows.
enum FreshnessCheck {
    static func run() -> Never {
        var failures: [String] = []

        func check(_ label: String, _ condition: Bool, _ detail: String = "") {
            if condition {
                print("  ✓ \(label)")
            } else {
                failures.append(label)
                print("  ✗ \(label)\(detail.isEmpty ? "" : " — \(detail)")")
            }
        }

        func quota(observedSecondsAgo: Double?, reported: Int?, percent: Double = 85) -> Quota {
            Quota(
                provider: "claude", window: "five_hour", usedPercent: percent,
                windowMinutes: 300, resetsAt: nil, planType: "max20", isExact: true,
                observedAt: observedSecondsAgo.map { Date().addingTimeInterval(-$0) },
                reportedAgeSeconds: reported
            )
        }

        print("freshness")

        // The bug itself: a reading observed long ago, in a payload whose writer
        // recorded it as one minute old. Age must come from the clock.
        let frozen = quota(observedSecondsAgo: 4 * 3600, reported: 60)
        check("age is derived from observed_at, not the payload's age_seconds",
              (frozen.ageSeconds ?? 0) > 3600,
              "got \(frozen.ageSeconds.map(String.init) ?? "nil")s, expected > 3600")
        check("a four-hour-old reading classifies as stale",
              frozen.freshness == .stale,
              "got \(frozen.freshness)")

        // ...and therefore cannot lead the menu bar.
        var snapshot = Snapshot()
        snapshot.quotas = [frozen]
        snapshot.subtotalsByBasis = ["api_equivalent": 12.34]
        check("a stale reading is not offered as the primary quota",
              snapshot.primaryQuota == nil)
        check("its percentage does not reach the menu bar",
              !snapshot.menuBarTitle(style: .full).contains("%"),
              "title was \"\(snapshot.menuBarTitle(style: .full))\"")

        // The classification boundaries, so a future edit cannot quietly widen them.
        check("under 5 minutes is current",
              quota(observedSecondsAgo: 120, reported: nil).freshness == .current)
        check("10 minutes is lagging, since the source samples every ~15",
              quota(observedSecondsAgo: 600, reported: nil).freshness == .lagging)
        check("45 minutes is stale",
              quota(observedSecondsAgo: 2701, reported: nil).freshness == .stale)

        // A fresh reading must still lead, including at the limit — the report was
        // that 100% never arrived, so the top of the range is asserted explicitly.
        var atLimit = Snapshot()
        atLimit.quotas = [quota(observedSecondsAgo: 60, reported: 60, percent: 100)]
        atLimit.subtotalsByBasis = ["api_equivalent": 12.34]
        check("100% reaches the menu bar",
              atLimit.menuBarTitle(style: .oneNumber).contains("100%"),
              "title was \"\(atLimit.menuBarTitle(style: .oneNumber))\"")

        // The spend beside a percentage covers the same window. At 01:57 the bar
        // read "76% ~$2.9": the window had opened at 23:21 and held $31.66, but
        // the figure shown was today's, since midnight.
        print("menu bar spend")
        var straddling = Snapshot()
        var window = quota(observedSecondsAgo: 30, reported: nil, percent: 76)
        window.reportsSpend = true
        window.spend = WindowSpend(requests: 106, subtotalsByBasis: ["api_equivalent": 31.66])
        straddling.quotas = [window]
        straddling.subtotalsByBasis = ["api_equivalent": 2.88]
        check("the spend shown is the window's, not the day's",
              straddling.menuBarTitle(style: .full) == "76%  ~$31.66"
                  && straddling.menuBarTitle(style: .compact) == "76% ~$32",
              "titles were \"\(straddling.menuBarTitle(style: .full))\", "
                  + "\"\(straddling.menuBarTitle(style: .compact))\"")
        var unknownStart = straddling
        unknownStart.quotas[0].spend = nil
        check("a window with no known start shows its percentage alone",
              unknownStart.menuBarTitle(style: .full) == "76%",
              "title was \"\(unknownStart.menuBarTitle(style: .full))\"")
        var olderEngine = straddling
        olderEngine.quotas[0].reportsSpend = false
        olderEngine.quotas[0].spend = nil
        check("an engine that reports no window spend keeps the day's figure",
              olderEngine.menuBarTitle(style: .full) == "76%  ~$2.88",
              "title was \"\(olderEngine.menuBarTitle(style: .full))\"")
        var noQuota = Snapshot()
        noQuota.subtotalsByBasis = ["api_billed": 4.5]
        check("without a percentage, the title is the day's spend",
              noQuota.menuBarTitle(style: .full) == "$4.50",
              "title was \"\(noQuota.menuBarTitle(style: .full))\"")

        // Between five-hour windows the bar falls back to the weekly one, and must
        // say so: unmarked, "42% ~$123" read as the five-hour figure beside a huge
        // spend, at 02:43 with nothing used that day.
        print("menu bar names a window longer than five hours")
        var weekly = Snapshot()
        var week = Quota(
            provider: "claude", window: "seven_day", usedPercent: 42, windowMinutes: 10080,
            resetsAt: nil, planType: nil, isExact: true,
            observedAt: Date().addingTimeInterval(-900), reportedAgeSeconds: nil
        )
        week.reportsSpend = true
        week.spend = WindowSpend(requests: 954, subtotalsByBasis: ["api_equivalent": 122.81])
        weekly.quotas = [week]
        check("the weekly reading is labelled, and compact drops its spend for width",
              weekly.menuBarTitle(style: .full) == "7d 42%  ~$123"
                  && weekly.menuBarTitle(style: .compact) == "7d 42%"
                  && weekly.menuBarTitle(style: .oneNumber) == "7d 42%",
              "titles were \"\(weekly.menuBarTitle(style: .full))\", "
                  + "\"\(weekly.menuBarTitle(style: .compact))\", "
                  + "\"\(weekly.menuBarTitle(style: .oneNumber))\"")
        check("the five-hour reading stays unlabelled",
              straddling.menuBarTitle(style: .compact) == "76% ~$32")
        var weeklyAtLimit = weekly
        weeklyAtLimit.quotas[0] = Quota(
            provider: "claude", window: "seven_day", usedPercent: 97, windowMinutes: 10080,
            resetsAt: nil, planType: nil, isExact: true,
            observedAt: Date(), reportedAgeSeconds: nil
        )
        let tagged = weeklyAtLimit.menuBarTitle(style: .compact)
        check("the label is not coloured with the reading",
              MenuBarTitle.warningRange(in: tagged, percent: 97, warn: true)
                  == NSRange(location: 3, length: 3) && tagged == "7d 97%",
              "title \"\(tagged)\"")

        // The popover has to show the menu bar's figure somewhere. It showed only
        // the day's: "28% ~$11" in the bar, "~$58.17" on opening, and no $11.
        print("menu bar spend, traced in the popover")
        check("the window's row carries the menu bar's figure",
              straddling.quotas[0].spendLine == "~$31.66 · 106 requests from this Mac in this window",
              "row was \"\(straddling.quotas[0].spendLine ?? "nil")\"")
        check("the hover text names what each figure covers",
              straddling.menuBarToolTip == "Claude 5-hour window: 76% used\n"
                  + "~$31.66 · 106 requests from this Mac in this window\n"
                  + "Today: ~$2.88",
              "tooltip was \"\(straddling.menuBarToolTip)\"")
        var twoBases = straddling
        twoBases.quotas[0].spend = WindowSpend(
            requests: 1, subtotalsByBasis: ["api_equivalent": 3, "api_billed": 2])
        check("two bases stay two figures, never a sum",
              twoBases.quotas[0].spendLine
                  == "~$3.00 · $2.00 · 1 request from this Mac in this window",
              "row was \"\(twoBases.quotas[0].spendLine ?? "nil")\"")
        var unpricedOnly = straddling
        unpricedOnly.quotas[0].spend = WindowSpend(requests: 4, subtotalsByBasis: [:])
        check("unpriced usage is not shown as $0",
              unpricedOnly.quotas[0].spendLine
                  == "4 requests from this Mac in this window, no published rate",
              "row was \"\(unpricedOnly.quotas[0].spendLine ?? "nil")\"")
        var idle = straddling
        idle.quotas[0].spend = WindowSpend(requests: 0, subtotalsByBasis: [:])
        check("a window used only elsewhere says so",
              idle.quotas[0].spendLine == "nothing from this Mac in this window",
              "row was \"\(idle.quotas[0].spendLine ?? "nil")\"")
        check("no row text when the start is unknown or the engine is older",
              unknownStart.quotas[0].spendLine == nil && olderEngine.quotas[0].spendLine == nil)
        check("without a percentage, the hover text is the day's",
              noQuota.menuBarToolTip == "Today: $4.50",
              "tooltip was \"\(noQuota.menuBarToolTip)\"")

        // A payload with no observed_at at all still has to work, or an older
        // engine writing an older schema would show no quota rather than a lagging
        // one.
        let legacy = quota(observedSecondsAgo: nil, reported: 900)
        check("a payload without observed_at falls back to age_seconds",
              legacy.ageSeconds == 900 && legacy.freshness == .lagging,
              "age \(legacy.ageSeconds.map(String.init) ?? "nil"), \(legacy.freshness)")

        // Clock skew: a reading stamped in the future must not read as negative age
        // and must not be treated as anything other than current.
        let future = quota(observedSecondsAgo: -120, reported: nil)
        check("a future timestamp clamps to zero rather than going negative",
              future.ageSeconds == 0 && future.freshness == .current,
              "age \(future.ageSeconds.map(String.init) ?? "nil")")

        // The menu bar's nearly-exhausted colour. Pure function, so checked directly.
        print("menu bar limit colour")
        func range(_ text: String, _ percent: Double?, warn: Bool = true) -> NSRange? {
            MenuBarTitle.warningRange(in: text, percent: percent, warn: warn)
        }
        check("below the threshold stays uncoloured",
              range("89%  ~$44.05", 89) == nil)
        check("at the threshold, the reading is coloured",
              range("90%  ~$44.05", 90) == NSRange(location: 0, length: 3))
        check("at the limit, the whole reading is coloured",
              range("100%  ~$44.05", 100) == NSRange(location: 0, length: 4))
        // 89.6 displays as "90%". Colouring by the raw value would leave a figure
        // reading 90 uncoloured, disagreeing with itself.
        check("a reading that displays as 90% is coloured as 90%",
              range("90%  ~$44.05", 89.6) == NSRange(location: 0, length: 3),
              "range was \(String(describing: range("90%  ~$44.05", 89.6)))")
        check("only the percentage, never the spend beside it",
              range("~$44.05  95%", 95) == NSRange(location: 9, length: 3),
              "range was \(String(describing: range("~$44.05  95%", 95)))")
        check("switched off, nothing is coloured",
              range("95%  ~$44.05", 95, warn: false) == nil)
        check("a title without a reading is left alone",
              range("~$44.05", nil) == nil && range("", 95) == nil)

        // The colour is the popover's own for this level, not a second opinion.
        let title = MenuBarTitle.attributed("95%  ~$44.05", percent: 95, warn: true)
        let applied = title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        let spend = title.attribute(.foregroundColor, at: 5, effectiveRange: nil)
        let popover = NSColor(Theme.quotaState(95).color)
        // Components with a tolerance, not NSColor ==, which can differ on the float
        // representation of the same colour and would make this check flaky.
        func rgb(_ color: NSColor?) -> [CGFloat]? {
            guard let c = color?.usingColorSpace(.sRGB) else { return nil }
            return [c.redComponent, c.greenComponent, c.blueComponent]
        }
        let sameColour: Bool = {
            guard let a = rgb(applied), let b = rgb(popover) else { return false }
            return zip(a, b).allSatisfy { abs($0 - $1) < 0.01 }
        }()
        check("the colour matches the popover's for the same reading", sameColour,
              "menu bar \(String(describing: rgb(applied))) vs popover \(String(describing: rgb(popover)))")
        check("the spend keeps the button's own colour",
              spend == nil)
        // Right on the edge, where rounding changes the answer. 90 and 89.4 classify
        // the same way whether or not the value is rounded, so they cannot tell
        // whether the popover rounds at all - reverting its rounding passed every
        // other check here.
        check("the popover classifies a reading shown as 90% as nearly exhausted",
              Theme.quotaState(89.6).label == "nearly exhausted",
              "89.6 was \"\(Theme.quotaState(89.6).label)\"")
        check("the popover and the menu bar agree on where the threshold is",
              Theme.quotaState(90).label == "nearly exhausted"
                  && Theme.quotaState(89.4).label == "getting full"
                  && Theme.isNearlyExhausted(90) && !Theme.isNearlyExhausted(89.4))

        // Money never reads as zero when something was spent. A few cents
        // rendered as "$0.0" in the compact title, beside a real day of usage.
        check("a few cents is not shown as nothing, in either title style",
              Format.moneyTight(0.046) == "$0.05" && Format.money(0.004) == "<$0.01"
                  && Format.moneyTight(0.004) == "<$0.01",
              "\(Format.moneyTight(0.046)), \(Format.money(0.004)), \(Format.moneyTight(0.004))")
        check("zero is still zero, and larger amounts keep their short forms",
              Format.money(0) == "$0.00" && Format.moneyTight(4.18) == "$4.2"
                  && Format.moneyTight(47.97) == "$48" && Format.money(147.4) == "$147",
              "\(Format.money(0)), \(Format.moneyTight(4.18)), \(Format.moneyTight(47.97))")

        // The menu bar icon hid behind the notch: macOS kept placing it, under
        // the notch, where nothing is drawn, and its window still said visible.
        // Measured: x 679 inside a notch spanning 562…718.
        check("an item under or left of the notch counts as hidden",
              MenuBarFit.isHidden(itemMinX: 679, notchRightEdge: 718)
                  && MenuBarFit.isHidden(itemMinX: 300, notchRightEdge: 718))
        check("an item right of the notch, or on a display without one, is visible",
              !MenuBarFit.isHidden(itemMinX: 900, notchRightEdge: 718)
                  && !MenuBarFit.isHidden(itemMinX: 718, notchRightEdge: 718)
                  && !MenuBarFit.isHidden(itemMinX: 10, notchRightEdge: nil))
        check("an item running past its display's edge counts as hidden",
              MenuBarFit.isOffScreen(item: NSRect(x: 2587, y: 0, width: 1028, height: 24),
                                     screen: NSRect(x: 1280, y: 0, width: 1920, height: 1080))
                  && !MenuBarFit.isOffScreen(item: NSRect(x: 2597, y: 0, width: 73, height: 24),
                                             screen: NSRect(x: 1280, y: 0, width: 1920, height: 1080)))

        // The slot's width changes as rarely as possible: v0.6.7 flipped it on
        // every app switch and macOS drew the title over the neighbouring icons.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let grow = MenuBarWidth.next(current: 82, needed: 116, narrowerSince: nil, now: t0)
        check("a wider title grows the slot at once", grow.width == 116 && grow.narrowerSince == nil)
        let dip = MenuBarWidth.next(current: 116, needed: 82, narrowerSince: nil, now: t0)
        let still = MenuBarWidth.next(current: 116, needed: 82, narrowerSince: dip.narrowerSince,
                                      now: t0.addingTimeInterval(599))
        let shrunk = MenuBarWidth.next(current: 116, needed: 82, narrowerSince: dip.narrowerSince,
                                       now: t0.addingTimeInterval(600))
        check("a narrower title keeps the slot for ten minutes, then shrinks it",
              dip.width == 116 && dip.narrowerSince == t0 && still.width == 116 && shrunk.width == 82,
              "\(dip.width) \(still.width) \(shrunk.width)")
        let back = MenuBarWidth.next(current: 116, needed: 116, narrowerSince: t0, now: t0.addingTimeInterval(300))
        check("a title that widens again cancels a pending shrink", back.width == 116 && back.narrowerSince == nil)
        check("the length is the content alone; macOS adds its own padding",
              MenuBarWidth.needed(contentWidth: 99.5) == 100 && MenuBarWidth.needed(contentWidth: 15.5) == 16)

        if failures.isEmpty {
            print("freshness ok")
            exit(0)
        }
        print("freshness FAILED: \(failures.count) of the above")
        exit(1)
    }
}
