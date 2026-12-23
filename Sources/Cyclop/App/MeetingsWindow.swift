import AppKit
import Combine
import SwiftUI

/// The one ordinary window of the app: the whole journal, and the summary and transcript of a meeting.
/// Cyclop is in the Dock and has a menu bar only while it is open. See docs/architecture.md, "The Meetings window".
@MainActor
final class MeetingsWindow: NSObject, NSWindowDelegate {
    private let model: MeetingsWindowModel
    private var window: NSWindow?
    private var titleWatch: AnyCancellable?

    init(store: MeetingStore, summaries: SummaryStore) {
        model = MeetingsWindowModel(store: store, summaries: summaries)
        #if CYCLOP_DEMO
        Demo.showSummary = { [model] in model.page = .summary }
        #endif
    }

    var isOpen: Bool { window != nil }

    /// Opens the window or brings it forward, on `id` when one is named.
    func open(_ id: Meeting.ID? = nil) {
        model.arrive(at: id)
        if window == nil {
            window = makeWindow()
            NSApp.mainMenu = Self.makeMenu()
            NSApp.setActivationPolicy(.regular)
        }
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // A pass later: the policy has to take before the app can come forward.
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        window = nil
        titleWatch = nil
        NSApp.mainMenu = nil
        NSApp.setActivationPolicy(.accessory)
    }

    #if CYCLOP_DEMO
    var demoWindow: NSWindow? { window }
    #endif

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: MeetingsWindowView(model: model, store: model.store))
        hosting.sceneBridgingOptions = [.toolbars]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentMinSize = CGSize(width: 680, height: 400)
        window.setContentSize(CGSize(width: 940, height: 620))
        window.center()
        window.setFrameAutosaveName("CyclopMeetings")
        window.delegate = self
        // Set by hand: the title SwiftUI bridges is only drawn, and Mission Control and the Dock menu say «Untitled».
        titleWatch = model.$chosen.combineLatest(model.store.$meetings).sink { [weak window] chosen, journal in
            let meeting = journal.first { $0.id == chosen }
            let date = meeting.map(MeetingRow.date)
            window?.title = meeting?.title ?? date ?? localized("Meetings")
            window?.subtitle = [meeting?.title == nil ? nil : date, meeting?.duration.map(MeetingRow.length)]
                .compactMap(\.self).joined(separator: " · ")
        }
        return window
    }

    // MARK: - Menu

    /// Copy, Select All and Find reach the text only through a main menu, and an accessory app has none.
    private static func makeMenu() -> NSMenu {
        let main = NSMenu()

        let app = NSMenu()
        app.addItem(withTitle: localized("Hide Cyclop"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        // No ⌘Q: closing the window is what the hand means by it, and quitting would take the notch and a recording with it.
        app.addItem(withTitle: localized("Quit Cyclop"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        add(app, titled: "Cyclop", to: main)

        let edit = NSMenu(title: localized("Edit"))
        edit.addItem(withTitle: localized("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: localized("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: localized("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: localized("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        for (title, key, action) in [
            (localized("Find in Transcript"), "f", NSTextFinder.Action.showFindInterface),
            (localized("Find Next"), "g", .nextMatch),
        ] {
            let item = edit.addItem(
                withTitle: title, action: #selector(NSTextView.performTextFinderAction(_:)), keyEquivalent: key)
            item.tag = action.rawValue
        }
        add(edit, titled: edit.title, to: main)

        let window = NSMenu(title: localized("Window"))
        window.addItem(withTitle: localized("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: localized("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        add(window, titled: window.title, to: main)
        return main
    }

    private static func add(_ menu: NSMenu, titled title: String, to main: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }
}

/// What the window shows: the chosen meeting, its page and the search.
@MainActor
final class MeetingsWindowModel: ObservableObject {
    enum Page { case summary, transcript }

    let store: MeetingStore
    let summaries: SummaryStore
    @Published var chosen: Meeting.ID? {
        didSet { if chosen != oldValue { page = firstPage } }
    }
    @Published var page = Page.transcript
    @Published var query = ""

    /// The short form when there is one, unless a search found its words only in the transcript.
    private var firstPage: Page {
        guard let summary = store.meetings.first(where: { $0.id == chosen })?.summary else { return .transcript }
        let isSearching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return isSearching && !summary.contains(query) ? .transcript : .summary
    }

    init(store: MeetingStore, summaries: SummaryStore) {
        self.store = store
        self.summaries = summaries
    }

    func arrive(at id: Meeting.ID?) {
        store.reload()
        summaries.readAccounts()
        if let id {
            // A search left from last time could hide the very meeting asked for.
            query = ""
            chosen = id
        } else if chosen == nil {
            chosen = store.meetings.first?.id
        }
    }

    /// After a deletion the next one down takes its place, the last one's neighbour above it.
    func delete(_ meeting: Meeting) {
        let list = store.meetings(matching: query)
        let index = list.firstIndex { $0.id == meeting.id }
        guard store.delete(meeting) else { return }
        let rest = list.filter { $0.id != meeting.id }
        chosen = index.flatMap { rest.isEmpty ? nil : rest[min($0, rest.count - 1)].id }
    }
}
