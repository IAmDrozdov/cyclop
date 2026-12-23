import Foundation
import Testing
@testable import Cyclop

/// Нарезка дорожки на фразы по паузам: каждая фраза распознаётся отдельно.
struct SpeechSpansTests {
    private static let rate = 16_000

    /// Тон там, где `true`, тишина там, где `false`; по секундам из списка.
    private static func track(_ parts: [(Double, Bool)]) -> [Float] {
        parts.flatMap { seconds, loud in
            (0..<Int(seconds * Double(rate))).map { loud ? 0.3 * sin(Float($0) * 0.1) : 0 }
        }
    }

    @Test func aPauseSplitsTwoPhrasesAndEachKeepsAMargin() {
        let samples = Self.track([(1, false), (2, true), (1.5, false), (3, true), (1, false)])
        let spans = SpeechSpans.split(samples, sampleRate: Self.rate)
        #expect(spans.count == 2)
        // Первая фраза 1–3 с, вторая 4,5–7,5 с; поля по 0,24 с.
        #expect(abs(Double(spans[0].lowerBound) / Double(Self.rate) - 0.76) < 0.09)
        #expect(abs(Double(spans[0].upperBound) / Double(Self.rate) - 3.24) < 0.09)
        #expect(abs(Double(spans[1].lowerBound) / Double(Self.rate) - 4.26) < 0.09)
        #expect(abs(Double(spans[1].upperBound) / Double(Self.rate) - 7.74) < 0.09)
    }

    @Test func aShortGapInsideAPhraseDoesNotSplitIt() {
        let samples = Self.track([(2, true), (0.24, false), (2, true)])
        #expect(SpeechSpans.split(samples, sampleRate: Self.rate) == [0..<samples.count])
    }

    @Test func silenceGivesNoSpans() {
        #expect(SpeechSpans.split(Self.track([(3, false)]), sampleRate: Self.rate).isEmpty)
        #expect(SpeechSpans.split([], sampleRate: Self.rate).isEmpty)
    }

    @Test func aClickIsWidenedToWhatTheRecogniserAccepts() {
        let samples = Self.track([(2, false), (0.08, true), (2, false)])
        let spans = SpeechSpans.split(samples, sampleRate: Self.rate)
        #expect(spans.count == 1)
        #expect(spans[0].count >= Int(SpeechSpans.shortestSeconds * Double(Self.rate)))
    }

    @Test func quietNoiseUnderTheLoudestPhraseIsAPause() {
        // Шум на 50 дБ тише речи считается паузой.
        var samples = Self.track([(2, true), (1, false), (2, true)])
        for i in (2 * Self.rate)..<(3 * Self.rate) { samples[i] = 0.001 * sin(Float(i)) }
        #expect(SpeechSpans.split(samples, sampleRate: Self.rate).count == 2)
    }

    /// Шум с уровнем `db` дБFS (СКО), детерминированный; разный `pitch` не складывается в фазе.
    private static func floor(_ count: Int, db: Float, pitch: Float = 1.7) -> [Float] {
        let amplitude = pow(10, db / 20) * Float(2).squareRoot()
        return (0..<count).map { amplitude * sin(Float($0) * pitch + 0.3 * sin(Float($0) * 0.013)) }
    }

    @Test func aFloorOfResidueBetweenPhrasesIsAPause() {
        // Остаток подавителя под всей дорожкой на −50 дБFS, фразы на −13 дБFS: пауза между ними остаётся паузой.
        let phrases = Self.track([(1, false), (2, true), (1.5, false), (3, true), (1, false)])
        let residue = Self.floor(phrases.count, db: -50)
        let spans = SpeechSpans.loudPhrases(zip(phrases, residue).map(+), sampleRate: Self.rate)
        #expect(spans.count == 2, "\(spans)")
        #expect(abs(Double(spans[0].lowerBound) / Double(Self.rate) - 0.76) < 0.09)
        #expect(abs(Double(spans[1].upperBound) / Double(Self.rate) - 7.74) < 0.09)
    }

    @Test func residueJustOverTheFloorMakesNoSpan() {
        // Между фразами остаток на 5 дБ громче пола: своего отрезка у него нет.
        let phrases = Self.track([(2, true), (3, false), (2, true)])
        var samples = zip(phrases, Self.floor(phrases.count, db: -56)).map(+)
        let residue = Self.floor(Int(1.5 * Double(Self.rate)), db: -52.5, pitch: 2.3)
        for i in residue.indices { samples[Int(2.75 * Double(Self.rate)) + i] += residue[i] }
        let spans = SpeechSpans.loudPhrases(samples, sampleRate: Self.rate)
        #expect(spans.count == 2, "\(spans)")
    }

    @Test func aFloorCloseToTheSpeechNeverGatesTheSpeechOut() {
        // Речь всего на 6 дБ над полом: порог не поднимается над ней, и речь остаётся целиком.
        let speech = Self.track([(4, true)]).map { $0 * 0.06 }  // ≈ −38 дБFS
        let samples = zip(speech + [Float](repeating: 0, count: 2 * Self.rate),
                          Self.floor(6 * Self.rate, db: -44)).map(+)
        let spans = SpeechSpans.loudPhrases(samples, sampleRate: Self.rate)
        #expect(spans.first?.lowerBound == 0)
        #expect(spans.contains { $0.upperBound >= 4 * Self.rate })
    }

