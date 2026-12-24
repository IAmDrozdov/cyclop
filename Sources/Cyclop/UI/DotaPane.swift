import AppKit
import SwiftUI

/// Idle: the mode with its roles, the heroes to pick, the button, and why the last press led nowhere. A click on a
/// hero's slot puts every hero of the game under the slots.
/// During a search: what the service is doing, and Stop while there is a queue to leave.
struct DotaPane: View {
    @ObservedObject var dota: DotaStore
    @Binding var wantsKeyboard: Bool

    /// The slot a hero is being chosen for.
    @State private var choosing: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isBusy: Bool { dota.isRunning || dota.step != nil }

    var body: some View {
        ZStack {
            if isBusy {
                running.transition(.opacity)
            } else {
                idle.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Theme.contentAnimation, value: isBusy)
        .animation(Theme.contentAnimation, value: dota.session?.state)
        .animation(Theme.contentAnimation, value: dota.problem)
        .animation(Theme.contentAnimation, value: dota.settings)
        .animation(reduceMotion ? Theme.contentAnimation : Theme.openAnimation, value: choosing)
        .onChange(of: isBusy) { if choosing != nil { open(nil) } }
    }

    // MARK: - Idle

    private var idle: some View {
        VStack(spacing: 12) {
            if choosing == nil {
                NotchSegmented(selection: $dota.settings.mode, options: DotaMode.allCases, label: DotaWords.mode)
                    .frame(width: 200)
                    .transition(.opacity)
                if dota.settings.mode == .ranked { roles.transition(.opacity) }
            }
            slots
            if let slot = choosing {
                DotaHeroPicker(
                    settings: dota.settings, slot: slot, wantsKeyboard: $wantsKeyboard,
                    setFieldShown: dota.setFieldShown, choose: { choose($0, for: slot) }, close: { open(nil) }
                )
                .transition(.opacity)
            } else {
                VStack(spacing: 12) {
                    DotaButton(title: localized("Find Match"), isProminent: true) { dota.findMatch() }
                    if let problem = dota.problem {
                        trouble(problem)
                    } else {
                        hint
                        if let ended { note(ended, isBad: endedBadly) }
                    }
                }
                .padding(.horizontal, 12)
                .transition(.opacity)
            }
        }
        .frame(maxHeight: .infinity, alignment: choosing == nil ? .center : .top)
    }

    private var roles: some View {
        VStack(spacing: 5) {
            HStack(spacing: 14) {
                ForEach(DotaRole.allCases, id: \.self) { role in
                    DotaCheckbox(title: DotaWords.role(role), isOn: Binding(
                        get: { dota.settings.roles.contains(role) },
                        set: { on in if on { dota.settings.roles.insert(role) } else { dota.settings.roles.remove(role) } }
                    ))
                }
            }
            if dota.settings.roles.isEmpty {
                Text("With no roles ticked, the search uses the ones ticked in Dota.")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.tertiary)
                    .transition(.opacity)
            }
        }
    }

    private var slots: some View {
        HStack(spacing: 8) {
            ForEach(Array(dota.settings.slots.enumerated()), id: \.offset) { slot, hero in
                DotaSlot(
                    number: slot + 1, hero: hero.map(DotaHeroes.hero), isChosen: choosing == slot,
                    choose: { open(choosing == slot ? nil : slot) },
                    clear: { dota.settings.clear(slot) }
                )
            }
            DotaRandomTile()
                .opacity(dota.settings.heroes.isEmpty ? 0.4 : 1)
        }
    }

    /// Filling an empty slot goes on to the next empty one; replacing a hero is done with one click.
    private func choose(_ hero: String, for slot: Int) {
        let wasEmpty = dota.settings.slots[slot] == nil
        dota.settings.put(hero, into: slot)
        open(wasEmpty ? dota.settings.slots.firstIndex(of: nil) : nil)
    }

