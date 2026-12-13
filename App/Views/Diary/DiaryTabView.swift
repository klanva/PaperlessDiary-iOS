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

    var body: some View {
        if embedInNavigationStack { NavigationStack { content } }
        else { content }
    }

    private var content: some View {
        @Bindable var prefs = vm.preferences
        return VStack(spacing: 0) {
            SchoolWeekPicker(vm: vm, selection: date, onCalendar: {
                pickerDate = date.toDate()
                showCalendar = true
            }, select: select)
            DiaryLoadStatus(vm: vm, day: date)
            timeline
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Дневник")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("План на \(vm.preparationDay.ruShortDateTitle)", systemImage: "checklist") { vm.openTab(.planner) }
                    Button("Расписание на этот день", systemImage: "clock") { vm.openTab(.schedule, date: date) }
                    Divider()
                    Toggle("Скрывать пустые уроки", isOn: $prefs.hideEmptySubjectsInDiary)
                    Toggle("ДЗ к следующему уроку", isOn: $prefs.isTransferHwEnabled)
                    Button("Обновить", systemImage: "arrow.clockwise") { Task { await vm.refreshAll() } }
                        .disabled(vm.isRefreshingAll)
                } label: { Label("Параметры дневника", systemImage: "ellipsis") }
            }
            if embedInNavigationStack { StudentHeaderToolbar(vm: vm) }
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
                        select(CalendarDay(date: pickerDate))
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
        let cards = section?.items.filter { !vm.preferences.hideEmptySubjectsInDiary || !$0.isPlaceholder || !$0.estimates.isEmpty } ?? []
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let summary {
                    let dayTitle = "\(date.ruWeekdayName), \(date.ruShortDateTitle)"
                    let allDone = summary.remainingCount == 0
                    let progress = allDone ? "Все задания выполнены" : "Выполнено \(summary.completedCount) из \(summary.totalCount)"
                    let frac = CGFloat(summary.completedCount) / CGFloat(max(1, summary.totalCount))
                    Button { vm.openTab(.planner, date: date) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dayTitle).font(.headline)
                                Text(progress)
                                    .font(.subheadline).foregroundStyle(.secondary).contentTransition(.numericText())
                            }
                            Spacer(minLength: 8)
                            HStack(spacing: 7) {
                                if allDone {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.green)
                                } else {
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.primary.opacity(0.08))
                                            .frame(width: 38, height: 5)
                                        if frac > 0 {
                                            Capsule()
                                                .fill(Color.accentColor.gradient)
                                                .frame(width: max(6, 38 * frac), height: 5)
                                        }
                                    }
                                    Text("\(summary.completedCount)/\(summary.totalCount)")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .contentTransition(.numericText())
                                }
                                Label("План", systemImage: "chevron.right").labelStyle(.iconOnly)
                                    .font(.caption.bold()).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 4).padding(.vertical, 6).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dayTitle)
                    .accessibilityValue(progress)
                    .accessibilityHint("Открыть план на этот день")
                    .accessibilityIdentifier("diary.progress")
                } else if section != nil && !cards.isEmpty {
                    Text("\(date.ruWeekdayName), \(date.ruShortDateTitle)")
                        .font(.title3.bold()).padding(.leading, 4).padding(.vertical, 6)
                }
                if section != nil && cards.isEmpty {
                    let hidden = section?.items.isEmpty == false
                    ContentUnavailableView {
                        Label(hidden ? "Заданий нет" : "Уроков нет", systemImage: hidden ? "checkmark.circle" : "sun.max")
                    } description: {
                        Text("\(date.ruWeekdayName), \(date.ruShortDateTitle)")
                    } actions: {
                        if hidden {
                            Button("Показать все уроки") { vm.preferences.hideEmptySubjectsInDiary = false }.adaptiveGlassButton()
                        } else if let next = vm.nextSchoolDay(after: date) {
                            Button("К \(next.ruShortDateTitle)") { select(next) }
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
                    DiaryLessonRow(vm: vm, target: target, tasks: summary?.tasks(for: card) ?? []) {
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
            .padding(.horizontal, 16).padding(.bottom, 20)
        }
        .id(date)
        .adaptiveSoftScrollEdge()
        .refreshable { await vm.refreshAll() }
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let dx = drag.translation.width
            guard drag.startLocation.x > 24, abs(dx) > 60, abs(dx) > 1.8 * abs(drag.translation.height) else { return }
            stepDiaryDay(by: dx < 0 ? 1 : -1)
        })
    }

    private func stepDiaryDay(by offset: Int) {
        let next = date.addingDays(offset)
        guard vm.selectableDates.contains(next) else { return }
        vm.haptics.trigger(.navigation)
        select(next)
    }

    private func select(_ day: CalendarDay) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { vm.selectedDiaryDate = day }
        Task { await vm.ensureWeek(day) }
    }
}

