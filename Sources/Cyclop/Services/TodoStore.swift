import AppKit
import Foundation

/// A calendar date a task belongs to. A day runs from 02:00 to 02:00, so this
/// is the date of the moment two hours earlier (`TodoStore.day(containing:)`).
struct TodoDay: Hashable, Comparable {
    let year: Int
    let month: Int
    let day: Int

    /// `YYYY-MM-DD`, the key of a day in `todo.json`.
    var key: String { String(format: "%04d-%02d-%02d", year, month, day) }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init?(key: String) {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    static func < (a: TodoDay, b: TodoDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// Noon of the day: far from every midnight and every daylight-saving jump.
    func noon(in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
    }

    func adding(days: Int, in calendar: Calendar) -> TodoDay {
        let moved = calendar.date(byAdding: .day, value: days, to: noon(in: calendar)) ?? noon(in: calendar)
        let parts = calendar.dateComponents([.year, .month, .day], from: moved)
        return TodoDay(year: parts.year ?? year, month: parts.month ?? month, day: parts.day ?? day)
    }
}

extension TodoDay {
    /// What the pane writes between the arrows; the words «Сегодня» and «Вчера» are the pane's to translate.
    enum Label: Equatable {
        case today, yesterday
        case date(String)
    }

    func label(today: TodoDay, calendar: Calendar, locale: Locale) -> Label {
        if self == today { return .today }
        if self == today.adding(days: -1, in: calendar) { return .yesterday }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        var text = formatter.string(from: noon(in: calendar))
        // Russian abbreviates the month with a dot; "пт, 23 окт" reads cleaner without it.
        if text.hasSuffix(".") { text.removeLast() }
        // …and writes the weekday with a capital: «пт», not «Пт».
        if locale.language.languageCode?.identifier == "ru", let first = text.first {
            text = first.lowercased() + text.dropFirst()
        }
        return .date(text)
    }
}

/// How the owner picks a reminder: in so many minutes, or at the next time the clock shows this.
enum ReminderChoice: Equatable {
    /// A year of minutes at most; the pane enables Set only inside it.
    static let minutesRange = 1...525_600

    case after(minutes: Int)
    case at(hour: Int, minute: Int)
}

struct TodoTask: Identifiable, Equatable {
    let id: String
    var text: String
    var done: Bool
    /// When the reminder fires; nil without one. One already past has rung.
    var remindAt: Date?
}

/// The owner's tasks, a list for each day, kept in `todo.json`.
///
/// Time is always a parameter (`now:`), and the calendar and the notification
/// system (`ReminderPort`) are given, so a test can fix all three. The file is also edited by hand: it is re-read on every
/// visit to the tab and before every change, and one that no longer parses is
/// never written over (the Broken file rule, as in `SnippetStore`).
@MainActor
final class TodoStore: ObservableObject {
    @Published private(set) var days: [TodoDay: [TodoTask]] = [:]
    @Published private(set) var shownDay: TodoDay
    /// The file exists but cannot be parsed: writes are refused, the list on screen stays.
    @Published private(set) var fileBroken = false
    /// The task opened from a reminder, marked for a moment in the pane.
    @Published private(set) var highlighted: String?
    /// The reminder chosen next to the field, waiting for the task Enter will make.
    @Published private(set) var draftRemindAt: Date?
    /// macOS does not let Cyclop notify: the popover says so and sets nothing.
    @Published private(set) var notificationsRefused = false
    /// Whether Hide Contents covers the to-do section: a notification then says only «Напоминание».
    private(set) var coversText = false

    let file: URL
    private let reminders: ReminderPort
    private let calendar: Calendar
    /// The bytes `days` was last read from or written as, so a change can tell
    /// whether anyone edited the file meanwhile without losing the ids it holds.
    private var lastData: Data?

    init(
        file: URL = Support.file("todo.json"),
        reminders: ReminderPort = SystemReminderPort(),
        calendar: Calendar = .current,
        now: Date = Date()
    ) {
        self.file = file
        self.reminders = reminders
        self.calendar = calendar
        self.shownDay = Self.day(containing: now, in: calendar)
    }

    // MARK: - Days

    private static func day(containing moment: Date, in calendar: Calendar) -> TodoDay {
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: moment)
        let date = TodoDay(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
        // Before 02:00 on the wall clock is still the day before, also in an hour a zone repeats.
        return (parts.hour ?? 12) < 2 ? date.adding(days: -1, in: calendar) : date
    }

    func day(containing moment: Date) -> TodoDay { Self.day(containing: moment, in: calendar) }

    /// The tasks of the shown day, newest first.
    var tasks: [TodoTask] { days[shownDay] ?? [] }

    /// What the pane writes between the arrows for the shown day.
    func shownDayLabel(locale: Locale, now: Date = Date()) -> TodoDay.Label {
        shownDay.label(today: day(containing: now), calendar: calendar, locale: locale)
    }

    func showToday(now: Date = Date()) {
        highlighted = nil
        shownDay = day(containing: now)
    }

    var canGoBack: Bool { days.contains { $0.key < shownDay && !$0.value.isEmpty } }

    func canGoForward(now: Date = Date()) -> Bool { shownDay < day(containing: now) }

    /// One calendar day at a time, empty days included.
    func goBack() {
        guard canGoBack else { return }
        highlighted = nil
        shownDay = shownDay.adding(days: -1, in: calendar)
    }

    func goForward(now: Date = Date()) {
        guard canGoForward(now: now) else { return }
        highlighted = nil
        shownDay = shownDay.adding(days: 1, in: calendar)
    }

    /// How many of today's tasks are not done, for the header badge.
    func undoneToday(now: Date = Date()) -> Int {
        days[day(containing: now)]?.filter { !$0.done }.count ?? 0
    }

    // MARK: - Tasks

    /// The reminder waiting in the field, if any, goes with the new task.
    @discardableResult
    func add(_ text: String, now: Date = Date()) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        let remindAt = draftRemindAt.flatMap { $0 > now ? $0 : nil }
        let task = TodoTask(id: UUID().uuidString, text: value, done: false, remindAt: remindAt)
        guard change(now: now, { days, shown in
            days[shown, default: []].insert(task, at: 0)
            return true
        }) else { return false }
        draftRemindAt = nil
        if let remindAt { reminders.schedule(id: task.id, at: remindAt, body: body(of: task)) }
        return true
    }

    /// Done cancels the reminder, and unchecking does not bring it back.
    func toggle(_ task: TodoTask, now: Date = Date()) {
        var nowDone = false
        let applied = update(task, now: now) {
            $0.done.toggle()
            nowDone = $0.done
            if nowDone { $0.remindAt = nil }
        }
        // By id even with no `remindAt` left: a banner that already rang goes too.
        if applied, nowDone { reminders.remove(ids: [task.id]) }
    }

    /// A blank text keeps the old one: only × deletes. A reminder still to come says the new text.
    func edit(_ task: TodoTask, text: String, now: Date = Date()) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        guard update(task, now: now, { $0.text = value }), let edited = self.task(withID: task.id) else { return }
        reschedule(edited, now: now)
    }

