import WidgetKit
import SwiftUI
import DiaryCore

struct NextLessonEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedDiarySnapshot?
    let liveState: LiveLessonState
}

struct NextLessonProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextLessonEntry {
        let sampleSlots = [
            SharedLessonSlot(number: 1, subjectName: "Алгебра", startMinutes: 540, endMinutes: 585, startTimeLabel: "09:00", endTimeLabel: "09:45"),
            SharedLessonSlot(number: 2, subjectName: "Физика", startMinutes: 595, endMinutes: 640, startTimeLabel: "09:55", endTimeLabel: "10:40")
        ]
        let snap = SharedDiarySnapshot(
            studentName: "Ученик",
            groupName: "9А",
            todayIsoDate: CalendarDay.today.isoString,
            todayLessons: sampleSlots,
            tomorrowTitle: "завтра",
            tomorrowIsoDate: CalendarDay.today.addingDays(1).isoString,
            tomorrowRemainingCount: 3,
            tomorrowTotalCount: 5,
            tomorrowTasks: [],
            overallAverageText: "4,65",
            overallAverageValue: 4.65,
            topSubjectAverages: [:]
        )
        return NextLessonEntry(
            date: Date(),
            snapshot: snap,
            liveState: SharedDiarySnapshotStore.computeLiveLesson(from: sampleSlots)
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (NextLessonEntry) -> Void) {
        let now = Date()
        let snap = SharedDiarySnapshotStore.load()?.forDay()
        let live = SharedDiarySnapshotStore.computeLiveLesson(from: snap?.todayLessons ?? [], now: now)
        completion(NextLessonEntry(date: now, snapshot: snap, liveState: live))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextLessonEntry>) -> Void) {
        let now = Date()
        let snap = SharedDiarySnapshotStore.load()?.forDay()
        let slots = snap?.todayLessons ?? []
        let entries = SharedDiarySnapshotStore.bellBoundaryDates(from: slots, now: now).map { dt in
            let entry = snap?.forDay(CalendarDay(date: dt))
            return NextLessonEntry(
                date: dt,
                snapshot: entry,
                liveState: SharedDiarySnapshotStore.computeLiveLesson(from: entry?.todayLessons ?? [], now: dt)
            )
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct NextLessonWidget: Widget {
    let kind = "NextLessonWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextLessonProvider()) { entry in
            NextLessonWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Следующий урок")
        .description("Показывает текущий или ближайший урок и отсчёт до звонка.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryRectangular,
            .accessoryCircular,
            .accessoryInline
        ])
    }
}

private struct NextLessonWidgetView: View {
    let entry: NextLessonEntry
    @Environment(\.widgetFamily) private var family

    private var emptyTitle: String {
        guard let snapshot = entry.snapshot else { return "Откройте Дневник" }
        return snapshot.todayLessons.isEmpty ? "Сегодня уроков нет" : "Уроки завершены"
    }

    private var timingLabel: String {
        entry.liveState.phase == .inProgress ? "До звонка" : "До начала"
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
        .widgetURL(URL(string: "paperlessdiary://schedule"))
    }

    @ViewBuilder
    private var inlineLockView: some View {
        if let lesson = entry.liveState.lesson {
            Label("\(lesson.number) · \(lesson.subjectName)", systemImage: "book.closed")
        } else {
            Label(emptyTitle, systemImage: entry.snapshot == nil ? "calendar" : "checkmark.circle")
        }
    }

    @ViewBuilder
    private var circularLockView: some View {
        if let lesson = entry.liveState.lesson {
            VStack(spacing: 1) {
                Text("\(lesson.number)")
                    .font(.headline.bold())
                Text(lesson.startTimeLabel)
                    .font(.caption2.monospacedDigit())
                    .minimumScaleFactor(0.7)
            }
            .widgetAccentable()
        } else {
            Image(systemName: entry.snapshot == nil ? "calendar" : "checkmark.circle.fill")
                .font(.title2)
                .widgetAccentable()
        }
    }

    @ViewBuilder
    private var rectangularLockView: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let lesson = entry.liveState.lesson {
                Text(entry.liveState.phase == .inProgress ? "Идёт \(lesson.number) урок" : "Следующий · \(lesson.number) урок")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .widgetAccentable()

                Text(lesson.subjectName)
                    .font(.headline)
                    .lineLimit(1)

                if entry.liveState.showsAccessory, let start = entry.liveState.startDate,
                   let end = entry.liveState.endDate, end > start {
                    Text(timerInterval: start...end, countsDown: true)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(lesson.startTimeLabel) – \(lesson.endTimeLabel)")
                        .font(.caption.monospacedDigit())
                }
            } else {
                Text(emptyTitle)
                    .font(.headline)
                    .lineLimit(1)
                if let snap = entry.snapshot, snap.tomorrowRemainingCount > 0 {
                    Text("На \(snap.tomorrowTitle) · осталось \(snap.tomorrowRemainingCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var smallHomeView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "calendar.badge.clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .widgetAccentable()
                Spacer()
                if let lesson = entry.liveState.lesson {
                    Text("\(lesson.number) урок")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            if let lesson = entry.liveState.lesson {
                Spacer(minLength: 2)
                Text(lesson.subjectName)
                    .font(.headline)
                    .lineLimit(2)

                if entry.liveState.showsAccessory, let start = entry.liveState.startDate,
                   let end = entry.liveState.endDate, end > start {
                    Text(timerInterval: start...end, countsDown: true)
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(entry.liveState.phase == .inProgress ? GradeColorPalette.color(forGrade: 5) : Color.accentColor)
                        .widgetAccentable()
                    Text(timingLabel).font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("\(lesson.startTimeLabel) – \(lesson.endTimeLabel)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else {
                Spacer()
                Text(emptyTitle)
                    .font(.subheadline.weight(.semibold))
                if let snap = entry.snapshot, snap.tomorrowRemainingCount > 0 {
                    Text("ДЗ · осталось \(snap.tomorrowRemainingCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var mediumHomeView: some View {
        HStack(spacing: 12) {
            smallHomeView
                .frame(maxWidth: .infinity)

            if let snap = entry.snapshot,
               let next = snap.followingLessons(after: entry.liveState.lesson, limit: 3),
               let destination = URL(string: "paperlessdiary://schedule?date=\(next.day.isoString)") {
                Divider()
                Link(destination: destination) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(next.day.isoString == snap.todayIsoDate ? "Далее" : next.day.ruShortDateTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(next.lessons) { slot in
                            HStack(spacing: 6) {
                                Text(slot.subjectName)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Text(slot.startTimeLabel)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
