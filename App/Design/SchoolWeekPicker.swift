import SwiftUI
import DiaryCore

/// Seven equal touch targets. The lens follows a drag locally, without changing the list until release.
struct SchoolWeekPicker: View {
    let vm: AppViewModel
    let selection: CalendarDay
    var showsProgress = false
    var onCalendar: (() -> Void)? = nil
    let select: (CalendarDay) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var position: CGFloat?
    @Namespace private var lens

    private var week: [CalendarDay] { selection.week }
    private var title: String {
        let month = DiaryDates.moscowCalendar.standaloneMonthSymbols[selection.month - 1]
        return "\(month.capitalized) \(selection.year)"
    }

    var body: some View {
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

            GeometryReader { geo in
                let width = max(1, geo.size.width / 7)
                let center = CGFloat(selection.isoWeekday - 1) * width
                let x = min(width * 6, max(0, (position ?? (center + width / 2)) - width / 2))
                let active = Int((x / width).rounded())
                let stretch = abs(x / width - CGFloat(active)) * 0.30
                ZStack(alignment: .leading) {
                    GlassControlGroup(spacing: 0) {
                        Color.clear
                            .frame(width: max(1, width - 4), height: 61)
                            .floatingGlassCapsule(tint: .accentColor, interactive: true)
                            .adaptiveGlassID("day", in: lens)
                            .scaleEffect(x: !reduceMotion && position != nil ? 1.08 + stretch : 1,
                                         y: !reduceMotion && position != nil ? 1.07 - stretch * 0.3 : 1)
                    }
                    .offset(x: x + 2)
                    .animation(reduceMotion || position != nil ? nil : .snappy(duration: 0.24), value: x)
                    .accessibilityHidden(true)

                    HStack(spacing: 0) {
                        ForEach(Array(week.enumerated()), id: \.offset) { index, day in
                            dayButton(day, active: index == active)
                                .frame(width: width)
                        }
                    }
                }
                .frame(height: 66)
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 6).updating($position) { value, state, _ in
                    if abs(value.translation.width) > abs(value.translation.height) { state = value.location.x }
                }.onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    choose(week[max(0, min(6, Int(value.location.x / width)))])
                })
                .onChange(of: active) { _, _ in
                    if position != nil { vm.haptics.trigger(.sliderDetent) }
                }
            }
            .frame(height: 66)
            .padding(.horizontal, 8)
        }
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func dayButton(_ day: CalendarDay, active: Bool) -> some View {
        let plan = vm.plan(on: day)
        let hasGrades = vm.calendar?.days[day]?.items.contains { !$0.estimates.isEmpty } ?? false
        let isToday = day == vm.today
        let detail = plan.map { "Выполнено \($0.completedCount) из \($0.totalCount)" } ?? "Без заданий"
        return Button { choose(day) } label: {
            VStack(spacing: 2) {
                Text(day.ruWeekdayShort)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(active ? Color.white : .secondary)
                Text("\(day.day)")
                    .font(.system(size: 18, weight: isToday || active ? .bold : .medium, design: .rounded))
                    .foregroundStyle(active ? .white : (isToday ? Color.accentColor : .primary))
                HStack(spacing: 3) {
                    if let plan {
                        if plan.remainingCount == 0 {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                                .foregroundStyle(active ? Color.white : .green)
                        } else if showsProgress {
                            Text("\(plan.remainingCount)").font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(active ? Color.white : Color.accentColor)
                        } else {
                            Circle().fill(active ? .white : Color.accentColor).frame(width: 5, height: 5)
                        }
                    }
                    if hasGrades && !showsProgress {
                        Circle().fill(active ? Color.white : .green).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 10)
            }
            .frame(maxWidth: .infinity, minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!vm.selectableDates.contains(day))
        .accessibilityLabel("\(isToday ? "Сегодня, " : "")\(day.ruWeekdayName), \(day.ruShortDateTitle)")
        .accessibilityValue("\(detail)\(hasGrades ? ", есть оценки" : "")")
        .accessibilityAddTraits(day == selection ? .isSelected : [])
        .accessibilityIdentifier("schoolDay.\(day.isoWeekday)")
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
        if position == nil { vm.haptics.trigger(.navigation) }
        select(day)
    }
}
