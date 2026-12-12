import AppKit
import Combine
import SwiftUI

/// The data the popover renders, published so SwiftUI can update in place.
///
/// This exists because of a real bug: an earlier version rebuilt the popover's
/// `NSHostingController` on every refresh. Swapping the content view controller
/// of a *shown* NSPopover makes it re-layout from the new controller's initial
/// intrinsic size, which collapses the popover to roughly nothing a second or
/// two after opening. The controller is now created once and only its published
/// state changes.
final class SnapshotModel: ObservableObject {
    @Published var snapshot = Snapshot()
    @Published var isRefreshing = false
}

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let model = SnapshotModel()
    private var timer: Timer?

    /// Built once and reused. Rebuilding an NSMenu on each click loses the
    /// highlight state the system draws while it is open.
    private lazy var optionsMenu = makeOptionsMenu()

    /// Polling a small local JSON file. Cheap enough to feel live, and it picks up
    /// a background agent's writes the moment they land.
    private let pollInterval: TimeInterval = 2

    /// How stale the payload may get before the app scans for itself.
    ///
    /// Re-reading the file was the only thing on the timer, which assumed something
    /// else keeps it current. The background agent is optional and off by default,
    /// so on most machines nothing did: the menu bar then only changed when the
    /// popover was opened, because that is the one path that scans. A meter that
    /// updates when you look at it is not a meter.
    ///
    /// A scan is 15-250ms against a warm database, so a minute is generous. It is
    /// skipped whenever the payload is already fresher than this, which is exactly
    /// the case when the agent *is* running - so the two never duplicate work.
    private let scanInterval: TimeInterval = 60

    /// Guards against a second scan starting while one is still running: the timer
    /// keeps firing regardless of how long a scan takes.
    private var isScanning = false

    /// Whether the item was out of sight at the last check, so only changes are
    /// logged.
    private var lastHidden: Bool?
    /// Since when the title has wanted a narrower slot than it has - see
    /// MenuBarWidth.
    private var narrowerSince: Date?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Without a name macOS cannot remember where the item was dragged, so it
        // went back to the default spot - leftmost of the items, the first one a
        // full menu bar hides - on every launch. With one, ⌘-dragging it toward
        // Control Center sticks.
        statusItem.autosaveName = "burn-o-meter"
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.target = self
        // Right-click opens the options menu; left-click opens the popover.
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        // The glyph. A template image, so macOS tints it for the bar it lands in
        // and inverts it while the item is clicked - see MenuBarIcon.
        statusItem.button?.image = MenuBarIcon.image
        statusItem.button?.imagePosition = .imageLeading
        // A little air between glyph and number; without it they read as one word.
        statusItem.button?.imageHugsTitle = true

        // Set synchronously. With `variableLength` and no title or image the
        // button has zero width and is invisible, which looks exactly like the
        // app failing to launch. The image alone now guarantees a width, but the
        // placeholder still says the number is coming rather than absent.
        setTitle("…")
        statusItem.button?.toolTip = "burn-o-meter"

        popover.behavior = .transient
        popover.animates = false
        // Built once, then left alone.
        popover.contentViewController = NSHostingController(
            rootView: ContentView(
                model: model,
                onQuit: { NSApp.terminate(nil) },
                onRefresh: { [weak self] in self?.refresh() },
                onOptions: { [weak self] in self?.showOptionsMenu() },
                onCheckUpdates: { [weak self] in self?.checkForUpdates() }
            )
        )

        // Plugging in a monitor, unplugging one, or changing resolution all change
        // how tall the popover may be. Without this it keeps a ceiling computed for
        // a screen that is no longer there.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.sizePopoverToContent()
        }

        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    /// One poll: always re-read, and scan too if nothing else is keeping the
    /// payload current.
    private func tick() {
        reload()
        fitWidth()  // lets a pending shrink happen even when the text is unchanged
        checkFit()
        guard !isScanning, !model.isRefreshing else { return }
        let age = model.snapshot.generatedAt.map { Date().timeIntervalSince($0) }
        // No timestamp at all means nothing has been written yet, which is also a
        // reason to scan.
        if age ?? .infinity >= scanInterval { scanInBackground() }
    }

    /// A scan the user did not ask for. Deliberately does not set
    /// `isRefreshing`: that drives the popover's spinner, and a spinner appearing
    /// on its own every minute reads as the app doing something to your data.
    private func scanInBackground() {
        isScanning = true
        Engine.scan { [weak self] _ in
            guard let self else { return }
            self.isScanning = false
            self.reload()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
    }

    /// Set the status item's title, nudged down onto the glyph's centre line.
    ///
    /// A menu bar title of digits, a percent sign and a currency amount has no
    /// descender, so its ink fills only the upper part of the font box that AppKit
    /// centres - measured at rows 5…15 of a 22pt button, a centre of 10.0. An icon
    /// placed the way macOS places icons sits at 11.0. The gap is what reads as the
    /// text floating above the glyph.
    ///
    /// Corrected on the text rather than the icon, deliberately. Raising the icon
    /// to meet the text puts it out of line with every other item in the bar, which
    /// is a worse fault and the one that three earlier attempts introduced.
    ///
    /// No foreground colour is set, so the button keeps tinting the title itself -
    /// including the inversion while the item is held down.
    private func setTitle(_ text: String, percent: Double? = nil) {
        guard let button = statusItem.button else { return }
        let title = text.isEmpty
            ? NSAttributedString(string: "")
            : MenuBarTitle.attributed(text, percent: percent, warn: Preferences.colourLimitInMenuBar)
        // Only when it changed. This ran every two seconds with the same text, and
        // each assignment is an invitation for macOS to lay the bar out again.
        if button.attributedTitle.isEqual(to: title) { return }
        button.attributedTitle = title
        fitWidth()
    }

    /// Size the slot to the title, changing it as rarely as possible - see
    /// MenuBarWidth. `reset` takes the needed width at once, for a change the user
    /// made themselves.
    private func fitWidth(reset: Bool = false) {
        guard let button = statusItem.button else { return }
        let needed = MenuBarWidth.needed(contentWidth: button.intrinsicContentSize.width)
        let current = statusItem.length > 0 ? statusItem.length : needed
        let next = reset
            ? (width: needed, narrowerSince: nil)
            : MenuBarWidth.next(current: current, needed: needed,
                                narrowerSince: narrowerSince, now: Date())
        narrowerSince = next.narrowerSince
        if statusItem.length != next.width { statusItem.length = next.width }
    }

    /// The title for the current data, in the chosen style.
    private func renderTitle() {
        setTitle(model.snapshot.menuBarTitle(style: Preferences.menuBarStyle),
                 percent: model.snapshot.primaryQuota?.usedPercent)
        let tip = model.snapshot.menuBarToolTip
        if statusItem.button?.toolTip != tip { statusItem.button?.toolTip = tip }
    }

    /// Is the item where it can be seen? Only observed and logged, for
    /// `burn-o-meter doctor` - never acted on by changing the title. Shrinking to
    /// the glyph when hidden was tried in 0.6.7 and made things worse: the width
    /// flipped on every app switch, and macOS drew the restored title over the
    /// neighbouring icons. Where the item sits is the user's to choose (⌘-drag).
    private func checkFit() {
        let hidden = MenuBarFit.isHidden(statusItem)
        if hidden != (lastHidden ?? false) || (lastHidden == nil && hidden) {
            MenuBarLog.record(hidden ? "hidden" : "visible", MenuBarFit.placement(statusItem))
        }
        lastHidden = hidden
    }

    /// Re-read the payload the engine wrote. Cheap; runs on the poll timer.
    private func reload() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fresh = SnapshotFile.load()
            DispatchQueue.main.async {
                guard let self else { return }
                self.model.snapshot = fresh
                self.renderTitle()
                // New data changes the content's height. Without this the popover
                // keeps whatever size it had when it opened, which is how it ends
                // up cut off mid-section.
                if self.popover.isShown {
                    DispatchQueue.main.async { self.sizePopoverToContent() }
                }
            }
        }
    }

    /// Ask the engine to scan, then re-read. Runs on launch and whenever the
    /// popover opens, so what the user sees is current rather than whenever the
    /// background agent last happened to fire.
    private func refresh() {
        model.isRefreshing = true
        isScanning = true
        Engine.scan { [weak self] _ in
            guard let self else { return }
            self.model.isRefreshing = false
            self.isScanning = false
            self.reload()
        }
    }

    // MARK: - Options menu

    @objc private func statusItemClicked() {
        let isRightClick = NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true
        if isRightClick {
            showOptionsMenu()
        } else {
            togglePopover()
        }
    }

    @objc func showOptionsMenu() {
        if popover.isShown { popover.performClose(nil) }
        refreshOptionsMenuState()
        // Attaching the menu to the item makes the system draw it in the right
        // place and highlight the status item while it is open.
        statusItem.menu = optionsMenu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func makeOptionsMenu() -> NSMenu {
        let menu = NSMenu()

        let launch = NSMenuItem(title: "Launch at Login",
                                action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launch.target = self
        menu.addItem(launch)

        // Menu bar width is the scarcest resource this app uses, and the user is
        // the only one who knows how much of it they can spare.
        let display = NSMenuItem(title: "Menu Bar Shows", action: nil, keyEquivalent: "")
        let displayMenu = NSMenu()
        for style in MenuBarStyle.allCases {
            let item = NSMenuItem(title: style.label,
                                  action: #selector(setMenuBarStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            displayMenu.addItem(item)
        }
        displayMenu.addItem(.separator())
        let colourLimit = NSMenuItem(
            title: "Colour the Limit at \(Int(Theme.nearlyExhaustedPercent))%",
            action: #selector(toggleColourLimit), keyEquivalent: "")
        colourLimit.target = self
        // A marker of its own: the refresh below ticks this submenu's items by
        // matching a style name, and would otherwise untick this one on every open.
        colourLimit.representedObject = Self.colourLimitMarker
        displayMenu.addItem(colourLimit)
        display.submenu = displayMenu
        menu.addItem(display)

        let scanning = NSMenuItem(title: "Background Scanning", action: nil, keyEquivalent: "")
        scanning.isEnabled = false
        menu.addItem(scanning)

        menu.addItem(.separator())

        let scanNow = NSMenuItem(title: "Scan Now", action: #selector(scanNow), keyEquivalent: "r")
        scanNow.target = self
        menu.addItem(scanNow)

        let reveal = NSMenuItem(title: "Reveal Data Folder",
                                action: #selector(revealDataFolder), keyEquivalent: "")
        reveal.target = self
        menu.addItem(reveal)

        menu.addItem(.separator())

        // Says "Check" rather than offering a toggle, because there is nothing to
        // toggle: it only ever runs from here.
        let updates = NSMenuItem(title: "Check for Updates…",
                                 action: #selector(checkForUpdates), keyEquivalent: "")
        updates.target = self
        menu.addItem(updates)

        menu.addItem(.separator())

        let about = NSMenuItem(title: "burn-o-meter", action: nil, keyEquivalent: "")
        about.isEnabled = false
        menu.addItem(about)

        let quit = NSMenuItem(title: "Quit", action: #selector(NSApp.terminate(_:)),
                              keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    /// Menu items reflect live system state, so they are refreshed each time the
    /// menu opens rather than set once at build.
    private func refreshOptionsMenuState() {
        // Tick whichever menu bar style is active.
        if let display = optionsMenu.item(withTitle: "Menu Bar Shows")?.submenu {
            for item in display.items {
                let raw = item.representedObject as? String
                if raw == Self.colourLimitMarker {
                    item.state = Preferences.colourLimitInMenuBar ? .on : .off
                } else {
                    item.state = raw == Preferences.menuBarStyle.rawValue ? .on : .off
                }
            }
        }
        // The item is rebuilt by title each time, so find it by prefix.
        if let launch = optionsMenu.items.first(where: { $0.title.hasPrefix("Launch at Login") }) {
            launch.state = Preferences.launchAtLogin ? .on : .off
            launch.isEnabled = true
            launch.title = "Launch at Login"
            if Preferences.launchAtLoginUnavailable {
                // Clicking again cannot fix this — the bundle has to move.
                launch.title = "Launch at Login — move app to /Applications first"
                launch.isEnabled = false
            } else if Preferences.launchAtLoginBlockedByUser {
                // System Settings has the final say; re-registering will not help.
                launch.title = "Launch at Login — blocked in System Settings"
                launch.isEnabled = false
            }
        }
        if let scanning = optionsMenu.item(withTitle: "Background Scanning") {
            scanning.title = Preferences.backgroundScanningInstalled
                ? "Background Scanning: on (every 60s)"
                : "Background Scanning: off — run `burn-o-meter agent install`"
        }
        if let about = optionsMenu.items.first(where: { $0.title.hasPrefix("burn-o-meter") }) {
            about.title = "burn-o-meter \(Preferences.version)"
        }
    }

    @objc private func checkForUpdates() {
        Updates.check(from: statusItem.button)
    }

    @objc private func setMenuBarStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = MenuBarStyle(rawValue: raw) else { return }
        Preferences.menuBarStyle = style
        renderTitle()
        fitWidth(reset: true)
    }

    private static let colourLimitMarker = "colour-limit"

    @objc private func toggleColourLimit() {
        Preferences.colourLimitInMenuBar.toggle()
        // Redrawn now, not at the next poll, so the switch visibly does something.
        renderTitle()
    }

    @objc private func toggleLaunchAtLogin() {
        Preferences.launchAtLogin.toggle()
    }

    @objc private func scanNow() {
        refresh()
    }

    @objc private func revealDataFolder() {
        NSWorkspace.shared.selectFile(
            Preferences.dataDirectory + "/burn.db",
            inFileViewerRootedAtPath: Preferences.dataDirectory
        )
    }

    /// Tell the popover how tall to be, rather than letting it infer.
    ///
    /// NSPopover sizes itself from its content view controller. That worked while
    /// the root view had an intrinsic height — until a heavy user's content grew
    /// past the screen, at which point AppKit clipped it from the top instead of
    /// scrolling. Wrapping the content in a ScrollView fixed the clipping but took
    /// the intrinsic height away with it, so the popover had nothing to size from
    /// and settled far too small. Both symptoms share one cause: nobody ever told
    /// the popover how big to be. Now somebody does.
    ///
    /// `fittingSize` still reports the content's natural height through the
    /// ScrollView, so the popover is exactly as tall as its content needs and only
    /// reaches the ceiling — and therefore only scrolls — when it cannot fit.
    private func sizePopoverToContent() {
        guard let host = popover.contentViewController?.view else { return }
        let natural = host.fittingSize.height
        guard natural > 0 else { return }
        // The display the menu bar icon is on — which is not necessarily the main
        // one when an external monitor is attached.
        let screen = statusItem?.button?.window?.screen ?? NSScreen.main
        popover.contentSize = NSSize(
            width: Theme.popoverWidth,
            height: min(natural, Theme.popoverMaxHeight(on: screen))
        )
    }

    /// Report whether macOS is actually giving the status item room.
    ///
    /// The question this answers: when the menu bar is full, is there any signal we
    /// can read? If there is, the title can shrink itself instead of vanishing.
    /// Force a title too wide to fit and report whether the fit check sees it as
    /// hidden: the real item on the real menu bar, not the arithmetic alone. Exits
    /// 0 when it is detected, 3 when the title fitted after all.
    func probeFitAndExit(chars: Int) {
        timer?.invalidate()
        timer = nil
        MenuBarLog.record("probe", "forcing a \(chars)-character title")
        setTitle(String(repeating: "8", count: chars))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let hidden = MenuBarFit.isHidden(self.statusItem)
            print("wide title: hidden=\(hidden)  slot \(Int(self.statusItem.length))pt  "
                  + MenuBarFit.placement(self.statusItem))
            exit(hidden ? 0 : 3)
        }
    }

    /// The width policy on the real menu bar: a wider title grows the slot at
    /// once, a narrower one keeps it, and re-applying the same title changes
    /// nothing. Exits 0 when all three hold.
    func probeWidthAndExit() {
        timer?.invalidate()
        timer = nil
        let steps = ["~$3.23", "100% ~$302", "~$3.23", "~$3.23"]
        var widths: [CGFloat] = []
        var i = 0
        func next() {
            guard i < steps.count else {
                let grew = widths[1] > widths[0] + 20
                let held = widths[2] == widths[1]
                let still = widths[3] == widths[2]
                print("window widths \(widths.map { Int($0) }): grew=\(grew) held=\(held) still=\(still)")
                exit(grew && held && still ? 0 : 1)
            }
            setTitle(steps[i])
            // The first step is the baseline: launch already showed real data, and
            // the slot rightly kept that width. Start from this title's own width.
            if i == 0 { fitWidth(reset: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                widths.append(self.statusItem.button?.window?.frame.width ?? -1)
                i += 1
                next()
            }
        }
        next()
    }

    func probeMenuBarAndExit() {
        // Each style is written to the preference to be measured; put the user's
        // own back before exiting, or running the probe silently changes it.
        let original = Preferences.menuBarStyle
        var delay = 0.0
        for style in MenuBarStyle.allCases {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                Preferences.menuBarStyle = style
                let title = self.model.snapshot.menuBarTitle(style: style)
                self.setTitle(title)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    let button = self.statusItem.button
                    let frame = button?.window?.frame ?? .zero
                    let screenW = button?.window?.screen?.frame.width ?? -1
                    print("\(style.rawValue): \"\(title)\" button=\(Int(button?.frame.width ?? -1))pt"
                          + " windowX=\(Int(frame.origin.x)) windowW=\(Int(frame.width))"
                          + " visible=\(self.statusItem.isVisible) screenW=\(Int(screenW))")
                }
            }
            delay += 1.4
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 1.0) {
            Preferences.menuBarStyle = original
            exit(0)
        }
    }

    /// Render the real status-bar button and measure where the glyph and the text
    /// actually land, rather than reasoning about font metrics.
    ///
    /// Centring the glyph's ink inside its own frame was necessary and turned out
    /// not to be sufficient: AppKit positions the image and the title by rules of
    /// its own, so the only way to know whether the two line up is to draw the
    /// composed button and look at the pixels.
    func probeAlignmentAndExit(writingTo path: String?) {
        // The poll timer rewrites the title from live data, so without stopping it
        // this measures whatever the number happened to be - which is how the same
        // build reported 0.008pt one run and 0.066pt the next.
        timer?.invalidate()
        timer = nil
        setTitle("20%")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard let button = self.statusItem.button else { exit(1) }
            button.layoutSubtreeIfNeeded()
            let bounds = button.bounds
            // `cacheDisplay` into the rep AppKit offers is the only thing that
            // actually draws a status-bar button. Rendering into a hand-made
            // NSBitmapImageRep via displayIgnoringOpacity produced a blank file,
            // and every measurement taken over it was uninitialised memory - which
            // reported flawless alignment for offsets that were visibly wrong.
            guard bounds.width > 1,
                  let rep = button.bitmapImageRepForCachingDisplay(in: bounds)
            else {
                print("could not render the button")
                exit(1)
            }
            button.cacheDisplay(in: bounds, to: rep)

            let w = rep.pixelsWide, h = rep.pixelsHigh
            let scale = CGFloat(h) / bounds.height
            // Find the gap between glyph and text rather than assuming where it is.
            // A hardcoded split can slice into the digits, and the contaminated
            // centroid then reports the two as aligned when they are not - which is
            // what it did, against a screenshot that plainly showed otherwise.
            var columnInk = [Bool](repeating: false, count: w)
            for x in 0..<w {
                for y in 0..<h {
                    if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.05 {
                        columnInk[x] = true
                        break
                    }
                }
            }
            let firstInk = columnInk.firstIndex(of: true) ?? 0
            // The first run of blank columns after the glyph starts.
            var split = w
            var seenInk = false
            var blankRun = 0
            for x in firstInk..<w {
                if columnInk[x] {
                    seenInk = true
                    blankRun = 0
                } else if seenInk {
                    blankRun += 1
                    if blankRun >= Int(2 * scale) { split = x - blankRun + 1; break }
                }
            }
            print("  split at column \(split) of \(w) (ink starts \(firstInk))")

            // Alpha-weighted centroid, not the midpoint of the extremes. The
            // extremes move a whole pixel at a time, so at these sizes they cannot
            // separate one candidate offset from the next; a centroid reads the
            // anti-aliasing and resolves well below a pixel.
            func inkCentre(from x0: Int, to x1: Int) -> (centre: Double, lo: Int, hi: Int)? {
                var weighted = 0.0, total = 0.0
                var lo = h, hi = -1
                for y in 0..<h {
                    var rowWeight = 0.0
                    for x in max(0, x0)..<min(w, x1) {
                        guard let c = rep.colorAt(x: x, y: y) else { continue }
                        let a = Double(c.alphaComponent)
                        if a > 0.02 {
                            rowWeight += a
                            if y < lo { lo = y }
                            if y > hi { hi = y }
                        }
                    }
                    weighted += rowWeight * Double(y)
                    total += rowWeight
                }
                guard total > 0, hi >= 0 else { return nil }
                return (weighted / total, lo, hi)
            }

            let glyph = inkCentre(from: 0, to: split)
            let text = inkCentre(from: split, to: w)
            print("button \(Int(bounds.width))x\(Int(bounds.height))pt, raster \(w)x\(h)")
            if let g = glyph {
                print(String(format: "  glyph rows %d…%d  centroid %.3f", g.lo, g.hi, g.centre))
            }
            if let t = text {
                print(String(format: "  text  rows %d…%d  centroid %.3f", t.lo, t.hi, t.centre))
            }
            if let g = glyph, let t = text {
                // Bounding-box centres are the criterion, not centroids: the two
                // shapes distribute their mass differently, so their centroids
                // never coincide even when they look level.
                let gBox = (Double(g.lo) + Double(g.hi)) / 2
                let tBox = (Double(t.lo) + Double(t.hi)) / 2
                print(String(format: "  box centres: glyph %.2f  text %.2f  (delta %.2f px)",
                             gBox, tBox, gBox - tBox))
                let delta = g.centre - t.centre
                print(String(format: "  glyph is %.3f px (%.3f pt) %@ the text",
                             abs(delta), abs(delta) / Double(scale),
                             delta > 0 ? "BELOW" : "above"))
            }
            if let path {
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: path))
                    print("  wrote \(path)")
                }
            }
            exit(0)
        }
    }

    /// Drive the real popover once and report what it actually became.
    ///
    /// Offline measurement could not settle this: `preferredContentSize` is 0
    /// until the view is in a window, and `NSPopover.contentSize` is 0 until it is
    /// shown. So the probe shows it for real, reads the geometry, and exits — the
    /// only measurement that reflects what a user sees.
    func probePopoverAndExit() {
        togglePopover()
        DispatchQueue.main.asyncAfter(deadline: .now() + (CommandLine.arguments.contains("--hold") ? 8.0 : 1.2)) {
            let content = self.popover.contentSize
            let windowHeight = self.popover.contentViewController?.view.window?.frame.height ?? -1
            let natural = self.popover.contentViewController?.view.fittingSize.height ?? -1
            let ceiling = Theme.popoverMaxHeight
            print("shown:    \(Int(content.width)) x \(Int(content.height))")
            print("window:   \(Int(windowHeight))pt")
            print("natural:  \(Int(natural))pt")
            print("ceiling:  \(Int(ceiling))pt")

            var bad: [String] = []
            if content.height < 1 { bad.append("popover has no height") }
            if natural > 1, content.height < min(natural, ceiling) - 2 {
                bad.append("showing \(Int(content.height))pt of \(Int(min(natural, ceiling)))pt — content is cut off")
            }
            if abs(content.width - Theme.popoverWidth) > 1 {
                bad.append("width \(Int(content.width)) != \(Int(Theme.popoverWidth))")
            }
            if bad.isEmpty {
                print("popover ok")
                exit(0)
            }
            for b in bad { print("FAIL: \(b)") }
            exit(1)
        }
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button else { return }
        // Scan on open: a meter should show what is true now, not what was true
        // the last time a timer fired.
        refresh()
        sizePopoverToContent()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}

/// Headless self-check: print what the UI would show, as JSON, and exit.
///
/// Exists so the Swift side can be verified against `burn-o-meter today --json`
/// without launching a GUI — the two must agree, since disagreement would mean
/// the menu bar is quietly showing different numbers from the CLI.
func dumpSnapshotAndExit() -> Never {
    let snapshot = SnapshotFile.load()
    var payload: [String: Any] = [
        "menu_bar_title": snapshot.menuBarTitle,
        "menu_bar_tooltip": snapshot.menuBarToolTip,
        "stale": snapshot.isStale,
        "subtotals": snapshot.subtotals.reduce(into: [String: Double]()) { $0[$1.0.rawValue] = $1.1 },
        "rows": snapshot.todayRows.map { row in
            [
                "model": row.model,
                "provider": row.provider,
                "cost_basis": row.basis.rawValue,
                "requests": row.requests,
                "cost_usd": row.costUSD as Any,
                "total_tokens": row.totalTokens,
                "cache_hit_rate": row.cacheHitRate as Any,
                "effective_rate_usd_per_mtok": row.effectiveRate as Any,
            ] as [String: Any]
        },
        "quotas": snapshot.quotas.map { quota in
            [
                "provider": quota.provider,
                "window": quota.window,
                "used_percent": quota.usedPercent as Any,
                "exact": quota.isExact,
                "spend_line": quota.spendLine as Any,
            ] as [String: Any]
        },
        "unpriced_models": snapshot.unpricedModels,
        "app": [
            "version": Preferences.version,
            "launch_at_login": Preferences.launchAtLoginStatus,
            "background_scanning": Preferences.backgroundScanningInstalled,
            "data_directory": Preferences.dataDirectory,
        ] as [String: Any],
    ]
    if let window = snapshot.currentWindow {
        payload["current_window"] = [
            "requests": window.requests,
            "cost_usd": window.costUSD as Any,
            "remaining_seconds": window.remainingSeconds,
            "relative_to_median": window.relativeToMedian as Any,
        ] as [String: Any]
    }
    if let error = snapshot.error { payload["error"] = error }

    if let data = try? JSONSerialization.data(withJSONObject: payload,
                                              options: [.prettyPrinted, .sortedKeys]),
       let text = String(data: data, encoding: .utf8) {
        print(text)
    }
    exit(0)
}

/// Every flag the app answers to. Anything else starting with `--` is refused
/// rather than ignored: an unknown flag used to fall through to launching the
/// app, so `--help` quietly put a second meter in the menu bar.
let knownFlags: [(flag: String, help: String)] = [
    ("--dump", "print what the UI sees, as JSON"),
    ("--check-layout", "check the popover fits five display sizes (CI)"),
    ("--check-freshness", "check quota freshness and menu bar colour rules (CI)"),
    ("--probe-popover", "open the real popover once and report its size"),
    ("--probe-menubar", "report the status item's real geometry"),
    ("--probe-alignment", "report glyph and title alignment [output path]"),
    ("--preview-menubar-icon", "render the menu bar glyph to <path>"),
    ("--enable-login-item", "register launch at login"),
    ("--disable-login-item", "unregister launch at login"),
    ("--probe-fit", "force an over-wide title; report whether it is seen as hidden [chars]"),
    ("--probe-width", "check on the real menu bar that the slot grows at once and holds"),
    ("--hold", "keep a probe open longer"),
]

if CommandLine.arguments.contains("--help") || CommandLine.arguments.contains("-h") {
    print("burn-o-meter \(Preferences.version) — run with no arguments to start the menu bar app.\n")
    for (flag, help) in knownFlags {
        print("  \(flag.padding(toLength: 24, withPad: " ", startingAt: 0))\(help)")
    }
    exit(0)
}

let unknownFlags = CommandLine.arguments.dropFirst()
    .filter { arg in arg.hasPrefix("--") && !knownFlags.contains(where: { $0.flag == arg }) }
if !unknownFlags.isEmpty {
    FileHandle.standardError.write(
        "unknown option \(unknownFlags.joined(separator: " ")) — see --help\n".data(using: .utf8)!
    )
    exit(2)
}

if CommandLine.arguments.contains("--dump") {
    dumpSnapshotAndExit()
}

// Register or unregister the login item without opening the popover, so setting a
// machine up is scriptable and, more usefully, verifiable. macOS still owns the
// result: it can be revoked in System Settings, and the app cannot re-enable it.
if CommandLine.arguments.contains("--enable-login-item")
    || CommandLine.arguments.contains("--disable-login-item") {
    let wanted = CommandLine.arguments.contains("--enable-login-item")
    if !Preferences.isInApplicationsFolder {
        print("burn-o-meter must be in /Applications for macOS to register a login item.")
        print("Move it there first:  macos/make-app.sh --install")
        exit(1)
    }
    Preferences.launchAtLogin = wanted
    let status = Preferences.launchAtLoginStatus
    print("launch at login: \(status)")
    if wanted && Preferences.launchAtLoginBlockedByUser {
        print("macOS is holding this for approval — allow it in")
        print("System Settings → General → Login Items.")
        exit(1)
    }
    exit(wanted == Preferences.launchAtLogin ? 0 : 1)
}

// Layout regression check, run by CI. See LayoutCheck for why it exists.
if CommandLine.arguments.contains("--check-layout") {
    LayoutCheck.run()
}

// Renders the status-bar glyph to a file, so a change to it can be looked at.
if let i = CommandLine.arguments.firstIndex(of: "--preview-menubar-icon"),
   i + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[i + 1]
    // Touched first. This flag runs ahead of the app being created, and anything
    // that asks AppKit for an image, a font or a symbol before then segfaults.
    _ = NSApplication.shared

    print("Apple's own SF Symbols, for reference — where they put the ink:")
    for name in ["gauge.medium", "gauge.with.dots.needle.bottom.50percent",
                 "speedometer", "flame.fill", "battery.75percent", "bolt.fill"] {
        if let sym = MenuBarIcon.symbolInk(name) {
            // %@ and not %s: String(format:) with %s takes a C string, and handing
            // it a Swift String is undefined - which is its own way of crashing.
            print(String(format: "  %@  ink y %.3f…%.3f  h %.3f  centre %.3f",
                         name.padding(toLength: 40, withPad: " ", startingAt: 0),
                         sym.minY, sym.maxY, sym.height, (sym.minY + sym.maxY) / 2))
        }
    }
    let ok = MenuBarIcon.writePreview(to: path)
    let r = MenuBarIcon.rawInk
    print(String(format: "raw drawing ink: x %.3f…%.3f  y %.3f…%.3f", r.minX, r.maxX, r.minY, r.maxY))
    print("image size: \(MenuBarIcon.image.size)")
    if let b = MenuBarIcon.inkBounds() {
        let w = b.maxX - b.minX, h = b.maxY - b.minY
        print(String(format: "ink  x %.3f…%.3f (w %.3f)   y %.3f…%.3f (h %.3f)",
                     b.minX, b.maxX, w, b.minY, b.maxY, h))
        print(String(format: "     margins: left %.3f right %.3f  bottom %.3f top %.3f",
                     b.minX, 1 - b.maxX, b.minY, 1 - b.maxY))
        print(String(format: "     ink centre y %.3f (0.500 is the frame's)",
                     (b.minY + b.maxY) / 2))
    }
    print(ok ? "wrote \(path)" : "failed to write \(path)")
    exit(ok ? 0 : 1)
}

// Quota freshness check, run by CI. See FreshnessCheck for why it exists.
if CommandLine.arguments.contains("--check-freshness") {
    FreshnessCheck.run()
}

let probingAlignment = CommandLine.arguments.contains("--probe-alignment")
let probingPopover = CommandLine.arguments.contains("--probe-popover")
let probingMenuBar = CommandLine.arguments.contains("--probe-menubar")

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate

if CommandLine.arguments.contains("--probe-width") {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { delegate.probeWidthAndExit() }
}

if let i = CommandLine.arguments.firstIndex(of: "--probe-fit") {
    let chars = i + 1 < CommandLine.arguments.count ? Int(CommandLine.arguments[i + 1]) ?? 120 : 120
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { delegate.probeFitAndExit(chars: chars) }
}

if probingMenuBar {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        delegate.probeMenuBarAndExit()
    }
}

if probingAlignment {
    let i = CommandLine.arguments.firstIndex(of: "--probe-alignment")!
    let out = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : nil
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        delegate.probeAlignmentAndExit(writingTo: out)
    }
}

if probingPopover {
    // Let the delegate finish launching, then drive the real popover once.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        delegate.probePopoverAndExit()
    }
}
// Accessory: no Dock icon, no menu bar menu — it lives entirely in the status bar.
app.setActivationPolicy(.accessory)
app.run()
