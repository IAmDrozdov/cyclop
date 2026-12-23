import SwiftUI

extension EdgeAction {
    var symbol: String {
        switch self {
        case .none: "minus"
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        case .keyboardLight: "light.max"
        case .tracks: "forward.fill"
        }
    }

    var title: String {
        switch self {
        case .none: localized("Nothing")
        case .volume: localized("Volume")
        case .brightness: localized("Display Brightness")
        case .keyboardLight: localized("Keyboard Light")
        case .tracks: localized("Tracks")
        }
    }
}

extension CornerAction {
    var symbol: String {
        switch self {
        case .none: "minus"
        case .mute: "speaker.slash.fill"
        case .lockScreen: "lock.fill"
        case .missionControl: "rectangle.3.group"
        }
    }

    var title: String {
        switch self {
        case .none: localized("Nothing")
        case .mute: localized("Mute")
        case .lockScreen: localized("Lock Screen")
        case .missionControl: localized("Mission Control")
        }
    }
}

/// The Trackpad tab: a picture of the trackpad, the choice for the side or corner clicked on it,
/// and how the slides feel.
struct TrackpadPane: View {
    @ObservedObject var store: TrackpadStore

    enum Part: Hashable {
        case edge(TrackpadEdge), corner(TrackpadCorner)
    }

    @State private var part = Part.edge(.right)
    @State private var hovered: TrackpadTuning?
    @State private var dragged: TrackpadTuning?

    var body: some View {
        // Fits the tall body; the scroll is for the warning row and for a deeper menu bar.
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                card {
                    SettingsToggle(
                        symbol: "hand.draw", title: localized("Edges and Corners"), isOn: binding(\.isEnabled))
                    if store.isUnavailable {
                        note(localized("No trackpad answered"), color: Color.yellow.opacity(0.85))
                    }
                }
                Group {
                    HStack(alignment: .top, spacing: 14) {
                        TrackpadPicture(
                            settings: store.settings, preview: store.preview, tuning: dragged ?? hovered, part: $part)
                            .frame(width: 266, height: 164)
                        choices
                    }
                    card {
                        slider(
                            .width, symbol: "arrow.left.and.right.square", title: localized("Edge Width"),
                            value: live(\.stripWidth), in: TrackpadSettings.stripRange)
                        slider(
                            .sensitivity, symbol: "gauge.with.dots.needle.50percent", title: localized("Sensitivity"),
                            value: live(\.sensitivity), in: TrackpadSettings.sensitivityRange)
                        slider(
                            .haptics, symbol: "waveform.path", title: localized("Haptic Strength"),
                            detail: store.settings.hapticStrength == 0 ? localized("Off") : nil,
                            value: Binding(
                                get: { store.settings.hapticStrength }, set: { store.setHapticStrength($0) }),
                            in: TrackpadSettings.hapticRange)
                    }
                    note(
                        localized(
                            "Slide one finger along an edge, starting at the edge itself. Tap a corner twice without pressing. The pointer stays where it was."
                        ),
                        color: Theme.tertiary)
                }
                .disabled(!store.settings.isEnabled)
                .opacity(store.settings.isEnabled ? 1 : 0.4)
                .animation(Theme.contentAnimation, value: store.settings.isEnabled)
            }
            .animation(Theme.contentAnimation, value: store.isUnavailable)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { store.showFingers(true) }
        .onDisappear { store.showFingers(false) }
    }

    // MARK: - Choices

    private var choices: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(part.title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.tertiary)
                .padding(.leading, 8)
            card {
                switch part {
                case .edge(let edge):
                    ForEach(EdgeAction.allCases) { action in
                        choice(action.symbol, action.title, isChosen: store.settings.edges[edge] == action) {
                            save { $0.edges[edge] = action }
                        }
                    }
                case .corner(let corner):
                    ForEach(CornerAction.allCases) { action in
                        choice(action.symbol, action.title, isChosen: store.settings.corners[corner] == action) {
                            save { $0.corners[corner] = action }
                        }
                    }
                }
            }
        }
        .animation(Theme.contentAnimation, value: part)
    }

    private func choice(_ symbol: String, _ title: String, isChosen: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isChosen ? .white : Theme.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isChosen ? .white : Theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .opacity(isChosen ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: - Rows

    private func slider(
        _ tuning: TrackpadTuning, symbol: String, title: String, detail: String? = nil, value: Binding<Double>, in range: ClosedRange<Double>
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .frame(width: 16)
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.tertiary)
            }
            Slider(value: value, in: range) { editing in
                dragged = editing ? tuning : nil
                if !editing { ConfigStore.shared.flush() }
            }
            .controlSize(.mini)
            .tint(.white.opacity(0.7))
            .frame(width: 120)
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .contentShape(Rectangle())
        .onHoverChange { inside in
            if inside { hovered = tuning } else if hovered == tuning { hovered = nil }
        }
    }

    private func card<Rows: View>(@ViewBuilder rows: () -> Rows) -> some View {
        VStack(spacing: 1) { rows() }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))
    }

    private func note(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
    }

    /// Applied while the slider moves; the file is written when it is let go.
    private func live(_ value: WritableKeyPath<TrackpadSettings, Double>) -> Binding<Double> {
        Binding(get: { store.settings[keyPath: value] }, set: { new in store.change { $0[keyPath: value] = new } })
    }

    private func binding(_ value: WritableKeyPath<TrackpadSettings, Bool>) -> Binding<Bool> {
        Binding(get: { store.settings[keyPath: value] }, set: { new in save { $0[keyPath: value] = new } })
    }

    private func save(_ edit: (inout TrackpadSettings) -> Void) {
        store.change(edit)
        ConfigStore.shared.flush()
    }
}

extension TrackpadPane.Part {
    var title: String {
        switch self {
        case .edge(.left): localized("Left Edge")
        case .edge(.right): localized("Right Edge")
        case .edge(.top): localized("Top Edge")
        case .edge(.bottom): localized("Bottom Edge")
        case .corner(.topLeft): localized("Top Left Corner")
        case .corner(.topRight): localized("Top Right Corner")
        case .corner(.bottomLeft): localized("Bottom Left Corner")
        case .corner(.bottomRight): localized("Bottom Right Corner")
        }
    }
}
