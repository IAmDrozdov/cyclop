import AppKit
import SwiftUI

/// The summary of one meeting, or what stands between it and one: a button, the wait, a failure.
struct SummaryView: View {
    let meeting: Meeting
    /// Nil until they are read.
    let lines: [TranscriptLine]?
    @ObservedObject var summaries: SummaryStore
    let query: String

    private enum Phase: Equatable {
        case reading, offer, tooShort, noClaude, writing, failed(SummaryFailure), written
    }

    private var phase: Phase {
        let state = summaries.states[meeting.id]
        if state == .writing { return .writing }
        if meeting.summary != nil { return .written }
        if case .failed(let why) = state { return .failed(why) }
        guard let lines else { return .reading }
        guard SummaryPrompt.isLongEnough(lines) else { return .tooShort }
        return summaries.account == nil ? .noClaude : .offer
    }

    var body: some View {
        ZStack {
            switch phase {
            case .reading:
                Color.clear
            case .offer:
                ContentUnavailableView {
                    Label(localized("No summary yet"), systemImage: "sparkles")
                } description: {
                    Text("Claude reads the transcript and writes out the topics, the decisions and who does what. The text of the meeting goes to Anthropic, the sound stays on this Mac.")
                } actions: {
                    VStack(spacing: 14) {
                        Button("Write Summary") { summaries.write(meeting) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        AccountPicker(summaries: summaries)
                    }
                }
                .transition(.opacity)
            case .tooShort:
                ContentUnavailableView(localized("Too short for a summary"), systemImage: "text.badge.xmark")
                    .transition(.opacity)
            case .noClaude:
                ContentUnavailableView {
                    Label(localized("Claude Code is not found"), systemImage: "sparkles")
                } description: {
                    Text("Install it, sign in and open this window again")
                }
                .transition(.opacity)
            case .writing:
                ContentUnavailableView {
                    Label { Text("Claude is writing the summary") } icon: {
                        Image(systemName: "sparkles").symbolEffect(.pulse, options: .repeating)
                    }
                } description: {
                    Text("You can close the window: the summary will be here")
                }
                .transition(.opacity)
            case .failed(let why):
                ContentUnavailableView {
                    Label(localized("The summary failed"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(why.text)
                } actions: {
                    VStack(spacing: 14) {
                        Button("Retry") { summaries.write(meeting) }
                        AccountPicker(summaries: summaries)
                    }
                }
                .transition(.opacity)
            case .written:
                written.transition(.opacity)
            }
        }
        .animation(Theme.contentAnimation, value: phase)
    }

    private var written: some View {
        VStack(spacing: 0) {
            if let summary = meeting.summary {
                MeetingText(content: summary, query: query, render: Self.render)
            }
            Divider()
            rewriting
        }
    }

    /// Whose Claude would write it again stands beside the button: a press sends the text there.
    private var rewriting: some View {
        HStack(spacing: 10) {
            if case .failed(let why) = summaries.states[meeting.id] {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(why.text).lineLimit(2)
            }
            Spacer(minLength: 8)
            AccountPicker(summaries: summaries)
            Button { summaries.write(meeting) } label: {
                Label(localized("Write Again"), systemImage: "arrow.clockwise")
            }
            .disabled(summaries.account == nil)
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 22)
        .padding(.vertical, 9)
    }

    // MARK: - Text

    /// Only the Markdown the prompt asks for: topics, bullets of two levels and bold.
    private static func render(_ summary: MeetingSummary) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ text: String, font: NSFont, style: NSParagraphStyle) {
            if out.length > 0 { out.append(NSAttributedString(string: "\n", attributes: [.font: font])) }
            out.append(inline(text, font: font, style: style))
        }
        if !summary.title.isEmpty {
            add(summary.title, font: .systemFont(ofSize: 20, weight: .bold), style: paragraph(after: 4))
        }
        for line in summary.text.components(separatedBy: "\n") {
            let words = line.trimmingCharacters(in: .whitespaces)
            guard !words.isEmpty else { continue }
            if let heading = words.wholeMatch(of: /#{1,6}\s+(.+)/) {
                add(String(heading.1), font: .systemFont(ofSize: 15, weight: .semibold), style: paragraph(before: 14, after: 4))
            } else if let bullet = line.wholeMatch(of: /(\s*)[-*•]\s+(.+)/) {
                let isNested = bullet.1.count >= 2
                add("\(isNested ? "◦" : "•")\t\(bullet.2)", font: .systemFont(ofSize: 13.5),
                    style: paragraph(after: 4, indent: isNested ? 20 : 2, hanging: 16))
            } else {
                add(words, font: .systemFont(ofSize: 13.5), style: paragraph(after: 4))
            }
        }
        return out
    }

    private static func paragraph(
        before: CGFloat = 0, after: CGFloat, indent: CGFloat = 0, hanging: CGFloat = 0
    ) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.paragraphSpacingBefore = before
        style.paragraphSpacing = after
        style.firstLineHeadIndent = indent
        style.headIndent = indent + hanging
        if hanging > 0 { style.tabStops = [NSTextTab(textAlignment: .left, location: indent + hanging)] }
        return style
    }

    private static func inline(_ text: String, font: NSFont, style: NSParagraphStyle) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        let parsed = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            let isBold = run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
            out.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: [
                .font: isBold ? NSFont.systemFont(ofSize: font.pointSize, weight: .semibold) : font,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: style,
            ]))
        }
        return out
    }
}

/// Whose Claude reads the meeting: a choice when there are several, else a line that names the one.
private struct AccountPicker: View {
    @ObservedObject var summaries: SummaryStore

    var body: some View {
        if summaries.accounts.count > 1 {
            Picker(localized("Claude account"), selection: Binding(
                get: { summaries.account?.id },
                set: { id in summaries.accounts.first { $0.id == id }.map(summaries.choose) }
            )) {
                ForEach(summaries.accounts) { Text($0.name).tag(Optional($0.id)) }
            }
            .fixedSize()
        } else if let account = summaries.account {
            Text(verbatim: "\(localized("Claude account")): \(account.name)").font(.callout).foregroundStyle(.secondary)
        }
    }
}

private extension ClaudeAccount {
    var name: String { organization ?? localized("Personal") }
}

private extension SummaryFailure {
    var text: String {
        switch self {
        case .timedOut: localized("Claude did not answer in time")
        case .unusable: localized("Claude's answer held no summary")
        case .refused(let reason): reason.isEmpty ? localized("Claude did not answer") : reason
        }
    }
}
