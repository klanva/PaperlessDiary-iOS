import WidgetKit
import SwiftUI
import DiaryCore

struct HomeworkWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedDiarySnapshot?
}

struct HomeworkWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> HomeworkWidgetEntry {
        let sample = SharedDiarySnapshot(
            studentName: "Ученик",
            groupName: "9А",
            todayIsoDate: CalendarDay.today.isoString,
            todayLessons: [],
            tomorrowTitle: "завтра",
            tomorrowIsoDate: CalendarDay.today.addingDays(1).isoString,
            tomorrowRemainingCount: 2,
            tomorrowTotalCount: 3,
            tomorrowTasks: [
                SharedHomeworkPreview(id: "1", subject: "Алгебра", text: "№ 245, 248 (а, б)", isCompleted: false),
                SharedHomeworkPreview(id: "2", subject: "История", text: "Параграф 14, конспект", isCompleted: false),
                SharedHomeworkPreview(id: "3", subject: "Физика", text: "Задачи 3-5", isCompleted: true)
            ],
            overallAverageText: "4,65",
            overallAverageValue: 4.65,
            topSubjectAverages: [:]
        )
        return HomeworkWidgetEntry(date: Date(), snapshot: sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeworkWidgetEntry) -> Void) {
        completion(HomeworkWidgetEntry(date: Date(), snapshot: SharedDiarySnapshotStore.load()?.forDay()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeworkWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = SharedDiarySnapshotStore.load()
        let midnight = CalendarDay(date: now).addingDays(1).toDate(hour: 0)
        let entries = [now, midnight].map { HomeworkWidgetEntry(date: $0, snapshot: snapshot?.forDay(CalendarDay(date: $0))) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct HomeworkWidget: Widget {
    let kind = "HomeworkWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HomeworkWidgetProvider()) { entry in
            HomeworkWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Домашние задания")
        .description("Показывает задания на следующий учебный день. Отметьте готовые прямо в виджете.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryRectangular,
            .accessoryCircular,
            .accessoryInline
        ])
    }
}

private struct HomeworkWidgetView: View {
    let entry: HomeworkWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var snap: SharedDiarySnapshot? {
        entry.snapshot.flatMap { $0.homeworkAvailable ? $0 : nil }
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                inlineLockView
            case .accessoryCircular:
                circularLockView
            case .accessoryRectangular:
                rectangularLockView
            case .systemMedium:
                mediumHomeView
            default:
                smallHomeView
            }
        }
        .widgetURL(URL(string: entry.snapshot.map { "paperlessdiary://diary?date=\($0.tomorrowIsoDate)" } ?? "paperlessdiary://planner"))
    }

    @ViewBuilder
    private var inlineLockView: some View {
        if let snap {
            Label("ДЗ на \(snap.tomorrowTitle): \(snap.tomorrowRemainingCount)", systemImage: "checklist")
        } else {
            Label("Откройте Дневник", systemImage: "checklist")
        }
    }

    @ViewBuilder
    private var circularLockView: some View {
        if let snap, snap.tomorrowTotalCount > 0 {
            let total = Double(snap.tomorrowTotalCount)
            Gauge(value: max(0, total - Double(snap.tomorrowRemainingCount)), in: 0...total) {
                Text("ДЗ")
            } currentValueLabel: {
                Text("\(snap.tomorrowRemainingCount)").font(.headline.bold())
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
        } else {
            Text(snap == nil ? "—" : "Нет ДЗ").font(.caption.bold())
        }
    }

    @ViewBuilder
    private var rectangularLockView: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let snap {
                HStack {
                    Text("ДЗ · \(snap.tomorrowTitle)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .widgetAccentable()
                    Spacer()
                    if let avg = snap.overallAverageText {
                        Text("Ср. \(avg)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                    }
                }
                if snap.tomorrowRemainingCount == 0 && snap.tomorrowTotalCount > 0 {
                    Text("Всё выполнено!")
                        .font(.headline)
                } else if let firstActive = snap.tomorrowTasks.first(where: { !$0.isCompleted }) {
                    Text("Осталось \(snap.tomorrowRemainingCount): \(firstActive.subject)")
                        .font(.headline)
                        .lineLimit(1)
                    Text(firstActive.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Заданий нет")
                        .font(.caption)
                }
            } else {
                Text("Откройте Дневник")
                    .font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var smallHomeView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(snap.map { "На \($0.tomorrowTitle)" } ?? "ДЗ", systemImage: "checklist")
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .widgetAccentable()
                Spacer()
                if let avg = snap?.overallAverageText {
                    let badgeColor = GradeColorPalette.color(for: snap?.overallAverageValue,
                        thresholds: GradeThresholds(cutoff: snap?.gradeCutoff ?? GradeThresholds.defaultCutoff))
                    Text(avg)
                        .font(.caption.monospacedDigit().bold())
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(badgeColor.opacity(0.15), in: Capsule())
                }
            }

            Spacer(minLength: 2)

            if let snap {
                if snap.tomorrowRemainingCount > 0 {
                    Text("Осталось").font(.caption).foregroundStyle(.secondary)
                }
                Text(snap.tomorrowTotalCount == 0 ? "Нет ДЗ" : (snap.tomorrowRemainingCount == 0 ? "Готово" : "\(snap.tomorrowRemainingCount) из \(snap.tomorrowTotalCount)"))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(snap.tomorrowRemainingCount == 0 && snap.tomorrowTotalCount > 0
                                     ? GradeColorPalette.color(forGrade: 5) : Color.primary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            } else {
                Text("Нет данных")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var mediumHomeView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(snap.map { "ДЗ на \($0.tomorrowTitle)" } ?? "Домашние задания", systemImage: "checklist")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .widgetAccentable()
                Spacer()
                if let snap, snap.tomorrowTotalCount > 0 {
                    Text(snap.tomorrowRemainingCount == 0 ? "Готово" : "Осталось \(snap.tomorrowRemainingCount)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(snap.tomorrowRemainingCount == 0 ? GradeColorPalette.color(forGrade: 5) : Color.secondary)
                }
            }

            if let tasks = snap?.tomorrowTasks, !tasks.isEmpty {
                ForEach(tasks.sorted { !$0.isCompleted && $1.isCompleted }.prefix(4)) { item in
                    Button(intent: ToggleHomeworkWidgetIntent(taskId: item.id)) {
                        HStack(spacing: 6) {
                            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.caption)
                                .foregroundStyle(item.isCompleted ? .green : Color.accentColor)
                            Text(item.subject)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(item.text)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .strikethrough(item.isCompleted)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Spacer()
                Text(snap == nil ? "Откройте Дневник для обновления" : "Заданий нет")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