    func delete(_ task: TodoTask, now: Date = Date()) {
        let applied = change(now: now) { days, _ in
            guard let (day, index) = Self.locate(task.id, in: days) else { return false }
            days[day]?.remove(at: index)
            return true
        }
        if applied { reminders.remove(ids: [task.id]) }
    }

    @discardableResult
    private func update(_ task: TodoTask, now: Date, _ mutation: (inout TodoTask) -> Void) -> Bool {
        change(now: now) { days, _ in
            guard let (day, index) = Self.locate(task.id, in: days) else { return false }
            mutation(&days[day]![index])
            return true
        }
    }

    func task(withID id: String) -> TodoTask? {
        Self.locate(id, in: days).flatMap { days[$0.0]?[$0.1] }
    }

    private static func locate(_ id: String, in days: [TodoDay: [TodoTask]]) -> (TodoDay, Int)? {
        for (day, tasks) in days {
            if let index = tasks.firstIndex(where: { $0.id == id }) { return (day, index) }
        }
        return nil
    }

    /// Re-reads the file, applies the change to what was read, writes it back.
    /// The change returns false when it had nothing to do; so does this when
    /// nothing was written.
    @discardableResult
    private func change(now: Date, _ apply: (inout [TodoDay: [TodoTask]], TodoDay) -> Bool) -> Bool {
        if (try? Data(contentsOf: file)) != lastData { reload() }
        guard !fileBroken else {
            NSLog("Cyclop: refusing to write over an unreadable todo.json")
            return false
        }
        var changed = days
        guard apply(&changed, shownDay) else { return false }
        days = changed
        persist(now: now)
        return true
    }

