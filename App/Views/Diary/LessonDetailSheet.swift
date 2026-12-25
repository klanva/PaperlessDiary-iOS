import SwiftUI
import DiaryCore

struct LessonDetailSheetContext: Identifiable, Hashable {
    var id: String { "\(sectionDate.isoString)|\(card.id)" }
    let card: HomeworkDayCard
    let sectionDate: CalendarDay
    let startTime: String?
    let endTime: String?

    func detents(for size: DynamicTypeSize) -> Set<PresentationDetent> {
        if size >= .xxLarge || card.tasks.count > 1 || (!card.isPlaceholder && !card.estimates.isEmpty) { return [.large] }
        return [.medium, .large]
    }
}

/// Apple Calendar / Things 3-inspired full lesson sheet launched via iOS 26 zoom morphing
/// from any lesson card in the Diary timeline.
struct LessonDetailSheet: View {
    let context: LessonDetailSheetContext
    let vm: AppViewModel

    @Environment(\.dismiss) private var dismiss

    private var latest: HomeworkDayCard? {
        vm.calendar?.days[context.sectionDate]?.items.first { $0.id == context.card.id }
    }
    private var card: HomeworkDayCard { latest ?? context.card }
    private var slot: ScheduleSlot? {
        vm.slots(on: context.sectionDate).first { $0.number == card.order && $0.normName == card.normalizedSubject }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private var tasks: [PlannerTaskItem] {
        vm.plan(on: context.sectionDate)?.tasks(for: card) ?? []
    }
    private var isDone: Bool { vm.isDiaryCardCompleted(card, on: context.sectionDate) }

    private var matchingGradeSummary: SubjectGradesSummary? {
        let norm = card.normalizedSubject
        let source = !vm.currentPeriodSubjectGrades.isEmpty
            ? vm.currentPeriodSubjectGrades
            : (vm.selectedGradeMode == .finalGrades ? [] : vm.subjectGrades)
        return source.first {
            HomeworkTransferEngine.normalizeName($0.subjectName) == norm
        }
    }

    private var hasLiveLesson: Bool {
        latest != nil || slot != nil
    }

    private var copyableText: String {
        HomeworkTextFormatter.copyableText(for: card)
    }

    var body: some View {
        NavigationStack {
            if !hasLiveLesson {
                ContentUnavailableView {
                    Label("Урок изменился", systemImage: "calendar.badge.exclamationmark")
                } description: {
                    Text("Откройте обновлённое расписание на этот день.")
                } actions: {
                    Button("К расписанию") {
                        dismiss()
                        vm.openTab(.schedule, date: context.sectionDate)
                    }.adaptiveGlassButton(prominent: true)
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") { dismiss() }
                    }
                }
            } else {
                lesson
            }
        }
    }