private struct DiaryLessonRow: View {
    let vm: AppViewModel
    let target: LessonDetailSheetContext
    let tasks: [PlannerTaskItem]
    let open: () -> Void
    private var card: HomeworkDayCard { target.card }
    private var completedCount: Int { tasks.filter(\.isCompleted).count }
    private var done: Bool { !tasks.isEmpty && completedCount == tasks.count }
    private var isPartial: Bool { completedCount > 0 && completedCount < tasks.count }
    private var copy: String { HomeworkTextFormatter.copyableText(for: card) }
    private var time: some View {
        let order = (1...98).contains(card.order) ? "Урок \(card.order)" : "Задание"
        return Group {
            if let start = target.startTime {
                let span = start + (target.endTime.map { "–" + $0 } ?? "")
                ViewThatFits(in: .horizontal) {
                    Text("\(order) · \(span)").fixedSize()
                    VStack(alignment: .leading, spacing: 1) {
                        Text(order)
                        Text(span).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
            } else { Text(order) }
        }
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        SubjectIconBadge(subjectName: card.subject, size: 38).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.subject).font(.headline).multilineTextAlignment(.leading)
                            time
                        }
                        Spacer(minLength: 0)
                        ForEach(Array(card.estimates.prefix(2).enumerated()), id: \.offset) { _, estimate in
                            GradeBadgePill(valueText: estimate.displayText, highlight: vm.preferences.highlightMarks)
                        }
                        if tasks.isEmpty { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary) }
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lesson.\(card.order)")
                if !tasks.isEmpty {
                    Button { vm.toggleDiaryCardCompleted(card, on: target.sectionDate) } label: {
                        Image(systemName: done ? "checkmark.circle.fill" : (isPartial ? "circle.lefthalf.filled" : "circle"))
                            .font(.title2).foregroundStyle(done ? Color.green : (isPartial ? Color.accentColor : Color.secondary))
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(done ? "Вернуть в план, \(card.subject)" : "Выполнить все задания, \(card.subject)")
                    .accessibilityValue(isPartial ? "Выполнено \(completedCount) из \(tasks.count)" : "")
                }
            }
            ForEach(tasks) { task in
                Button(action: open) {
                    Text(task.displayText).font(.body).strikethrough(task.isCompleted)
                        .foregroundStyle(task.isCompleted ? .secondary : .primary)
                        .multilineTextAlignment(.leading).lineLimit(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                TaskResources(task: task, vm: vm)
            }
            if tasks.isEmpty, let topic = card.lessonTopic {
                Button(action: open) {
                    Text(topic).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        .multilineTextAlignment(.leading).padding(.top, 6)
                }.buttonStyle(.plain)
            }
        }
        .padding(.vertical, 12).padding(.leading, 14).padding(.trailing, tasks.isEmpty ? 14 : 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20))
        .contextMenu {
            Button("Открыть урок", systemImage: "book") { open() }
            if !tasks.isEmpty {
                Button(done ? "Вернуть в план" : "Выполнить", systemImage: done ? "arrow.uturn.backward" : "checkmark.circle") {
                    vm.toggleDiaryCardCompleted(card, on: target.sectionDate)
                }
                Button("Копировать ДЗ", systemImage: "doc.on.doc") { vm.copyHomeworkText(copy) }
                ShareLink(item: copy) { Label("Поделиться", systemImage: "square.and.arrow.up") }
            }
        }
    }
}