    // MARK: - Reminders

    func isPending(_ task: TodoTask, now: Date = Date()) -> Bool {
        task.remindAt.map { $0 > now } ?? false
    }

    /// The moment a choice means. In is now plus the minutes; At is the next time, strictly after
    /// now, at which the clock shows that hour and minute.
    private func moment(for choice: ReminderChoice, now: Date) -> Date? {
        switch choice {
        case .after(let minutes):
            guard ReminderChoice.minutesRange.contains(minutes) else { return nil }
            return Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down) + Double(minutes * 60))
        case .at(let hour, let minute):
            return calendar.nextDate(
                after: now,
                matching: DateComponents(hour: hour, minute: minute, second: 0),
                matchingPolicy: .nextTime
            )
        }
    }

    /// Asks macOS the first time, never at launch; false when it is refused, and then nothing is set.
    private func permitted() async -> Bool {
        let allowed: Bool
        switch await reminders.authorization() {
        case .allowed: allowed = true
        case .denied: allowed = false
        case .notDetermined: allowed = await reminders.requestAuthorization()
        }
        notificationsRefused = !allowed
        return allowed
    }

    /// The popover opens on the system's present answer: the permission may have been revoked since.
    func checkNotifications() async {
        notificationsRefused = await reminders.authorization() == .denied
    }

    /// One reminder per task: a new one replaces the old (the port replaces by id).
    func setReminder(_ task: TodoTask, _ choice: ReminderChoice, now: Date = Date()) async -> Bool {
        guard let (at, now) = await momentAfterPermission(choice, now: now) else { return false }
        // A finished task is not reminded of.
        guard self.task(withID: task.id)?.done == false else { return false }
        guard update(task, now: now, { $0.remindAt = at }), let updated = self.task(withID: task.id) else { return false }
        reminders.schedule(id: updated.id, at: at, body: body(of: updated))
        return true
    }

    func removeReminder(_ task: TodoTask, now: Date = Date()) {
        var had = false
        let applied = update(task, now: now) {
            had = $0.remindAt != nil
            $0.remindAt = nil
        }
        if applied, had { reminders.remove(ids: [task.id]) }
    }

    /// For the field: the choice waits as a draft, and Enter attaches it to the new task.
    func chooseDraftReminder(_ choice: ReminderChoice, now: Date = Date()) async -> Bool {
        guard let (at, _) = await momentAfterPermission(choice, now: now) else { return false }
        draftRemindAt = at
        return true
    }

    /// The moment is reckoned after the permission prompt, which may have waited for the owner:
    /// `now` moves on by the time spent there.
    private func momentAfterPermission(_ choice: ReminderChoice, now: Date) async -> (Date, Date)? {
        guard moment(for: choice, now: now) != nil else { return nil }
        let asked = Date()
        guard await permitted() else { return nil }
        let later = now.addingTimeInterval(Date().timeIntervalSince(asked))
        return moment(for: choice, now: later).map { ($0, later) }
    }

    func dropDraftReminder() { draftRemindAt = nil }

    private func body(of task: TodoTask) -> String {
        coversText ? localized("Reminder") : task.text
    }

    private func reschedule(_ task: TodoTask, now: Date) {
        guard let at = task.remindAt, at > now else { return }
        reminders.schedule(id: task.id, at: at, body: body(of: task))
    }

    /// Reminders already set take the new text; the ones that have rung are left alone.
    func setCoversText(_ covers: Bool, now: Date = Date()) {
        guard covers != coversText else { return }
        coversText = covers
        resumeReminders(now: now)
    }

    /// Schedules every reminder still to come; scheduling replaces by id, so calling it again is safe.
    func resumeReminders(now: Date = Date()) {
        for tasks in days.values { for task in tasks { reschedule(task, now: now) } }
    }

    /// Takes every notification of the tab back from the system and leaves `remindAt` in the file.
    func withdrawReminders() { reminders.removeAll() }

    // MARK: - Opening from a reminder

    /// Shows the task's day with the task highlighted; false when the task is gone.
    func open(reminderFor id: String) -> Bool {
        reload()
        guard let (day, _) = Self.locate(id, in: days) else { return false }
        shownDay = day
        highlighted = id
        return true
    }

    func clearHighlight() { highlighted = nil }

    // MARK: - The file

    /// `{"days": {"2026-10-27": [{"id", "text", "done", "remindAt"}]}}`, each
    /// day's tasks in display order. `id` and `done` may be missing in a task
    /// written by hand; `remindAt` is ISO 8601 with an offset, present only
    /// while a reminder is set.
    private struct FileTask: Codable {
        var id: String?
        var text: String
        var done: Bool?
        var remindAt: String?
    }

    private struct FileRoot: Codable {
        var days: [String: [FileTask]]

        init(days: [String: [FileTask]]) { self.days = days }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            days = try container.decodeIfPresent([String: [FileTask]].self, forKey: .days) ?? [:]
        }

        private enum CodingKeys: String, CodingKey { case days }
    }

    private struct Unreadable: Error {}

    private func formatter(fractional: Bool = false) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        formatter.timeZone = calendar.timeZone
        return formatter
    }

    /// Re-read on every visit to the tab: the file is edited from outside the app.
    func reload() {
        guard let data = try? Data(contentsOf: file) else {
            // No file is an honest empty history, and writing one is safe; one that exists but
            // cannot be read is not, and stays as it is.
            guard !FileManager.default.fileExists(atPath: file.path) else {
                fileBroken = true
                NSLog("Cyclop: todo.json cannot be read")
                return
            }
            days = [:]
            fileBroken = false
            lastData = nil
            return
        }
        lastData = data
        do {
            days = try parse(data)
            fileBroken = false
        } catch {
            // Keep what is on screen and say so; silence is what turns a stray comma into a lost file.
            fileBroken = true
            NSLog("Cyclop: todo.json is not readable: \(error.localizedDescription)")
        }
    }

    private func parse(_ data: Data) throws -> [TodoDay: [TodoTask]] {
        let root = try JSONDecoder().decode(FileRoot.self, from: data)
        let format = formatter()
        let fractionalFormat = formatter(fractional: true)
        var result: [TodoDay: [TodoTask]] = [:]
        var seenDays = Set<TodoDay>()
        for (key, fileTasks) in root.days {
            // "2026-10-5" and "2026-10-05" are one day: merging them silently would drop a list.
            guard let day = TodoDay(key: key), result[day] == nil, !seenDays.contains(day) else { throw Unreadable() }
            seenDays.insert(day)
            // A task written by hand without an id takes the id the same text held on this day
            // before, so a row on screen stays addressable across a reload.
            var spare = (days[day] ?? []).map { ($0.id, $0.text) }
            let claimed = Set(fileTasks.compactMap(\.id))
            spare.removeAll { claimed.contains($0.0) }
            var tasks: [TodoTask] = []
            for fileTask in fileTasks {
                var remindAt: Date?
                if let raw = fileTask.remindAt {
                    guard let parsed = format.date(from: raw) ?? fractionalFormat.date(from: raw) else { throw Unreadable() }
                    remindAt = parsed
                }
                var id = fileTask.id
                if id == nil, let at = spare.firstIndex(where: { $0.1 == fileTask.text }) {
                    id = spare.remove(at: at).0
                }
                tasks.append(TodoTask(
                    id: id ?? UUID().uuidString,
                    text: fileTask.text,
                    done: fileTask.done ?? false,
                    remindAt: remindAt
                ))
            }
            if !tasks.isEmpty { result[day] = tasks }
        }
        return result
    }

    /// Pretty-printed with unescaped slashes, like `snippets.json`. A day with no
    /// tasks is not written, and a reminder already past has rung and is dropped.
    private func persist(now: Date) {
        guard !fileBroken else { return }
        let format = formatter()
        var written: [String: [FileTask]] = [:]
        var kept: [TodoDay: [TodoTask]] = [:]
        for (day, tasks) in days where !tasks.isEmpty {
            let tasks = tasks.map { task -> TodoTask in
                var task = task
                if let at = task.remindAt, at <= now { task.remindAt = nil }
                return task
            }
            kept[day] = tasks
            written[day.key] = tasks.map {
                FileTask(id: $0.id, text: $0.text, done: $0.done, remindAt: $0.remindAt.map(format.string(from:)))
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        do {
            let data = try encoder.encode(FileRoot(days: written))
            try data.write(to: file, options: .atomic)
            lastData = data
            days = kept
        } catch {
            NSLog("Cyclop: cannot write todo.json: \(error.localizedDescription)")
        }
    }

    /// Selecting a file that is not on disk is a silent no-op for Finder, so only an existing one is shown.
    func reveal() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }
}