    @Test func residueLouderThanTheFloorButFarUnderTheSpeechIsNotAPhrase() {
        // Остаток собеседника на 20 дБ громче пола и на 23 дБ тише владельца: отрезок в нём есть, громкой фразы нет.
        let phrases = Self.track([(2, true), (4, false), (2, true)])
        var samples = zip(phrases, Self.floor(phrases.count, db: -56)).map(+)
        let residue = Self.floor(2 * Self.rate, db: -36, pitch: 2.3)
        for i in residue.indices { samples[3 * Self.rate + i] += residue[i] }
        let spans = SpeechSpans.loudPhrases(samples, sampleRate: Self.rate)
        #expect(spans.count == 2, "\(spans)")
        #expect(SpeechSpans.split(samples, sampleRate: Self.rate).count == 3)
    }

    @Test func anOwnerWhoOnlyListensHasNoLoudPhrases() {
        // На дорожке один остаток собеседника, −46 дБFS: он здесь самый громкий, но речью владельца не становится.
        var samples = Self.floor(12 * Self.rate, db: -58)
        for start in [1, 5, 9] {
            let residue = Self.floor(2 * Self.rate, db: -46, pitch: 2.3)
            for i in residue.indices { samples[start * Self.rate + i] += residue[i] }
        }
        #expect(SpeechSpans.loudPhrases(samples, sampleRate: Self.rate).isEmpty)
        #expect(SpeechSpans.split(samples, sampleRate: Self.rate).count > 0)
    }

    @Test func aSilentTrackHasNoLoudPhrases() {
        #expect(SpeechSpans.loudPhrases([Float](repeating: 0, count: Self.rate), sampleRate: Self.rate).isEmpty)
        #expect(SpeechSpans.loudPhrases([], sampleRate: Self.rate).isEmpty)
    }

    // MARK: - Два прочтения дорожки владельца

    private static func words(_ text: String, from start: Double) -> [TimedWord] {
        text.split(separator: " ").enumerated().map {
            TimedWord(text: String($0.element), start: start + Double($0.offset) * 0.4, end: start + Double($0.offset) * 0.4 + 0.3)
        }
    }

    @Test func aPhraseReadOnItsOwnTakesTheTimeItCovers() {
        let whole = Self.words("Ну що there we go", from: 10) + Self.words("Дальше по плану", from: 20)
        let merged = OwnerReading.merge(whole: whole, phrases: [
            .init(start: 9.8, end: 12.4, words: Self.words("Ну що там у нас", from: 10)),
        ])
        #expect(merged.map(\.text).joined(separator: " ") == "Ну що там у нас Дальше по плану")
    }

    @Test func aPhraseTheWholeReadingLostComesBackInItsPlace() {
        let whole = Self.words("Первая фраза", from: 1) + Self.words("Третья фраза", from: 9)
        let merged = OwnerReading.merge(whole: whole, phrases: [.init(start: 4.8, end: 6, words: Self.words("Second one", from: 5))])
        #expect(merged.map(\.text) == ["Первая", "фраза", "Second", "one", "Третья", "фраза"])
    }

    @Test func aPhraseThatHeardFarLessDoesNotEraseTheWholeReading() {
        let whole = Self.words("давай перенесём созвон с клиентом на пятницу утром", from: 5)
        let short = OwnerReading.Phrase(start: 4.8, end: 9, words: Self.words("перенесём на пятницу", from: 5))
        #expect(OwnerReading.merge(whole: whole, phrases: [short]) == whole)
    }

    @Test func aLoneFillerOrNothingLeavesTheWholeReading() {
        let whole = Self.words("Да, согласен", from: 5)
        for heard in ["Yeah.", "Ага, да", "", "Mm-hmm.", "Uh-huh. Yeah, yeah, yeah."] {
            #expect(OwnerReading.merge(whole: whole, phrases: [.init(start: 4.8, end: 6.2, words: Self.words(heard, from: 5))]) == whole)
        }
        #expect(OwnerReading.merge(whole: [], phrases: [.init(start: 0, end: 1, words: Self.words("Yeah.", from: 0))]).isEmpty)
    }

    @Test func aLoudBeepDoesNotHideQuietSpeech() {
        // Звонок почти на полной громкости и очень тихая речь после него: речь остаётся фразой.
        var samples = Self.track([(1, false), (0.1, true), (1, false), (10, true), (1, false)])
        for i in Int(1.0 * Double(Self.rate))..<Int(1.1 * Double(Self.rate)) { samples[i] *= 3 }
        for i in Int(2.1 * Double(Self.rate))..<Int(12.1 * Double(Self.rate)) { samples[i] *= 0.01 }
        let spans = SpeechSpans.split(samples, sampleRate: Self.rate)
        #expect(spans.count == 2, "\(spans)")
        #expect(spans.last.map { $0.count > 9 * Self.rate } == true)
    }
}
