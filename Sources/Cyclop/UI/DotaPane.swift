import AppKit
import SwiftUI

/// Idle: the button, what to mind while it searches, and why the last press led nowhere.
/// During a search: what the service is doing, and Stop while there is a queue to leave.
struct DotaPane: View {
    @ObservedObject var dota: DotaStore

    var body: some View {
        ZStack {
            if dota.isRunning || dota.step != nil {
                running.transition(.opacity)
            } else {
                idle.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Theme.contentAnimation, value: dota.isRunning || dota.step != nil)
        .animation(Theme.contentAnimation, value: dota.session?.state)
        .animation(Theme.contentAnimation, value: dota.problem)
    }

    // MARK: - Idle

    private var idle: some View {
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
    }

    private var hint: some View {
        Text("Keep Dota on screen: on a hidden desktop the match will be missed. Leave the mouse alone for the first few seconds.")
            .font(.system(size: 11))
            .foregroundStyle(Theme.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 380)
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
        case .failed, .missed, .interrupted: true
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
        default: DotaWords.progress(dota.session?.state ?? .unknown)
        }
    }

    /// Why Stop is off, or what came of pressing it.
    private var remark: String? {
        guard dota.isRunning, dota.step == nil, let state = dota.session?.state else { return nil }
        switch state {
        case .queueing: return dota.stopRefusal.map { localized("Not stopped, the search goes on: %@", $0) }
        case .ensureClient, .startSearch: return localized("Can be stopped once the search has begun")
        case .matchFound, .accepted: return localized("A found match is never declined")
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

private extension DotaStore.Problem {
    /// Whether the service has to be started again from Terminal.
    var needsCommand: Bool { if case .failed = self { false } else { true } }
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
