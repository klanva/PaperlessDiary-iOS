import SwiftUI
import DiaryCore

private struct PlannerSubjectChip: Identifiable {
    let subject: String
    let totalCount: Int
    let completedCount: Int
    var id: String { subject }
    var isDone: Bool { totalCount > 0 && completedCount == totalCount }
}

/// Compact weekly homework overview rendered inside DiaryTabView when `Неделя` mode is active.
/// Displays a 5-segment weekly bar plus all school days of the week on a single screen.
struct DiaryWeekOverviewView: View {
    let vm: AppViewModel
    let referenceDay: CalendarDay
    let onSelectDay: (CalendarDay) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.24) }

    var body: some View {
        let summaries = referenceDay.week.compactMap { vm.plan(on: $0) }
        List {
            if summaries.isEmpty {
                if vm.calendar?.days[referenceDay] != nil {
                    ContentUnavailableView {
                        Label("Заданий нет", systemImage: "checkmark.circle")
                    } description: {
                        Text("На этой неделе заданий нет.")
                    } actions: {
                        if let next = vm.nextSchoolDay(after: referenceDay) {
                            Button("К \(next.ruShortDateTitle)") { onSelectDay(next) }
                                .adaptiveGlassButton()
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    weekOverviewCard(summaries)
                }

                Section("По дням") {
                    ForEach(summaries) { summary in
                        weekDayOverviewRow(summary)
                    }
                }
            }
        }
        .id("week-\(referenceDay.weekStart.isoString)")
        .listStyle(.insetGrouped)
        .contentMargins(.top, 6, for: .scrollContent)
        .adaptiveSoftScrollEdge()
        .refreshable { await vm.refreshAll() }
    }

    private func weekOverviewCard(_ summaries: [PlannerDaySummary]) -> some View {
        let total = summaries.reduce(0) { $0 + $1.totalCount }
        let completed = summaries.reduce(0) { $0 + $1.completedCount }
        let remaining = max(0, total - completed)
        let allDone = total > 0 && remaining == 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("На эту неделю")
                        .font(.headline)
                    Text(allDone ? "Все задания недели выполнены" : "Выполнено \(completed) из \(total)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    if allDone {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.bold))
                    }
                    Text(allDone ? "Готово" : "Осталось \(remaining)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .contentTransition(.numericText())
                }
                .foregroundStyle(allDone ? Color.green : Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background((allDone ? Color.green : Color.accentColor).opacity(0.12), in: Capsule())
            }

            HStack(spacing: 5) {
                ForEach(summaries) { summary in
                    let frac = CGFloat(summary.completedCount) / CGFloat(max(1, summary.totalCount))
                    let done = summary.remainingCount == 0
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            if frac > 0 {
                                Capsule()
                                    .fill(done ? Color.green.gradient : Color.accentColor.gradient)
                                    .frame(width: max(6, geo.size.width * frac))
                            }
                        }
                    }
                    .frame(height: 6)
                }
            }
            .animation(animation, value: completed)
        }
        .padding(.vertical, 4)
    }

    private func weekDayOverviewRow(_ summary: PlannerDaySummary) -> some View {
        let chips = subjectChips(for: summary.tasks)
        let isToday = summary.date == vm.today
        let allDone = summary.remainingCount == 0
        let frac = CGFloat(summary.completedCount) / CGFloat(max(1, summary.totalCount))

        return Button {
            vm.haptics.trigger(.navigation)
            onSelectDay(summary.date)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(summary.date.ruWeekdayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(shortCompactDate(summary.date))
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if isToday {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 5.5, height: 5.5)
                            .accessibilityLabel("Сегодня")
                    }

                    Spacer(minLength: 6)

                    if allDone {
                        Label("Готово", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    } else {
                        Text("\(summary.completedCount) из \(summary.totalCount)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(summary.completedCount > 0 ? Color.accentColor : .secondary)
                            .contentTransition(.numericText())
                    }

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.07))
                        if frac > 0 {
                            Capsule()
                                .fill(allDone ? Color.green.gradient : Color.accentColor.gradient)
                                .frame(width: max(6, geo.size.width * frac))
                        }
                    }
                }
                .frame(height: 3)

                HStack(spacing: 5) {
                    let previewChips = Array(chips.prefix(3))
                    let overflowCount = max(0, chips.count - previewChips.count)
                    ForEach(previewChips) { chip in
                        let visual = SubjectVisuals.visual(for: chip.subject)
                        HStack(spacing: 4) {
                            if chip.isDone {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.green)
                            } else {
                                Circle()
                                    .fill(visual.color)
                                    .frame(width: 5.5, height: 5.5)
                            }
                            Text(shortSubjectChipTitle(chip.subject))
                                .font(.caption2.weight(.medium))
                                .strikethrough(chip.isDone)
                                .foregroundStyle(chip.isDone ? .secondary : .primary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            (chip.isDone ? Color.green.opacity(0.10) : Color(.tertiarySystemFill)),
                            in: Capsule()
                        )
                    }
                    if overflowCount > 0 {
                        Text("+\(overflowCount)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 14))
        .swipeActions(edge: .trailing) {
            if allDone {
                Button("Снять всё", systemImage: "arrow.uturn.backward") {
                    mark(summary, completed: false)
                }.tint(.orange)
            } else {
                Button("Всё готово", systemImage: "checkmark.circle") {
                    mark(summary, completed: true)
                }.tint(.green)
            }
        }
    }

    private func mark(_ summary: PlannerDaySummary, completed: Bool) {
        guard let id = vm.selectedStudent?.educationId else { return }
        withAnimation(animation) {
            vm.setAllTasksCompleted(for: summary, completed: completed, educationId: id)
        }
    }

    private func subjectChips(for tasks: [PlannerTaskItem]) -> [PlannerSubjectChip] {
        var order: [String] = []
        var counts: [String: (total: Int, done: Int)] = [:]
        for task in tasks {
            if counts[task.subject] == nil { order.append(task.subject) }
            let cur = counts[task.subject] ?? (0, 0)
            counts[task.subject] = (cur.total + 1, cur.done + (task.isCompleted ? 1 : 0))
        }
        return order.map { name in
            let stat = counts[name] ?? (0, 0)
            return PlannerSubjectChip(subject: name, totalCount: stat.total, completedCount: stat.done)
        }
    }

    private func shortSubjectChipTitle(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.hasPrefix("русский язык") { return "Русский" }
        if lower.hasPrefix("английский язык") { return "Английский" }
        if lower.hasPrefix("немецкий язык") { return "Немецкий" }
        if lower.hasPrefix("французский язык") { return "Французский" }
        if lower.hasPrefix("физическая культура") { return "Физкультура" }
        if lower.hasPrefix("обществознание") { return "Общество" }
        if lower.hasPrefix("информатика") { return "Информатика" }
        if lower.hasPrefix("окружающий мир") { return "Окр. мир" }
        if let firstWord = name.split(separator: " ").first, name.count > 13 {
            return String(firstWord)
        }
        return name
    }

    private func shortCompactDate(_ date: CalendarDay) -> String {
        let shortMonth = DiaryDates.moscowCalendar.shortMonthSymbols[date.month - 1]
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return "\(date.day)\u{00A0}\(shortMonth)"
    }
}
