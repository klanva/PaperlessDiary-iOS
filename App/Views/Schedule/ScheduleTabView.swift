import SwiftUI
import DiaryCore

struct ScheduleTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var detail: LessonDetailSheetContext?
    @Namespace private var lessons
    private var date: CalendarDay { vm.scheduleDay ?? vm.today }
    private var currentSlots: [ScheduleSlot] { vm.slots(on: date) }

    private var bellDates: [Date] {
        SharedDiarySnapshotStore.bellBoundaryDates(from: vm.latestSnapshot?.todayLessons ?? [])
    }

    var body: some View {
        if embedInNavigationStack {
            NavigationStack {
                scheduleContent
            }
        } else {
            scheduleContent
        }
    }

    private var scheduleContent: some View {
        VStack(spacing: 0) {
            SchoolWeekPicker(vm: vm, selection: date, select: select)
            DiaryLoadStatus(vm: vm, day: date)

            TimelineView(.explicit(bellDates)) { context in
                let liveToday = date == vm.today ? computeLive(at: context.date) : nil
                let nowMinutes = moscowMinutes(from: context.date)
                let currentSlots = self.currentSlots

                ScrollView {
                    LazyVStack(spacing: 0) {
                        if let live = liveToday, live.phase != .finished {
                            flightyLiveHeroCard(live, nowMinutes: nowMinutes)
                                .padding(.horizontal, 16)
                                .padding(.top, 6)
                                .padding(.bottom, 14)
                        }

                        dayHeaderBar
                            .padding(.horizontal, 18)
                            .padding(.top, (liveToday != nil && liveToday?.phase != .finished) ? 2 : 8)
                            .padding(.bottom, 10)

                        if currentSlots.isEmpty && vm.calendar != nil {
                            ContentUnavailableView(
                                "Уроков нет",
                                systemImage: "calendar",
                                description: Text("На \(date.ruShortDateTitle) расписание пустое")
                            )
                            .padding(.top, 44)
                        } else {
                            let isTodayTab = date == vm.today

                            ForEach(Array(currentSlots.enumerated()), id: \.offset) { idx, slot in
                                let effectiveEnd = slot.effectiveEnd
                                let isLive = isTodayTab && slot.startMinutes <= nowMinutes && nowMinutes < effectiveEnd
                                let isPast = isTodayTab && nowMinutes >= effectiveEnd
                                let isLast = idx == currentSlots.count - 1
                                let nextBreakMinutes: Int? = {
                                    guard idx + 1 < currentSlots.count else { return nil }
                                    let gap = currentSlots[idx + 1].startMinutes - effectiveEnd
                                    return (5...60).contains(gap) ? gap : nil
                                }()

                                lessonRow(slot, isLive: isLive, isPast: isPast, isLast: isLast, live: liveToday)
                                .padding(.horizontal, 16)

                                if let breakMins = nextBreakMinutes {
                                    BreakTimelinePill(minutes: breakMins)
                                        .padding(.horizontal, 16)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 32)
                }
                .adaptiveSoftScrollEdge(.vertical)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24, coordinateSpace: .local)
                        .onEnded { value in
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard value.startLocation.x > 24,
                                  abs(dx) > 60,
                                  abs(dx) > abs(dy) * 1.8 else { return }
                            vm.haptics.trigger(.navigation)
                            select(date.addingDays(dx < 0 ? 1 : -1))
                        }
                )
                .refreshable {
                    await vm.refreshAll(forceNetwork: true)
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Уроки")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $detail) { target in
            LessonDetailSheet(context: target, vm: vm)
                .adaptiveSheetChrome(detents: [.medium, .large])
                .adaptiveZoomSheetTransition(sourceID: target.id, in: lessons)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Обновить", systemImage: "arrow.clockwise") {
                    vm.haptics.trigger(.tap)
                    Task { await vm.refreshAll(forceNetwork: true) }
                }
            }
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm, tab: .schedule)
            }
        }
    }

    private func select(_ day: CalendarDay) {
        guard vm.selectableDates.contains(day) else { return }
        vm.scheduleDay = day
        Task { await vm.ensureWeek(day) }
    }

    private func lessonRow(_ slot: ScheduleSlot, isLive: Bool, isPast: Bool, isLast: Bool, live: LiveLessonState?) -> some View {
        let card = vm.calendar?.days[date]?.items.first { $0.normalizedSubject == slot.normName && $0.order == slot.number }
            ?? HomeworkDayCard(subject: slot.subjectName, subjectId: slot.subjectId, tasks: [], order: slot.number, issuedDate: nil, isPlaceholder: true)
        let context = LessonDetailSheetContext(card: card, sectionDate: date, startTime: slot.startTimeLabel, endTime: slot.endTimeLabel)
        return Button {
            vm.haptics.trigger(.tap)
            detail = context
        } label: {
            StructuredScheduleRow(slot: slot, isLive: isLive, isPast: isPast, isLast: isLast,
                                  hasHomeworkToday: !card.isPlaceholder, liveState: isLive ? live : nil)
        }
        .buttonStyle(.plain)
        .adaptiveZoomTransitionSource(context.id, in: lessons)
    }

    private func computeLive(at date: Date) -> LiveLessonState? {
        guard let snap = vm.latestSnapshot?.forDay(CalendarDay(date: date)), !snap.todayLessons.isEmpty else { return nil }
        return SharedDiarySnapshotStore.computeLiveLesson(from: snap.todayLessons, now: date)
    }

    private var dayHeaderBar: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(date.ruWeekdayName), \(date.ruShortDateTitle)")
                .font(.title3.bold())
            Spacer()
            if !currentSlots.isEmpty {
                let firstStart = currentSlots.first?.startTimeLabel ?? ""
                let lastEnd = currentSlots.last?.endTimeLabel ?? ""
                let span = (!firstStart.isEmpty && !lastEnd.isEmpty) ? " · \(firstStart)–\(lastEnd)" : ""
                Text("\(currentSlots.count) ур.\(span)")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Flighty-Style Live Status Hero Card

    private func flightyLiveHeroCard(_ live: LiveLessonState, nowMinutes: Int) -> some View {
        let isRunning = live.phase == .inProgress
        let statusColor: Color = isRunning ? .green : Color.accentColor

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(statusColor)
                    .symbolEffect(.pulse, isActive: isRunning)

                if let lesson = live.lesson {
                    Text(isRunning ? "СЕЙЧАС · \(lesson.number) УРОК" : "СКОРО · \(lesson.number) УРОК")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(statusColor)
                }

                Spacer()

                if let start = live.startDate, let end = live.endDate, end > start {
                    Text(timerInterval: start...end, countsDown: true)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(statusColor)
                }
            }

            if let lesson = live.lesson {
                HStack(spacing: 12) {
                    SubjectIconBadge(subjectName: lesson.subjectName, size: 42)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(lesson.subjectName)
                            .font(.title3.bold())
                            .foregroundStyle(.primary)
                            .lineLimit(2)

                        HStack(spacing: 6) {
                            Text("\(lesson.startTimeLabel) – \(lesson.endTimeLabel)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)

                            if let next = live.nextLesson {
                                Text("· Дальше: \(next.subjectName) (\(next.startTimeLabel))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        if let end = currentSlots.last?.endTimeLabel {
                            Text("Конец занятий в \(end)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }

            if isRunning,
               let start = live.startDate,
               let end = live.endDate,
               end > start {
                ProgressView(timerInterval: start...end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .tint(.green)
            }

            Button {
                Task { await vm.toggleLiveLessonActivity() }
            } label: {
                Label(
                    vm.liveActivity.isActive ? "Убрать с экрана блокировки" : "Вывести на экран блокировки",
                    systemImage: vm.liveActivity.isActive ? "stop.circle.fill" : "iphone.gen3.radiowaves.left.and.right"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
            .adaptiveGlassButton(prominent: true)
            .controlSize(.regular)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(statusColor.opacity(0.24), lineWidth: 1)
        }
    }

    private func moscowMinutes(from date: Date) -> Int {
        let comps = DiaryDates.moscowCalendar.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }
}

// MARK: - Structured Vertical Bell Timeline Row

private struct StructuredScheduleRow: View {
    let slot: ScheduleSlot
    let isLive: Bool
    let isPast: Bool
    let isLast: Bool
    let hasHomeworkToday: Bool
    let liveState: LiveLessonState?

    private var durationMinutes: Int {
        slot.effectiveEnd - slot.startMinutes
    }

    var body: some View {
        let vis = SubjectVisuals.visual(for: slot.subjectName)

        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 4) {
                Text(slot.startTimeLabel ?? "\(slot.number) ур.")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isLive ? Color.green : (isPast ? Color(.tertiaryLabel) : Color.primary))

                if let endLabel = slot.endTimeLabel, !endLabel.isEmpty {
                    Text(endLabel)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }

                Circle()
                    .fill(isLive ? Color.green : (isPast ? Color.secondary.opacity(0.32) : vis.color))
                    .frame(width: isLive ? 10 : 8, height: isLive ? 10 : 8)
                    .padding(.top, 2)

                if !isLast {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.18))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 46)
            .padding(.top, 10)

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    SubjectIconBadge(subjectName: slot.subjectName, size: 32)
                        .opacity(isPast ? 0.55 : 1.0)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(slot.subjectName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isPast ? .secondary : .primary)
                            .lineLimit(2)

                        HStack(spacing: 6) {
                            Text("\(slot.number > 0 ? "\(slot.number) ур." : "Урок") · \(durationMinutes) мин")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)

                            if hasHomeworkToday {
                                Text("ДЗ")
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .foregroundStyle(vis.color)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(vis.color.opacity(0.14), in: Capsule())
                            }
                        }
                    }

                    Spacer(minLength: 6)

                    if isLive,
                       let live = liveState,
                       live.phase == .inProgress,
                       let start = live.startDate,
                       let end = live.endDate,
                       end > start {
                        Text(timerInterval: start...end, countsDown: true)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.green, in: Capsule())
                    } else if isLive {
                        Text("Сейчас")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.green, in: Capsule())
                    }
                }

                if isLive,
                   let live = liveState,
                   live.phase == .inProgress,
                   let start = live.startDate,
                   let end = live.endDate,
                   end > start {
                    ProgressView(timerInterval: start...end, countsDown: false) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(.green)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                if isLive {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.green.opacity(0.35), lineWidth: 1)
                }
            }
            .padding(.bottom, 8)
        }
    }
}

// MARK: - Structured Automatic Break Indicator

private struct BreakTimelinePill: View {
    let minutes: Int

    private var isLongBreak: Bool { minutes >= 15 }

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.secondary.opacity(0.18))
                    .frame(width: 1.5, height: 26)
            }
            .frame(width: 46)

            HStack(spacing: 6) {
                Image(systemName: isLongBreak ? "cup.and.saucer.fill" : "clock")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isLongBreak ? .orange : .secondary)

                Text(isLongBreak ? "Большая перемена · \(minutes) мин" : "Перемена · \(minutes) мин")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color(.tertiarySystemGroupedBackground), in: Capsule())

            Spacer()
        }
        .padding(.bottom, 8)
    }
}
