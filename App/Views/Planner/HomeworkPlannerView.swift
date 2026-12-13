import SwiftUI
import DiaryCore

private enum PlannerPeriodMode: String, CaseIterable, Identifiable {
    case day = "День", week = "Неделя"
    var id: String { rawValue }
}

private struct PlannerSubjectChip: Identifiable {
    let subject: String
    let totalCount: Int
    let completedCount: Int
    var id: String { subject }
    var isDone: Bool { totalCount > 0 && completedCount == totalCount }
}

struct HomeworkPlannerView: View {
    let vm: AppViewModel
    var embedInNavigationStack = true
    var isModal = false
    @State private var mode = PlannerPeriodMode.day
    @State private var showCalendar = false
    @State private var pickerDate = Date()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var day: CalendarDay { vm.plannerDay ?? vm.preparationDay }
    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.24) }

    var body: some View {
        if embedInNavigationStack { NavigationStack { content } }
        else { content }
    }

    private var content: some View {
        @Bindable var prefs = vm.preferences
        let dates = mode == .day ? [day] : day.week
        let summaries = dates.compactMap { vm.plan(on: $0) }
        return VStack(spacing: 0) {
            SchoolWeekPicker(
                vm: vm,
                selection: day,
                showsProgress: true,
                highlightsWholeWeek: mode == .week,
                onCalendar: {
                    pickerDate = day.toDate()
                    showCalendar = true
                },
                select: { date in
                    let sameWeek = date.weekStart == day.weekStart
                    withAnimation(animation) {
                        vm.plannerDay = date
                        if mode == .week && sameWeek { mode = .day }
                    }
                }
            )
            DiaryLoadStatus(vm: vm, day: day)
            List {
                if summaries.isEmpty {
                    if vm.calendar?.days[day] != nil {
                        ContentUnavailableView {
                            Label("Заданий нет", systemImage: "checkmark.circle")
                        } description: {
                            Text(mode == .day ? "На \(day.ruShortDateTitle) ничего не задали." : "На этой неделе заданий нет.")
                        } actions: {
                            if mode == .day, let next = vm.nextSchoolDay(after: day) {
                                Button("К \(next.ruShortDateTitle)") { vm.plannerDay = next }.adaptiveGlassButton()
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                } else if mode == .week {
                    Section {
                        weekOverviewCard(summaries)
                    }

                    Section("По дням") {
                        ForEach(summaries) { summary in
                            weekDayOverviewRow(summary)
                        }
                    }
                } else if let summary = summaries.first {
                    let visible = summary.displaying(prefs.completedTaskBehavior)
                    Section {
                        dayProgressHeader(summary)
                        ForEach(Array(visible.tasks.enumerated()), id: \.element.id) { index, task in
                            let showSubject = index == 0 || visible.tasks[index - 1].subject != task.subject
                            taskRow(task, showSubject: showSubject, isContinuation: !showSubject)
                        }
                    }
                }
            }
            .id(mode == .day ? day.isoString : "week-\(day.weekStart.isoString)")
            .listStyle(.insetGrouped)
            .contentMargins(.top, 6, for: .scrollContent)
            .adaptiveSoftScrollEdge()
            .refreshable { await vm.refreshAll() }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("План")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Период плана", selection: $mode) {
                    ForEach(PlannerPeriodMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            if isModal {
                ToolbarItem(placement: .cancellationAction) { Button("Готово") { dismiss() } }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("К \(vm.preparationDay.ruShortDateTitle)", systemImage: "calendar") {
                        withAnimation(animation) {
                            vm.plannerDay = nil
                            mode = .day
                        }
                    }
                    Picker("Выполненные задания", selection: $prefs.completedTaskBehavior) {
                        ForEach(CompletedTaskBehavior.allCases) { Text($0.title).tag($0) }
                    }
                } label: { Label("Параметры плана", systemImage: "line.3.horizontal.decrease") }
            }
            if embedInNavigationStack { StudentHeaderToolbar(vm: vm, tab: .planner) }
        }
        .onChange(of: mode) { _, _ in vm.haptics.trigger(.navigation) }
        .sheet(isPresented: $showCalendar) { calendarSheet }
        .task(id: day) { await vm.ensureWeek(day) }
    }

    private var calendarSheet: some View {
        let bounds = vm.selectableDates
        return NavigationStack {
            ScrollView {
                DatePicker("Выберите дату", selection: $pickerDate,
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
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { showCalendar = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        showCalendar = false
                        withAnimation(animation) {
                            vm.plannerDay = CalendarDay(date: pickerDate)
                            mode = .day
                        }
                    }
                }
            }
        }
        .adaptiveSheetChrome(detents: [.height(456), .large])
    }

    // MARK: - Week Mode (Apple Fitness / Things-Style Scannable Weekly Overview)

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
            withAnimation(animation) {
                vm.plannerDay = summary.date
                mode = .day
            }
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

    // MARK: - Day Mode (Clean Slim Progress + Cohesive Subject Grouping)

    private func dayProgressHeader(_ summary: PlannerDaySummary) -> some View {
        let allDone = summary.remainingCount == 0
        let frac = CGFloat(summary.completedCount) / CGFloat(max(1, summary.totalCount))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(summary.date.ruWeekdayName), \(summary.date.ruShortDateTitle)")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                    Text(allDone ? "Все задания выполнены" : "Выполнено \(summary.completedCount) из \(summary.totalCount)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }

                Spacer(minLength: 4)

                Text(allDone ? "Готово" : "\(summary.completedCount)/\(summary.totalCount)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(allDone ? Color.green : (summary.completedCount > 0 ? Color.accentColor : Color.secondary))
                    .contentTransition(.numericText())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        (allDone ? Color.green : (summary.completedCount > 0 ? Color.accentColor : Color.secondary)).opacity(0.11),
                        in: Capsule()
                    )

                Menu {
                    if summary.remainingCount > 0 {
                        Button("Отметить всё", systemImage: "checkmark.circle") { mark(summary, completed: true) }
                    }
                    if summary.completedCount > 0 {
                        Button("Снять все отметки", systemImage: "arrow.uturn.backward") { mark(summary, completed: false) }
                    }
                    ShareLink(item: summary.tasks.map { "\($0.subject) — \($0.text)" }.joined(separator: "\n")) {
                        Label("Поделиться планом", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Действия с заданиями на \(summary.date.ruShortDateTitle)")
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    if frac > 0 {
                        Capsule()
                            .fill(allDone ? Color.green.gradient : Color.accentColor.gradient)
                            .frame(width: max(6, geo.size.width * frac))
                    }
                }
            }
            .frame(height: 4.5)
            .animation(animation, value: summary.completedCount)
        }
        .padding(.vertical, 4)
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 10))
    }

    private func mark(_ summary: PlannerDaySummary, completed: Bool) {
        guard let id = vm.selectedStudent?.educationId else { return }
        withAnimation(animation) { vm.setAllTasksCompleted(for: summary, completed: completed, educationId: id) }
    }

    private func toggle(_ task: PlannerTaskItem) {
        guard let id = vm.selectedStudent?.educationId else { return }
        withAnimation(animation) { vm.togglePlannerTask(key: task.id, educationId: id) }
    }

    private func taskRow(_ task: PlannerTaskItem, showSubject: Bool, isContinuation: Bool) -> some View {
        let actionTitle = task.isCompleted ? "Вернуть" : "Готово"
        let symbol = task.isCompleted ? "arrow.uturn.backward" : "checkmark"
        let visual = SubjectVisuals.visual(for: task.subject)
        return HStack(alignment: .top, spacing: 6) {
            Button { toggle(task) } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(task.isCompleted ? Color.green : visual.color)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(actionTitle), \(task.subject)")
            .accessibilityValue(task.isCompleted ? "Выполнено" : "В работе")
            VStack(alignment: .leading, spacing: 4) {
                if showSubject {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(visual.color)
                            .frame(width: 6, height: 6)
                        Text(task.subject)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(task.displayText).strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                TaskResources(task: task, vm: vm)
            }
            .padding(.top, isContinuation ? 2 : 9)
            .padding(.bottom, 9)
        }
        .listRowInsets(EdgeInsets(top: isContinuation ? 0 : 2, leading: 7, bottom: 2, trailing: 16))
        .listRowSeparator(isContinuation ? .hidden : .automatic, edges: .top)
        .swipeActions(edge: .trailing) {
            Button(actionTitle, systemImage: symbol) { toggle(task) }.tint(task.isCompleted ? .orange : .green)
        }
        .swipeActions(edge: .leading) {
            Button("Копировать", systemImage: "doc.on.doc") { vm.copyHomeworkText(task.text) }.tint(.blue)
        }
        .contextMenu {
            Button(actionTitle, systemImage: symbol) { toggle(task) }
            Button("Копировать", systemImage: "doc.on.doc") { vm.copyHomeworkText(task.text) }
            ShareLink(item: task.text) { Label("Поделиться", systemImage: "square.and.arrow.up") }
        }
    }
}
