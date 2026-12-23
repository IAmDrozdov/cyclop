import Combine
import Foundation

/// What Cyclop offers around a call: to record it when it begins, to finish the recording when it
/// ends, and to read the transcript once it is written. Nothing is started or stopped without a click.
@MainActor
final class CallOffers: ObservableObject {
    enum Offer: Equatable {
        case record(CallApp)
        case started
        case microphoneOff
        case startFailed
        case finish(CallApp)
        case saved(transcribing: Bool)
        case transcript(Meeting.ID)
        case transcriptFailed(Meeting.ID)
    }

    @Published private(set) var offer: Offer?

    /// Set by the controller: opens the Meetings window on a meeting.
    var onOpen: ((Meeting.ID) -> Void)?

    /// How long an offer waits for an answer; nil waits until there is one. A recording left
    /// running after its call costs an hour of silence, so that offer stays.
    nonisolated static func lifetime(of offer: Offer) -> TimeInterval? {
        switch offer {
        case .finish: nil
        case .started: 2.5
        case .saved: 3.5
        case .startFailed: 8
        case .record, .microphoneOff: 30
        case .transcript, .transcriptFailed: 60
        }
    }

    static let pollEvery: TimeInterval = 2

    private let meetings: MeetingStore
    private let reader: CallActivityReading
    private let lifetime: (Offer) -> TimeInterval?
    private var detector = CallDetector()
    private var poll: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var isStarting = false
    /// Meetings recorded since `start()` whose transcript has not been offered yet.
    private var awaited: Set<Meeting.ID> = []
    /// A transcript that got ready while another offer was up or a recording was running.
    private var pending: Offer?

    init(
        meetings: MeetingStore,
        reader: CallActivityReading = CallActivityReader(),
        lifetime: @escaping (Offer) -> TimeInterval? = CallOffers.lifetime(of:)
    ) {
        self.meetings = meetings
        self.reader = reader
        self.lifetime = lifetime
    }

    // MARK: - Tab background

    func start() {
        guard poll == nil else { return }
        detector = CallDetector()
        watchMeetings()
        poll = Task { [weak self, reader] in
            while !Task.isCancelled {
                let activity = await reader.activity()
                guard !Task.isCancelled else { return }
                self?.take(activity, at: Date())
                try? await Task.sleep(for: .seconds(Self.pollEvery), tolerance: .seconds(0.5))
            }
        }
    }

    /// Apart from `start()` for the tests, which feed the samples themselves.
    func watchMeetings() {
        meetings.$meetings.sink { [weak self] in self?.journalChanged($0) }.store(in: &cancellables)
        meetings.$recording.dropFirst().removeDuplicates().sink { [weak self] in
            self?.recordingChanged(isOn: $0 != nil)
        }.store(in: &cancellables)
    }

    func stop() {
        poll?.cancel()
        poll = nil
        cancellables.removeAll()
        awaited = []
        pending = nil
        present(nil)
    }

    // MARK: - Calls

    /// One sample of who uses the sound.
    func take(_ activity: [CallApp: CallActivity], at date: Date) {
        switch detector.take(activity, at: date) {
        case .began(let app):
            if meetings.recording == nil {
                if !isStarting { present(.record(app)) }
            } else if offer == .finish(app) {
                // Reconnected: the recording simply goes on. Another app's call is not the one that ended.
                present(nil)
            }
        case .ended(let app):
            if meetings.recording != nil {
                present(.finish(app))
            } else if case .record = offer, !isStarting {
                present(nil)
                presentPending()
            }
        case nil:
            break
        }
    }

    /// A recording started or stopped from the pane answers the offer about it.
    private func recordingChanged(isOn: Bool) {
        switch offer {
        case .record where isOn && !isStarting: present(nil)
        case .finish where !isOn: present(nil)
        default: break
        }
    }

    // MARK: - Transcripts

    private func journalChanged(_ journal: [Meeting]) {
        for meeting in journal {
            switch meeting.state {
            case .recording:
                awaited.insert(meeting.id)
            case .ready where awaited.remove(meeting.id) != nil:
                pending = .transcript(meeting.id)
            case .failed where awaited.remove(meeting.id) != nil:
                pending = .transcriptFailed(meeting.id)
            default:
                break
            }
        }
        if let id = Self.meeting(of: pending), !journal.contains(where: { $0.id == id }) { pending = nil }
        if let id = Self.meeting(of: offer), !journal.contains(where: { $0.id == id }) { present(nil) }
        presentPending()
    }

    private static func meeting(of offer: Offer?) -> Meeting.ID? {
        switch offer {
        case .transcript(let id), .transcriptFailed(let id): id
        default: nil
        }
    }

    private func presentPending() {
        guard let next = pending, meetings.recording == nil, !isStarting else { return }
        switch offer {
        case nil, .saved, .transcript, .transcriptFailed: break
        default: return
        }
        pending = nil
        present(next)
    }

    // MARK: - Answers

    func accept() {
        switch offer {
        case .record:
            guard !isStarting else { return }
            isStarting = true
            // Not on a timer any more: the first recording waits for macOS to ask about the microphone.
            expiry?.cancel()
            Task {
                await meetings.startRecording()
                isStarting = false
                // Switched off while macOS was asking.
                guard case .record(let app) = offer else { return }
                if meetings.recording != nil {
                    // The call may have ended while macOS was asking.
                    present(detector.call == nil ? .finish(app) : .started)
                } else {
                    present(meetings.microphoneDenied ? .microphoneOff : .startFailed)
                }
            }
        case .finish:
            // Already in the next call: it gets a recording of its own.
            if let next = detector.call {
                present(.record(next))
            } else {
                present(.saved(transcribing: meetings.models == .ready))
            }
            meetings.stopRecording()
        case .microphoneOff:
            present(nil)
            meetings.openMicrophoneSettings()
            presentPending()
        case .transcript(let id), .transcriptFailed(let id):
            present(nil)
            onOpen?(id)
        case .started, .startFailed, .saved, nil:
            break
        }
    }

    /// Not now. The same call is not offered again, and a recording goes on.
    func dismiss() {
        // Record was pressed and macOS is asking about the microphone: that is where to say no.
        guard !isStarting else { return }
        present(nil)
        presentPending()
    }

    /// The pointer on an offer stops its clock; leaving starts it over.
    var isHeld = false {
        didSet {
            guard isHeld != oldValue else { return }
            isHeld ? expiry?.cancel() : startClock()
        }
    }

    /// Nothing is drawn while a search in Dota is on: an offer nobody can see does not run out.
    var isHidden = false {
        didSet {
            guard isHidden != oldValue else { return }
            isHidden ? expiry?.cancel() : startClock()
        }
    }

    private func present(_ next: Offer?) {
        guard offer != next else { return }
        // A transcript nobody has answered comes back after the offer that pushes it aside.
        if next != nil, let shown = offer, Self.meeting(of: shown) != nil, Self.meeting(of: next) == nil {
            pending = pending ?? shown
        }
        offer = next
        // A strip that folds under the pointer never reports it leaving.
        if next == nil { isHeld = false }
        startClock()
    }

    private func startClock() {
        expiry?.cancel()
        guard !isHeld, !isHidden, !isStarting, let shown = offer, let seconds = lifetime(shown) else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.offer == shown else { return }
            self.dismiss()
        }
    }
}