    private var lesson: some View {
        List {
            // Hero Subject Header
            Section {
                HStack(spacing: 14) {
                    if !typeSize.isAccessibilitySize {
                        SubjectIconBadge(subjectName: card.subject, size: 48)
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.subject)
                            .font(.title3.bold())
                            .fixedSize(horizontal: false, vertical: true)

                        let date = "\(context.sectionDate.ruWeekdayName), \(context.sectionDate.ruShortDateTitle)"
                        Group {
                            if let start = slot?.startTimeLabel, !start.isEmpty {
                                let time = start + (slot?.endTimeLabel.map { "\u{2060}–\u{2060}" + $0 } ?? "")
                                ViewThatFits(in: .horizontal) {
                                    Text("\(date) · \(time)").fixedSize()
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(date)
                                        Text(start + (slot?.endTimeLabel.map { " – " + $0 } ?? ""))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            } else { Text(date) }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)

                if let topic = card.lessonTopic, !topic.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Тема урока")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(topic)
                            .font(.subheadline)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
            .listRowBackground(Color(.secondarySystemGroupedBackground).opacity(0.92))

            // Grades for this lesson
            if !card.estimates.isEmpty {
                Section("Оценки за урок") {
                    ForEach(Array(card.estimates.enumerated()), id: \.offset) { _, est in
                        let val = est.displayText
                        if !val.isEmpty {
                            let weight = GradeCalculator.weight(for: est.estimateTypeName, weightConfig: vm.preferences.workWeights)
                            let isElevated = weight > 1.001
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(est.estimateTypeName ?? "Оценка")
                                            .font(.subheadline.weight(.medium))
                                        if vm.preferences.isUsedWeight {
                                            Text("×\(GradeCalculator.formatCoefficient(weight, alwaysShowDecimal: true))")
                                                .font(.caption2.monospacedDigit().weight(isElevated ? .bold : .medium))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(
                                                    (isElevated ? Color.accentColor : Color.secondary).opacity(isElevated ? 0.12 : 0.10),
                                                    in: Capsule()
                                                )
                                                .foregroundStyle(isElevated ? Color.accentColor : Color.secondary)
                                                .fixedSize()
                                        }
                                    }
                                    if let comment = est.estimateComment?.trimmingCharacters(in: .whitespacesAndNewlines), !comment.isEmpty {
                                        Text(comment)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                GradeBadgePill(valueText: val, highlight: vm.preferences.highlightMarks)
                            }
                        }
                    }
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground).opacity(0.92))
            }

            // Homework Tasks & Attachments
            Section {
                if card.isPlaceholder {
                    if vm.calendar?.coverage.contains(context.sectionDate) == true {
                        Text("Заданий нет").foregroundStyle(.secondary)
                    } else {
                        Text("Данные о ДЗ недоступны").foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(tasks) { task in
                        HStack(alignment: .top, spacing: 6) {
                            Button {
                                guard let id = vm.selectedStudent?.educationId else { return }
                                vm.togglePlannerTask(key: task.id, educationId: id)
                            } label: {
                                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.title2).foregroundStyle(task.isCompleted ? Color.green : Color.accentColor)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(task.isCompleted ? "Снять отметку" : "Отметить выполненным")
                            .accessibilityHint(task.displayText)
                            VStack(alignment: .leading, spacing: 6) {
                                let prose = task.textBesideResources
                                if !prose.isEmpty {
                                    Text(prose).strikethrough(task.isCompleted)
                                        .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                }
                                TaskResources(urls: task.urls, files: task.files, vm: vm)
                            }.padding(.vertical, 10)
                        }
                        .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 16))
                    }
                }
            } header: {
                Text("Домашнее задание")
            } footer: {
                if !card.isPlaceholder, let issued = card.issuedDate, vm.preferences.isTransferHwEnabled, issued != context.sectionDate {
                    let dates = Set(card.sourceDates).sorted()
                    if dates.count > 1 {
                        Text("Задано на уроках " + dates.map(\.ruShortDateTitle).joined(separator: ", "))
                    } else {
                        Text("Задано на уроке \(issued.ruShortDateTitle)")
                    }
                }
            }
            .listRowBackground(Color(.secondarySystemGroupedBackground).opacity(0.92))

            // Quick Interactive Liquid Glass Actions
            if !card.isPlaceholder {
                Section {
                    GlassControlGroup(spacing: 10) {
                        VStack(spacing: 10) {
                            if tasks.count > 1 {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(duration: 0.28)) {
                                        vm.toggleDiaryCardCompleted(card, on: context.sectionDate)
                                    }
                                } label: {
                                    Label(isDone ? "Снять все отметки" : "Выполнить все задания",
                                          systemImage: isDone ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity, minHeight: 30)
                                }
                                .adaptiveGlassButton(prominent: !isDone)
                            }

                            let layout = typeSize >= .xLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                            layout {
                                Button {
                                    vm.copyHomeworkText(copyableText)
                                } label: {
                                    Text("Копировать")
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1).minimumScaleFactor(0.85)
                                        .frame(maxWidth: .infinity, minHeight: 30)
                                }
                                .adaptiveGlassButton(prominent: false)

                                ShareLink(item: copyableText) {
                                    Text("Поделиться")
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1).minimumScaleFactor(0.85)
                                        .frame(maxWidth: .infinity, minHeight: 30)
                                }
                                .adaptiveGlassButton(prominent: false)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                    .listRowBackground(Color.clear)
                }
            }

            // Deep Jump Into Subject Grades & History (closes lesson sheet cleanly to avoid sheet-on-sheet)
            if let gradeSummary = matchingGradeSummary {
                Section {
                    Button {
                        vm.haptics.trigger(.navigation)
                        dismiss()
                        vm.openSubjectInActivePeriod(gradeSummary.subjectName, on: context.sectionDate)
                    } label: {
                        HStack(spacing: 12) {
                            Label("Оценки и график", systemImage: "chart.xyaxis.line")
                                .foregroundStyle(.primary)
                            Spacer()
                            let avg = gradeSummary.displayedAverage(useWeights: vm.preferences.isUsedWeight)
                            Text(vm.preferences.gradeThresholds.averageLabel(avg))
                                .font(.subheadline.monospacedDigit().bold())
                                .foregroundStyle(GradeColorPalette.color(for: avg, thresholds: vm.preferences.gradeThresholds))
                            Image(systemName: "chevron.right")
                                .font(.caption2.bold())
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground).opacity(0.92))
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 12, for: .scrollContent)
        .adaptiveSoftScrollEdge(.vertical)
        .navigationTitle(card.order > 0 && card.order < 99 ? "\(card.order) урок" : "Урок")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") { dismiss() }
            }
        }
    }
}
