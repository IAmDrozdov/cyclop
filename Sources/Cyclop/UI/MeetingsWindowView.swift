import AppKit
import SwiftUI

/// Left: the journal with search. Right: the chosen meeting's summary or transcript.
struct MeetingsWindowView: View {
    @ObservedObject var model: MeetingsWindowModel
    @ObservedObject var store: MeetingStore
    @State private var confirmingDelete = false

    private var chosen: Meeting? { store.meetings.first { $0.id == model.chosen } }

    var body: some View {
        NavigationSplitView {
            journal
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
        } detail: {
            detail
                .toolbar { if let chosen { actions(for: chosen) } }
        }
        .searchable(text: $model.query, placement: .sidebar, prompt: Text("Search transcripts"))
        .frame(minWidth: 680, minHeight: 400)
    }

    // MARK: - Journal

    private var journal: some View {
        let found = store.meetings(matching: model.query)
        return List(found, selection: $model.chosen) { meeting in
            JournalRow(meeting: meeting)
        }
        .animation(Theme.contentAnimation, value: found.map(\.id))
        .overlay {
            if store.meetings.isEmpty {
                ContentUnavailableView(localized("No meetings yet"), systemImage: "waveform")
            } else if found.isEmpty {
                ContentUnavailableView.search(text: model.query)
            }
        }
    }

    // MARK: - Meeting

    @ViewBuilder
    private var detail: some View {
        if let meeting = chosen {
            switch meeting.state {
            case .ready:
                MeetingPages(meeting: meeting, model: model, store: store)
            case .recording:
                stateView("record.circle", "Recording is in progress")
            case .processing:
                stateView("waveform", "Transcribing")
            case .waitingForModels:
                stateView("arrow.down.circle", "Waiting for models")
            case .failed:
                ContentUnavailableView {
                    Label(localized("The transcript failed"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text("The audio is kept")
                } actions: {
                    Button("Retry") { store.retry(meeting) }
                }
            }
        } else {
            ContentUnavailableView(localized("Choose a meeting"), systemImage: "text.quote")
        }
    }

    private func stateView(_ symbol: String, _ text: String) -> some View {
        ContentUnavailableView {
            Label { Text(LocalizedStringKey(text)) } icon: {
                Image(systemName: symbol).symbolEffect(.pulse, options: .repeating)
            }
        }
    }

    @ToolbarContentBuilder
    private func actions(for meeting: Meeting) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            if meeting.state == .ready {
                Picker(selection: $model.page) {
                    Text("Summary").tag(MeetingsWindowModel.Page.summary)
                    Text("Transcript").tag(MeetingsWindowModel.Page.transcript)
                } label: { EmptyView() }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if meeting.state == .ready {
                let showsSummary = model.page == .summary
                CopyTextButton {
                    if showsSummary { store.copySummary(of: meeting) } else { store.copyTranscript(of: meeting) }
                }
                .id(meeting.id)
                .disabled(showsSummary && meeting.summary == nil)
                Button { store.export(meeting) } label: {
                    Label(localized("Export"), systemImage: "square.and.arrow.down")
                }
                .disabled(!meeting.audioReady)
                .help(localized("Export"))
            }
            if meeting.state != .recording, meeting.state != .processing {
                Button { confirmingDelete = true } label: {
                    Label(localized("Delete"), systemImage: "trash")
                }
                .disabled(!store.canDelete(meeting))
                .help(localized("Delete"))
                .confirmationDialog(
                    localized("Move this meeting to the Trash?"), isPresented: $confirmingDelete
                ) {
                    Button("Delete", role: .destructive) { model.delete(meeting) }
                }
            }
        }
    }
}

private struct JournalRow: View {
    let meeting: Meeting

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(meeting.title ?? MeetingRow.date(meeting)).font(.body.weight(.medium)).lineLimit(2)
            HStack(spacing: 5) {
                if meeting.title != nil {
                    Text(MeetingRow.date(meeting))
                    if state != nil || meeting.duration != nil { Text(verbatim: "·") }
                }
                if meeting.state == .recording { Circle().fill(.red).frame(width: 6, height: 6) }
                if let state { Text(LocalizedStringKey(state)) }
                if state != nil, meeting.duration != nil { Text(verbatim: "·") }
                if let duration = meeting.duration { Text(MeetingRow.length(duration)).monospacedDigit() }
                if meeting.systemSilent {
                    Image(systemName: "speaker.slash").help(localized("System sound was not recorded"))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.vertical, 3)
    }

    private var state: String? {
        switch meeting.state {
        case .ready: nil
        case .recording: "Recording is in progress"
        case .processing: "Transcribing"
        case .waitingForModels: "Waiting for models"
        case .failed: "The transcript failed"
        }
    }
}

/// The icon turns into a tick for a moment: nothing else says the text was copied.
private struct CopyTextButton: View {
    let copy: () -> Void
    @State private var copied = false

    var body: some View {
        Button {
            copy()
            flash($copied)
        } label: {
            Label(localized("Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .help(localized("Copy"))
    }
}

/// A ready meeting: its summary or its transcript, each as one text, so that a selection runs through it and ⌘F works.
private struct MeetingPages: View {
    let meeting: Meeting
    @ObservedObject var model: MeetingsWindowModel
    let store: MeetingStore
    @State private var lines: [TranscriptLine]?

    var body: some View {
        ZStack {
            switch model.page {
            case .summary:
                SummaryView(meeting: meeting, lines: lines, summaries: model.summaries, query: model.query)
                    .transition(.opacity)
            case .transcript:
                transcript.transition(.opacity)
            }
        }
        .animation(Theme.contentAnimation, value: model.page)
        .task(id: meeting.id) { lines = store.transcriptLines(of: meeting) ?? [] }
    }

    @ViewBuilder
    private var transcript: some View {
        if let lines, lines.isEmpty {
            ContentUnavailableView(localized("No speech in this recording"), systemImage: "waveform.slash")
        } else {
            MeetingText(content: lines ?? [], query: model.query, render: Self.render)
        }
    }

    /// Lines of one speaker in a row share a heading; a long turn gets a fresh time once a minute.
    private static func render(_ lines: [TranscriptLine]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let heading = NSMutableParagraphStyle()
        heading.paragraphSpacingBefore = 14
        heading.paragraphSpacing = 3
        let body = NSMutableParagraphStyle()
        body.lineSpacing = 3
        body.paragraphSpacing = 2
        var previous: TranscriptLine?
        var headedAt = 0
        for line in lines {
            let sameTurn = previous.map { $0.speaker == line.speaker && $0.voice == line.voice } ?? false
            if !sameTurn || line.startMs - headedAt >= 60_000 {
                if out.length > 0 { out.append(NSAttributedString(string: "\n")) }
                out.append(NSAttributedString(string: name(of: line), attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: line.speaker == .me ? NSColor.controlAccentColor : NSColor.labelColor,
                    .paragraphStyle: heading,
                ]))
                out.append(NSAttributedString(string: "  \(TranscriptAssembly.time(ms: line.startMs))\n", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: NSColor.tertiaryLabelColor,
                    .paragraphStyle: heading,
                ]))
                headedAt = line.startMs
            } else {
                out.append(NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 13.5)]))
            }
            out.append(NSAttributedString(string: line.text, attributes: [
                .font: NSFont.systemFont(ofSize: 13.5),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: body,
            ]))
            previous = line
        }
        return out
    }

    private static func name(of line: TranscriptLine) -> String {
        guard line.speaker == .other else { return localized("Me") }
        return line.voiceLetter.map { localized("Speaker %@", $0) } ?? localized("Speaker")
    }
}
