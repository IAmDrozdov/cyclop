import AppKit
import SwiftUI

/// The level or the track a trackpad gesture has just changed, shown under the notch for a moment.
/// A window of its own: it takes no clicks, no keyboard and no hover, and the panel need not open.
@MainActor
final class NoticePanel {
    private let model = NoticeModel()
    private var window: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var panel: PanelState?

    static let lifetime: TimeInterval = 1.1
    /// Room for the view's shadow and for the shape at its widest.
    static let windowSize = CGSize(width: 340, height: 90)

    func show(_ notice: TrackpadNotice, holds: Bool, on panel: PanelState) {
        hideWork?.cancel()
        let window = window ?? makeWindow()
        self.window = window
        self.panel = panel
        model.notice = notice
        place()
        if !window.isVisible { window.orderFrontRegardless() }
        // A pass later, so that a window just ordered in animates from the notch and not from nothing.
        if !model.isShown {
            DispatchQueue.main.async { [model] in model.isShown = true }
        }
        guard !holds else { return }
        schedule(after: Self.lifetime) { [weak self] in
            self?.model.isShown = false
            self?.schedule(after: 0.4) { [weak self] in
                self?.window?.orderOut(nil)
                self?.panel = nil
            }
        }
    }

    /// Under the notch, or below the panel while it is open: over it the notice would cover the
    /// contents. Asked again whenever a panel opens or closes with a notice still up.
    func place() {
        guard let window, let panel else { return }
        let geometry = panel.geometry
        model.notchSize = geometry.collapsedSize
        model.isDetached = panel.isActive
        let top = geometry.screen.frame.maxY - (panel.isActive ? panel.bodySize.height + 10 : 0)
        let height = Self.windowSize.height + geometry.collapsedSize.height
        let frame = CGRect(
            x: geometry.notchCenterX - Self.windowSize.width / 2, y: top - height,
            width: Self.windowSize.width, height: height)
        if window.frame != frame { window.setFrame(frame, display: true) }
    }

    func close() {
        hideWork?.cancel()
        window?.orderOut(nil)
        window = nil
        panel = nil
    }

    private func schedule(after delay: TimeInterval, _ body: @escaping @MainActor () -> Void) {
        let work = DispatchWorkItem { MainActor.assumeIsolated { body() } }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func makeWindow() -> NSPanel {
        let window = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.windowSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        let hosting = NSHostingView(rootView: NoticeView(model: model))
        hosting.sizingOptions = []
        window.contentView = hosting
        return window
    }
}

@MainActor
final class NoticeModel: ObservableObject {
    @Published var notice = TrackpadNotice.level(.volume, 0)
    @Published var isShown = false
    @Published var isDetached = false
    @Published var notchSize = CGSize.zero
}

struct NoticeView: View {
    @ObservedObject var model: NoticeModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rowHeight: CGFloat = 34
    private static let topRadius: CGFloat = 8

    private var width: CGFloat { max(model.notchSize.width + 28, 220) }

    var body: some View {
        Group {
            if model.isDetached {
                row
                    .frame(width: width, height: Self.rowHeight)
                    .background(Capsule().fill(Color.black))
                    .overlay(Capsule().strokeBorder(Theme.hairline))
                    .opacity(model.isShown ? 1 : 0)
                    .scaleEffect(model.isShown || reduceMotion ? 1 : 0.9, anchor: .top)
            } else {
                // Grows out of the notch and goes back into it.
                let grown = model.isShown || reduceMotion
                row
                    .frame(width: width, height: Self.rowHeight)
                    .opacity(model.isShown ? 1 : 0)
                    .padding(.top, model.notchSize.height)
                    .frame(
                        width: grown ? width : model.notchSize.width,
                        height: model.notchSize.height + (grown ? Self.rowHeight : 0), alignment: .top)
                    .clipped()
                    .padding(.horizontal, Self.topRadius)
                    .background(NotchShape(topRadius: Self.topRadius, bottomRadius: grown ? 17 : 9).fill(Color.black))
                    .opacity(model.isShown ? 1 : 0)
            }
        }
        .shadow(color: .black.opacity(model.isShown ? 0.35 : 0), radius: 10, y: 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? Theme.contentAnimation : Theme.openAnimation, value: model.isShown)
        .accessibilityHidden(true)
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