    /// The keyboard comes and goes with the picker's field. Not on the field's disappearing: a tab
    /// that types may have taken it over by then.
    private func open(_ slot: Int?) {
        choosing = slot
        wantsKeyboard = slot != nil
    }

    private var hint: some View {
        Text(
            dota.settings.heroes.isEmpty
                ? localized("Without heroes you pick yourself. Keep Dota on screen, and leave the mouse alone for the first few seconds.")
                : localized("A hero who is banned or taken gives way to the next one, then to a random one. Keep Dota on screen, and leave the mouse alone at the start and on your turn to pick.")
        )
            .font(.system(size: 11))
            .foregroundStyle(Theme.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 470)
    }

    private func trouble(_ problem: DotaStore.Problem) -> some View {
        VStack(spacing: 8) {
            Text(DotaWords.problem(problem))
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            if problem.needsCommand { CommandLineRow(command: DotaWords.installCommand) }
        }
    }

    /// How the last search ended, for half a day: the banner may have come while nobody looked.
    private var ended: String? {
        guard let session = dota.session, session.isLive, let at = session.endedAt, at.timeIntervalSinceNow > -12 * 3600
        else { return nil }
        return "\(at.formatted(date: .omitted, time: .shortened)) · \(DotaWords.ending(session))"
    }

    private var endedBadly: Bool {
        switch dota.session?.outcome {
        case .failed, .missed, .interrupted, .unpicked: true
        case .accepted: dota.session?.sawStart == false
        default: false
        }
    }

    /// A failure's reason is long, and the advice is at the end of it.
    private func note(_ text: String, isBad: Bool) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(isBad ? .orange : Theme.tertiary)
            .multilineTextAlignment(.center)
            .lineLimit(5)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: 420)
            .help(text)
    }

    // MARK: - Running

    private var running: some View {
        VStack(spacing: 10) {
            Text(progress)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.opacity)
            if dota.session?.state == .queueing, let since = dota.session?.queuedAt {
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text(Self.elapsed(context.date.timeIntervalSince(since)))
                        .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                }
            }
            if let session = dota.session, dota.isRunning { DotaPlan(session: session) }
            if dota.isRunning {
                DotaButton(title: localized("Stop")) { dota.stopSearch() }
                    .disabled(!dota.canStop)
                    .opacity(dota.canStop ? 1 : 0.35)
            }
            if let remark {
                Text(remark)
                    .font(.system(size: 11))
                    .foregroundStyle(dota.stopRefusal == nil ? Theme.secondary : .orange)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
            }
        }
    }

    private var progress: String {
        switch dota.step {
        case .waking: localized("Starting the service…")
        case .stopping: localized("Stopping the search…")
        case .starting where !dota.isRunning: localized("Connecting to the service…")
        default: dota.session.map(DotaWords.progress) ?? localized("Finishing…")
        }
    }

    /// Why Stop is off, or what came of pressing it.
    private var remark: String? {
        guard dota.isRunning, dota.step == nil, let state = dota.session?.state else { return nil }
        switch state {
        case .queueing: return dota.stopRefusal.map { localized("Not stopped, the search goes on: %@", $0) }
        case .ensureClient, .startSearch: return localized("Can be stopped once the search has begun")
        case .matchFound, .accepted: return localized("A found match is never declined")
        case .drafting, .picking: return localized("Keep Dota on screen, and leave the mouse alone on your turn")
        case .picked: return localized("If the other team chose the same hero, the next one will be picked")
        case .idle, .cancelled, .unknown: return nil
        }
    }

    static func elapsed(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let (hours, minutes, seconds) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - Heroes

/// A hero's portrait in its own proportions, 16 to 9; the name stands in for a missing file.
private struct DotaPortrait: View {
    let hero: DotaHero

    var body: some View {
        if let image = DotaHeroes.portrait(of: hero.key) {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(16 / 9, contentMode: .fit)
        } else {
            Theme.surface
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(Text(hero.name).font(.system(size: 8)).foregroundStyle(Theme.secondary).padding(2))
        }
    }
}

private struct DotaBadge: View {
    let number: Int
    var size: CGFloat = 16

    var body: some View {
        Text(String(number))
            .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.black.opacity(0.65)))
    }
}

