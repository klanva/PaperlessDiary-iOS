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

    private var card: HomeworkDayCard { context.card }
    @Environment(\.dynamicTypeSize) private var typeSize
    private var tasks: [PlannerTaskItem] {
        vm.plan(on: context.sectionDate)?.tasks(for: card) ?? []
    }
    private var isDone: Bool { vm.isDiaryCardCompleted(card, on: context.sectionDate) }

    private var matchingGradeSummary: SubjectGradesSummary? {
        let norm = card.normalizedSubject
        return vm.subjectGrades.first {
            HomeworkTransferEngine.normalizeName($0.subjectName) == norm
        }
    }

    private var copyableText: String {
        HomeworkTextFormatter.copyableText(for: card)
    }

    var body: some View {
        NavigationStack {
            List {
                // Hero Subject Header
                Section {
                    HStack(spacing: 14) {
                        SubjectIconBadge(subjectName: card.subject, size: 48)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(card.subject)
                                .font(.title3.bold())
                                .lineLimit(2)

                            let date = "\(context.sectionDate.ruWeekdayName), \(context.sectionDate.ruShortDateTitle)"
                            Group {
                                if let start = context.startTime, !start.isEmpty {
                                    let time = start + (context.endTime.map { "\u{2060}–\u{2060}" + $0 } ?? "")
                                    ViewThatFits(in: .horizontal) {
                                        Text("\(date) · \(time)").fixedSize()
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(date)
                                            Text(time).lineLimit(1).fixedSize(horizontal: true, vertical: false)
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
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(est.estimateTypeName ?? "Оценка")
                                            .font(.subheadline.weight(.medium))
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
                        Label("Домашнего задания на этот урок нет", systemImage: "checkmark.seal")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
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
                                        withAnimation(.spring(duration: 0.28)) {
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

                // Deep Jump Into Subject Grades & History
                if let gradeSummary = matchingGradeSummary {
                    Section("Предмет") {
                        NavigationLink {
                            SubjectDetailView(summary: gradeSummary, vm: vm)
                        } label: {
                            HStack(spacing: 12) {
                                Label("Оценки и график", systemImage: "chart.xyaxis.line")
                                Spacer()
                                let avg = gradeSummary.displayedAverage(useWeights: vm.preferences.isUsedWeight)
                                Text(vm.preferences.gradeThresholds.averageLabel(avg))
                                    .font(.subheadline.monospacedDigit().bold())
                                    .foregroundStyle(GradeColorPalette.color(for: avg, thresholds: vm.preferences.gradeThresholds))
                            }
                        }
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
}
