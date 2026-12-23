import AppKit
import SwiftUI

/// A strip that grows out of the notch in a window of its own, with no need for the panel to open.
/// What it shows, for how long and whether it can be clicked is its owner's business.
@MainActor
final class NotchStrip {
    /// The row under the notch; the shape grows to it.
    struct Layout {
        var width: CGFloat
        var height: CGFloat
        /// Added to the notch's own width where that is the wider one.
        var overNotch: CGFloat = 28
        var takesClicks = false
    }

    private let layout: Layout
    private let content: AnyView
    private let model = NotchStripModel()
    private var window: NSPanel?
    private var pendingWork: DispatchWorkItem?
    /// Drawn a pass later, so that a window just ordered in animates from the notch and not from
    /// nothing, and the last of several calls in one pass wins.
    private var isWanted = false {
        didSet { DispatchQueue.main.async { [weak self] in self?.applyWanted() } }
    }
    private(set) var panel: PanelState?

    /// Height already taken by something else at the top of this screen, asked at every placing.
    var occupied: (PanelState) -> CGFloat = { _ in 0 }

    init(layout: Layout, content: some View) {
        self.layout = layout
        self.content = AnyView(content)
    }

    var isShown: Bool { isWanted }

    /// How far down from the top of the screen the strip reaches on this display; 0 when it is not there.
    func depth(on other: PanelState) -> CGFloat {
        guard let panel, isWanted,
            panel.geometry.displayID == other.geometry.displayID
        else { return 0 }
        return topInset(on: panel) + (model.isDetached ? 0 : panel.geometry.collapsedSize.height) + layout.height
    }

    func show(on panel: PanelState) {
        pendingWork?.cancel()
        let window = window ?? makeWindow()
        self.window = window
        self.panel = panel
        place()
        if !window.isVisible { window.orderFrontRegardless() }
        isWanted = true
    }

    /// Folds back into the notch; `then` runs once nothing is drawn any more.
    func hide(then: (@MainActor () -> Void)? = nil) {
        isWanted = false
        schedule(after: 0.4) { [weak self] in
            self?.window?.orderOut(nil)
            self?.panel = nil
            then?()
        }
    }

    private func applyWanted() {
        if model.isShown != isWanted { model.isShown = isWanted }
    }

    /// Runs after a pause unless the strip is shown or hidden again first.
    func schedule(after delay: TimeInterval, _ body: @escaping @MainActor () -> Void) {
        pendingWork?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { body() } }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Under the notch, or below the panel while it is open: over it the strip would cover the
    /// contents. Asked again whenever a panel opens or closes with a strip still up.
    func place() {
        guard let window, let panel else { return }
        let geometry = panel.geometry
        model.notchSize = geometry.collapsedSize
        let inset = topInset(on: panel)
        model.isDetached = inset > 0
        let size = windowSize(on: geometry)
        let frame = CGRect(
            x: geometry.notchCenterX - size.width / 2, y: geometry.screen.frame.maxY - inset - size.height,
            width: size.width, height: size.height)
        if window.frame != frame { window.setFrame(frame, display: true) }
        if let root = window.contentView as? NotchRootView {
            let row = CGSize(width: rowWidth(on: geometry), height: layout.height + (inset > 0 ? 0 : geometry.collapsedSize.height))
            root.activeRect = CGRect(
                x: (size.width - row.width) / 2, y: size.height - row.height, width: row.width, height: row.height)
        }
    }

    /// Whether placing now would move the strip: what `place()` would do is a jump.
    var isMisplaced: Bool {
        guard let window, let panel else { return false }
        return abs(panel.geometry.screen.frame.maxY - topInset(on: panel) - window.frame.maxY) > 0.5
    }

    func close() {
        pendingWork?.cancel()
        window?.orderOut(nil)
        window = nil
        panel = nil
        isWanted = false
    }

    #if CYCLOP_DEMO
    var demoWindow: NSWindow? { window }
    #endif

    private func topInset(on panel: PanelState) -> CGFloat {
        let other = occupied(panel)
        let open = panel.isActive ? panel.bodySize.height + 10 : 0
        return max(open, other > 0 ? other + 8 : 0)
    }

    private func rowWidth(on geometry: NotchGeometry) -> CGFloat {
        max(geometry.collapsedSize.width + layout.overNotch, layout.width)
    }

    /// Room for the shadow around the shape at its widest.
    private func windowSize(on geometry: NotchGeometry) -> CGSize {
        CGSize(
            width: rowWidth(on: geometry) + 2 * NotchStripView.topRadius + 60,
            height: layout.height + geometry.collapsedSize.height + 56)
    }

    private func makeWindow() -> NSPanel {
        let window = NSPanel(
            contentRect: CGRect(origin: .zero, size: CGSize(width: layout.width, height: layout.height)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.canHide = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        let hosting = NSHostingView(rootView: NotchStripView(model: model, layout: layout, content: content))
        hosting.sizingOptions = []
        if layout.takesClicks {
            // Left unset on purpose: only then do clicks on the transparent part reach what is underneath.
            let root = NotchRootView(frame: CGRect(origin: .zero, size: window.frame.size))
            root.unregisterDraggedTypes()
            hosting.frame = root.bounds
            hosting.autoresizingMask = [.width, .height]
            root.addSubview(hosting)
            window.contentView = root
        } else {
            window.ignoresMouseEvents = true
            window.contentView = hosting
        }
        return window
    }
}

@MainActor
final class NotchStripModel: ObservableObject {
    @Published var isShown = false
    @Published var isDetached = false
    @Published var notchSize = CGSize.zero
}

struct NotchStripView: View {
    @ObservedObject var model: NotchStripModel
    let layout: NotchStrip.Layout
    let content: AnyView
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let topRadius: CGFloat = 8

    private var width: CGFloat { max(model.notchSize.width + layout.overNotch, layout.width) }

    var body: some View {
        Group {
            if model.isDetached {
                content
                    .frame(width: width, height: layout.height)
                    .background(Capsule().fill(Color.black))
                    .overlay(Capsule().strokeBorder(Theme.hairline))
                    .opacity(model.isShown ? 1 : 0)
                    .scaleEffect(model.isShown || reduceMotion ? 1 : 0.9, anchor: .top)
            } else {
                // Grows out of the notch and goes back into it.
                let grown = model.isShown || reduceMotion
                content
                    .frame(width: width, height: layout.height)
                    .opacity(model.isShown ? 1 : 0)
                    .padding(.top, model.notchSize.height)
                    .frame(
                        width: grown ? width : model.notchSize.width,
                        height: model.notchSize.height + (grown ? layout.height : 0), alignment: .top)
                    .clipped()
                    .padding(.horizontal, Self.topRadius)
                    .background(
                        NotchShape(topRadius: Self.topRadius, bottomRadius: grown ? layout.height / 2 : 9).fill(Color.black))
                    .opacity(model.isShown ? 1 : 0)
            }
        }
        .shadow(color: .black.opacity(model.isShown ? 0.35 : 0), radius: 10, y: 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? Theme.contentAnimation : Theme.openAnimation, value: model.isShown)
    }
}
