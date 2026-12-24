import AppKit
import Combine

@MainActor
final class NotchViewModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case claude, shelf, clipboard, snippets, translate, caffeine, currency, teleprompter, meetings, keyboardLayout, todo, trackpad, dota, settings
        var id: String { rawValue }

        /// A picture of our own in `Resources/`, drawn over `symbol`.
        var logo: String? { self == .dota ? "Dota2" : nil }

        var symbol: String {
            switch self {
            case .claude: return "brain.head.profile"
            case .shelf: return "tray.full.fill"
            case .clipboard: return "list.clipboard.fill"
            case .snippets: return "pin.fill"
            case .translate: return "translate"
            case .caffeine: return "cup.and.saucer.fill"
            case .currency: return "dollarsign.circle"
            case .teleprompter: return "text.viewfinder"
            case .meetings: return "waveform"
            case .keyboardLayout: return "keyboard"
            case .todo: return "checklist"
            case .trackpad: return "rectangle.and.hand.point.up.left.fill"
            case .dota: return "gamecontroller.fill"
            case .settings: return "gearshape.fill"
            }
        }

        var title: String {
            switch self {
            case .claude: return localized("Agents")
            case .shelf: return localized("Shelf")
            case .clipboard: return localized("Clipboard")
            case .snippets: return localized("Snippets")
            case .translate: return localized("Translate")
            case .caffeine: return localized("Caffeine")
            case .currency: return localized("Currency")
            case .teleprompter: return localized("Teleprompter")
            case .meetings: return localized("Meetings")
            case .keyboardLayout: return localized("Layout")
            case .todo: return localized("To-Do")
            case .trackpad: return localized("Trackpad")
            case .dota: return localized("Dota 2")
            case .settings: return localized("Settings")
            }
        }

        /// Tabs with a field in them. Landing on one hands it the keyboard, so
        /// that arriving and typing is a single move.
        var needsKeyboard: Bool {
            self == .translate || self == .currency || self == .snippets || self == .keyboardLayout || self == .todo
        }

        /// Tabs whose content needs more than the standard 208 pt.
        ///
        /// The teleprompter, which has to fit a paragraph to be read at a
        /// glance rather than to be scrolled; and settings, whose sections
        /// are lists — which tabs are on the panel, the screenshots, the
        /// privacy switches — where a long list of switches in 208 pt is a
        /// list of three and a scroll, and settings is the one tab somebody
        /// opens specifically to go through the whole of it.
        /// The trackpad has its picture above its sliders, Dota its heroes above the button.
        var wantsTallBody: Bool {
            self == .claude || self == .teleprompter || self == .trackpad || self == .dota || self == .settings
        }

        /// Every tab can be taken off the rail except the one the switches
        /// live on: with Settings gone there would be no way back.
        var canHide: Bool { self != .settings }

        /// The rails before anyone rearranges them. The left one holds the tabs
        /// glanced at most often, so they sit where the pointer lands first
        /// (#43). The rarely used tabs and Settings go to the right one,
        /// Settings last: it is not something to hover past on the way to a
        /// tab people actually rest on. Holding an icon moves it (`rails`).
        static let defaultRails = RailOrder(
            left: [.claude, .shelf, .clipboard, .snippets, .translate, .caffeine, .trackpad],
            right: [.currency, .teleprompter, .meetings, .keyboardLayout, .todo, .dota, .settings]
        )
    }

    /// What every screen's panel adds up to, kept by `NotchController`: this
    /// model is shared by all of them and has no panel of its own. Plain
    /// properties, because nothing on screen reads them — a view asks its own
    /// `PanelState` about its own display.
    private(set) var isPanelActive = false
    var isTyping = false

    // MARK: - Which tabs are on the rail

    /// Tabs switched off in Settings. The rail is for what gets a glance
    /// between other things, and a mode used once a month may live there only
    /// if the people who never use it can take it off (#43). Off means two
    /// things, and the second is what makes the switch worth having: the icon
    /// leaves the rail, and the tab's background work stops with it — the
    /// clipboard poll, the rate fetch. A hidden tab costs nothing, or it is not
    /// hidden.
    ///
    /// Kept as the set of what is off rather than what is on, so a tab added
    /// in a later version shows up for everyone instead of arriving hidden.
    /// Persisted in `config.json` (#67), alongside the rest of what makes
    /// sense on another Mac.
    @Published private(set) var hiddenTabs: Set<Tab> = NotchViewModel.loadHiddenTabs()

    private static func loadHiddenTabs() -> Set<Tab> {
        let raw = ConfigStore.shared.hiddenTabs
        return Set(raw.compactMap(Tab.init(rawValue:))).filter(\.canHide)
    }

    func isVisible(_ tab: Tab) -> Bool { !hiddenTabs.contains(tab) }

    /// The rails as they stand with the switches applied.
    var leftRail: [Tab] { rails.left.filter(isVisible) }
    var rightRail: [Tab] { rails.right.filter(isVisible) }

    /// Where to land when the tab on screen is the one being taken away.
    private var firstVisibleTab: Tab { leftRail.first ?? rightRail.first ?? .settings }

    func setVisible(_ target: Tab, _ visible: Bool) {
        guard target.canHide, isVisible(target) != visible else { return }
        if visible {
            hiddenTabs.remove(target)
            if started { startBackground(of: target) }
        } else {
            hiddenTabs.insert(target)
            stopBackground(of: target)
            // A hidden tab must not ring, and a notification must never point at a tab that is not
            // there. This is the only place reminders are withdrawn: `stop()` also runs
            // `stopBackground` for every tab, and quitting leaves them in place.
            if target == .todo { todo.withdrawReminders() }
            // Done before the icon goes, so the pane never shows a tab the rail
            // no longer has — and `tab`'s own didSet handles what leaving it
            // means, the teleprompter's suspend included.
            if tab == target { tab = firstVisibleTab }
        }
        ConfigStore.shared.hiddenTabs = hiddenTabs.map(\.rawValue).sorted()
    }

    // MARK: - Rail order and icon size

    /// The order the owner arranged by holding an icon and dragging it, hidden
    /// tabs kept in their places. Saved on every step of the drag, so a panel
    /// closing mid-gesture loses nothing.
    @Published private(set) var rails: RailOrder = {
        let saved = ConfigStore.shared.rails
        return RailOrder.normalized(left: saved.left, right: saved.right)
    }()

    func moveTab(_ target: Tab, toRight: Bool, before: Tab?) {
        let moved = rails.moving(target, toRight: toRight, before: before)
        guard moved != rails else { return }
        rails = moved
        saveRails()
    }

    func resetRails() {
        guard rails != Tab.defaultRails else { return }
        rails = Tab.defaultRails
        saveRails()
    }

    private func saveRails() {
        ConfigStore.shared.rails = .init(left: rails.left.map(\.rawValue), right: rails.right.map(\.rawValue))
    }

    /// Points per rail icon. Constant on every tab and every rail length: a
    /// rail that does not fit makes the body taller instead (`PanelState`).
    @Published var railIconSize: Double = ConfigStore.shared.railIconSize {
        didSet { ConfigStore.shared.railIconSize = railIconSize }
    }

    /// What a tab keeps running while nobody is looking at it. Only a few have
    /// anything: the rest are a file read on the way in, or a field. Currency
    /// is one of them — its timer must not keep asking the network after the
    /// icon has left the rail.
    private func startBackground(of target: Tab) {
        switch target {
        case .clipboard:
            clipboard.start()
        case .shelf:
            // Off until the user grants a folder through `requestAccess`;
            // this only re-arms a watch already approved on a previous launch.
            screenshotFolder.resumeIfEnabled()
        case .currency:
            currencies.start()
        case .caffeine:
            caffeine.beginBackground()
        case .meetings:
            meetings.start()
            // The demo starts them itself, for the scenes about a call.
            #if !CYCLOP_DEMO
            if ConfigStore.shared.offerCallRecording { callOffers.start() }
            #endif
        case .claude:
            claude.beginBackground()
        case .todo:
            // Reminders still to come go back to the system, at launch and when the tab comes back.
            todo.setCoversText(privacy.covers(.todo))
            todo.resumeReminders()
        case .trackpad:
            // The demo leaves the real trackpad, volume and brightness alone.
            #if !CYCLOP_DEMO
            trackpad.start()
            #endif
        case .dota:
            dota.start()
        case .snippets, .translate, .teleprompter, .keyboardLayout, .settings:
            break
        }
    }

    private func stopBackground(of target: Tab) {
        switch target {
        case .clipboard: clipboard.stop()
        case .shelf: screenshotFolder.stop()
        case .currency: currencies.stop()
        case .caffeine: caffeine.endBackground()
        case .meetings:
            callOffers.stop()
            meetings.stop()
            onMeetingsHidden?()
        case .claude: claude.endBackground()
        case .trackpad: trackpad.stop()
        case .dota: dota.stop()
        // Nothing: this also runs for every tab on quit, and reminders stay in the system then.
        case .snippets, .translate, .teleprompter, .keyboardLayout, .todo, .settings: break
        }
    }

    /// Settings' switch for noticing calls; it takes effect at once.
    func setOffersCallRecording(_ wants: Bool) {
        ConfigStore.shared.offerCallRecording = wants
        guard started, isVisible(.meetings) else { return }
        if wants { callOffers.start() } else { callOffers.stop() }
    }

    /// Set by the controller: opens the Meetings window, on a meeting when one is named.
    var onOpenMeetings: ((Meeting.ID?) -> Void)?
    /// Set by the controller: Meetings left the rail, and its window goes with it.
    var onMeetingsHidden: (() -> Void)?

    /// Whether any screen shows more than the bare notch. Sets the flag the
    /// header's change forwarding reads, and gives the shelf its first look at
    /// the disk: the first panel to open after launch on the shelf is where a
    /// permission prompt for a protected folder may come, never at launch.
    func setPanelActive(_ active: Bool) {
        guard active != isPanelActive else { return }
        isPanelActive = active
        if active, tab == .shelf, !shelfRefreshed {
            shelf.refreshFromDisk()
            shelfRefreshed = true
        }
        // A session may have changed state while nobody looked.
        if active, isVisible(.claude) { claude.reload() }
        claude.setPanelOpen(active)
        if active, isVisible(.dota) { dota.refresh() }
        // Opening on the list is arriving at it (D9): the file may have been edited, and the day is today.
        if active, tab == .todo { arriveAtTodo(panelOpening: true) }
        if active {
            // Opening on Claude is the owner seeing the requests, and the tab is theirs again.
            if tab == .claude { claude.markSeen() }
            tabBeforeRequest = nil
        } else if claude.hasUnseenRequest {
            // A request came while the panel was open elsewhere; the next opening lands on Claude.
            showClaudeForRequest()
        }
    }

    /// Set by a click on a reminder: the arrival at the list that follows keeps the day it was
    /// opened on, the one exception to showing today (D9).
    private var keepsTodoDay = false

    /// Every arrival at the list reads the file again and shows today.
    private func arriveAtTodo(panelOpening: Bool = false) {
        if keepsTodoDay {
            if panelOpening || isPanelActive { keepsTodoDay = false }
            return
        }
        todo.reload()
        todo.showToday()
    }

    /// Set by the controller: slides a panel out for a reminder, which unlike a request's
    /// stays when Claude's requests go away.
    var onOpenForReminder: (() -> Void)?

    /// A click on a reminder's notification: To-Do at the task's day, the task highlighted, and
    /// a panel brought out when none shows anything, whatever Open Panel for Requests says.
    func openReminder(_ id: String) {
        guard isVisible(.todo), !holdsOpen, todo.open(reminderFor: id) else { return }
        if !(tab == .todo && isPanelActive) {
            keepsTodoDay = true
            tab = .todo
        }
        if !isPanelActive { onOpenForReminder?() }
    }

    /// The tab to bring back if the request that moved the panel to Claude goes away unseen.
    private var tabBeforeRequest: Tab?

    /// The store raised or cleared its unseen flag. With a panel open nothing under the pointer
    /// moves; with every panel collapsed the tab is switched now, so the next opening is already
    /// on Claude at the tall height.
    private func unseenRequestChanged() {
        if isPanelActive {
            if claude.hasUnseenRequest, tab == .claude { claude.markSeen() }
        } else if claude.hasUnseenRequest {
            showClaudeForRequest()
        } else if let before = tabBeforeRequest {
            tabBeforeRequest = nil
            tab = isVisible(before) ? before : firstVisibleTab
        }
    }

    private func showClaudeForRequest() {
        guard isVisible(.claude), tab != .claude else { return }
        tabBeforeRequest = tab
        tab = .claude
    }

    /// Set by the controller: slides a panel out of the notch, with no pointer on it.
    var onOpenForRequest: (() -> Void)?

    /// A request joined the list. With nothing showing and the switch on, the panel comes out
    /// on Claude; otherwise the unseen flag alone decides what the next opening shows.
    private func requestArrived() {
        // Over Dota the panel would catch the clicks of the service; the request waits for the next opening.
        guard dota.hold == .none else { return }
        guard RequestOpening.shouldOpen(
            enabled: ConfigStore.shared.openPanelForRequests,
            claudeVisible: isVisible(.claude),
            anyPanelActive: isPanelActive
        ) else { return }
        // The flag may have been up already, with the tab moved off Claude since.
        showClaudeForRequest()
        onOpenForRequest?()
    }

    private var started = false
    /// Whether the shelf has been looked at on disk since launch, by arriving
    /// at the tab or by the first panel to open on it.
    private var shelfRefreshed = false

    /// Whether a click into the panel should hand it the keyboard. The tabs
    /// that type always do. The teleprompter does only while it has nothing to
    /// read: an empty script is shown as an editor, and an editor a click
    /// cannot put a caret into is the field from #53 all over again — the
    /// hover request on arrival is one chance, and a click has to be the
    /// second. With a script in it the tab is read, not written, and a click
    /// on play must not dim the caret of the window underneath.
    /// Claude and Dota are the same: their buttons never take the keyboard, a field on screen does.
    var clickTakesKeyboard: Bool {
        tab.needsKeyboard || (tab == .teleprompter && teleprompter.script.isEmpty)
            || (tab == .claude && claude.fieldShown) || (tab == .dota && dota.fieldShown)
    }

    /// The two pages of Settings; not saved, so Settings opens on Cyclop.
    enum SettingsPage: CaseIterable { case cyclop, tabs }
    @Published var settingsPage: SettingsPage = .cyclop

    @Published var tab: Tab = .claude {
        didSet {
            // The snippets file is edited from outside the app, so it is read
            // on the way in rather than held from launch.
            if tab == .snippets { snippets.reload() }
            if tab == .todo { arriveAtTodo() } else { keepsTodoDay = false }
            if tab == .claude {
                claude.reload()
                // The pane of an open panel shows the requests.
                if isPanelActive { claude.markSeen() }
            }
            // Same reason, sharper stakes: the shelf can hold files inside the
            // folders macOS guards, and looking at one raises a permission
            // prompt. It is asked here, with the shelf on screen, rather than
            // at launch with nothing to explain it.
            if tab == .shelf {
                shelf.refreshFromDisk()
                shelfRefreshed = true
            }
            // Rates update on a timer already; opening the tab asks once more
            // so a stale cache from the last few hours does not sit there.
            if tab == .currency { currencies.refreshIfNeeded() }
            // Leaving the tab that types gives the keyboard straight back —
            // done per screen, where the claim lives, in `NotchScreenPanel`.

            // Leaving the teleprompter stops the scroll and drops the pin, so
            // the panel goes back to obeying the pointer like everything else.
            if oldValue == .teleprompter, tab != .teleprompter { teleprompter.suspend() }
            if oldValue == .caffeine, tab != .caffeine { ConfigStore.shared.flush() }
        }
    }

    /// Whether the panel must stay open with no pointer on it.
    ///
    /// This is the one exception to the rule stated at `NotchController.setOpen`
    /// — the pointer decides, always — and it exists because the teleprompter
    /// cannot work under that rule: the whole point is reading while looking at
    /// the camera, hands nowhere near the trackpad. The exception is kept as
    /// narrow as it can be. It applies to one tab, only while the script is
    /// actually moving, and it ends three ways that need no explaining: the
    /// script runs out, Escape, or a click anywhere outside the panel.
    var holdsOpen: Bool { tab == .teleprompter && teleprompter.isRunning }

    let shelf: ShelfStore
    let clipboard: ClipboardStore
    let screenshotFolder: ScreenshotFolderWatcher
    let translator: Translator
    let currencies: CurrencyStore
    let snippets: SnippetStore
    let teleprompter: TeleprompterStore
    let caffeine: CaffeineStore
    let meetings: MeetingStore
    let summaries: SummaryStore
    let callOffers: CallOffers
    let claude: ClaudeStore
    let todo: TodoStore
    let dota: DotaStore
    let trackpad = TrackpadStore(
        settings: TrackpadSettings(ConfigStore.shared.trackpad),
        onChange: { ConfigStore.shared.trackpad = $0.config }
    )
    /// Shared by every pane that shows something worth not showing.
    let privacy = PrivacyMode()

    private var cancellables = Set<AnyCancellable>()

    init() {
        self.shelf = ShelfStore()
        self.clipboard = ClipboardStore()
        self.screenshotFolder = ScreenshotFolderWatcher()
        self.translator = Translator()
        self.currencies = CurrencyStore()
        self.snippets = SnippetStore()
        self.teleprompter = TeleprompterStore()
        #if CYCLOP_DEMO
        self.todo = TodoStore(reminders: Demo.reminderPort)
        self.dota = Demo.makeDota()
        self.meetings = Demo.makeMeetings()
        self.claude = Demo.makeClaude()
        self.caffeine = Demo.makeCaffeine()
        #else
        self.todo = TodoStore()
        self.dota = DotaStore(
            settings: DotaSettings(ConfigStore.shared.dota),
            onSettingsChange: { ConfigStore.shared.dota = $0.config }
        )
        self.meetings = MeetingStore()
        self.claude = ClaudeStore(defaultPlanChoice: { PlanChoice(ConfigStore.shared.planApproval) })
        self.caffeine = CaffeineStore(
            minutes: ConfigStore.shared.caffeineMinutes,
            lidClosedMode: ConfigStore.shared.caffeineLidClosed,
            onMinutesChange: { ConfigStore.shared.caffeineMinutes = $0 },
            onLidClosedModeChange: { ConfigStore.shared.caffeineLidClosed = $0 }
        )
        #endif
        #if CYCLOP_DEMO
        self.summaries = SummaryStore(meetings: meetings, writer: Demo.SummaryWriter(), defaults: Demo.summaryDefaults)
        self.callOffers = CallOffers(meetings: meetings, reader: Demo.call)
        #else
        self.summaries = SummaryStore(meetings: meetings)
        self.callOffers = CallOffers(meetings: meetings)
        #endif

        // The panel header reads through to the stores — the counters. Nested
        // ObservableObjects do not propagate on their own, so those would only
        // refresh when something else happened to redraw the view.
        //
        // Forwarded only while the panel is open. Collapsed, there is nothing
        // these redraws could change — the panel is a black shape — yet the
        // stores keep their own schedule: a copy whenever one happens, and each
        // send re-evaluated the whole view for nobody. Opening repaints from
        // the stores directly, because `isOpen` is itself @Published and its
        // own send does that.
        //
        // The stores with a text field in their pane — the translator, the
        // currency converter and the snippets — are deliberately absent. They
        // change on every keystroke, and redrawing the whole panel per letter
        // costs more than a stale counter: it rebuilds the field, which drops
        // the focus, so the first letter typed is also the last one that
        // lands. Their panes observe them directly, and the header counter
        // refreshes anyway, because the list is only ever re-read on the way
        // into the tab.
        for child in [
            shelf.objectWillChange,
            clipboard.objectWillChange,
            caffeine.objectWillChange,
            meetings.objectWillChange,
            claude.objectWillChange,
            todo.objectWillChange,
            dota.objectWillChange,
        ] {
            child
                .sink { [weak self] _ in
                    guard let self, self.isPanelActive else { return }
                    self.objectWillChange.send()
                }
                .store(in: &cancellables)
        }
        // A notification says only «Напоминание» while the section is covered.
        privacy.$sections
            .sink { [weak self] sections in
                guard let self, self.isVisible(.todo) else { return }
                self.todo.setCoversText(sections.contains(.todo))
            }
            .store(in: &cancellables)
        claude.onUnseenChange = { [weak self] in self?.unseenRequestChanged() }
        claude.onArrival = { [weak self] in self?.requestArrived() }
    }

    /// Off switch for people who copy images all day and do not want them
    /// kept. Persisted in `config.json` (#67) — see
    /// `ConfigStore.saveClipboardImages` for the default.
    static var saveClipboardImagesEnabled: Bool {
        get { ConfigStore.shared.saveClipboardImages }
        set { ConfigStore.shared.saveClipboardImages = newValue }
    }

    func start() {
        shelf.load()
        snippets.reload()
        todo.reload()

        // Screenshots reach the shelf through here whether they were taken on
        // this Mac or on a phone: a copy made on the phone arrives in the same
        // pasteboard, carried over by Continuity.
        //
        // The switch is asked by the store before it touches image data, not
        // here after the fact: turned off, a copied picture used to be encoded
        // to PNG in full just to be dropped on this doorstep — pure heat on
        // exactly the machines whose owners turned the feature off.
        clipboard.wantsImages = { Self.saveClipboardImagesEnabled }
        clipboard.onImage = { [weak self] png in
            guard let self, let url = ScreenshotVault.save(png) else { return }
            self.receivedScreenshot(at: url)
        }

        // Same destination as a clipboard screenshot, and the same reason:
        // confirmation that the shot actually landed.
        screenshotFolder.onImage = { [weak self] url in
            guard let self else { return }
            self.receivedScreenshot(at: url)
        }

        // The background of every tab that is on the rail, and of no other.
        started = true
        for target in Tab.allCases where isVisible(target) { startBackground(of: target) }
        // The default tab may have been switched off in a previous session.
        if !isVisible(tab) { tab = firstVisibleTab }
    }

    func stop() {
        started = false
        for target in Tab.allCases { stopBackground(of: target) }
        // The script makes it to disk even when quitting mid-thought.
        teleprompter.flush()
    }

    /// A screenshot that arrived on its own — copied elsewhere, or synced
    /// from a phone by Continuity — rather than one the user handed to the
    /// panel directly. It goes on the shelf either way, but only switches to
    /// showing it when nobody is mid-sentence: the tab's own field would
    /// slide out from under the caret, and losing the keyboard mid-word sends
    /// the rest of the sentence to whatever is underneath. The shelf's
    /// counter already shows the new picture, so nothing about it is lost by
    /// waiting.
    ///
    /// With the shelf switched off the file is still kept — the folder it was
    /// saved to is the user's, and the card will be there when the shelf is
    /// back — but the panel does not jump to a tab that is not on the rail.
    func receivedScreenshot(at url: URL) {
        shelf.add([url])
        guard !isTyping, isVisible(.shelf) else { return }
        tab = .shelf
    }

    /// A file the user dropped on the panel by hand — switching to the shelf
    /// is the point, not a side effect to guard against. Refused when the
    /// shelf is off: a drop that lands nowhere visible is worse than one that
    /// bounces.
    func accept(urls: [URL]) -> Bool {
        guard isVisible(.shelf) else { return false }
        shelf.add(urls)
        tab = .shelf
        return true
    }
}
