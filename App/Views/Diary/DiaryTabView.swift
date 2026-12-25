import SwiftUI
import DiaryCore

struct DiaryTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack = true
    @State private var detail: LessonDetailSheetContext?
    @State private var showCalendar = false
    @Namespace private var morph
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var date: CalendarDay { vm.selectedDiaryDate }
    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.22) }

    var body: some View {
        if embedInNavigationStack { NavigationStack { content } }
        else { content }
    }

    private var content: some View {
        @Bindable var bindableVM = vm
        @Bindable var prefs = vm.preferences
        let isWeek = vm.diaryViewMode == .week
        let canPrepare = !isWeek && date == vm.today && vm.calendar?.days[date]?.items.isEmpty == false

        return VStack(spacing: 0) {
            SchoolWeekPicker(
                vm: vm,
                selection: date,
                highlightsWholeWeek: isWeek,
                homeworkShortcut: canPrepare ? vm.nextSchoolDay(after: vm.today) : nil,
                onCalendar: { showCalendar = true },
                select: { picked in
                    select(picked, switchToDay: false)
                }
            )
            DiaryLoadStatus(vm: vm, day: date, week: isWeek) {
                if isWeek {
                    DiaryWeekOverviewView(vm: vm, referenceDay: date) { picked in
                        select(picked, switchToDay: true)
                    }
                } else {
                    timeline
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Дневник")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Режим дневника", selection: $bindableVM.diaryViewMode) {
                    ForEach(DiaryViewMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let due = vm.nextSchoolDay(after: vm.today), isWeek || (date != vm.today && date != due) {
                        Button("ДЗ на \(due.ruShortDateTitle)", systemImage: "calendar") {
                            select(due, switchToDay: true)
                        }
                    }
                    if !isWeek {
                        Button("Звонки на этот день", systemImage: "clock") {
                            vm.openTab(.schedule, date: date)
                        }
                    }
                    if !isWeek, let summary = vm.plan(on: date), !summary.tasks.isEmpty {
                        Divider()
                        if summary.remainingCount > 0 {
                            Button("Отметить всё готовым", systemImage: "checkmark.circle") {
                                markAll(summary, completed: true)
                            }
                        }
                        if summary.completedCount > 0 {
                            Button("Снять все отметки", systemImage: "arrow.uturn.backward") {
                                markAll(summary, completed: false)
                            }
                        }
                        ShareLink(item: summary.tasks.map { "\($0.subject) — \($0.text)" }.joined(separator: "\n")) {
                            Label("Поделиться ДЗ на день", systemImage: "square.and.arrow.up")
                        }
                    }
                    Divider()
                    if !isWeek {
                        Toggle("Только уроки с ДЗ", isOn: $prefs.hideEmptySubjectsInDiary)
                    }
                    Button("Обновить", systemImage: "arrow.clockwise") { Task { await vm.refreshAll() } }
                        .disabled(vm.isRefreshingAll)
                } label: { Label("Параметры дневника", systemImage: "ellipsis") }
            }
            if embedInNavigationStack { StudentHeaderToolbar(vm: vm, tab: .diary) }
        }
        .onChange(of: vm.diaryViewMode) { _, _ in
            vm.haptics.trigger(.navigation)
        }
        .sheet(item: $detail) { target in
            LessonDetailSheet(context: target, vm: vm)
                .adaptiveSheetChrome(detents: target.detents(for: typeSize))
                .adaptiveZoomSheetTransition(sourceID: target.id, in: morph)
        }
        .sheet(isPresented: $showCalendar) {
            SchoolDateSheet(selection: date, bounds: vm.selectableDates) { select($0, switchToDay: true) }
        }
    }

    private var timeline: some View {
        let section = vm.calendar?.days[date]
        let summary = vm.plan(on: date)
        let slots = vm.slots(on: date)
        let onlyHomework = vm.preferences.hideEmptySubjectsInDiary
        let behavior = vm.preferences.completedTaskBehavior
        let filtered = section?.items.filter { card in
            if !onlyHomework { return true }
            let cardTasks = summary?.tasks(for: card) ?? []
            if cardTasks.isEmpty { return false }
            if behavior == .hide { return cardTasks.contains { !$0.isCompleted } }
            return true
        } ?? []

        let cards = summary?.orderedCards(filtered, behavior: behavior) ?? filtered

        return ScrollView {
            // Only one school day is on screen. Measure every lesson together so a
            // Dynamic Type change cannot reuse a smaller off-screen row height.
            VStack(alignment: .leading, spacing: 10) {
                if let summary, !cards.isEmpty {
                    dayProgress(summary)
                }

                if section != nil && cards.isEmpty {
                    let hidden = section?.items.isEmpty == false
                    let incomplete = vm.calendar?.coverage.contains(date) != true
                    let emptyTitle = incomplete ? "Данные о ДЗ недоступны" : (summary == nil ? "ДЗ нет" : "Всё выполнено")
                    ContentUnavailableView {
                        Label(hidden ? emptyTitle : "Уроков нет",
                              systemImage: incomplete ? "calendar" : (hidden ? "checkmark.circle" : "sun.max"))
                    } actions: {
                        if hidden {
                            Button("Показать все уроки") {
                                withAnimation(animation) { vm.preferences.hideEmptySubjectsInDiary = false }
                            }
                            .adaptiveGlassButton()
                        } else if let next = vm.nextSchoolDay(after: date) {
                            Button("К \(next.ruShortDateTitle)") { select(next, switchToDay: true) }
                                .adaptiveGlassButton()
                                .accessibilityHint("Открыть следующий учебный день")
                                .accessibilityIdentifier("diary.nextSchoolDay")
                        }
                    }
                    .padding(.top, 30)
                }

                let visibleSummary = summary?.displaying(behavior)
                ForEach(cards) { card in
                    let slot = slots.first { $0.number == card.order && $0.normName == card.normalizedSubject }
                    let target = LessonDetailSheetContext(card: card, sectionDate: date, startTime: slot?.startTimeLabel, endTime: slot?.endTimeLabel)
                    let rawTasks = summary?.tasks(for: card) ?? []
                    let displayedTasks = visibleSummary?.tasks(for: card) ?? []
                    DiaryLessonRow(
                        vm: vm,
                        target: target,
                        tasks: displayedTasks,
                        allCardTasksCount: rawTasks.count,
                        allCardTasksCompleted: !rawTasks.isEmpty && rawTasks.allSatisfy(\.isCompleted)
                    ) {
                        vm.haptics.trigger(.tap)
                        detail = target
                    }
                    .adaptiveZoomTransitionSource(target.id, in: morph)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .id("\(date.isoString)-\(onlyHomework)")
        .adaptiveSoftScrollEdge()
        .refreshable { await vm.refreshAll() }
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let dx = drag.translation.width
            guard drag.startLocation.x > 24, abs(dx) > 60, abs(dx) > 1.8 * abs(drag.translation.height) else { return }
            stepDiaryDay(by: dx < 0 ? 1 : -1)
        })
    }

    private func dayProgress(_ summary: PlannerDaySummary) -> some View {
        let progress = summary.remainingCount == 0 ? "Все задания выполнены" : "Выполнено \(summary.completedCount) из \(summary.totalCount)"
        return Text(progress)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .contentTransition(.numericText())
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .accessibilityLabel("\(date.ruWeekdayName), \(date.ruShortDateTitle)")
            .accessibilityValue(progress)
            .accessibilityIdentifier("diary.progress")
    }

    private func markAll(_ summary: PlannerDaySummary, completed: Bool) {
        guard let id = vm.selectedStudent?.educationId else { return }
        withAnimation(animation) {
            vm.setAllTasksCompleted(for: summary, completed: completed, educationId: id)
        }
    }

    private func stepDiaryDay(by offset: Int) {
        let next = date.addingDays(offset)
        guard vm.selectableDates.contains(next) else { return }
        vm.haptics.trigger(.navigation)
        select(next, switchToDay: false)
    }

    private func select(_ day: CalendarDay, switchToDay: Bool) {
        withAnimation(animation) {
            vm.selectedDiaryDate = day
            if switchToDay { vm.diaryViewMode = .day }
        }
        Task { await vm.ensureWeek(day) }
    }
}

private struct DiaryLessonRow: View {
    let vm: AppViewModel
    let target: LessonDetailSheetContext
    let tasks: [PlannerTaskItem]
    let allCardTasksCount: Int
    let allCardTasksCompleted: Bool
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private var card: HomeworkDayCard { target.card }
    private var copy: String { HomeworkTextFormatter.copyableText(for: card) }

    private var gradeBadges: some View {
        let items = Array(card.estimates.prefix(5))
        return Group {
            if items.count <= 2 && !typeSize.isAccessibilitySize {
                HStack(spacing: 5) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, estimate in
                        GradeBadgePill(valueText: estimate.displayText, highlight: vm.preferences.highlightMarks)
                    }
                }
                .fixedSize()
            } else {
                FlowWrapStack(spacing: 5) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, estimate in
                        GradeBadgePill(valueText: estimate.displayText, highlight: vm.preferences.highlightMarks)
                    }
                }
            }
        }
    }

    private var lessonAnnouncement: String {
        var parts = [card.subject]
        if (1...98).contains(card.order) { parts.append("Урок \(card.order)") }
        if let start = target.startTime { parts.append("с \(start)") }
        if let end = target.endTime { parts.append("до \(end)") }
        let grades = card.estimates.map(\.displayText).filter { !$0.isEmpty }
        if !grades.isEmpty {
            parts.append((grades.count == 1 ? "Оценка " : "Оценки ") + grades.joined(separator: ", "))
        }
        return parts.joined(separator: ", ")
    }

    private var time: some View {
        let order = (1...98).contains(card.order) ? "Урок \(card.order)" : "Задание"
        return Group {
            if let start = target.startTime {
                let span = start + (target.endTime.map { "–" + $0 } ?? "")
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(order)
                        if let end = target.endTime {
                            ViewThatFits(in: .horizontal) {
                                Text("\(start) – \(end)").fixedSize()
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("с \(start)")
                                    Text("до \(end)")
                                }
                            }
                        } else { Text(start) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("\(order) · \(span)")
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else { Text(order) }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    var body: some View {
        let visual = SubjectVisuals.visual(for: card.subject)

        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                HStack(spacing: 10) {
                    if !typeSize.isAccessibilitySize {
                        SubjectIconBadge(subjectName: card.subject, size: 36).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.subject)
                            .font(.headline)
                            .lineLimit(nil)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        time
                        if (typeSize.isAccessibilitySize || card.estimates.count > 2) && !card.estimates.isEmpty {
                            gradeBadges
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !typeSize.isAccessibilitySize && card.estimates.count <= 2 && !card.estimates.isEmpty { gradeBadges }
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(lessonAnnouncement)
            .accessibilityHint("Открыть урок")
            .accessibilityIdentifier("lesson.\(card.order)")

            if !tasks.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(tasks) { task in
                        let actionTitle = task.isCompleted ? "Вернуть" : "Готово"
                        HStack(alignment: .top, spacing: 4) {
                            Button {
                                guard let id = vm.selectedStudent?.educationId else { return }
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                                    vm.togglePlannerTask(key: task.id, educationId: id)
                                }
                            } label: {
                                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .foregroundStyle(task.isCompleted ? Color.green : visual.color)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(actionTitle), \(card.subject)")
                            .accessibilityValue(task.isCompleted ? "Выполнено" : "В работе")
                            .accessibilityHint(task.displayText)

                            VStack(alignment: .leading, spacing: 4) {
                                let prose = task.textBesideResources
                                if !prose.isEmpty {
                                    Text(prose)
                                        .font(.body)
                                        .strikethrough(task.isCompleted)
                                        .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(nil)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 6)
                                        .frame(minHeight: 44, alignment: .leading)
                                }
                                TaskResources(urls: task.urls, files: task.files, vm: vm)
                            }
                        }
                    }
                }
                .padding(.top, 4)
            } else if let topic = card.lessonTopic {
                Text(topic)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(nil)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20))
        .contextMenu {
            Button("Открыть урок", systemImage: "book") { open() }
            if allCardTasksCount > 0 {
                Button(
                    allCardTasksCompleted ? "Снять отметки" : "Выполнить всё",
                    systemImage: allCardTasksCompleted ? "arrow.uturn.backward" : "checkmark.circle"
                ) {
                    vm.toggleDiaryCardCompleted(card, on: target.sectionDate)
                }
                Button("Копировать ДЗ", systemImage: "doc.on.doc") { vm.copyHomeworkText(copy) }
                ShareLink(item: copy) { Label("Поделиться", systemImage: "square.and.arrow.up") }
            }
        }
    }
}
