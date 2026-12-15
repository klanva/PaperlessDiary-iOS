import SwiftUI
import DiaryCore

/// Seven equal touch targets. The lens follows a drag locally, without changing the list until release.
struct SchoolWeekPicker: View {
    let vm: AppViewModel
    let selection: CalendarDay
    var highlightsWholeWeek = false
    var homeworkShortcut: CalendarDay? = nil
    var onCalendar: (() -> Void)? = nil
    let select: (CalendarDay) -> Void

    private var dateTitle: String {
        if selection.year == vm.today.year { return selection.ruShortDateTitle }
        let month = DiaryDates.moscowCalendar.shortMonthSymbols[selection.month - 1]
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return "\(selection.day) \(month) \(selection.year)"
    }

    private var weekSpanLabel: String {
        let week = selection.week
        guard let first = week.first, let last = week.last else { return "" }
        if first.month == last.month {
            let shortMonth = DiaryDates.moscowCalendar.shortMonthSymbols[last.month - 1]
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return "\(first.day)–\(last.day)\u{00A0}\(shortMonth)"
        }
        let m1 = DiaryDates.moscowCalendar.shortMonthSymbols[first.month - 1]
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let m2 = DiaryDates.moscowCalendar.shortMonthSymbols[last.month - 1]
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return "\(first.day)\u{00A0}\(m1) – \(last.day)\u{00A0}\(m2)"
    }

    var body: some View {
        let range = vm.selectableDates
        let completed = vm.selectedStudent.map { vm.preferences.completedKeys(for: $0.educationId) } ?? []
        let days = selection.week.map { day in
            let plan = vm.calendar?.plan[day]
            let count = plan?.tasks.lazy.filter { !completed.contains($0.id) }.count
            return WeekDay(date: day, today: day == vm.today, enabled: range.contains(day),
                           remaining: count, total: plan?.totalCount ?? 0,
                           label: day.ruWeekdayShort, spokenDate: "\(day.ruWeekdayName), \(day.ruShortDateTitle)")
        }
        let showTodayButton = highlightsWholeWeek
            ? selection.weekStart != vm.today.weekStart
            : selection != vm.today
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if let onCalendar {
                    Button(action: onCalendar) {
                        HStack(spacing: 5) {
                            Text(highlightsWholeWeek ? weekSpanLabel : dateTitle)
                                .foregroundStyle(.primary)
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(highlightsWholeWeek ? weekSpanLabel : "\(selection.ruWeekdayName), \(dateTitle)")
                    .accessibilityHint("Выбрать дату в календаре")
                    .accessibilityIdentifier("diary.calendar")
                } else {
                    Text(dateTitle)
                        .foregroundStyle(.primary)
                }

                Spacer(minLength: 4)

                if showTodayButton {
                    shortcut(highlightsWholeWeek ? "Эта неделя" : "Сегодня", to: vm.today)
                } else if let due = homeworkShortcut, range.contains(due), !highlightsWholeWeek {
                    let name = due == vm.today.addingDays(1) ? "На завтра" : "На \(due.ruWeekdayShort.lowercased()), \(due.day)"
                    shortcut(name, to: due)
                        .accessibilityLabel("Задания на \(due.ruShortDateTitle)")
                        .accessibilityIdentifier("diary.prepare")
                }

                HStack(spacing: 2) {
                    weekButton(-7)
                    weekButton(7)
                }
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.leading, 18)
            .padding(.trailing, 10)

            if !highlightsWholeWeek {
                WeekLens(days: days, selection: selection, theme: vm.preferences.accentTheme,
                         select: select, haptics: vm.haptics)
                    .frame(height: 58)
                    .padding(.horizontal, 10)
            }
        }
        .padding(.bottom, highlightsWholeWeek ? 0 : 6)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func shortcut(_ title: String, to day: CalendarDay) -> some View {
        Button { choose(day) } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    private func weekButton(_ delta: Int) -> some View {
        let requested = selection.addingDays(delta)
        let range = vm.selectableDates
        let target = min(range.upperBound, max(requested, range.lowerBound))
        let enabled = target.weekStart == requested.weekStart
        return Button { choose(target) } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(enabled ? Color.secondary : Color(.quaternaryLabel))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(delta < 0 ? "Предыдущая неделя" : "Следующая неделя")
    }

    private func choose(_ day: CalendarDay) {
        guard day != selection, vm.selectableDates.contains(day) else { return }
        vm.haptics.trigger(.navigation)
        select(day)
    }
}

private struct WeekDay: Equatable {
    let date: CalendarDay
    let today: Bool
    let enabled: Bool
    let remaining: Int?
    let total: Int
    let label: String
    let spokenDate: String
}

/// Only the lens observes the continuous drag. The calendar and homework are already projected.
private struct WeekLens: View {
    let days: [WeekDay]
    let selection: CalendarDay
    let theme: DiaryAccentTheme
    let select: (CalendarDay) -> Void
    let haptics: HapticsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var position: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width / 7)
            let selected = days.firstIndex { $0.date == selection } ?? 0
            let first = days.firstIndex(where: \.enabled) ?? selected
            let last = days.lastIndex(where: \.enabled) ?? selected
            let offset = min(CGFloat(last), max(CGFloat(first), position.map { $0 / width - 0.5 } ?? CGFloat(selected)))
            let active = Int(offset.rounded())
            let stretch = abs(offset - CGFloat(active)) * 0.30
            let lifted = !reduceMotion && position != nil
            let frame = LensFrame(width: width, offset: offset, stretch: stretch, lifted: lifted,
                                  dragging: position != nil, reduceMotion: reduceMotion)
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(days.indices, id: \.self) { index in
                        dayButton(days[index], index: index)
                            .frame(width: width)
                    }
                }
                Group {
                    Color.clear
                        .frame(width: frame.diameter, height: 54)
                        .floatingGlassCapsule(tint: theme.color, interactive: true)
                        .modifier(frame)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    // Clip the selected ink to the moving glass, including halfway between days.
                    HStack(spacing: 0) {
                        ForEach(days.indices, id: \.self) { index in
                            DayLabel(day: days[index], theme: theme, highlighted: true)
                                .equatable().frame(width: width)
                        }
                    }
                    .mask(alignment: .leading) {
                        Capsule().frame(width: frame.diameter, height: 54).modifier(frame)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .frame(height: 58)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 6).updating($position) { value, state, _ in
                if abs(value.translation.width) > abs(value.translation.height) { state = value.location.x }
            }.onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let day = days[max(first, min(last, Int(value.location.x / width)))]
                if day.enabled && day.date != selection { select(day.date) }
            })
            .onChange(of: active) { _, _ in
                if position != nil && days[active].enabled { haptics.trigger(.sliderDetent) }
            }
        }
    }

    private func dayButton(_ day: WeekDay, index: Int) -> some View {
        let detail = day.remaining.map { "Выполнено \(day.total - $0) из \(day.total)" } ?? "Без заданий"
        return Button {
            guard day.date != selection, position == nil else { return }
            haptics.trigger(.navigation)
            select(day.date)
        } label: {
            DayLabel(day: day, theme: theme, highlighted: false)
                .equatable().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!day.enabled)
        .accessibilityLabel("\(day.today ? "Сегодня, " : "")\(day.spokenDate)")
        .accessibilityValue(detail)
        .accessibilityAddTraits(day.date == selection ? .isSelected : [])
        .accessibilityIdentifier("schoolDay.\(index + 1)")
    }
}

