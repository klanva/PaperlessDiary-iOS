import SwiftUI
import DiaryCore

struct DiaryTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack = true
    @State private var detail: LessonDetailSheetContext?
    @State private var showCalendar = false
    @State private var pickerDate = Date()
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

        return VStack(spacing: 0) {
            SchoolWeekPicker(
                vm: vm,
                selection: date,
                showsProgress: isWeek || prefs.hideEmptySubjectsInDiary,
                highlightsWholeWeek: isWeek,
                onCalendar: {
                    pickerDate = date.toDate()
                    showCalendar = true
                },
                select: { picked in
                    let sameWeek = picked.weekStart == date.weekStart
                    select(picked, switchToDay: isWeek && sameWeek)
                }
            )
            DiaryLoadStatus(vm: vm, day: date)

            if isWeek {
                DiaryWeekOverviewView(vm: vm, referenceDay: date) { picked in
                    select(picked, switchToDay: true)
                }
            } else {
                timeline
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
                    Button("К \(vm.preparationDay.ruShortDateTitle)", systemImage: "calendar") {
                        select(vm.preparationDay, switchToDay: true)
                    }
                    Button("Звонки на этот день", systemImage: "clock") {
                        vm.openTab(.schedule, date: date)
                    }
                    if let summary = vm.plan(on: date), !summary.tasks.isEmpty {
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
                    Toggle("Только уроки с ДЗ", isOn: $prefs.hideEmptySubjectsInDiary)
                    Picker("Выполненные задания", selection: $prefs.completedTaskBehavior) {
                        ForEach(CompletedTaskBehavior.allCases) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    Toggle("ДЗ к следующему уроку", isOn: $prefs.isTransferHwEnabled)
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
        .sheet(isPresented: $showCalendar) { calendarSheet }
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
                        select(CalendarDay(date: pickerDate), switchToDay: true)
                    }
                }
            }
        }
        .adaptiveSheetChrome(detents: [.height(456), .large])
    }

    private var timeline: some View {
        let section = vm.calendar?.days[date]
        let summary = vm.plan(on: date)
        let slots = vm.slots(on: date)
        let onlyHomework = vm.preferences.hideEmptySubjectsInDiary
        let behavior = vm.preferences.completedTaskBehavior
        let cards = section?.items.filter { card in
            if !onlyHomework { return true }
            let cardTasks = summary?.tasks(for: card) ?? []
            if cardTasks.isEmpty { return false }
            if behavior == .hide { return cardTasks.contains { !$0.isCompleted } }
            return true
        } ?? []

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let summary {
                    dayProgressBar(summary: summary)
                } else if section != nil && !cards.isEmpty {
                    Text("\(date.ruWeekdayName), \(date.ruShortDateTitle)")
                        .font(.title3.bold())
                        .padding(.leading, 4)
                        .padding(.vertical, 6)
                }

                if section != nil && cards.isEmpty {
                    let hidden = section?.items.isEmpty == false
                    ContentUnavailableView {
                        Label(hidden ? "Все задания закрыты" : "Уроков нет", systemImage: hidden ? "checkmark.circle" : "sun.max")
                    } description: {
                        Text("\(date.ruWeekdayName), \(date.ruShortDateTitle)")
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

                let reduced = reduceMotion
                ForEach(cards) { card in
                    let slot = slots.first { $0.number == card.order && $0.normName == card.normalizedSubject }
                    let target = LessonDetailSheetContext(card: card, sectionDate: date, startTime: slot?.startTimeLabel, endTime: slot?.endTimeLabel)
                    let rawTasks = summary?.tasks(for: card) ?? []
                    let displayedTasks = orderedTasks(rawTasks, behavior: behavior)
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
                    .scrollTransition(.interactive, axis: .vertical) { content, phase in
                        content
                            .scaleEffect(reduced || phase.isIdentity ? 1.0 : 0.985)
                            .opacity(reduced || phase.isIdentity ? 1.0 : 0.94)
                    }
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

    private func dayProgressBar(summary: PlannerDaySummary) -> some View {
        let dayTitle = "\(date.ruWeekdayName), \(date.ruShortDateTitle)"
        let allDone = summary.remainingCount == 0
        let progress = allDone ? "Все задания выполнены" : "Выполнено \(summary.completedCount) из \(summary.totalCount)"
        let frac = CGFloat(summary.completedCount) / CGFloat(max(1, summary.totalCount))
        let onlyHw = vm.preferences.hideEmptySubjectsInDiary
        let headerLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))

        return headerLayout {
            Button {
                vm.haptics.trigger(.navigation)
                withAnimation(animation) { vm.diaryViewMode = .week }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(dayTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text(progress)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                        if allDone {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        } else {
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(width: 34, height: 4.5)
                                if frac > 0 {
                                    Capsule()
                                        .fill(Color.accentColor.gradient)
                                        .frame(width: max(5, 34 * frac), height: 4.5)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(dayTitle)
            .accessibilityValue(progress)
            .accessibilityHint("Открыть обзор недели")
            .accessibilityIdentifier("diary.progress")

            Button {
                vm.haptics.trigger(onlyHw ? .toggleOff : .toggleOn)
                withAnimation(animation) {
                    vm.preferences.hideEmptySubjectsInDiary.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: onlyHw ? "checkmark.circle.fill" : "line.3.horizontal.decrease")
                        .font(.caption2.weight(.semibold))
                    Text("Только ДЗ")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(onlyHw ? Color.white : Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    onlyHw ? Color.accentColor : Color.accentColor.opacity(0.11),
                    in: Capsule()
                )
                .frame(minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("Только уроки с ДЗ")
            .accessibilityAddTraits(onlyHw ? .isSelected : [])
            .accessibilityIdentifier("diary.onlyHomework")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }

    private func orderedTasks(_ tasks: [PlannerTaskItem], behavior: CompletedTaskBehavior) -> [PlannerTaskItem] {
        switch behavior {
        case .strike:
            return tasks
        case .moveToBottom:
            return tasks.filter { !$0.isCompleted } + tasks.filter(\.isCompleted)
        case .hide:
            return tasks.filter { !$0.isCompleted }
        }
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
    private var card: HomeworkDayCard { target.card }
    private var copy: String { HomeworkTextFormatter.copyableText(for: card) }

    private var time: some View {
        let order = (1...98).contains(card.order) ? "Урок \(card.order)" : "Задание"
        return Group {
            if let start = target.startTime {
                let span = start + (target.endTime.map { "\u{2060}–\u{2060}" + $0 } ?? "")
                ViewThatFits(in: .horizontal) {
                    Text("\(order) · \(span)").fixedSize()
                    VStack(alignment: .leading, spacing: 1) {
                        Text(order)
                        Text(span).lineLimit(1).minimumScaleFactor(0.8)
                    }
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
                    SubjectIconBadge(subjectName: card.subject, size: 36).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.subject)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        time
                    }
                    Spacer(minLength: 4)
                    ForEach(Array(card.estimates.prefix(2).enumerated()), id: \.offset) { _, estimate in
                        GradeBadgePill(valueText: estimate.displayText, highlight: vm.preferences.highlightMarks)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(minHeight: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
                                    .foregroundStyle(task.isCompleted ? Color.green : visual.color)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 38, height: 38)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(actionTitle), \(card.subject)")
                            .accessibilityValue(task.isCompleted ? "Выполнено" : "В работе")

                            VStack(alignment: .leading, spacing: 4) {
                                Button(action: open) {
                                    Text(task.displayText)
                                        .font(.body)
                                        .strikethrough(task.isCompleted)
                                        .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(5)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.top, 8)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                TaskResources(task: task, vm: vm)
                            }
                        }
                    }
                }
                .padding(.top, 4)
            } else if allCardTasksCount > 0 && allCardTasksCompleted {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Text("Все задания выполнены")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 8)
            } else if let topic = card.lessonTopic {
                Button(action: open) {
                    Text(topic)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.top, 6)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20))
        .contextMenu {
            Button("Открыть урок", systemImage: "book") { open() }
            if allCardTasksCount > 0 {
                Button(
                    allCardTasksCompleted ? "Вернуть в план" : "Выполнить всё",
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
