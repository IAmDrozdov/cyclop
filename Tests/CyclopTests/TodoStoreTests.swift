import Foundation
import Testing
@testable import Cyclop

/// Общая оснастка тестов дел: календарь в фиксированном поясе и стор поверх временной папки.
@MainActor
enum TodoFixture {
    static let berlin = TimeZone(identifier: "Europe/Berlin")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = berlin
        return calendar
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Вторник, 27 октября 2026, полдень: «сейчас» по умолчанию.
    static let tuesday = date(2026, 10, 27)

    static func makeStore(
        contents: String? = nil,
        now: Date = tuesday,
        port: FakeReminderPort = FakeReminderPort()
    ) throws -> (store: TodoStore, file: URL) {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cyclop-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("todo.json")
        if let contents { try Data(contents.utf8).write(to: file) }
        let store = TodoStore(file: file, reminders: port, calendar: calendar, now: now)
        store.reload()
        return (store, file)
    }
}

/// Тесты на `TodoStore` — дни с границей в 02:00, дела, `todo.json`.
///
/// Каждый тест работает со своим файлом во временной папке и с календарём в
/// фиксированном поясе: настоящий `todo.json` не читается и не пишется, а
/// результат не зависит от того, где и когда запущен прогон.
@MainActor
struct TodoStoreTests {

    // MARK: - Заготовки

