import SwiftUI
import DiaryCore

private enum PlannerPeriodMode: String, CaseIterable, Identifiable {
    case day = "День", week = "Неделя"
    var id: String { rawValue }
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
    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.22) }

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
                } else {
                    ForEach(summaries) { summary in
                        let visible = summary.displaying(prefs.completedTaskBehavior)
                        Section {
                            progress(summary)
                            ForEach(Array(visible.tasks.enumerated()), id: \.element.id) { index, task in
                                let showSubject = index == 0 || visible.tasks[index - 1].subject != task.subject
                                taskRow(task, showSubject: showSubject)
                            }
                        }
                    }
                }
            }
            .id(mode == .day ? day.isoString : "week-\(day.weekStart.isoString)")
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
            .adaptiveSoftScrollEdge()
            .refreshable { await vm.refreshAll() }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("План ДЗ")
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
                    Button("К \(vm.preparationDay.ruShortDateTitle)", systemImage: "calendar") { vm.plannerDay = nil; mode = .day }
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

    private func progress(_ summary: PlannerDaySummary) -> some View {
        HStack(spacing: 14) {
            TaskProgressRing(summary: summary, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    Text("\(summary.date.ruWeekdayName), \(summary.date.ruShortDateTitle)").fixedSize()
                    Text("\(summary.date.ruWeekdayShort), \(summary.date.ruShortDateTitle)")
                }
                .font(.headline)
                Text(summary.remainingCount == 0 ? "Всё готово" : "Выполнено \(summary.completedCount) из \(summary.totalCount)")
                    .font(.subheadline).foregroundStyle(.secondary).contentTransition(.numericText())
            }
            Spacer(minLength: 0)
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
            } label: { Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44) }
            .accessibilityLabel("Действия с заданиями на \(summary.date.ruShortDateTitle)")
        }
        .padding(.vertical, 6)
        .listRowInsets(EdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 8))
    }

    private func mark(_ summary: PlannerDaySummary, completed: Bool) {
        guard let id = vm.selectedStudent?.educationId else { return }
        withAnimation(animation) { vm.setAllTasksCompleted(for: summary, completed: completed, educationId: id) }
    }

    private func toggle(_ task: PlannerTaskItem) {
        guard let id = vm.selectedStudent?.educationId else { return }
        withAnimation(animation) { vm.togglePlannerTask(key: task.id, educationId: id) }
    }

    private func taskRow(_ task: PlannerTaskItem, showSubject: Bool) -> some View {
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
            VStack(alignment: .leading, spacing: 5) {
                if showSubject {
                    Text(task.subject).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text(task.displayText).strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                TaskResources(task: task, vm: vm)
            }
            .padding(.vertical, 10)
        }
        .listRowInsets(EdgeInsets(top: 3, leading: 7, bottom: 3, trailing: 16))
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
