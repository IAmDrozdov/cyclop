import SwiftUI
import ServiceManagement

/// What used to live in the status bar menu, minus the two items that belong
/// there: opening the panel and hiding its contents are both things people
/// reach for in a hurry, often without wanting to open the panel at all — the
/// rest is configuration, read rarely, and reads better as a tab like any
/// other than as a menu that grows a new row per feature.
struct SettingsPane: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var shelf: ShelfStore
    let screenshots: ScreenshotFolderWatcher
    @ObservedObject private var config = ConfigStore.shared

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var menuBarIconVisible = AppDelegate.isMenuBarIconVisible
    @State private var saveClipboardImages = NotchViewModel.saveClipboardImagesEnabled
    @State private var allDisplays = NotchGeometry.showsOnAllDisplays
    @State private var fullSizeNotch = NotchGeometry.drawsFullSizeNotch
    @State private var openPanelForRequests = ConfigStore.shared.openPanelForRequests
    @State private var offerCallRecording = ConfigStore.shared.offerCallRecording
    @State private var notchDepth = NotchGeometry.notchDepth
    @State private var notchDwell = NotchGeometry.notchDwell
    @State private var watchScreenshotFolder = false
    @State private var screenshotUsage: (files: Int, bytes: Int64) = (0, 0)
    @State private var planDefaults = PlanChoice(ConfigStore.shared.planApproval)

    var body: some View {
        VStack(spacing: 10) {
            pageSwitch
            page
        }
        // Live state, not a snapshot taken once at launch: System Settings can
        // flip Launch at Login from outside, and the folder can empty or fill
        // between visits to this tab (#11 taught the same lesson for the menu
        // this replaces).
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            // Also flipped by a ⌘-drag off the bar, not only by the switch
            // below it — re-read for the same reason as the rest of this block.
            menuBarIconVisible = AppDelegate.isMenuBarIconVisible
            saveClipboardImages = NotchViewModel.saveClipboardImagesEnabled
            allDisplays = NotchGeometry.showsOnAllDisplays
            fullSizeNotch = NotchGeometry.drawsFullSizeNotch
            openPanelForRequests = ConfigStore.shared.openPanelForRequests
            offerCallRecording = ConfigStore.shared.offerCallRecording
            planDefaults = PlanChoice(ConfigStore.shared.planApproval)
            notchDepth = NotchGeometry.notchDepth
            notchDwell = NotchGeometry.notchDwell
            watchScreenshotFolder = screenshots.isEnabled
            refreshUsage()
            vm.claude.refreshConnection()
        }
    }

    private var pageSwitch: some View {
        NotchSegmented(
            selection: $vm.settingsPage,
            options: NotchViewModel.SettingsPage.allCases,
            label: { $0 == .cyclop ? localized("Cyclop") : localized("Tabs") }
        )
        .frame(maxWidth: 220)
        .frame(maxWidth: .infinity)
    }

    private var page: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if vm.settingsPage == .cyclop {
                    section(localized("General")) {
                        toggleRow(
                            symbol: "arrow.forward.to.line",
                            title: localized("Launch at Login"),
                            isOn: launchAtLoginBinding
                        )
                        // Off means the same thing a ⌘-drag off the bar does —
                        // both go through `AppDelegate.isMenuBarIconVisible`, so
                        // whichever one somebody used, this switch shows it (#5).
                        toggleRow(
                            symbol: "eye.fill",
                            title: localized("Show Menu Bar Icon"),
                            isOn: menuBarIconVisibleBinding
                        )
                    }

                    // The rail is for what gets a glance between other things.
                    // A tab used once a month is not banned from it, but it lives
                    // there only as long as whoever never uses it can take it off —
                    // and off means quiet too: its background stops with the icon.
                    // Listed in the rails' own order, so moving an icon there moves it here.
                    section(localized("Show in Panel")) {
                        ForEach(vm.rails.left + vm.rails.right) { tab in
                            if tab.canHide {
                                toggleRow(symbol: tab.symbol, logo: tab.logo, title: tab.title, isOn: visibilityBinding(tab))
                            }
                        }
                        iconSizeRow
                        actionRow(
                            symbol: "arrow.uturn.backward",
                            title: localized("Restore Default Order"),
                            disabled: vm.rails == NotchViewModel.Tab.defaultRails
                        ) {
                            withAnimation(Theme.contentAnimation) { vm.resetRails() }
                        }
                    }

                    section(localized("Displays")) {
                        toggleRow(
                            symbol: "display.2",
                            title: localized("Show on All Displays"),
                            isOn: allDisplaysBinding
                        )
                        toggleRow(
                            symbol: "rectangle.topthird.inset.filled",
                            title: localized("Full-Height Notch Without a Cutout"),
                            isOn: fullSizeNotchBinding
                        )
                        // Both steer a physical notch only, so without one the
                        // row would move nothing.
                        if NotchGeometry.hasPhysicalNotch { notchOpensRow }
                    }

                    // What lives in this file is documented in #67: everything
                    // above that makes sense on another Mac, in one place instead
                    // of five.
                    section(localized("Configuration")) {
                        if config.fileBroken { configBrokenNotice }
                        actionRow(symbol: "gearshape", title: localized("Show Config File")) {
                            ConfigStore.reveal()
                        }
                    }

                    // The one door left once the menu bar icon is gone (#5): a
                    // status item is not required to hide it any more, so quitting
                    // must not require one either. Last on purpose — leaving is
                    // not something to meet on the way to a switch.
                    section(nil) {
                        actionRow(symbol: "power", title: localized("Quit Cyclop")) {
                            NSApp.terminate(nil)
                        }
                    }
                } else {
                    section(localized("Screenshots")) {
                        toggleRow(
                            symbol: "photo.on.rectangle",
                            title: localized("Save Clipboard Screenshots"),
                            isOn: saveClipboardImagesBinding
                        )
                        toggleRow(
                            symbol: "eye",
                            title: localized("Watch Screenshots Folder"),
                            isOn: watchScreenshotFolderBinding
                        )
                        actionRow(symbol: "folder", title: localized("Show Screenshots Folder")) {
                            ScreenshotVault.reveal()
                        }
                        actionRow(
                            symbol: "trash",
                            title: clearTitle,
                            disabled: screenshotUsage.files == 0
                        ) {
                            ScreenshotVault.clear()
                            shelf.load()
                            // The files were just deleted, so the cards have to go
                            // with them. Safe to look here: the vault lives in the
                            // app's own folder, which macOS does not guard.
                            shelf.refreshFromDisk()
                            refreshUsage()
                        }
                    }

                    section(localized("Snippets")) {
                        actionRow(symbol: "doc.text", title: localized("Show Snippets File")) {
                            vm.snippets.reveal()
                        }
                    }

                    section(localized("Meetings")) {
                        toggleRow(
                            symbol: "phone.fill",
                            title: localized("Offer to Record Calls"),
                            isOn: offerCallRecordingBinding
                        )
                    }

                    // Shown with the tab hidden too: the entry in Claude's settings is removed from here.
                    section(localized("Agents")) { claudeRows }
                }
            }
            .padding(.top, 2)
            .padding(.trailing, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Claude

    private var claudeConnected: Bool { vm.claude.connection == .connected }

    @ViewBuilder
    private var claudeRows: some View {
        let claude = vm.claude
        HStack(spacing: 8) {
            Circle()
                .fill(claudeConnected ? Color.green : claude.connection == .notConnected ? Theme.tertiary : Color.yellow)
                .frame(width: 7, height: 7)
                .frame(width: 16)
            Text(claudeStatus)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 26)
        if claude.connectionFailure == .notChanged {
            claudeNote(localized("Claude's settings file could not be changed; try again"), color: Color.yellow.opacity(0.85))
        }
        if claude.listenFailed {
            claudeNote(localized("Cyclop cannot listen for Claude's requests"), color: Color.yellow.opacity(0.85))
        }
        actionRow(
            symbol: claudeConnected ? "xmark.circle" : "link",
            title: claudeConnected ? localized("Disconnect from Claude") : localized("Connect to Claude")
        ) {
            if claudeConnected { claude.disconnect() } else { claude.connect() }
        }
        claudeNote(
            localized(
                "Adds one hook to Claude's settings so that requests reach the panel, after keeping a copy of the file. Sessions already running pick it up without a restart. Disconnect before deleting Cyclop."
            ),
            color: Theme.tertiary
        )
        toggleRow(
            symbol: "arrow.up.left.and.arrow.down.right",
            title: localized("Open Panel for Requests"),
            isOn: openPanelForRequestsBinding
        )
        planDefaultRows
    }

    /// What a plan card starts from; the card changes it per plan.
    @ViewBuilder
    private var planDefaultRows: some View {
        Text(localized("Approving a Plan").uppercased())
            .font(.system(size: 9, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(Theme.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 2)
        planDefaultRow(localized("Context")) {
            NotchSegmented(
                selection: planDefault(\.context), options: PlanChoice.Context.allCases, label: { $0.label },
                track: Self.cardTrack)
        }
        planDefaultRow(localized("Model")) {
            NotchSegmented(
                selection: planDefault(\.model), options: PlanChoice.ModelChoice.allCases,
                label: { $0.label(sessionModel: nil) }, track: Self.cardTrack)
        }
        planDefaultRow(localized("Effort")) {
            NotchSegmented(
                selection: planDefault(\.effort), options: PlanChoice.Effort.allCases, label: { $0.rawValue },
                track: Self.cardTrack)
        }
        planDefaultRow(localized("Mode")) {
            NotchSegmented(
                selection: planDefault(\.mode), options: PlanChoice.Mode.allCases, label: { $0.label },
                track: Self.cardTrack)
        }
        claudeNote(
            localized(
                "A new session is started for compact, clear or another model: in the terminal it ran in, or prepared and opened in Claude or the editor."
            ),
            color: Theme.tertiary
        )
    }

    /// The segmented track on the Settings card, which is `Theme.surface` itself.
    private static let cardTrack = Color.black.opacity(0.25)

    private func planDefaultRow<Control: View>(_ title: String, @ViewBuilder control: @escaping () -> Control) -> some View {
        PlanChoiceRow(title: title, inSettings: true, control: control)
            .padding(.horizontal, 8)
            .frame(height: 26)
    }

    private func planDefault<Value>(_ keyPath: WritableKeyPath<PlanChoice, Value>) -> Binding<Value> {
        Binding(
            get: { planDefaults[keyPath: keyPath] },
            set: {
                planDefaults[keyPath: keyPath] = $0
                ConfigStore.shared.planApproval = planDefaults.config
            })
    }

    private var offerCallRecordingBinding: Binding<Bool> {
        Binding(
            get: { offerCallRecording },
            set: { wants in
                offerCallRecording = wants
                vm.setOffersCallRecording(wants)
            }
        )
    }

    private var openPanelForRequestsBinding: Binding<Bool> {
        Binding(
            get: { openPanelForRequests },
            set: { wants in
                openPanelForRequests = wants
                ConfigStore.shared.openPanelForRequests = wants
            }
        )
    }

    private var claudeStatus: String {
        switch vm.claude.connection {
        case .notConnected: return localized("Not connected")
        case .connected: return localized("Connected")
        case .anotherCopy: return localized("Connected to another copy of Cyclop")
        case .unreadable: return localized("Claude's settings file could not be read; nothing was changed")
        }
    }

    private func claudeNote(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
    }

    private var clearTitle: String {
        guard screenshotUsage.files > 0 else { return localized("Clear Screenshots Folder") }
        let size = ByteCountFormatter.string(fromByteCount: screenshotUsage.bytes, countStyle: .file)
        return localized("Clear Screenshots Folder (%@)", size)
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { wants in
                do {
                    if wants {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    NSLog("Cyclop: launch-at-login failed: \(error.localizedDescription)")
                }
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        )
    }

    private var menuBarIconVisibleBinding: Binding<Bool> {
        Binding(
            get: { menuBarIconVisible },
            set: { wants in
                menuBarIconVisible = wants
                AppDelegate.isMenuBarIconVisible = wants
            }
        )
    }

    private func visibilityBinding(_ tab: NotchViewModel.Tab) -> Binding<Bool> {
        Binding(
            get: { vm.isVisible(tab) },
            set: { wants in vm.setVisible(tab, wants) }
        )
    }

    private var saveClipboardImagesBinding: Binding<Bool> {
        Binding(
            get: { saveClipboardImages },
            set: { wants in
                saveClipboardImages = wants
                NotchViewModel.saveClipboardImagesEnabled = wants
            }
        )
    }

    /// Turning this off folds the panel back to one screen — the notched one
    /// if this Mac has a notch, the main display otherwise. The panels are
    /// rebuilt on the spot, so the switch is its own confirmation.
    private var allDisplaysBinding: Binding<Bool> {
        Binding(
            get: { allDisplays },
            set: { wants in
                allDisplays = wants
                NotchGeometry.showsOnAllDisplays = wants
            }
        )
    }

    /// Where a display has no cutout, the notch is drawn as a thin strip along
    /// the top edge; this brings back the old one, the height of the menu bar.
    /// Panels rebuild on the spot, so the switch is its own confirmation.
    private var fullSizeNotchBinding: Binding<Bool> {
        Binding(
            get: { fullSizeNotch },
            set: { wants in
                fullSizeNotch = wants
                NotchGeometry.drawsFullSizeNotch = wants
            }
        )
    }

    /// Turning off is instant. Turning on goes through the Open panel first —
    /// `requestAccess` is itself the consent, so the switch only follows what
    /// actually happened once the panel closes, not the click that opened it.
    private var watchScreenshotFolderBinding: Binding<Bool> {
        Binding(
            get: { watchScreenshotFolder },
            set: { wants in
                if wants {
                    screenshots.requestAccess { granted in watchScreenshotFolder = granted }
                } else {
                    screenshots.disable()
                    watchScreenshotFolder = false
                }
            }
        )
    }

    /// Off the main thread: walking the folder takes as long as the folder is
    /// big, and this is the thread the whole panel lives on (#11).
    private func refreshUsage() {
        DispatchQueue.global(qos: .userInitiated).async {
            let usage = ScreenshotVault.usage()
            DispatchQueue.main.async { screenshotUsage = usage }
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func section<Rows: View>(_ title: String?, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title {
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.tertiary)
                    .padding(.leading, 8)
            }
            VStack(spacing: 1) {
                rows()
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.surface)
            )
        }
    }

    private func toggleRow(symbol: String, logo: String? = nil, title: String, isOn: Binding<Bool>) -> some View {
        SettingsToggle(symbol: symbol, logo: logo, title: title, isOn: isOn)
    }

    /// Sliders rather than a switch: how deep and how long is found by moving
    /// the pointer at the notch between nudges, and both apply at once.
    private var notchOpensRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "cursorarrow.motionlines")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .frame(width: 16)
            Text(localized("Notch Opens"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
            Spacer(minLength: 8)
            notchSlider(
                localized("Depth"),
                value: Binding(
                    get: { notchDepth },
                    set: { notchDepth = $0; NotchGeometry.notchDepth = $0 }
                ),
                in: NotchGeometry.depthRange
            )
            notchSlider(
                localized("Dwell"),
                value: Binding(
                    get: { notchDwell },
                    set: { notchDwell = $0; NotchGeometry.notchDwell = $0 }
                ),
                in: NotchGeometry.dwellRange
            )
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
    }

    /// The icons keep this size on every rail; a rail that no longer fits
    /// makes the panel taller. The hint says how the order is changed.
    private var iconSizeRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.resize")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .frame(width: 16)
            Text(localized("Icon Size"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
            Text(localized("Hold an icon to move it"))
                .font(.system(size: 10))
                .foregroundStyle(Theme.tertiary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Slider(value: $vm.railIconSize, in: NotchGeometry.railIconSizeRange, step: 1) { editing in
                if !editing { ConfigStore.shared.flush() }
            }
            .controlSize(.mini)
            .tint(.white.opacity(0.7))
            .frame(width: 96)
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
    }

    private func notchSlider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(Theme.secondary)
            Slider(value: value, in: range) { editing in
                if !editing { ConfigStore.shared.flush() }
            }
            .controlSize(.mini)
            .tint(.white.opacity(0.7))
            .frame(width: 64)
        }
    }

    /// The refusal to write over a broken file (#7) is only honest if it is
    /// said out loud — same reasoning as `SnippetsPane.brokenNotice`.
    private var configBrokenNotice: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.yellow.opacity(0.85))
            Text(localized("config.json is broken — click to open; nothing is overwritten"))
                .font(.system(size: 10))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { ConfigStore.reveal() }
        .padding(.horizontal, 8)
        .frame(height: 26)
    }

    private func actionRow(
        symbol: String,
        title: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// A row with a switch, the same in Settings and in the Trackpad tab.
struct SettingsToggle: View {
    let symbol: String
    var logo: String?
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 8) {
            TabIcon(symbol: symbol, logo: logo, size: 11)
                .foregroundStyle(Theme.secondary)
                .frame(width: 16)
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .toggleStyle(NotchToggleStyle())
                .labelsHidden()
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
    }
}