/// One of the three choices: the portrait with its number, or a place to put one.
private struct DotaSlot: View {
    let number: Int
    let hero: DotaHero?
    let isChosen: Bool
    let choose: () -> Void
    let clear: () -> Void
    @State private var isHovered = false

    private static let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        Button(action: choose) {
            ZStack {
                if let hero {
                    DotaPortrait(hero: hero)
                        .overlay(alignment: .bottom) { caption(hero.name) }
                        .id(hero)
                        .transition(.opacity)
                } else {
                    Self.shape.fill(isHovered || isChosen ? Theme.surfaceHover : Theme.surface)
                        .overlay {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(isHovered || isChosen ? .white : Theme.secondary)
                        }
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(Self.shape)
            .overlay(Self.shape.strokeBorder(isChosen ? Color.accentColor : Theme.hairline, lineWidth: isChosen ? 2 : 1))
            .overlay(alignment: .topLeading) { DotaBadge(number: number).padding(5) }
            .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hero != nil, isHovered {
                Button(action: clear) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.black.opacity(0.65)))
                        .padding(5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(localized("Remove"))
                .accessibilityLabel(localized("Remove"))
                .transition(.opacity)
            }
        }
        .onHover { isHovered = $0 }
        .animation(Theme.contentAnimation, value: isHovered)
        .help(hero?.name ?? localized("Choose a hero"))
        .accessibilityLabel("\(number). \(hero?.name ?? localized("Choose a hero"))")
    }

    private func caption(_ name: String) -> some View {
        Text(name)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
    }
}

/// The fourth choice, which is always there: a random hero of those left.
private struct DotaRandomTile: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                VStack(spacing: 4) {
                    Image(systemName: "dice.fill").font(.system(size: 17))
                    Text("Random").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Theme.secondary)
            }
            .help(localized("Picked when all three are banned or taken"))
            .accessibilityElement(children: .combine)
    }
}

/// Every hero of the game, narrowed by typing. Return takes the first one.
private struct DotaHeroPicker: View {
    let settings: DotaSettings
    let slot: Int
    @Binding var wantsKeyboard: Bool
    let setFieldShown: (Bool) -> Void
    let choose: (String) -> Void
    let close: () -> Void

    @State private var query = ""
    @State private var hovered: String?
    @FocusState private var focused: Bool

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    var body: some View {
        let matches = DotaHeroes.matching(query)
        VStack(spacing: 8) {
            field(first: matches.first)
            if matches.isEmpty {
                Text("No heroes match")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: Self.columns, spacing: 6) {
                        ForEach(matches) { tile($0) }
                    }
                    // Room for the hovered tile of the first row to grow into.
                    .padding(.vertical, 3)
                }
            }
        }
        .onChange(of: slot) { query = "" }
    }

    private func field(first: DotaHero?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            TextField(localized("Search hero"), text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.white)
                .tint(Theme.secondary)
                .focused($focused)
                .onSubmit { if let first, !query.allSatisfy(\.isWhitespace) { choose(first.key) } }
                .onKeyPress(.escape) {
                    if query.isEmpty { close() } else { query = "" }
                    return .handled
                }
            Button(localized("Done"), action: close)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.surface))
        .onAppear {
            setFieldShown(true)
            // A pass later: a focus asked for while the field is still going on screen is dropped.
            DispatchQueue.main.async { focused = wantsKeyboard }
        }
        .onChange(of: wantsKeyboard) { _, wants in focused = wants }
        .onDisappear { setFieldShown(false) }
    }

    private func tile(_ hero: DotaHero) -> some View {
        let taken = settings.slots.firstIndex(of: hero.key)
        let isHovered = hovered == hero.key
        return Button { choose(hero.key) } label: {
            VStack(spacing: 2) {
                DotaPortrait(hero: hero)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(taken == slot ? Color.accentColor : .clear, lineWidth: 2)
                    }
                    .overlay(alignment: .topLeading) {
                        if let taken { DotaBadge(number: taken + 1, size: 13).padding(3) }
                    }
                Text(hero.name)
                    .font(.system(size: 8.5))
                    .foregroundStyle(isHovered ? .white : Theme.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.05 : 1)
        .animation(Theme.contentAnimation, value: isHovered)
        .onHover { inside in
            if inside { hovered = hero.key } else if isHovered { hovered = nil }
        }
        .help(hero.name)
        .accessibilityLabel(hero.name)
    }
}