private struct LensFrame: ViewModifier {
    let width: CGFloat
    let offset: CGFloat
    let stretch: CGFloat
    let lifted: Bool
    let dragging: Bool
    let reduceMotion: Bool

    var diameter: CGFloat { max(1, width - 6) }

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: lifted ? 1.08 + stretch : 1, y: lifted ? 1.07 - stretch * 0.3 : 1)
            .offset(x: offset * width + 3)
            .animation(reduceMotion || dragging ? nil : .snappy(duration: 0.24), value: offset)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: lifted)
    }
}

private struct DayLabel: View, Equatable {
    let day: WeekDay
    let theme: DiaryAccentTheme
    let highlighted: Bool

    var body: some View {
        let ink: Color = theme == .mint || theme == .orange ? .black : .white
        VStack(spacing: 2) {
            Text(day.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(highlighted ? ink.opacity(0.84) : .secondary)

            Text("\(day.date.day)")
                .font(.system(size: 17, weight: day.today || highlighted ? .bold : .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(highlighted ? ink : (day.today ? theme.color : .primary))
                .frame(width: 28, height: 24)
        }
        .frame(maxWidth: .infinity, minHeight: 54)
    }
}

struct SchoolDateSheet: View {
    let bounds: ClosedRange<CalendarDay>
    let select: (CalendarDay) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(selection: CalendarDay, bounds: ClosedRange<CalendarDay>, select: @escaping (CalendarDay) -> Void) {
        self.bounds = bounds
        self.select = select
        _date = State(initialValue: selection.toDate())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Выберите дату", selection: $date,
                           in: bounds.lowerBound.toDate(hour: 0)...bounds.upperBound.toDate(hour: 23, minute: 59),
                           displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.calendar, DiaryDates.moscowCalendar)
                    .environment(\.timeZone, DiaryDates.moscowTimeZone)
                    .padding(.horizontal)
            }
            .navigationTitle("Календарь")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { select(CalendarDay(date: date)); dismiss() }
                }
            }
        }
        .adaptiveSheetChrome(detents: [.height(456), .large])
    }
}
