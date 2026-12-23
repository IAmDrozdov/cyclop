import Foundation
@preconcurrency import FluidAudio

/// Parakeet TDT 0.6B v3 through FluidAudio's Core ML port: multilingual, language detected by the model.
actor ParakeetEngine: SpeechEngine {
    enum EngineError: Error {
        case modelsMissing
    }

    nonisolated let engineName = "parakeet"
    nonisolated let modelName = "parakeet-tdt-0.6b-v3-coreml"
    nonisolated var modelsReady: Bool { SpeechModels.isReady }

    private var manager: AsrManager?

    /// FluidAudio re-downloads a model, and purges its cache, when a load fails. Processing must never
    /// reach the network, so the library stays offline except inside `downloadModels`.
    init() {
        ModelHub.offlineMode = true
    }

    func downloadModels(progress: @escaping @Sendable (Double) -> Void) async throws {
        ModelHub.offlineMode = false
        defer { ModelHub.offlineMode = true }
        // Recognition is about two thirds of the size, the separator the rest.
        _ = try await AsrModels.download(version: .v3) { progress($0.fractionCompleted * 0.65) }
        _ = try await SortformerModels.loadFromHuggingFace(config: SpeechModels.separationConfig) {
            progress(0.65 + $0.fractionCompleted * 0.35)
        }
        progress(1)
    }

    func voiceTurns(in audio: URL) async throws -> [VoiceTurn] {
        guard SpeechModels.isSeparationReady else { throw EngineError.modelsMissing }
        let config = SpeechModels.separationConfig
        let models = try await SortformerModels.loadFromHuggingFace(config: config)
        let diarizer = SortformerDiarizer(config: config)
        diarizer.initialize(models: models)
        let timeline = try diarizer.processComplete(audioFileURL: audio)
        return timeline.speakers.values
            .flatMap(\.finalizedSegments)
            .map { VoiceTurn(voice: "S\($0.speakerIndex)", start: Double($0.startTime), end: Double($0.endTime)) }
            .sorted { $0.start < $1.start }
    }

    /// The model settles on one language per window, so a short sentence that shares a window with another
    /// language is lost. The other side's track is clean: each stretch between pauses is recognised on its own.
    /// The microphone still holds the canceller's residue, and a stretch of it comes back as "Yeah.", so the owner's
    /// track is read whole and only the loud phrases are read again, each on its own. See docs/architecture.md, "Meetings".
    func words(in audio: URL, of speaker: TranscriptLine.Speaker) async throws -> [TimedWord] {
        let manager = try await loadedManager()
        let samples = try AudioConverter().resampleAudioFile(audio)
        guard speaker == .me else {
            return try await read(SpeechSpans.split(samples, sampleRate: 16_000), of: samples, with: manager).flatMap(\.words)
        }
        var state = try TdtDecoderState()
        // No language hint: Russian, Ukrainian and English may share one meeting.
        let whole = Self.timedWords(try await manager.transcribe(audio, decoderState: &state, language: nil), offset: 0)
        let phrases = try await read(SpeechSpans.loudPhrases(samples, sampleRate: 16_000), of: samples, with: manager)
        return OwnerReading.merge(whole: whole, phrases: phrases)
    }

    private func read(
        _ spans: [Range<Int>], of samples: [Float], with manager: AsrManager
    ) async throws -> [OwnerReading.Phrase] {
        var out: [OwnerReading.Phrase] = []
        for span in spans {
            try Task.checkCancellation()
            var state = try TdtDecoderState()
            let result = try await manager.transcribe(Array(samples[span]), decoderState: &state, language: nil)
            let start = Double(span.lowerBound) / 16_000
            out.append(.init(start: start, end: Double(span.upperBound) / 16_000, words: Self.timedWords(result, offset: start)))
        }
        return out
    }

    private static func timedWords(_ result: ASRResult, offset: Double) -> [TimedWord] {
        let words = buildWordTimings(from: result.tokenTimings ?? [])
        if words.isEmpty {
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [TimedWord(text: text, start: offset, end: offset + result.duration)]
        }
        return words.map { TimedWord(text: $0.word, start: $0.startTime + offset, end: $0.endTime + offset) }
    }

    /// Loads from the cache folder only; a missing model is an error, not a download.
    private func loadedManager() async throws -> AsrManager {
        if let manager { return manager }
        guard SpeechModels.isRecognitionReady else { throw EngineError.modelsMissing }
        let models = try await AsrModels.load(from: SpeechModels.recognitionFolder, version: .v3)
        let manager = AsrManager()
        try await manager.loadModels(models)
        self.manager = manager
        return manager
    }
}

/// Stretches of a track that hold sound, split at pauses; pure, so it is tested without a model.
enum SpeechSpans {
    /// 80 ms, one encoder frame of the recogniser.
    static let frameSeconds = 0.08
    /// A pause this long ends a span.
    static let pauseSeconds = 0.4
    /// Kept around each span so a soft first or last syllable is not cut.
    static let padSeconds = 0.24
    /// The recogniser refuses anything shorter than 0.3 s.
    static let shortestSeconds = 0.5

    /// A frame of a loud phrase rises this far over the track's floor, the level of its quietest fifth...
    static let overFloorDb: Float = 8
    /// ...but the threshold stays this far under the loudest speech, so a high floor never gates the speech out.
    static let floorUnderLoudestDb: Float = 12
    /// A loud phrase comes this close to the loudest speech; on a real call the canceller's residue began about 10 dB under it.
    static let phraseUnderLoudestDb: Float = 8
    /// And is at least this loud (dBFS): when the owner only listens, the loudest thing on their track is the residue.
    static let quietestPhraseDb: Float = -43

