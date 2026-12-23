import Foundation
import Testing
@testable import Cyclop

/// Тесты на распознаватель краёв и углов трекпада: кадры с пальцами на входе,
/// события на выходе. Ни трекпада, ни экрана они не касаются.
struct EdgeGesturesTests {
    /// Встроенный трекпад 14-дюймового MacBook Pro, в миллиметрах.
    private static let width = 124.8, height = 76.8

    private final class Pad {
        var recognizer = EdgeRecognizer()
        var time = 0.0
        var buttonDown = false
        var typing = false

        init(edges: Set<TrackpadEdge> = Set(TrackpadEdge.allCases), corners: Set<TrackpadCorner> = Set(TrackpadCorner.allCases)) {
            recognizer.setup = .init(stripWidth: 8, edges: edges, corners: corners)
        }

        @discardableResult
        func touch(_ touches: TrackpadTouch..., after pause: Double = 0.008) -> [EdgeEvent] {
            time += pause
            let frame = TrackpadFrame(touches: touches, time: time, width: width, height: height)
            return recognizer.handle(frame) { landing in self.buttonDown || (landing && self.typing) }
        }

        func at(_ x: Double, _ y: Double, after pause: Double = 0.008) -> [EdgeEvent] {
            touch(TrackpadTouch(id: 1, x: x, y: y), after: pause)
        }

        @discardableResult
        func lift(after pause: Double = 0.008) -> [EdgeEvent] { touch(after: pause) }

        func tap(_ x: Double, _ y: Double, after pause: Double = 0.1, lasting: Double = 0.08) -> [EdgeEvent] {
            _ = at(x, y, after: pause)
            return lift(after: lasting)
        }
    }

    // MARK: - Края

    @Test("Палец вдоль края двигает свою грань", arguments: [
        (TrackpadEdge.left, 3.0, 30.0, 0.0, 1.0), (.right, 122.0, 30.0, 0.0, 1.0),
        (.top, 50.0, 74.0, 1.0, 0.0), (.bottom, 50.0, 3.0, 1.0, 0.0),
    ])
    func slides(edge: TrackpadEdge, x: Double, y: Double, dx: Double, dy: Double) {
        let pad = Pad()
        #expect(pad.at(x, y) == [])
        #expect(pad.at(x + dx * 2, y + dy * 2) == [])
        #expect(pad.at(x + dx * 4, y + dy * 4) == [.began(edge)])
        #expect(pad.at(x + dx * 9, y + dy * 9) == [.moved(edge, 5)])
        #expect(pad.at(x + dx * 7, y + dy * 7) == [.moved(edge, -2)])
        #expect(pad.lift() == [.ended(edge)])
    }

    @Test("Начатый жест держится, даже если палец ушёл от края")
    func keepsEdgeAfterDrift() {
        let pad = Pad()
        _ = pad.at(3, 30)
        #expect(pad.at(3, 34) == [.began(.left)])
        #expect(pad.at(40, 40) == [.moved(.left, 6)])
    }

    @Test("Палец, севший в середине, краёв не трогает")
    func ignoresCentre() {
        let pad = Pad()
        _ = pad.at(60, 40)
        #expect(pad.at(3, 40) == [])
        #expect(pad.at(3, 60) == [])
        #expect(pad.lift() == [])
    }

    @Test("Движение от края внутрь или наискосок — обычный курсор")
    func ignoresPointing() {
        let pad = Pad()
        _ = pad.at(3, 30)
        #expect(pad.at(9, 31) == [])
        #expect(pad.at(9, 60) == [])
        pad.lift()
        _ = pad.at(3, 30)
        #expect(pad.at(7, 35) == [])
        #expect(pad.at(7, 60) == [])
    }

    @Test("В углу грань выбирает направление")
    func cornerPicksByDirection() {
        let pad = Pad()
        _ = pad.at(4, 73)
        #expect(pad.at(4, 68) == [.began(.left)])
        pad.lift()
        _ = pad.at(4, 73)
        #expect(pad.at(9, 73) == [.began(.top)])
    }

    @Test("Край без действия молчит")
    func respectsSetup() {
        let pad = Pad(edges: [.right], corners: [])
        _ = pad.at(3, 30)
        #expect(pad.at(3, 40) == [])
        pad.lift()
        _ = pad.at(122, 30)
        #expect(pad.at(122, 40) == [.began(.right)])
    }

    @Test("Второй палец заканчивает жест, и до отрыва всех новых нет")
    func secondFingerEnds() {
        let pad = Pad()
        _ = pad.at(3, 30)
        _ = pad.at(3, 35)
        let first = TrackpadTouch(id: 1, x: 3, y: 36), second = TrackpadTouch(id: 2, x: 60, y: 40)
        #expect(pad.touch(first, second) == [.ended(.left)])
        #expect(pad.at(3, 50) == [])
        pad.lift()
        _ = pad.at(3, 30)
        #expect(pad.at(3, 35) == [.began(.left)])
    }

    @Test("Ладонь, набор текста и нажатая кнопка — не жест")
    func blocks() {
        let pad = Pad()
        pad.touch(TrackpadTouch(id: 1, x: 3, y: 30, major: 22, minor: 14))
        #expect(pad.at(3, 40) == [])
        pad.lift()

        pad.typing = true
        _ = pad.at(3, 30)
        pad.typing = false
        #expect(pad.at(3, 40) == [])
        pad.lift()

        _ = pad.at(3, 30)
        #expect(pad.at(3, 35) == [.began(.left)])
        pad.buttonDown = true
        #expect(pad.at(3, 40) == [.ended(.left)])
    }

    // MARK: - Углы

    @Test("Двойное касание угла", arguments: [
        (TrackpadCorner.topLeft, 6.0, 70.0), (.topRight, 118.0, 70.0),
        (.bottomLeft, 6.0, 6.0), (.bottomRight, 118.0, 6.0),
    ])
    func doubleTaps(corner: TrackpadCorner, x: Double, y: Double) {
        let pad = Pad()
        #expect(pad.tap(x, y) == [])
        #expect(pad.tap(x, y) == [.doubleTapped(corner)])
        // Третье касание начинает счёт заново.
        #expect(pad.tap(x, y) == [])
    }

    @Test("Медленные, долгие и разные углы не считаются")
    func rejectsLooseTaps() {
        let pad = Pad()
        _ = pad.tap(6, 70)
        #expect(pad.tap(6, 70, after: 0.6) == [])
        #expect(pad.tap(6, 70, lasting: 0.5) == [])
        #expect(pad.tap(6, 70) == [])
        #expect(pad.tap(118, 70) == [])
    }

    @Test("Нажатие в углу — это щелчок, а не касание")
    func ignoresPresses() {
        let pad = Pad()
        _ = pad.tap(6, 70)
        _ = pad.at(6, 70, after: 0.1)
        pad.buttonDown = true
        _ = pad.at(6, 70)
        pad.buttonDown = false
        #expect(pad.lift() == [])
    }
}
