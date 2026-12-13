import SwiftUI
import DiaryCore

/// Seven equal touch targets. The lens follows a drag locally, without changing the list until release.
struct SchoolWeekPicker: View {
    let vm: AppViewModel
    let selection: CalendarDay
    var showsProgress = false
    var highlightsWholeWeek = false
    var onCalendar: (() -> Void)? = nil
    let select: (CalendarDay) -> Void
    private var title: String {
        let month = DiaryDates.moscowCalendar.standaloneMonthSymbols[selection.month - 1]
        return "\(month.capitalized) \(selection.year)"
    }

    var body: some View {
        let range = vm.selectableDates
        let completed = vm.selectedStudent.map { vm.preferences.completedKeys(for: $0.educationId) } ?? []
        let days = selection.week.map { day in
            let plan = vm.calendar?.plan[day]
            let count = plan?.tasks.lazy.filter { !completed.contains($0.id) }.count
            let grades = vm.calendar?.days[day]?.items.contains { !$0.estimates.isEmpty } ?? false
            return WeekDay(date: day, today: day == vm.today, enabled: range.contains(day),
                           remaining: count, total: plan?.totalCount ?? 0, hasGrades: grades,
                           label: day.ruWeekdayShort, spokenDate: "\(day.ruWeekdayName), \(day.ruShortDateTitle)")
        }
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                if let onCalendar {
                    Button(action: onCalendar) {
                        HStack(spacing: 4) {
                            Text(title)
                            Image(systemName: "chevron.down").font(.caption2.bold())
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityHint("Выбрать дату в календаре")
                    .accessibilityIdentifier("diary.calendar")
                } else {
                    Text(title).foregroundStyle(.primary)
                }
                Spacer(minLength: 4)
                if selection != vm.today {
                    Button("Сегодня") { choose(vm.today) }
                        .frame(minHeight: 44)
                }
                weekButton(-7)
                weekButton(7)
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.leading, 18)
            .padding(.trailing, 4)

            WeekLens(days: days, selection: selection, showsProgress: showsProgress,
                     highlightsWholeWeek: highlightsWholeWeek,
                     theme: vm.preferences.accentTheme, select: select, haptics: vm.haptics)
                .frame(height: 68)
                .padding(.horizontal, 8)
        }
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func weekButton(_ delta: Int) -> some View {
        let target = selection.addingDays(delta)
        return Button { choose(target) } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right").frame(width: 44, height: 44)
        }
        .disabled(!vm.selectableDates.contains(target))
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
    let hasGrades: Bool
    let label: String
    let spokenDate: String
}

/// Only the lens observes the continuous drag. The calendar and homework are already projected.
private struct WeekLens: View {
    let days: [WeekDay]
    let selection: CalendarDay
    let showsProgress: Bool
    let highlightsWholeWeek: Bool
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
            let showSinglePill = !highlightsWholeWeek || position != nil
            let frame = LensFrame(width: width, offset: offset, stretch: stretch, lifted: lifted,
                                  dragging: position != nil, reduceMotion: reduceMotion)
            ZStack(alignment: .leading) {
                if !showSinglePill {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(theme.color.opacity(0.11))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(theme.color.opacity(0.24), lineWidth: 1)
                        }
                        .frame(height: 64)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                HStack(spacing: 0) {
                    ForEach(days.indices, id: \.self) { index in
                        dayButton(days[index], index: index)
                            .frame(width: width)
                    }
                }
                if showSinglePill {
                    Color.clear
                        .frame(width: frame.diameter, height: 63)
                        .floatingGlassCapsule(tint: theme.color, interactive: true)
                        .modifier(frame)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    // Clip the selected ink to the moving glass, including halfway between days.
                    HStack(spacing: 0) {
                        ForEach(days.indices, id: \.self) { index in
                            DayLabel(day: days[index], showsProgress: showsProgress, theme: theme, highlighted: true)
                                .equatable().frame(width: width)
                        }
                    }
                    .mask(alignment: .leading) {
                        Capsule().frame(width: frame.diameter, height: 63).modifier(frame)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .frame(height: 68)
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
            guard (day.date != selection || highlightsWholeWeek), position == nil else { return }
            haptics.trigger(.navigation)
            select(day.date)
        } label: {
            DayLabel(day: day, showsProgress: showsProgress, theme: theme, highlighted: false)
                .equatable().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!day.enabled)
        .accessibilityLabel("\(day.today ? "Сегодня, " : "")\(day.spokenDate)")
        .accessibilityValue("\(detail)\(day.hasGrades ? ", есть оценки" : "")")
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

    var diameter: CGFloat { max(1, width - 4) }

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: lifted ? 1.08 + stretch : 1, y: lifted ? 1.07 - stretch * 0.3 : 1)
            .offset(x: offset * width + 2)
            .animation(reduceMotion || dragging ? nil : .snappy(duration: 0.24), value: offset)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: lifted)
    }
}

private struct DayLabel: View, Equatable {
    let day: WeekDay
    let showsProgress: Bool
    let theme: DiaryAccentTheme
    let highlighted: Bool

    var body: some View {
        let ink: Color = theme == .mint || theme == .orange ? .black : .white
        VStack(spacing: 2) {
            Text(day.label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(highlighted ? ink : .secondary)
            Text("\(day.date.day)")
                .font(.system(size: 18, weight: day.today || highlighted ? .bold : .medium, design: .rounded))
                .foregroundStyle(highlighted ? ink : (day.today ? theme.color : .primary))
            HStack(spacing: 3) {
                if let remaining = day.remaining {
                    if remaining == 0 {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(highlighted ? ink : .green)
                    } else if showsProgress {
                        Text("\(remaining)").font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(highlighted ? ink : theme.color)
                    } else {
                        Circle().fill(highlighted ? ink : theme.color).frame(width: 5, height: 5)
                    }
                }
                if day.hasGrades && !showsProgress {
                    RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                        .fill(highlighted ? ink.opacity(0.92) : .green)
                        .frame(width: 4.5, height: 4.5)
                        .rotationEffect(.degrees(45))
                }
            }
            .frame(height: 11)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
    }
}
