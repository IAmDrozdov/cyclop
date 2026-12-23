import AppKit
import SwiftUI

/// The level or the track a trackpad gesture has just changed, shown under the notch for a moment.
/// A window of its own: it takes no clicks, no keyboard and no hover, and the panel need not open.
@MainActor
final class NoticePanel {
    private let model = NoticeModel()
    private let strip: NotchStrip

    static let lifetime: TimeInterval = 1.1

    init() {
        strip = NotchStrip(layout: .init(width: 220, height: 34), content: NoticeView(model: model))
    }

    /// Height another strip takes at the top of this screen: the notice goes below it.
    var occupied: (PanelState) -> CGFloat {
        get { strip.occupied }
        set { strip.occupied = newValue }
    }

    func show(_ notice: TrackpadNotice, holds: Bool, on panel: PanelState) {
        model.notice = notice
        strip.show(on: panel)
        guard !holds else { return }
        strip.schedule(after: Self.lifetime) { [strip] in strip.hide() }
    }

    func hide() { if strip.isShown { strip.hide() } }

    /// Asked again whenever a panel opens or closes with a notice still up.
    func place() { strip.place() }

    func close() { strip.close() }
}

@MainActor
final class NoticeModel: ObservableObject {
    @Published var notice = TrackpadNotice.level(.volume, 0)
}

struct NoticeView: View {
    @ObservedObject var model: NoticeModel

    var body: some View {
        row.accessibilityHidden(true)
    }

    private var row: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22)
            detail
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var detail: some View {
        switch model.notice {
        case .level(_, let level):
            GeometryReader { track in
                Capsule()
                    .fill(Theme.surfaceHover)
                    .overlay(alignment: .leading) {
                        Capsule().fill(.white).frame(width: track.size.width * level)
                    }
                    .clipShape(Capsule())
            }
            .frame(height: 5)
            Text("\(Int((level * 100).rounded()))")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.secondary)
                .frame(width: 24, alignment: .trailing)
        case .unavailable(let action):
            label(action == .tracks ? localized("Nothing to skip") : localized("Cannot be changed here"))
        case .track(let forward):
            label(forward ? localized("Next Track") : localized("Previous Track"))
        case .muted(let muted):
            label(muted ? localized("Sound Off") : localized("Sound On"))
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var symbol: String {
        switch model.notice {
        case .level(.volume, let level):
            level <= 0 ? "speaker.slash.fill"
                : level < 0.34 ? "speaker.wave.1.fill" : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        case .level(let action, _), .unavailable(let action): action.symbol
        case .track(let forward): forward ? "forward.fill" : "backward.fill"
        case .muted(let muted): muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        }
    }
}
