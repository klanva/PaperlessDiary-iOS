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
        let snap = SharedDiarySnapshotStore.load()
        let live = SharedDiarySnapshotStore.computeLiveLesson(from: snap?.todayLessons ?? [], now: now)
        completion(NextLessonEntry(date: now, snapshot: snap, liveState: live))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextLessonEntry>) -> Void) {
        let now = Date()
        let snap = SharedDiarySnapshotStore.load()
        let slots = snap?.todayLessons ?? []

        var timestamps: [Date] = [now]
        let cal = DiaryDates.moscowCalendar
        let today = CalendarDay(date: now, calendar: cal)

        for slot in slots {
            if slot.startMinutes > 0 {
                let startDt = today.toDate(hour: slot.startMinutes / 60, minute: slot.startMinutes % 60, calendar: cal)
                if startDt > now { timestamps.append(startDt) }
            }
            let endMin = slot.endMinutes > slot.startMinutes ? slot.endMinutes : (slot.startMinutes + 45)
            if endMin > 0 {
                let endDt = today.toDate(hour: endMin / 60, minute: endMin % 60, calendar: cal)
                if endDt > now { timestamps.append(endDt) }
            }
        }

        let uniqueDates = Array(Set(timestamps)).sorted()
        let entries = uniqueDates.map { dt in
            NextLessonEntry(
                date: dt,
                snapshot: snap,
                liveState: SharedDiarySnapshotStore.computeLiveLesson(from: slots, now: dt, calendar: cal)
            )
        }

        let nextMorning = today.addingDays(1).toDate(hour: 7, minute: 30, calendar: cal)
        completion(Timeline(entries: entries, policy: .after(nextMorning)))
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
            Label("Уроки завершены", systemImage: "checkmark.circle")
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
            Image(systemName: "checkmark.circle.fill")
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

                if let start = entry.liveState.startDate, let end = entry.liveState.endDate, end > start {
                    Text(timerInterval: start...end, countsDown: true)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(lesson.startTimeLabel) – \(lesson.endTimeLabel)")
                        .font(.caption.monospacedDigit())
                }
            } else {
                Text("Уроки на сегодня всё")
                    .font(.headline)
                    .lineLimit(1)
                if let snap = entry.snapshot {
                    Text("ДЗ на \(snap.tomorrowTitle): \(snap.tomorrowRemainingCount) шт.")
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

                if let start = entry.liveState.startDate, let end = entry.liveState.endDate, end > start {
                    Text(timerInterval: start...end, countsDown: true)
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(entry.liveState.phase == .inProgress ? .green : Color.accentColor)
                        .widgetAccentable()
                }
                Text("\(lesson.startTimeLabel) – \(lesson.endTimeLabel)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Spacer()
                Text("Уроки завершены")
                    .font(.subheadline.weight(.semibold))
                if let snap = entry.snapshot {
                    Text("ДЗ: \(snap.tomorrowRemainingCount) шт.")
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

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Text("Расписание")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                let upcoming = upcomingSlots(limit: 3)
                if upcoming.isEmpty {
                    Text("Нет уроков")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ForEach(upcoming) { slot in
                        HStack(spacing: 6) {
                            Text("\(slot.number).")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(slot.subjectName)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(slot.startTimeLabel)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func upcomingSlots(limit: Int) -> [SharedLessonSlot] {
        guard let all = entry.snapshot?.todayLessons, !all.isEmpty else { return [] }
        if let activeNum = entry.liveState.lesson?.number,
           let idx = all.firstIndex(where: { $0.number == activeNum }) {
            return Array(all.dropFirst(idx).prefix(limit))
        }
        return Array(all.prefix(limit))
    }
}