    private static let tuesday = TodoFixture.tuesday

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        TodoFixture.date(year, month, day, hour, minute)
    }

    private static func makeStore(contents: String? = nil, now: Date = tuesday) throws -> (store: TodoStore, file: URL) {
        try TodoFixture.makeStore(contents: contents, now: now)
    }

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> TodoDay {
        TodoDay(year: year, month: month, day: day)
    }

    private static func texts(_ store: TodoStore) -> [String] { store.tasks.map(\.text) }

    private static func rawFile(_ file: URL) throws -> String {
        try String(contentsOf: file, encoding: .utf8)
    }

    /// Файл, прочитанный как есть, без `TodoStore`: схема из спеки.
    private static func parsed(_ file: URL) throws -> [String: [[String: Any]]] {
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        return (root?["days"] as? [String: [[String: Any]]]) ?? [:]
    }

    // MARK: - Граница дня

    /// 01:30 ещё вчерашний день, 02:00 уже новый.
    @Test func dayBoundaryIsTwoOClock() throws {
        let (store, _) = try Self.makeStore()
        #expect(store.day(containing: Self.date(2026, 10, 27, 1, 30)) == Self.day(2026, 10, 26))
        #expect(store.day(containing: Self.date(2026, 10, 27, 2, 0)) == Self.day(2026, 10, 27))
        #expect(store.day(containing: Self.date(2026, 10, 27, 23, 59)) == Self.day(2026, 10, 27))
        #expect(store.day(containing: Self.date(2026, 10, 28, 0, 30)) == Self.day(2026, 10, 27))
    }

    /// Переход на летнее время (29 марта 2026, в 02:00 часы идут на 03:00):
    /// ночь короче на час, граница всё равно между 01:30 и новым днём.
    @Test func dayBoundaryAcrossSpringForward() throws {
        let (store, _) = try Self.makeStore()
        #expect(store.day(containing: Self.date(2026, 3, 29, 1, 30)) == Self.day(2026, 3, 28))
        #expect(store.day(containing: Self.date(2026, 3, 29, 3, 0)) == Self.day(2026, 3, 29))
    }

    /// Переход на зимнее время (25 октября 2026, в 03:00 часы идут на 02:00):
    /// 02:00 бывает дважды, и оба раза это уже новый день.
    @Test func dayBoundaryAcrossFallBack() throws {
        let (store, _) = try Self.makeStore()
        let first = Self.date(2026, 10, 25, 2, 0)
        #expect(store.day(containing: first.addingTimeInterval(-60)) == Self.day(2026, 10, 24))
        #expect(store.day(containing: first) == Self.day(2026, 10, 25))
        #expect(store.day(containing: first.addingTimeInterval(3600)) == Self.day(2026, 10, 25))
    }

    @Test func theStoreStartsOnTheDayOfItsClock() throws {
        let (store, _) = try Self.makeStore(now: Self.date(2026, 10, 27, 1, 0))
        #expect(store.shownDay == Self.day(2026, 10, 26))
    }

    // MARK: - Дела

    @Test func addPutsTheTaskOnTop() throws {
        let (store, _) = try Self.makeStore()
        store.add("первое")
        store.add("второе")
        #expect(Self.texts(store) == ["второе", "первое"])
    }

    @Test func addTrimsTheText() throws {
        let (store, _) = try Self.makeStore()
        store.add("  деплой \n")
        #expect(Self.texts(store) == ["деплой"])
    }

    @Test func blankTextIsNotAdded() throws {
        let (store, file) = try Self.makeStore()
        store.add("")
        store.add("  \n ")
        #expect(store.tasks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// Галочка ничего не двигает и не убирает: ни вперёд, ни назад.
    @Test func toggleNeverReordersOrRemoves() throws {
        let (store, _) = try Self.makeStore()
        store.add("a")
        store.add("b")
        store.add("c")
        let middle = store.tasks[1]
        store.toggle(middle)
        #expect(Self.texts(store) == ["c", "b", "a"])
        #expect(store.tasks.map(\.done) == [false, true, false])
        store.toggle(middle)
        #expect(Self.texts(store) == ["c", "b", "a"])
        #expect(store.tasks.map(\.done) == [false, false, false])
    }

    @Test func editReplacesTheText() throws {
        let (store, _) = try Self.makeStore()
        store.add("одно")
        store.add("другое")
        store.edit(store.tasks[1], text: "  третье ")
        #expect(Self.texts(store) == ["другое", "третье"])
    }

    /// Пустая правка оставляет старый текст: удаляет только ×.
    @Test func editToBlankKeepsTheOldText() throws {
        let (store, _) = try Self.makeStore()
        store.add("остаётся")
        store.edit(store.tasks[0], text: "  ")
        #expect(Self.texts(store) == ["остаётся"])
    }

    @Test func deleteRemovesTheTask() throws {
        let (store, _) = try Self.makeStore()
        store.add("a")
        store.add("b")
        store.delete(store.tasks[0])
        #expect(Self.texts(store) == ["a"])
    }

    @Test func undoneTodayCountsTodaysTasksNotDone() throws {
        let (store, _) = try Self.makeStore()
        store.add("a")
        store.add("b")
        store.add("c")
        store.toggle(store.tasks[0])
        #expect(store.undoneToday(now: Self.tuesday) == 2)
    }

    // MARK: - Дни

    @Test func backStepsThroughEmptyDays() throws {
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-23": [{"text": "пятница"}]}}
        """, now: Self.date(2026, 10, 26))
        #expect(store.shownDay == Self.day(2026, 10, 26))
        store.goBack()
        #expect(store.shownDay == Self.day(2026, 10, 25))
        #expect(store.tasks.isEmpty)
        store.goBack()
        #expect(store.shownDay == Self.day(2026, 10, 24))
        #expect(store.tasks.isEmpty)
        store.goBack()
        #expect(store.shownDay == Self.day(2026, 10, 23))
        #expect(Self.texts(store) == ["пятница"])
    }

    @Test func backStopsAtTheEarliestDayWithATask() throws {
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-24": [{"text": "суббота"}], "2026-10-26": [{"text": "понедельник"}]}}
        """)
        #expect(store.canGoBack)
        store.goBack()
        store.goBack()
        store.goBack()
        #expect(store.shownDay == Self.day(2026, 10, 24))
        #expect(!store.canGoBack)
        store.goBack()
        #expect(store.shownDay == Self.day(2026, 10, 24))
    }

    @Test func backIsDisabledWithNoTasks() throws {
        let (store, _) = try Self.makeStore()
        #expect(!store.canGoBack)
        store.goBack()
        #expect(store.shownDay == Self.day(2026, 10, 27))
    }

    @Test func forwardStopsAtToday() throws {
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-25": [{"text": "старое"}]}}
        """)
        #expect(!store.canGoForward(now: Self.tuesday))
        store.goBack()
        store.goBack()
        #expect(store.shownDay == Self.day(2026, 10, 25))
        #expect(store.canGoForward(now: Self.tuesday))
        store.goForward(now: Self.tuesday)
        store.goForward(now: Self.tuesday)
        #expect(store.shownDay == Self.day(2026, 10, 27))
        store.goForward(now: Self.tuesday)
        #expect(store.shownDay == Self.day(2026, 10, 27))
        #expect(!store.canGoForward(now: Self.tuesday))
    }

    @Test func showTodayReturnsFromAPastDay() throws {
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-20": [{"text": "старое"}]}}
        """)
        store.goBack()
        store.goBack()
        #expect(store.shownDay != Self.day(2026, 10, 27))
        store.showToday(now: Self.tuesday)
        #expect(store.shownDay == Self.day(2026, 10, 27))
    }

    /// Панель, оставленная открытой за 02:00, держит день, который показывала.
    @Test func theShownDayDoesNotFollowTheClock() throws {
        let (store, _) = try Self.makeStore()
        #expect(store.canGoForward(now: Self.date(2026, 10, 28, 3, 0)))
        #expect(store.shownDay == Self.day(2026, 10, 27))
    }

    @Test func everyOperationWorksOnAPastDay() throws {
        let (store, file) = try Self.makeStore(contents: """
        {"days": {"2026-10-23": [{"text": "пятничное"}]}}
        """)
        for _ in 0..<4 { store.goBack() }
        #expect(store.shownDay == Self.day(2026, 10, 23))
        store.add("дописано")
        #expect(Self.texts(store) == ["дописано", "пятничное"])
        store.toggle(store.tasks[0])
        store.edit(store.tasks[1], text: "исправлено")
        #expect(store.tasks.map(\.done) == [true, false])
        #expect(Self.texts(store) == ["дописано", "исправлено"])
        store.delete(store.tasks[0])
        #expect(Self.texts(store) == ["исправлено"])
        #expect(try Self.parsed(file).keys.sorted() == ["2026-10-23"])
        #expect(store.undoneToday(now: Self.tuesday) == 0)
    }

    // MARK: - Файл

    @Test func noFileMeansAnEmptyHistory() throws {
        let (store, file) = try Self.makeStore()
        #expect(store.tasks.isEmpty)
        #expect(!store.fileBroken)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aTaskWithoutIdOrDoneLoadsAndGetsAnIdOnTheNextWrite() throws {
        let (store, file) = try Self.makeStore(contents: """
        {"days": {"2026-10-27": [{"text": "написано руками"}]}}
        """)
        #expect(Self.texts(store) == ["написано руками"])
        #expect(store.tasks[0].done == false)
        #expect(!store.tasks[0].id.isEmpty)
        let id = store.tasks[0].id
        store.add("ещё")
        let written = try Self.parsed(file)["2026-10-27"] ?? []
        #expect(written.count == 2)
        #expect(written[1]["id"] as? String == id)
        #expect(written[1]["done"] as? Bool == false)
    }

    /// Id, выданный делу без id, переживает перечитывание: интерфейс держит его в руках.
    @Test func anIdAssignedOnLoadSurvivesAReload() throws {
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-27": [{"text": "без id"}]}}
        """)
        let task = store.tasks[0]
        store.reload()
        #expect(store.tasks[0].id == task.id)
        store.toggle(task)
        #expect(store.tasks[0].done)
    }

    @Test func aBrokenFileRaisesTheFlagAndIsNeverOverwritten() throws {
        let broken = #"{"days": {"2026-10-27": [{"text": "a"}"#
        let (store, file) = try Self.makeStore(contents: broken)
        #expect(store.fileBroken)
        store.add("новое")
        #expect(store.tasks.isEmpty)
        #expect(try Self.rawFile(file) == broken)
    }

    /// Правка, которую файл не принял, не считается сделанной: панель оставит текст в поле.
    @Test func aRefusedAddReportsItAndABlankOneDoesNot() throws {
        let (store, _) = try Self.makeStore(contents: "{ мусор")
        #expect(!store.add("новое"))
        let (clean, _) = try Self.makeStore()
        #expect(clean.add("новое"))
        #expect(!clean.add("  "))
    }

    /// «2026-10-5» и «2026-10-05» — один день: молча склеить их значило бы потерять список.
    @Test func twoKeysForOneDayMakeTheFileBroken() throws {
        let (store, file) = try Self.makeStore(contents: """
        {"days": {"2026-10-5": [{"text": "a"}], "2026-10-05": [{"text": "b"}]}}
        """)
        #expect(store.fileBroken)
        store.add("x")
        #expect(try Self.rawFile(file).contains("\"a\""))
        #expect(!(try Self.rawFile(file).contains("\"x\"")))
    }

    /// Файл есть, но не читается (здесь — вместо него папка): это не «файла нет», писать поверх нельзя.
    @Test func anUnreadableFileIsNotAnEmptyHistory() throws {
        let (store, file) = try Self.makeStore()
        store.add("на экране")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        store.reload()
        #expect(store.fileBroken)
        #expect(Self.texts(store) == ["на экране"])
    }

    @Test func aBrokenFileKeepsWhatWasOnScreen() throws {
        let (store, file) = try Self.makeStore()
        store.add("на экране")
        try Data("{ не json".utf8).write(to: file)
        store.reload()
        #expect(store.fileBroken)
        #expect(Self.texts(store) == ["на экране"])
        store.toggle(store.tasks[0])
        store.delete(store.tasks[0])
        #expect(try Self.rawFile(file) == "{ не json")
    }

    @Test func aRepairedFileIsReadAgain() throws {
        let (store, file) = try Self.makeStore(contents: "{ мусор")
        #expect(store.fileBroken)
        try Data(#"{"days": {"2026-10-27": [{"text": "починено"}]}}"#.utf8).write(to: file)
        store.reload()
        #expect(!store.fileBroken)
        #expect(Self.texts(store) == ["починено"])
    }

    @Test func daysWithoutTasksAreNotWritten() throws {
        let (store, file) = try Self.makeStore(contents: """
        {"days": {"2026-10-26": [{"text": "вчера"}], "2026-10-25": []}}
        """)
        store.add("сегодня")
        #expect(try Self.parsed(file).keys.sorted() == ["2026-10-26", "2026-10-27"])
        store.delete(store.tasks[0])
        #expect(try Self.parsed(file).keys.sorted() == ["2026-10-26"])
    }

    /// Файл читают и правят руками: красиво напечатан, слэши не экранированы.
    @Test func theFileIsPrettyPrintedWithUnescapedSlashes() throws {
        let (store, file) = try Self.makeStore()
        store.add("https://example.com/a")
        let raw = try Self.rawFile(file)
        #expect(raw.contains("https://example.com/a"))
        #expect(raw.contains("\n"))
        let task = try #require(Self.parsed(file)["2026-10-27"]?.first)
        #expect(task["text"] as? String == "https://example.com/a")
        #expect(task["done"] as? Bool == false)
        #expect(task["remindAt"] == nil)
        #expect((task["id"] as? String)?.isEmpty == false)
    }

    /// Файл правят и снаружи: дело, дописанное руками, не теряется при добавлении.
    @Test func addReadsTheFileFirstSoAHandEditSurvives() throws {
        let (store, file) = try Self.makeStore()
        store.add("из панели")
        try Data(#"{"days": {"2026-10-27": [{"text": "из редактора"}, {"id": "x", "text": "из панели"}]}}"#.utf8)
            .write(to: file)
        store.add("ещё одно")
        #expect(Self.texts(store) == ["ещё одно", "из редактора", "из панели"])
    }

    @Test func reloadShowsAHandEdit() throws {
        let (store, file) = try Self.makeStore()
        try Data(#"{"days": {"2026-10-27": [{"text": "снаружи", "done": true}]}}"#.utf8).write(to: file)
        store.reload()
        #expect(Self.texts(store) == ["снаружи"])
        #expect(store.tasks[0].done)
    }

    @Test func tasksSurviveARelaunch() throws {
        let (store, file) = try Self.makeStore()
        store.add("a")
        store.add("b")
        store.toggle(store.tasks[0])
        let again = TodoStore(file: file, reminders: FakeReminderPort(), calendar: TodoFixture.calendar, now: Self.tuesday)
        again.reload()
        #expect(Self.texts(again) == ["b", "a"])
        #expect(again.tasks.map(\.done) == [true, false])
    }
}

/// Подпись дня между стрелками: «Сегодня», «Вчера», дальше короткая дата на языке интерфейса.
@MainActor
struct TodoDayLabelTests {
    private static var calendar: Calendar { TodoFixture.calendar }

    private static let today = TodoDay(year: 2026, month: 10, day: 27)

    private func label(_ day: TodoDay, _ language: String) -> TodoDay.Label {
        day.label(today: Self.today, calendar: Self.calendar, locale: Locale(identifier: language))
    }

    @Test func todayAndYesterdayHaveTheirOwnWords() {
        #expect(label(Self.today, "ru") == .today)
        #expect(label(TodoDay(year: 2026, month: 10, day: 26), "ru") == .yesterday)
    }

    @Test func anOlderDayIsAShortWeekdayAndDateInRussian() {
        #expect(label(TodoDay(year: 2026, month: 10, day: 23), "ru") == .date("пт, 23 окт"))
    }

    @Test func anOlderDayIsAShortWeekdayAndDateInEnglish() {
        #expect(label(TodoDay(year: 2026, month: 10, day: 23), "en") == .date("Fri, Oct 23"))
    }

    @Test func yesterdayAcrossAMonthBoundary() {
        let first = TodoDay(year: 2026, month: 11, day: 1)
        let last = TodoDay(year: 2026, month: 10, day: 31)
        #expect(last.label(today: first, calendar: Self.calendar, locale: Locale(identifier: "en")) == .yesterday)
    }
}

/// Центр уведомлений вместо настоящего: помнит каждый вызов и, как система, заменяет напоминание с тем же id.
@MainActor
final class FakeReminderPort: ReminderPort {
    enum Call: Equatable {
        case schedule(id: String, at: Date, body: String)
        case remove([String])
        case removeAll
    }

    var state: ReminderAuthorization
    /// Что ответит система, когда спросят разрешение.
    var willGrant = true
    /// Сколько система «ждёт ответа» на вопрос о разрешении.
    var promptDelay: Duration = .zero
    private(set) var requests = 0
    private(set) var calls: [Call] = []
    /// Уведомления, которые сейчас ждут своего часа: по id, как в системе.
    private(set) var pending: [String: (at: Date, body: String)] = [:]

    init(state: ReminderAuthorization = .allowed) { self.state = state }

    func authorization() async -> ReminderAuthorization { state }

    func requestAuthorization() async -> Bool {
        requests += 1
        try? await Task.sleep(for: promptDelay)
        state = willGrant ? .allowed : .denied
        return willGrant
    }

    func schedule(id: String, at: Date, body: String) {
        calls.append(.schedule(id: id, at: at, body: body))
        pending[id] = (at, body)
    }

    func remove(ids: [String]) {
        calls.append(.remove(ids))
        for id in ids { pending[id] = nil }
    }

    func removeAll() {
        calls.append(.removeAll)
        pending = [:]
    }

    var schedules: [(id: String, at: Date, body: String)] {
        calls.compactMap { if case let .schedule(id, at, body) = $0 { (id, at, body) } else { nil } }
    }

    var removedIDs: [String] {
        calls.flatMap { call -> [String] in if case let .remove(ids) = call { ids } else { [] } }
    }
}

/// Напоминания: когда сработают, как следуют за делом, что просит система и что делает вкладка при выключении.
@MainActor
struct TodoReminderTests {
    private static func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 10) -> Date {
        TodoFixture.date(2026, month, day, hour, minute)
    }

    private static let noon = TodoFixture.tuesday

    private static func makeStore(
        contents: String? = nil,
        now: Date = noon,
        port: FakeReminderPort
    ) throws -> (store: TodoStore, file: URL) {
        try TodoFixture.makeStore(contents: contents, now: now, port: port)
    }

    /// Что лежит в файле у дела: `remindAt` как строка или nil.
    private static func storedRemindAt(_ file: URL, id: String) throws -> String? {
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        let days = root?["days"] as? [String: [[String: Any]]] ?? [:]
        return days.values.joined().first { $0["id"] as? String == id }?["remindAt"] as? String
    }

    // MARK: - Когда сработает

    @Test func inFifteenMinutesIsNowPlusFifteen() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.add("позвонить")
        let task = store.tasks[0]
        let set = await store.setReminder(task, .after(minutes: 15), now: Self.noon)
        #expect(set)
        #expect(store.tasks[0].remindAt == Self.noon.addingTimeInterval(15 * 60))
        #expect(port.schedules.last?.at == Self.noon.addingTimeInterval(15 * 60))
    }

    @Test func atSixteenAtThreePMIsToday() async throws {
        let (store, _) = try Self.makeStore(port: FakeReminderPort())
        store.add("деплой")
        _ = await store.setReminder(store.tasks[0], .at(hour: 16, minute: 0), now: Self.date(27, 15))
        #expect(store.tasks[0].remindAt == Self.date(27, 16))
    }

    @Test func atOneAMAtElevenPMIsThatNight() async throws {
        let (store, _) = try Self.makeStore(port: FakeReminderPort())
        store.add("ночное")
        _ = await store.setReminder(store.tasks[0], .at(hour: 1, minute: 0), now: Self.date(27, 23))
        #expect(store.tasks[0].remindAt == Self.date(28, 1))
    }

    @Test func atTenAtExactlyTenIsTomorrow() async throws {
        let (store, _) = try Self.makeStore(port: FakeReminderPort())
        store.add("ровно")
        _ = await store.setReminder(store.tasks[0], .at(hour: 10, minute: 0), now: Self.date(27, 10))
        #expect(store.tasks[0].remindAt == Self.date(28, 10))
    }

    @Test func zeroOrNegativeMinutesSetNothing() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.add("x")
        let set = await store.setReminder(store.tasks[0], .after(minutes: 0), now: Self.noon)
        #expect(!set)
        #expect(port.calls.isEmpty)
        #expect(store.tasks[0].remindAt == nil)
    }

    @Test func theReminderIsWrittenAsISO8601WithAnOffset() async throws {
        let (store, file) = try Self.makeStore(port: FakeReminderPort())
        store.add("x")
        let id = store.tasks[0].id
        _ = await store.setReminder(store.tasks[0], .after(minutes: 30), now: Self.noon)
        #expect(try Self.storedRemindAt(file, id: id) == "2026-10-27T12:30:00+01:00")
    }

    @Test func aPastRemindAtIsDroppedOnTheNextWrite() throws {
        let port = FakeReminderPort()
        let (store, file) = try Self.makeStore(contents: """
        {"days": {"2026-10-27": [
          {"id": "a", "text": "отзвонило", "remindAt": "2026-10-27T09:00:00+01:00"},
          {"id": "b", "text": "ещё ждёт", "remindAt": "2026-10-27T15:00:00+01:00"}
        ]}}
        """, port: port)
        store.add("новое", now: Self.noon)
        #expect(try Self.storedRemindAt(file, id: "a") == nil)
        #expect(try Self.storedRemindAt(file, id: "b") == "2026-10-27T15:00:00+01:00")
    }

    @Test func aReminderIsPendingOnlyUntilItRings() async throws {
        let (store, _) = try Self.makeStore(port: FakeReminderPort())
        store.add("x")
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        let task = store.tasks[0]
        #expect(store.isPending(task, now: Self.noon.addingTimeInterval(14 * 60)))
        #expect(!store.isPending(task, now: Self.noon.addingTimeInterval(15 * 60)))
    }

    // MARK: - Разрешение

    @Test func notDeterminedAsksOnce() async throws {
        let port = FakeReminderPort(state: .notDetermined)
        let (store, _) = try Self.makeStore(port: port)
        store.add("a")
        store.add("b")
        _ = await store.setReminder(store.tasks[0], .after(minutes: 5), now: Self.noon)
        _ = await store.setReminder(store.tasks[1], .after(minutes: 5), now: Self.noon)
        #expect(port.requests == 1)
        #expect(port.schedules.count == 2)
        #expect(!store.notificationsRefused)
    }

    @Test func launchNeverAsks() throws {
        let port = FakeReminderPort(state: .notDetermined)
        let (store, _) = try Self.makeStore(port: port)
        store.reload()
        store.resumeReminders(now: Self.noon)
        #expect(port.requests == 0)
    }

    @Test func deniedStoresAndSchedulesNothingAndReports() async throws {
        let port = FakeReminderPort(state: .denied)
        let (store, file) = try Self.makeStore(port: port)
        store.add("a")
        let id = store.tasks[0].id
        let set = await store.setReminder(store.tasks[0], .after(minutes: 5), now: Self.noon)
        #expect(!set)
        #expect(store.notificationsRefused)
        #expect(port.schedules.isEmpty)
        #expect(port.requests == 0)
        #expect(store.tasks[0].remindAt == nil)
        #expect(try Self.storedRemindAt(file, id: id) == nil)
    }

    @Test func aRefusedPromptReportsToo() async throws {
        let port = FakeReminderPort(state: .notDetermined)
        port.willGrant = false
        let (store, _) = try Self.makeStore(port: port)
        store.add("a")
        let set = await store.setReminder(store.tasks[0], .after(minutes: 5), now: Self.noon)
        #expect(!set)
        #expect(store.notificationsRefused)
        #expect(port.schedules.isEmpty)
    }

    /// Разрешение отозвали в Системных настройках: окошко узнаёт об этом, когда открывается.
    @Test func checkNotificationsFollowsTheSystem() async throws {
        let port = FakeReminderPort(state: .denied)
        let (store, _) = try Self.makeStore(port: port)
        await store.checkNotifications()
        #expect(store.notificationsRefused)
        port.state = .allowed
        await store.checkNotifications()
        #expect(!store.notificationsRefused)
    }

    /// Пока владелец отвечал на вопрос системы, время шло: «через 15 минут» считается от ответа.
    @Test func theMomentIsReckonedAfterThePrompt() async throws {
        let port = FakeReminderPort(state: .notDetermined)
        port.promptDelay = .milliseconds(1200)
        let (store, _) = try Self.makeStore(port: port)
        store.add("a")
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        let at = try #require(store.tasks[0].remindAt)
        #expect(at >= Self.noon.addingTimeInterval(15 * 60 + 1))
        #expect(at <= Self.noon.addingTimeInterval(15 * 60 + 5))
        #expect(port.pending.values.first?.at == at)
    }

    // MARK: - Черновик у поля

    @Test func aReminderChosenBeforeEnterAttachesToTheNewTask() async throws {
        let port = FakeReminderPort()
        let (store, file) = try Self.makeStore(port: port)
        let chosen = await store.chooseDraftReminder(.after(minutes: 30), now: Self.noon)
        #expect(chosen)
        #expect(store.draftRemindAt == Self.noon.addingTimeInterval(30 * 60))
        #expect(port.schedules.isEmpty)
        store.add("созвон", now: Self.noon)
        let task = store.tasks[0]
        #expect(task.remindAt == Self.noon.addingTimeInterval(30 * 60))
        #expect(port.schedules.map(\.id) == [task.id])
        #expect(port.schedules.first?.body == "созвон")
        #expect(store.draftRemindAt == nil)
        #expect(try Self.storedRemindAt(file, id: task.id) == "2026-10-27T12:30:00+01:00")
    }

    @Test func escapeDropsTheDraft() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        _ = await store.chooseDraftReminder(.after(minutes: 30), now: Self.noon)
        store.dropDraftReminder()
        #expect(store.draftRemindAt == nil)
        store.add("без напоминания", now: Self.noon)
        #expect(store.tasks[0].remindAt == nil)
        #expect(port.schedules.isEmpty)
    }

    @Test func aBlankEnterKeepsTheDraft() async throws {
        let (store, _) = try Self.makeStore(port: FakeReminderPort())
        _ = await store.chooseDraftReminder(.after(minutes: 30), now: Self.noon)
        store.add("  ", now: Self.noon)
        #expect(store.draftRemindAt != nil)
    }

    @Test func aDraftThatRangBeforeEnterIsNotAttached() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        _ = await store.chooseDraftReminder(.after(minutes: 5), now: Self.noon)
        store.add("поздно", now: Self.noon.addingTimeInterval(10 * 60))
        #expect(store.tasks[0].remindAt == nil)
        #expect(port.schedules.isEmpty)
    }

    @Test func aDeniedDraftIsNotKept() async throws {
        let (store, _) = try Self.makeStore(port: FakeReminderPort(state: .denied))
        let chosen = await store.chooseDraftReminder(.after(minutes: 30), now: Self.noon)
        #expect(!chosen)
        #expect(store.draftRemindAt == nil)
        #expect(store.notificationsRefused)
    }

    // MARK: - Напоминание следует за делом

    @Test func aNewReminderReplacesTheOldOne() async throws {
        let port = FakeReminderPort()
        let (store, file) = try Self.makeStore(port: port)
        store.add("a")
        let id = store.tasks[0].id
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        _ = await store.setReminder(store.tasks[0], .after(minutes: 60), now: Self.noon)
        #expect(port.pending.count == 1)
        #expect(port.pending[id]?.at == Self.noon.addingTimeInterval(3600))
        #expect(try Self.storedRemindAt(file, id: id) == "2026-10-27T13:00:00+01:00")
    }

    @Test func doneCancelsTheReminder() async throws {
        let port = FakeReminderPort()
        let (store, file) = try Self.makeStore(port: port)
        store.add("a")
        let id = store.tasks[0].id
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        store.toggle(store.tasks[0], now: Self.noon)
        #expect(port.pending.isEmpty)
        #expect(port.removedIDs == [id])
        #expect(store.tasks[0].remindAt == nil)
        #expect(try Self.storedRemindAt(file, id: id) == nil)
    }

    @Test func uncheckingDoesNotBringTheReminderBack() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.add("a")
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        store.toggle(store.tasks[0], now: Self.noon)
        let before = port.calls.count
        store.toggle(store.tasks[0], now: Self.noon)
        #expect(port.calls.count == before)
        #expect(port.pending.isEmpty)
        #expect(store.tasks[0].remindAt == nil)
    }

    /// Уведомление, которое уже прозвенело, лежит в Центре уведомлений: готовое дело забирает и его, по id.
    @Test func doneRemovesByIdEvenWithNoReminderLeft() throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.add("a")
        let id = store.tasks[0].id
        store.toggle(store.tasks[0], now: Self.noon)
        #expect(port.removedIDs == [id])
        store.toggle(store.tasks[0], now: Self.noon)
        #expect(port.removedIDs == [id])
    }

    @Test func aDoneTaskGetsNoReminder() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.add("a")
        store.toggle(store.tasks[0], now: Self.noon)
        let set = await store.setReminder(store.tasks[0], .after(minutes: 5), now: Self.noon)
        #expect(!set)
        #expect(port.schedules.isEmpty)
    }

    @Test func aHandWrittenReminderWithFractionalSecondsIsRead() throws {
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-27": [{"id": "a", "text": "x", "remindAt": "2026-10-27T15:00:00.250+01:00"}]}}
        """, port: FakeReminderPort())
        #expect(!store.fileBroken)
        #expect(store.tasks[0].remindAt != nil)
    }

    @Test func deleteCancelsTheReminder() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.add("a")
        let id = store.tasks[0].id
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        store.delete(store.tasks[0], now: Self.noon)
        #expect(port.pending.isEmpty)
        #expect(port.removedIDs == [id])
    }

    @Test func removeCancelsTheReminderAndKeepsTheTask() async throws {
        let port = FakeReminderPort()
        let (store, file) = try Self.makeStore(port: port)
        store.add("остаётся")
        let id = store.tasks[0].id
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        store.removeReminder(store.tasks[0], now: Self.noon)
        #expect(port.pending.isEmpty)
        #expect(store.tasks.map(\.text) == ["остаётся"])
        #expect(store.tasks[0].remindAt == nil)
        #expect(try Self.storedRemindAt(file, id: id) == nil)
    }

    @Test func anEditReschedulesWithTheNewText() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.add("старый текст")
        let id = store.tasks[0].id
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        store.edit(store.tasks[0], text: "новый текст", now: Self.noon)
        #expect(port.pending[id]?.body == "новый текст")
        #expect(port.pending[id]?.at == Self.noon.addingTimeInterval(15 * 60))
        #expect(port.pending.count == 1)
    }

    @Test func anEditAfterTheReminderRangSchedulesNothing() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.add("a")
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        let before = port.calls.count
        store.edit(store.tasks[0], text: "b", now: Self.noon.addingTimeInterval(20 * 60))
        #expect(port.calls.count == before)
    }

    // MARK: - Скрытие содержимого

    @Test func whileCoveredTheNotificationSaysOnlyReminder() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.setCoversText(true, now: Self.noon)
        store.add("секрет")
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        #expect(port.schedules.last?.body == localized("Reminder"))
        #expect(port.schedules.last?.body.contains("секрет") == false)
    }

    @Test func coveringChangesTheReminderAlreadySet() async throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.add("секрет")
        let id = store.tasks[0].id
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        #expect(port.pending[id]?.body == "секрет")
        store.setCoversText(true, now: Self.noon)
        #expect(port.pending[id]?.body == localized("Reminder"))
        store.setCoversText(false, now: Self.noon)
        #expect(port.pending[id]?.body == "секрет")
    }

    @Test func coveringTouchesOnlyThePendingOnes() throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-27": [
          {"id": "rung", "text": "отзвонило", "remindAt": "2026-10-27T09:00:00+01:00"},
          {"id": "waits", "text": "ждёт", "remindAt": "2026-10-27T15:00:00+01:00"},
          {"id": "plain", "text": "без напоминания"}
        ]}}
        """, port: port)
        store.setCoversText(true, now: Self.noon)
        #expect(port.schedules.map(\.id) == ["waits"])
    }

    @Test func settingTheSameCoverTwiceDoesNothing() throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(port: port)
        store.setCoversText(false, now: Self.noon)
        #expect(port.calls.isEmpty)
    }

    // MARK: - Вкладка выключена и включена

    @Test func withdrawingRemovesAllAndKeepsRemindAtInTheFile() async throws {
        let port = FakeReminderPort()
        let (store, file) = try Self.makeStore(port: port)
        store.add("a")
        let id = store.tasks[0].id
        _ = await store.setReminder(store.tasks[0], .after(minutes: 15), now: Self.noon)
        store.withdrawReminders()
        #expect(port.calls.last == .removeAll)
        #expect(port.pending.isEmpty)
        #expect(try Self.storedRemindAt(file, id: id) == "2026-10-27T12:15:00+01:00")
    }

    @Test func resumingSchedulesOnlyTheFutureOnes() throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(contents: """
        {"days": {
          "2026-10-27": [
            {"id": "rung", "text": "прошло", "remindAt": "2026-10-27T09:00:00+01:00"},
            {"id": "waits", "text": "ждёт", "remindAt": "2026-10-27T15:00:00+01:00"}
          ],
          "2026-10-26": [{"id": "old", "text": "вчерашнее", "remindAt": "2026-10-28T08:00:00+01:00"}]
        }}
        """, port: port)
        store.resumeReminders(now: Self.noon)
        #expect(Set(port.pending.keys) == ["waits", "old"])
        #expect(port.pending["waits"]?.body == "ждёт")
    }

    @Test func resumingTwiceDoesNotDuplicate() throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-27": [{"id": "waits", "text": "ждёт", "remindAt": "2026-10-27T15:00:00+01:00"}]}}
        """, port: port)
        store.resumeReminders(now: Self.noon)
        store.resumeReminders(now: Self.noon)
        #expect(port.pending.count == 1)
    }

    @Test func resumingWhileCoveredUsesTheCoveredText() throws {
        let port = FakeReminderPort()
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-27": [{"id": "waits", "text": "секрет", "remindAt": "2026-10-27T15:00:00+01:00"}]}}
        """, port: port)
        store.setCoversText(true, now: Self.noon)
        store.resumeReminders(now: Self.noon)
        #expect(port.pending["waits"]?.body == localized("Reminder"))
    }

    @Test func aReminderThatPassedWhileOffIsNotDeliveredAndLeavesAtTheNextWrite() throws {
        let port = FakeReminderPort()
        let (store, file) = try Self.makeStore(contents: """
        {"days": {"2026-10-27": [{"id": "gone", "text": "прошло", "remindAt": "2026-10-27T09:00:00+01:00"}]}}
        """, port: port)
        store.resumeReminders(now: Self.noon)
        #expect(port.pending.isEmpty)
        store.add("новое", now: Self.noon)
        #expect(try Self.storedRemindAt(file, id: "gone") == nil)
    }

    // MARK: - Открыть по напоминанию

    @Test func openingFromAReminderShowsItsDayAndHighlightsIt() throws {
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-23": [{"id": "fri", "text": "пятничное"}]}}
        """, port: FakeReminderPort())
        #expect(store.open(reminderFor: "fri"))
        #expect(store.shownDay == TodoDay(year: 2026, month: 10, day: 23))
        #expect(store.highlighted == "fri")
    }

    @Test func anUnknownIdChangesNothing() throws {
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-23": [{"id": "fri", "text": "пятничное"}]}}
        """, port: FakeReminderPort())
        #expect(!store.open(reminderFor: "нет такого"))
        #expect(store.shownDay == TodoDay(year: 2026, month: 10, day: 27))
        #expect(store.highlighted == nil)
    }

    @Test func openingReadsTheFileFirst() throws {
        let (store, file) = try Self.makeStore(port: FakeReminderPort())
        try Data(#"{"days": {"2026-10-20": [{"id": "late", "text": "дописано руками"}]}}"#.utf8).write(to: file)
        #expect(store.open(reminderFor: "late"))
        #expect(store.shownDay == TodoDay(year: 2026, month: 10, day: 20))
    }

    @Test func theHighlightClearsAtTheNextNavigation() throws {
        let (store, _) = try Self.makeStore(contents: """
        {"days": {"2026-10-23": [{"id": "fri", "text": "пятничное"}], "2026-10-20": [{"text": "раньше"}]}}
        """, port: FakeReminderPort())
        _ = store.open(reminderFor: "fri")
        store.goBack()
        #expect(store.highlighted == nil)
        _ = store.open(reminderFor: "fri")
        store.clearHighlight()
        #expect(store.highlighted == nil)
    }
}
