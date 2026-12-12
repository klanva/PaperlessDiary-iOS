import SwiftUI
import DiaryCore

struct LessonDetailSheetContext: Identifiable, Hashable {
    var id: String { "\(sectionDate.isoString)|\(card.id)" }
    let card: HomeworkDayCard
    let sectionDate: CalendarDay
    let startTime: String?
    let endTime: String?
}

/// Apple Calendar / Things 3-inspired full lesson sheet launched via iOS 26 zoom morphing
/// from any lesson card in the Diary timeline.
struct LessonDetailSheet: View {
    let context: LessonDetailSheetContext
    let vm: AppViewModel

    @Environment(\.dismiss) private var dismiss

    private var card: HomeworkDayCard { context.card }
    private var vis: SubjectVisual { SubjectVisuals.visual(for: card.subject) }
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

                            HStack(spacing: 6) {
                                Text("\(context.sectionDate.ruWeekdayName), \(context.sectionDate.ruShortDateTitle)")
                                if let start = context.startTime, !start.isEmpty {
                                    let end = context.endTime ?? ""
                                    Text("·")
                                    Text(end.isEmpty ? start : "\(start)–\(end)")
                                        .monospacedDigit()
                                }
                            }
                            .font(.caption)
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
                }

                // Homework Tasks & Attachments
                Section {
                    if card.isPlaceholder {
                        Label("Домашнего задания на этот урок нет", systemImage: "checkmark.seal")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(card.tasks.enumerated()), id: \.offset) { _, task in
                            let raw = HomeworkTextFormatter.fixGluedURLs(
                                task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            )
                            let hasText = !raw.isEmpty && raw != HomeworkTransferEngine.noDataText
                            let urls = hasText ? HomeworkTextFormatter.extractURLs(from: raw) : []

                            VStack(alignment: .leading, spacing: 10) {
                                if hasText {
                                    Text(HomeworkTextFormatter.displayText(from: raw))
                                        .font(.body)
                                        .strikethrough(isDone)
                                        .foregroundStyle(isDone ? .secondary : .primary)
                                        .textSelection(.enabled)
                                }

                                if !urls.isEmpty {
                                    FlowWrapStack(spacing: 8) {
                                        ForEach(urls, id: \.absoluteString) { url in
                                            Link(destination: url) {
                                                Label(url.host ?? "Открыть ссылку", systemImage: "arrow.up.right.square")
                                                    .font(.caption.weight(.semibold))
                                                    .padding(.horizontal, 11)
                                                    .padding(.vertical, 6)
                                                    .background(vis.color.opacity(0.14), in: Capsule())
                                                    .foregroundStyle(vis.color)
                                            }
                                        }
                                    }
                                }

                                if let files = task.files, !files.isEmpty {
                                    FlowWrapStack(spacing: 8) {
                                        ForEach(files) { file in
                                            Button {
                                                Task { await vm.openAttachment(file) }
                                            } label: {
                                                Label(file.displayName, systemImage: "paperclip")
                                                    .font(.caption.weight(.semibold))
                                                    .lineLimit(1)
                                            }
                                            .adaptiveGlassButton(prominent: false)
                                            .buttonBorderShape(.capsule)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }

                        if let issued = card.issuedDate, vm.preferences.isTransferHwEnabled, issued != context.sectionDate {
                            Label("Задано на уроке \(issued.ruShortDateTitle)", systemImage: "arrow.turn.down.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Домашнее задание")
                }

                // Quick Interactive Liquid Glass Actions
                if !card.isPlaceholder {
                    Section {
                        GlassControlGroup(spacing: 10) {
                            VStack(spacing: 10) {
                                Button {
                                    withAnimation(.spring(duration: 0.28)) {
                                        vm.toggleDiaryCardCompleted(card, on: context.sectionDate)
                                    }
                                } label: {
                                    Label(
                                        isDone ? "Вернуть в список дел" : "Отметить выполненным",
                                        systemImage: isDone ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill"
                                    )
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                }
                                .adaptiveGlassButton(prominent: !isDone)

                                HStack(spacing: 10) {
                                    Button {
                                        vm.copyHomeworkText(copyableText)
                                    } label: {
                                        Label("Копировать", systemImage: "doc.on.doc")
                                            .font(.subheadline.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                    }
                                    .adaptiveGlassButton(prominent: false)

                                    ShareLink(item: copyableText) {
                                        Label("Поделиться", systemImage: "square.and.arrow.up")
                                            .font(.subheadline.weight(.semibold))
                                            .frame(maxWidth: .infinity)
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
                                Text(GradeCalculator.formatAverage(avg))
                                    .font(.subheadline.monospacedDigit().bold())
                                    .foregroundStyle(GradeColorPalette.color(for: avg, thresholds: vm.preferences.gradeThresholds))
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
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
