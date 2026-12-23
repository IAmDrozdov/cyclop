import AppKit
import Combine

/// Owns the one shared `NotchViewModel` — the tab, the data, the running
/// services — and one `NotchScreenPanel` per display the panel stands on.
/// Displays come and go far more often than the app relaunches, so the model
/// outlives every reconfiguration; only the windows are rebuilt, and only the
/// ones that actually changed.
@MainActor
final class NotchController {
    private var vm: NotchViewModel?
    private var panels: [CGDirectDisplayID: NotchScreenPanel] = [:]
    private var cancellables = Set<AnyCancellable>()
    private let notice = NoticePanel()
    private var offer: OfferPanel?
    private var meetingsWindow: MeetingsWindow?

    func install() {
        #if CYCLOP_DEMO
        Demo.seedFiles()
        #endif
        let vm = NotchViewModel()
        self.vm = vm
        installMeetings(vm)
        vm.start()
        rebuild()

        for name in [
            NSApplication.didChangeScreenParametersNotification,
            NotchGeometry.settingsChanged,
        ] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuild() }
            }
        }
        NotificationCenter.default.addObserver(
            forName: NotchGeometry.hoverSettingsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.panels.values.forEach { $0.applyHoverSettings() } }
        }
        onWorkspace(NSWorkspace.activeSpaceDidChangeNotification) { $0.activeSpaceChanged() }
        onWorkspace(NSWorkspace.screensDidSleepNotification) { $0.screensSlept() }
        onWorkspace(NSWorkspace.screensDidWakeNotification) { $0.screensWoke() }

        // A request slides the panel out on the screen being looked at, and the last one going
        // away folds every panel that came out for it.
        vm.onOpenForRequest = { [weak self] in self?.target()?.openForRequest() }
        vm.onOpenForReminder = { [weak self] in self?.target()?.openForRequest(foldsWithRequests: false) }
        vm.trackpad.onNotice = { [weak self, weak vm] notice, holds in
            guard vm?.dota.hold == DotaStore.Hold.none, let panel = self?.target() else { return }
            self?.notice.show(notice, holds: holds, on: panel.state)
        }
        vm.dota.onPress = { [weak self] in self?.panels.values.forEach { $0.fold() } }
        vm.dota.$hold
            .removeDuplicates()
            .sink { [weak self, weak vm] hold in
                MainActor.assumeIsolated {
                    vm?.callOffers.isHidden = hold != .none
                    if hold != .none { self?.notice.hide() }
                    if hold == .clear { self?.panels.values.forEach { $0.fold() } }
                }
            }
            .store(in: &cancellables)
        vm.claude.onRequestsGone = { [weak self] in self?.panels.values.forEach { $0.requestsEnded() } }
        #if CYCLOP_DEMO
        // The sharpest screen, not the pointer's: the pictures come out the same size wherever the pointer is.
        Demo.present(vm: vm) { [weak self] in
            self?.panels.values.max { $0.geometry.screen.backingScaleFactor < $1.geometry.screen.backingScaleFactor }
        } sceneWindow: { [weak self] in
            $0.isMeetingsWindow ? self?.meetingsWindow?.demoWindow : self?.offer?.demoWindow
        }
        #endif

        vm.teleprompter.$isRunning
            .removeDuplicates()
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updatePin() }
            }
            .store(in: &cancellables)
    }

    /// The offers about a call and the window its transcript opens in.
    private func installMeetings(_ vm: NotchViewModel) {
        let offer = OfferPanel(offers: vm.callOffers, meetings: vm.meetings)
        self.offer = offer
        notice.occupied = { [weak offer] in offer?.depth(on: $0) ?? 0 }
        // An offer takes clicks, so none is out while a search in Dota is on; one still open comes back after it.
        vm.callOffers.$offer
            .combineLatest(vm.dota.$hold.map { $0 == .none }.removeDuplicates()) { $1 ? $0 : nil }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] next in
                MainActor.assumeIsolated { offer.present(next, on: { self?.target()?.state }) }
            }
            .store(in: &cancellables)

        // An offer below an open panel follows its height, which a tab or the rails can change.
        Publishers.Merge4(
            vm.$tab.removeDuplicates().map { _ in () }, vm.$rails.removeDuplicates().map { _ in () },
            vm.$hiddenTabs.removeDuplicates().map { _ in () }, vm.$railIconSize.removeDuplicates().map { _ in () }
        )
        .sink { [weak self] in
            // A pass later: these fire while the value is still being set.
            DispatchQueue.main.async { self?.offer?.place() }
        }
        .store(in: &cancellables)

        let window = MeetingsWindow(store: vm.meetings, summaries: vm.summaries)
        meetingsWindow = window
        vm.onOpenMeetings = { [weak window] in window?.open($0) }
        vm.callOffers.onOpen = { [weak window] in window?.open($0) }
        vm.onMeetingsHidden = { [weak window] in window?.close() }
    }

    /// The Dock icon: brings the Meetings window forward. False when it is not open.
    func reopenMeetings() -> Bool {
        guard let meetingsWindow, meetingsWindow.isOpen else { return false }
        meetingsWindow.open()
        return true
    }

    /// Sleeping, waking and changing desktop are facts about the session, not
    /// about one display, so every screen hears them.
    private func onWorkspace(_ name: Notification.Name, _ body: @escaping @MainActor (NotchScreenPanel) -> Void) {
        NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.panels.values.forEach(body) }
        }
    }

    func teardown() {
        vm?.stop()
        // A slider value set just before quitting may still be unwritten.
        ConfigStore.shared.flush()
        notice.close()
        offer?.close()
        panels.values.forEach { $0.teardown() }
    }

    /// From the menu bar: opens the panel on the display the pointer is
    /// already on, since that is the screen being looked at.
    func toggle() {
        target()?.toggle()
    }

    /// A click on a reminder's notification.
    func openReminder(_ id: String) {
        vm?.openReminder(id)
    }

    /// What the menu bar switches. Handed out rather than wrapped: the menu
    /// reads the sections and writes them one at a time, and a controller
    /// method per section would only forward.
    var privacy: PrivacyMode? { vm?.privacy }

    // MARK: - Displays

    /// Diffs the connected displays against what is already built, keyed by
    /// display rather than by position in `NSScreen.screens` — that array
    /// hands out fresh instances on every reconfiguration and reorders them
    /// too. A display whose notch has not moved keeps its panel, open state
    /// and all; only a genuine change or a plug-and-unplug rebuilds anything.
    private func rebuild() {
        guard let vm else { return }
        var next: [CGDirectDisplayID: NotchScreenPanel] = [:]
        for geometry in NotchGeometry.all() {
            guard let id = geometry.displayID else { continue }
            let existing = panels.removeValue(forKey: id)
            if let existing, existing.geometry.matches(geometry) {
                existing.setFrame(geometry.windowFrame)
                next[id] = existing
            } else {
                existing?.teardown()
                let panel = NotchScreenPanel(geometry: geometry, vm: vm)
                panel.state.onChange = { [weak self] in self?.refreshShared() }
                next[id] = panel
            }
        }
        // Whatever is left belonged to a display that just went away.
        panels.values.forEach { $0.teardown() }
        panels = next
        offer?.move(to: target()?.state)
        refreshShared()
        updatePin()
    }

    /// The panel the pointer is on; the main display's when it is on none of
    /// them, which is where a menu bar click comes from.
    private func target() -> NotchScreenPanel? {
        let point = NSEvent.mouseLocation
        // `contains` leaves out the top row, where a pointer thrown at the edge stands.
        if let hit = panels.values.first(where: { NSMouseInRect(point, $0.geometry.screen.frame, false) }) {
            return hit
        }
        return NSScreen.main?.displayID.flatMap { panels[$0] } ?? panels.values.first
    }

    /// A running script pins one screen open — the one it is being read on.
    /// Pinning every screen would be the thing `NotchScreenPanel.setOpen`
    /// warns about: a panel standing open on a display nobody is looking at.
    ///
    /// The screen is chosen once, when the script starts moving, and held
    /// until it stops. If it goes away first — unplugged, or rearranged into a
    /// rebuild — the take ends, for the same reason the display going to sleep
    /// ends it: there is nobody left reading.
    private func updatePin() {
        guard let vm, vm.teleprompter.isRunning else {
            panels.values.forEach { $0.isPinned = false }
            return
        }
        guard !panels.values.contains(where: { $0.isPinned }) else { return }
        guard let owner = panels.values.first(where: { $0.state.isOpen }) else {
            vm.teleprompter.suspend()
            return
        }
        owner.isPinned = true
    }

    // MARK: - Shared state

    /// Recomputes everything the shared model knows about the panels. It has
    /// no panel of its own — there are one or several — so "is anything
    /// showing" and "is anything being typed into" are answers only this can
    /// give, and they are re-asked whenever any screen moves.
    private func refreshShared() {
        guard let vm else { return }
        offer?.place()
        notice.place()
        let active = panels.values.contains { $0.state.isActive }
        vm.isTyping = panels.values.contains { $0.state.wantsKeyboard }
        guard active != vm.isPanelActive else { return }
        // The shared flag follows the last panel to close, not the first: a
        // panel still open on one display keeps the header's counters live
        // while another folds away.
        vm.setPanelActive(active)
        guard !active else { return }
        // Whatever was uncovered by hand goes back under cover with the last
        // panel. The next hover is the one nobody planned, and it must not
        // open onto a row somebody revealed ten minutes ago.
        vm.privacy.coverEverything()
    }
}
