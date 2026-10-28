import SwiftUI

/// A day's tasks under a one-line field, with arrows to step through the days.
struct TodoPane: View {
    @ObservedObject var todo: TodoStore
    @ObservedObject var privacy: PrivacyMode
    /// Whether the panel holds the keyboard, so the field can follow it.
    @Binding var wantsKeyboard: Bool

    @FocusState private var fieldFocused: Bool
    /// The field's text lives here, not in the store: a keystroke must not repaint the header.
    @State private var draft = ""
    /// What the reminder card is open for; nil while it is closed.
    @State private var chooser: ReminderTarget?

    enum ReminderTarget: Equatable {
        case field
        case task(String)
    }

    var body: some View {
        VStack(spacing: 6) {
            dayRow
            field
            if todo.fileBroken { brokenNotice }
            list
        }
        .padding(.top, 2)
        // The card is drawn inside the panel rather than as a popover window: the pointer on it is
        // already on the panel, and it types through the panel's own keyboard (docs/architecture.md).
        .overlay {
            if let target = chooser {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.4)
                        .contentShape(Rectangle())
                        .onTapGesture { chooser = nil }
                    ReminderChooser(todo: todo, target: target, wantsKeyboard: $wantsKeyboard) { chooser = nil }
                        .padding(.top, 20)
                }
                .transition(.opacity)
            }
        }
        .animation(Theme.contentAnimation, value: chooser)
        .onExitCommand { chooser = nil }
        .onAppear { if wantsKeyboard { fieldFocused = true } }
        // The field's text goes with the pane, and so does the reminder that waited for its task.
        .onDisappear { todo.dropDraftReminder() }
        .onChange(of: wantsKeyboard) { _, wants in
            if chooser == nil { fieldFocused = wants }
        }
        .onChange(of: chooser) { _, now in
            if now == nil, wantsKeyboard { fieldFocused = true }
        }
        // The task opened from a reminder is marked for a moment.
        .task(id: todo.highlighted) {
            guard todo.highlighted != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            todo.clearHighlight()
        }
    }

    // MARK: - Days

    private var dayRow: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", enabled: todo.canGoBack) { todo.goBack() }
            Text(dayLabel)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity)
            arrow("chevron.right", enabled: todo.canGoForward()) { todo.goForward() }
        }
        .frame(height: 16)
    }

    private func arrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(enabled ? Theme.secondary : Theme.tertiary.opacity(0.5))
                .frame(width: 26, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.default)
        .disabled(!enabled)
    }

    private var dayLabel: String {
        switch todo.shownDayLabel(locale: Locale(identifier: appLanguage)) {
        case .today: return localized("Today")
        case .yesterday: return localized("Yesterday")
        case .date(let text): return text
        }
    }

    // MARK: - Field

    private var field: some View {
        HStack(spacing: 8) {
            TextField(localized("Add a task"), text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.white)
                .tint(Theme.secondary)
                .focused($fieldFocused)
                .onSubmit { commit() }
                .onKeyPress(.escape) {
                    draft = ""
                    todo.dropDraftReminder()
                    return .handled
                }
                // Clearing the field drops the reminder that waited for its task.
                .onChange(of: draft) { _, text in
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { todo.dropDraftReminder() }
                }
            if !draftIsBlank { returnHint }
            fieldBell
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Theme.surface)
        )
        .contentShape(Rectangle())
        .onTapGesture { fieldFocused = true }
    }

    private var draftIsBlank: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Says that Return is what adds the task, and adds it on a click too.
    private var returnHint: some View {
        Button { commit() } label: {
            HStack(spacing: 3) {
                Text("Add")
                    .font(.system(size: 9, weight: .medium))
                Image(systemName: "return")
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(Theme.secondary)
        }
        .buttonStyle(.plain)
        .pointerStyle(.default)
    }

    /// Lit with its time while a reminder waits for the task the field will add.
    private var fieldBell: some View {
        Button { chooser = chooser == .field ? nil : .field } label: {
            if let at = todo.draftRemindAt {
                ReminderBadge(at: at)
            } else {
                Image(systemName: "bell")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.secondary)
            }
        }
        .buttonStyle(.plain)
        .pointerStyle(.default)
        .help(localized(todo.draftRemindAt == nil ? "Remind me" : "Change the reminder"))
    }

    /// The text stays in the field when the file is broken and nothing was written.
    private func commit() {
        let blank = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if todo.add(draft) || blank { draft = "" }
    }

    /// The refusal to write over a broken file is only honest if it is said out loud.
    private var brokenNotice: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.yellow.opacity(0.85))
            Text("todo.json is broken — click to open; nothing is overwritten")
                .font(.system(size: 10))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { todo.reveal() }
    }

    // MARK: - List

    @ViewBuilder
    private var list: some View {
        if todo.tasks.isEmpty {
            Image(systemName: "checklist")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(Theme.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 3) {
                    ForEach(todo.tasks) { task in
                        TodoRow(
                            task: task,
                            todo: todo,
                            privacy: privacy,
                            wantsKeyboard: $wantsKeyboard,
                            onBell: { chooser = .task($0.id) }
                        )
                    }
                }
                .animation(Theme.contentAnimation, value: todo.tasks)
                .padding(.bottom, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct TodoRow: View {
    let task: TodoTask
    @ObservedObject var todo: TodoStore
    @ObservedObject var privacy: PrivacyMode
    /// Editing needs the keyboard, and the panel only takes it when asked.
    @Binding var wantsKeyboard: Bool
    /// Opens the pane's reminder card for this task.
    let onBell: (TodoTask) -> Void

    @State private var hovering = false
    /// Moves on when the reminder rings, so the bell and the time leave the row from an open panel too.
    @State private var now = Date()
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var rowID: String { "todo.\(task.id)" }
    private var pending: Bool { todo.isPending(task, now: now) }
    /// A covered row cannot be edited until it is revealed.
    private var hidden: Bool { privacy.hides(.todo, rowID) }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button { todo.toggle(task) } label: {
                Image(systemName: task.done ? "checkmark.square.fill" : "square")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(task.done ? Theme.secondary : Theme.tertiary)
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.plain)
            .pointerStyle(.default)

            if editing {
                TextField("", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .tint(Theme.secondary)
                    .focused($focused)
                    .onSubmit { commit() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { onBell(task) } label: {
                    Image(systemName: pending ? "bell.fill" : "bell")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .frame(height: 14)
                }
                .buttonStyle(.plain)
                .pointerStyle(.default)
                .help(localized("Remind me"))
            } else {
                SpoilerText(
                    text: task.text,
                    hidden: hidden,
                    color: task.done ? Theme.tertiary : .white,
                    seed: UInt64(bitPattern: Int64(task.id.hashValue)),
                    wraps: true
                )
                .strikethrough(task.done && !hidden)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if pending, !editing, let at = task.remindAt {
                Button { onBell(task) } label: { ReminderBadge(at: at) }
                    .buttonStyle(.plain)
                    .pointerStyle(.default)
                    .help(localized("Change the reminder"))
            }

            // Only under the pointer: a column of crosses would compete with the tasks for a glance.
            if hovering, !editing {
                if !pending, !task.done {
                    Button { onBell(task) } label: {
                        Image(systemName: "bell")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                            .frame(height: 14)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.default)
                    .help(localized("Remind me"))
                }
                if privacy.covers(.todo) {
                    RevealEye(hidden: hidden) { privacy.toggle(rowID) }
                }
                Button { todo.delete(task) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .frame(height: 14)
                }
                .buttonStyle(.plain)
                .pointerStyle(.default)
                .help(localized("Delete"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(editing || hovering ? Theme.surfaceHover : Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(todo.highlighted == task.id ? 0.9 : 0), lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.contentAnimation, value: todo.highlighted)
        // Redrawn at the moment the reminder rings.
        .task(id: task.remindAt) {
            now = Date()
            guard let at = task.remindAt, at > now else { return }
            try? await Task.sleep(for: .seconds(at.timeIntervalSince(now) + 0.1))
            now = Date()
        }
        .onTapGesture(count: 2) { beginEditing() }
        .animation(Theme.contentAnimation, value: hovering)
        .animation(Theme.contentAnimation, value: editing)
        .onExitCommand { cancel() }
        // Losing the focus saves: clicking away from a row just edited is not a way of throwing the edit out.
        .onChange(of: focused) { _, isFocused in
            if editing, !isFocused { commit() }
        }
        // The panel folds by itself when the pointer leaves, and the row goes with it.
        .onDisappear { if editing { commit() } }
    }

    private func beginEditing() {
        guard !hidden else { return }
        draft = task.text
        editing = true
        focused = true
        wantsKeyboard = true
    }

    private func cancel() {
        editing = false
        focused = false
    }

    private func commit() {
        guard editing else { return }
        todo.edit(task, text: draft)
        // A refused write keeps the edit on screen rather than dropping it.
        if todo.fileBroken { return }
        editing = false
        focused = false
    }
}

/// A reminder still to come: the bell and its time, with the weekday when it is not today.
private struct ReminderBadge: View {
    let at: Date

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "bell.fill")
                .font(.system(size: 8, weight: .semibold))
            Text(at, format: Calendar.current.isDateInToday(at)
                ? .dateTime.hour().minute()
                : .dateTime.weekday(.abbreviated).hour().minute())
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 6)
        .frame(height: 15)
        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
    }
}

/// The card under the bell: a reminder in so many minutes (In «Через») or at a time of day (At «В»).
private struct ReminderChooser: View {
    @ObservedObject var todo: TodoStore
    let target: TodoPane.ReminderTarget
    @Binding var wantsKeyboard: Bool
    let close: () -> Void

    private enum Mode: Hashable { case after, at }

    @State private var mode = Mode.after
    @State private var minutes = ""
    @State private var time = Self.nextHour()
    @FocusState private var minutesFocused: Bool

    private static func nextHour() -> Date {
        let calendar = Calendar.current
        let hour = calendar.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        return calendar.date(bySetting: .minute, value: 0, of: hour) ?? hour
    }

    /// The reminder this card would replace, if one is still to come.
    private var current: Date? {
        switch target {
        case .field: return todo.draftRemindAt
        case .task(let id):
            guard let task = todo.task(withID: id), todo.isPending(task) else { return nil }
            return task.remindAt
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if todo.notificationsRefused {
                refused
            } else {
                NotchSegmented(
                    selection: $mode,
                    options: [.after, .at],
                    label: { $0 == .after ? localized("In") : localized("At") }
                )
                switch mode {
                case .after: afterControls
                case .at: atControls
                }
                if let current {
                    HStack(spacing: 6) {
                        Text(current, format: .dateTime.hour().minute())
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.secondary)
                        Spacer(minLength: 0)
                        Button(localized("Remove")) { remove() }
                            .buttonStyle(.plain)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.secondary)
                            .pointerStyle(.default)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 236)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(white: 0.13))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
        )
        .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
        // The permission may have been revoked since the last time.
        .task { await todo.checkNotifications() }
        // The panel types through its own keyboard: the minutes field takes the caret at once.
        .onAppear {
            wantsKeyboard = true
            // An existing reminder is shown as its time of day, ready to be moved.
            if let current {
                mode = .at
                time = current
            } else {
                minutesFocused = true
            }
        }
    }

    private var afterControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach([15, 30, 60, 120], id: \.self) { value in
                    Button { choose(.after(minutes: value)) } label: {
                        Text(value < 60 ? localized("%d min", value) : localized("%d h", value / 60))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.surfaceHover))
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.default)
                }
            }
            HStack(spacing: 6) {
                TextField(localized("Minutes"), text: $minutes)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.white)
                    .tint(Theme.secondary)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.surface))
                    .focused($minutesFocused)
                    .onSubmit { chooseMinutes() }
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }
                setButton { chooseMinutes() }
                    .disabled(!(Int(minutes.trimmingCharacters(in: .whitespaces)).map(ReminderChoice.minutesRange.contains) ?? false))
            }
        }
    }

    private var atControls: some View {
        HStack(spacing: 8) {
            DatePicker("", selection: $time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.stepperField)
                .labelsHidden()
            Spacer(minLength: 0)
            setButton {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
                choose(.at(hour: parts.hour ?? 0, minute: parts.minute ?? 0))
            }
        }
    }

    private func setButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(localized("Set"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.opacity(0.8)))
        }
        .buttonStyle(.plain)
        .pointerStyle(.default)
    }

    /// Nothing is set, and the way out is the Notifications pane of System Settings.
    private var refused: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notifications are off")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
            Button {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Text("Open Notifications Settings")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.secondary)
            }
            .buttonStyle(.plain)
            .pointerStyle(.default)
        }
    }

    private func chooseMinutes() {
        guard let value = Int(minutes.trimmingCharacters(in: .whitespaces)), ReminderChoice.minutesRange.contains(value) else { return }
        choose(.after(minutes: value))
    }

    private func choose(_ choice: ReminderChoice) {
        Task {
            let set: Bool
            switch target {
            case .field:
                set = await todo.chooseDraftReminder(choice)
            case .task(let id):
                guard let task = todo.task(withID: id) else { return close() }
                set = await todo.setReminder(task, choice)
            }
            if set { close() }
        }
    }

    private func remove() {
        switch target {
        case .field: todo.dropDraftReminder()
        case .task(let id): if let task = todo.task(withID: id) { todo.removeReminder(task) }
        }
        close()
    }
}