    /// Sample ranges in order. A frame is sound when it is within 40 dB of the loud frames and
    /// above -60 dBFS; a silent track gives no spans.
    static func split(_ samples: [Float], sampleRate: Int) -> [Range<Int>] {
        let levels = levels(of: samples[...], sampleRate: sampleRate)
        guard let threshold = soundThreshold(levels) else { return [] }
        return spans(of: levels, over: threshold, samples: samples.count, sampleRate: sampleRate)
    }

    /// The owner's phrases that stand clear of what the canceller left of the other side, split at pauses.
    static func loudPhrases(_ samples: [Float], sampleRate: Int) -> [Range<Int>] {
        let levels = levels(of: samples[...], sampleRate: sampleRate)
        guard let sound = soundThreshold(levels) else { return [] }
        // The 99th percentile is the owner's loudest speech even when they speak a twentieth of the call.
        let loudest = percentile(99, of: levels.filter { $0 > -60 }.sorted())
        let floor = percentile(20, of: levels.sorted())
        let threshold = max(min(max(floor + overFloorDb, sound), loudest - floorUnderLoudestDb), -60)
        return spans(of: levels, over: threshold, samples: samples.count, sampleRate: sampleRate).filter { span in
            // The third loudest frame: a click of one or two frames does not make a phrase.
            let loudFirst = self.levels(of: samples[span], sampleRate: sampleRate).sorted(by: >)
            return loudFirst[min(2, loudFirst.count - 1)] >= max(loudest - phraseUnderLoudestDb, quietestPhraseDb)
        }
    }

    /// The level of each frame in dBFS.
    private static func levels(of samples: ArraySlice<Float>, sampleRate: Int) -> [Float] {
        let frame = Int(Double(sampleRate) * frameSeconds)
        guard frame > 0 else { return [] }
        return stride(from: samples.startIndex, to: samples.endIndex, by: frame).map { start in
            let slice = samples[start..<min(start + frame, samples.endIndex)]
            let power = slice.reduce(0) { $0 + $1 * $1 } / Float(slice.count)
            return 10 * log10(max(power, 1e-12))
        }
    }

    /// The reference is the 95th percentile of the frames above -60 dBFS, not the peak: one loud
    /// beep must not lift the threshold over the quieter speech.
    private static func soundThreshold(_ levels: [Float]) -> Float? {
        let audible = levels.filter { $0 > -60 }.sorted()
        return audible.isEmpty ? nil : max(percentile(95, of: audible) - 40, -60)
    }

    private static func percentile(_ share: Int, of sorted: [Float]) -> Float {
        sorted[min(sorted.count - 1, sorted.count * share / 100)]
    }

    private static func spans(of levels: [Float], over threshold: Float, samples count: Int, sampleRate: Int) -> [Range<Int>] {
        let frame = Int(Double(sampleRate) * frameSeconds)
        let pauseFrames = Int((pauseSeconds / frameSeconds).rounded())
        let padFrames = Int((padSeconds / frameSeconds).rounded())

        var frames: [Range<Int>] = []
        var start: Int?, lastSound = 0
        for (index, level) in levels.enumerated() where level >= threshold {
            if let open = start, index - lastSound > pauseFrames {
                frames.append(open..<lastSound + 1)
                start = index
            } else if start == nil {
                start = index
            }
            lastSound = index
        }
        if let open = start { frames.append(open..<lastSound + 1) }

        let shortest = Int(Double(sampleRate) * shortestSeconds)
        return frames.map { span in
            var lower = max(0, (span.lowerBound - padFrames) * frame)
            var upper = min(count, (span.upperBound + padFrames) * frame)
            if upper - lower < shortest {
                let missing = shortest - (upper - lower)
                lower = max(0, lower - missing / 2)
                upper = min(count, lower + shortest)
            }
            return lower..<upper
        }
    }
}

/// The owner's track read twice: whole, and each loud phrase on its own.
enum OwnerReading {
    /// A phrase read on its own; times are in seconds from the start of the track.
    struct Phrase: Equatable {
        var start: Double
        var end: Double
        var words: [TimedWord]
    }

    /// What the recogniser makes of a breath or a remnant of the other side.
    private static let fillers: Set<String> = [
        "yeah", "yes", "okay", "ok", "mm", "hmm", "mhm", "mmhmm", "uh", "uhhuh", "um", "oh", "right", "bye", "thank", "thanks", "you", "so",
        "да", "ага", "угу", "так", "ну", "мм", "ок", "окей", "и", "а", "не",
    ]

    /// A phrase takes the place of what the whole reading heard there, unless it came back empty, as fillers alone
    /// or with less than half as many words.
    static func merge(whole: [TimedWord], phrases: [Phrase]) -> [TimedWord] {
        var out = whole
        for phrase in phrases where !isFiller(phrase.words) {
            let isInside = { (word: TimedWord) in (phrase.start...phrase.end).contains((word.start + word.end) / 2) }
            guard phrase.words.count * 2 >= whole.count(where: isInside) else { continue }
            out.removeAll(where: isInside)
            out += phrase.words
        }
        return out.sorted { $0.start < $1.start }
    }

    private static func isFiller(_ words: [TimedWord]) -> Bool {
        words.flatMap { EchoFilter.words($0.text) }.allSatisfy(fillers.contains)
    }
}
