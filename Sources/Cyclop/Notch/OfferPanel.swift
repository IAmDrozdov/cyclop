import AppKit
import SwiftUI

/// The strip under the notch that asks about a call: record it, finish the recording, read the transcript.
/// It takes clicks and never the keyboard, so the call's own window stays active.
@MainActor
final class OfferPanel {
    private let model: OfferModel
    private let strip: NotchStrip
    private let offers: CallOffers

    init(offers: CallOffers, meetings: MeetingStore) {
        self.offers = offers
        let model = OfferModel()
        self.model = model
        strip = NotchStrip(
            layout: .init(width: 424, height: 50, overNotch: 60, takesClicks: true),
            content: OfferView(model: model, offers: offers, meetings: meetings))
        // Held still under the pointer, it catches up with the panel once the pointer is gone.
        model.onHoverEnd = { [weak self] in self?.place() }
    }

    var isShown: Bool { strip.isShown }

    /// Height the strip takes at the top of this screen, for a notice that comes meanwhile.
    func depth(on panel: PanelState) -> CGFloat { strip.depth(on: panel) }

    /// The screen is asked for only when the strip comes out: an offer that replaces another stays put.
    func present(_ offer: CallOffers.Offer?, on target: () -> PanelState?) {
        guard let offer else {
            model.isHovered = false
            strip.hide()
            return
        }
        // Kept while the strip folds, so that it does not empty on its way out.
        model.offer = offer
        guard let panel = strip.isShown ? strip.panel : target() else { return }
        strip.show(on: panel)
    }

    /// A panel opened or closed. The strip goes to its other place out of sight: a jump on screen
    /// would look like a second offer.
    func place() {
        guard strip.isShown, !model.isHovered, strip.isMisplaced, let panel = strip.panel else { return }
        strip.hide()
        strip.schedule(after: 0.2) { [strip] in strip.show(on: panel) }
    }

    /// The displays were rebuilt: the panel this one hangs from may be gone.
    func move(to panel: PanelState?) {
        guard strip.isShown, let panel else { return }
        strip.show(on: panel)
    }

    func close() { strip.close() }

    #if CYCLOP_DEMO
    var demoWindow: NSWindow? { strip.demoWindow }
    #endif
}

@MainActor
final class OfferModel: ObservableObject {
    @Published var offer = CallOffers.Offer.started
    var isHovered = false
    var onHoverEnd: (() -> Void)?
}

struct OfferView: View {
    @ObservedObject var model: OfferModel
    let offers: CallOffers
    @ObservedObject var meetings: MeetingStore

    var body: some View {
        ZStack {
            row.id(kind).transition(.opacity)
        }
        .animation(Theme.contentAnimation, value: kind)
        .contentShape(Rectangle())
        .onHover { inside in
            model.isHovered = inside
            offers.isHeld = inside
            if !inside { model.onHoverEnd?() }
        }
        .accessibilityElement(children: .contain)
    }

    private var row: some View {
        HStack(spacing: 10) {
            icon.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                subtitle
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            buttons
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
    }

    /// Changes with the kind of offer, so that one fades into another.
    private var kind: String {
        switch model.offer {
        case .record: "record"
        case .started: "started"
        case .microphoneOff: "microphone"
        case .startFailed: "failed"
        case .finish: "finish"
        case .saved: "saved"
        case .transcript: "transcript"
        case .transcriptFailed: "transcriptFailed"
        }
    }

    // MARK: - Text

    private var title: String {
        switch model.offer {
        case .record(let app): localized("Call in %@", app.name)
        case .started: localized("Recording the call")
        case .microphoneOff: localized("Microphone access is off")
        case .startFailed: localized("Recording could not start")
        case .finish: localized("The call has ended")
        case .saved: localized("Recording saved")
        case .transcript: localized("The transcript is ready")
        case .transcriptFailed: localized("The transcript failed")
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        switch model.offer {
        case .record: Text("Record it for a transcript?")
        case .started: Text("Cyclop will ask to finish it after the call")
        case .microphoneOff: Text("Nothing is recorded without it")
        case .startFailed: Text("Try again in Meetings")
        case .finish:
            if let recording = meetings.recording {
                TimelineView(.periodic(from: recording.startedAt, by: 1)) { context in
                    Text(localized("Still recording, %@", MeetingRow.length(context.date.timeIntervalSince(recording.startedAt))))
                        .monospacedDigit()
                }
            }
        case .saved(let transcribing):
            transcribing ? Text("Writing the transcript") : Text("Waiting for models")
        case .transcript(let id), .transcriptFailed(let id):
            if let meeting = meetings.meetings.first(where: { $0.id == id }) { Text(MeetingRow.caption(meeting)) }
        }
    }

    // MARK: - Icon

    @ViewBuilder
    private var icon: some View {
        switch model.offer {
        case .record(let app), .finish(let app):
            if let picture = Self.appIcon(app) {
                Image(nsImage: picture).resizable().interpolation(.high)
            } else {
                symbol("phone.fill", .white)
            }
        case .started: RecordingDot()
        case .microphoneOff: symbol("mic.slash.fill", .yellow)
        case .startFailed, .transcriptFailed: symbol("exclamationmark.triangle.fill", .yellow)
        case .saved: symbol("waveform", .white)
        case .transcript: symbol("text.quote", .white)
        }
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 15, weight: .semibold)).foregroundStyle(color)
    }

    private static func appIcon(_ app: CallApp) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    // MARK: - Buttons

    @ViewBuilder
    private var buttons: some View {
        switch model.offer {
        case .record:
            action("Record", .red)
            close
        case .finish:
            plain("Continue")
            action("Finish", .red)
        case .microphoneOff:
            action("Open Settings", .accentColor)
            close
        case .transcript, .transcriptFailed:
            action("Open", .accentColor)
            close
        case .startFailed:
            close
        case .started, .saved:
            EmptyView()
        }
    }

    private func action(_ title: LocalizedStringKey, _ color: Color) -> some View {
        Button { offers.accept() } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .frame(height: 26)
                .background(Capsule().fill(color))
                .contentShape(Capsule())
        }
        .buttonStyle(OfferButtonStyle())
        .fixedSize()
    }

    private func plain(_ title: LocalizedStringKey) -> some View {
        Button { offers.dismiss() } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Capsule().fill(Theme.surfaceHover))
                .contentShape(Capsule())
        }
        .buttonStyle(OfferButtonStyle())
        .fixedSize()
    }

    private var close: some View {
        Button { offers.dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Theme.secondary)
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(OfferButtonStyle())
        .help(localized("Not Now"))
        .accessibilityLabel(localized("Not Now"))
    }
}

private struct OfferButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Breathes while a recording runs; still when motion is reduced.
private struct RecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 10, height: 10)
            .opacity(dimmed ? 0.35 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever()) { dimmed = true }
            }
    }
}