/// What the search on screen was asked for, with the hero it is picking or has picked lit.
private struct DotaPlan: View {
    let session: DotaSession

    var body: some View {
        HStack(spacing: 6) {
            if let mode = session.mode {
                Text(([DotaMode(rawValue: mode).map(DotaWords.mode) ?? mode] + roles).joined(separator: " · "))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .padding(.trailing, 2)
            }
            if session.picksHero {
                ForEach(heroes) { hero in
                    DotaPortrait(hero: hero)
                        .frame(height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .opacity(lit == nil && !isRandom || lit == hero ? 1 : 0.3)
                        .help(hero.name)
                }
                if session.state != .picked || lit == nil {
                    Image(systemName: "dice.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondary)
                        .opacity(lit == nil || isRandom ? 1 : 0.3)
                        .help(localized("Random"))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var roles: [String] { (session.roles ?? []).compactMap(DotaRole.init).map(DotaWords.role) }
    private var planned: [DotaHero] { (session.heroList ?? []).map(DotaHeroes.hero) }
    /// The hero being picked or picked; none while waiting for the turn, or when his name is unknown.
    private var lit: DotaHero? {
        guard session.state == .picking || session.state == .picked, let name = session.pick?.detail else { return nil }
        return DotaHeroes.all.first { $0.name == name }
    }
    private var isRandom: Bool { session.state == .picking && session.pick?.detail == nil }

    /// The planned ones, and the one it got if it is none of them.
    private var heroes: [DotaHero] {
        guard let lit, !planned.contains(lit) else { return planned }
        return planned + [lit]
    }
}

private extension DotaStore.Problem {
    /// Whether the service has to be started again from Terminal.
    var needsCommand: Bool { if case .failed = self { false } else { true } }
}

/// Drawn, as `NotchToggleStyle` is and for the same reason: the panel is almost never key.
private struct DotaCheckbox: View {
    let title: String
    @Binding var isOn: Bool
    @State private var isHovered = false

    private static let box = RoundedRectangle(cornerRadius: 4, style: .continuous)

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 5) {
                Self.box
                    .fill(isOn ? Color.accentColor : isHovered ? Theme.surfaceHover : Theme.surface)
                    .overlay(Self.box.strokeBorder(isOn ? .clear : Theme.tertiary, lineWidth: 1))
                    .overlay {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                            .opacity(isOn ? 1 : 0)
                            .scaleEffect(isOn ? 1 : 0.6)
                    }
                    .frame(width: 14, height: 14)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn || isHovered ? .white : Theme.secondary)
                    .fixedSize()
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(Theme.contentAnimation, value: isOn)
        .animation(Theme.contentAnimation, value: isHovered)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}

private struct DotaButton: View {
    let title: String
    var isProminent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: isProminent ? 14 : 12, weight: isProminent ? .semibold : .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, isProminent ? 28 : 20)
                .frame(height: isProminent ? 38 : 30)
                .background(Capsule().fill(isProminent ? Color.accentColor : Theme.surfaceHover))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A command to run in Terminal; a click copies it.
private struct CommandLineRow: View {
    let command: String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            flash($copied)
        } label: {
            HStack(spacing: 8) {
                Text(command)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(copied ? Color.green : Theme.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.surface))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(localized("Copy Command"))
        .animation(Theme.contentAnimation, value: copied)
    }
}
