import SwiftUI
import DiaryCore

/// Flighty + Structured-inspired Bell Schedule featuring:
/// - Native iOS 26/27 Liquid Glass segmented weekday picker with draggable magnifying lens
/// - Zero-CPU `TimelineView(.explicit(...))` live bell transitions
/// - Flighty Live Status Hero card + Structured vertical timeline with automatic break pills
struct ScheduleTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var selectedDow: Int = max(0, min(5, CalendarDay.today.isoWeekday - 1))

    private let dayNames = [
        (0, "Пн", "Понедельник"),
        (1, "Вт", "Вторник"),
        (2, "Ср", "Среда"),
        (3, "Чт", "Четверг"),
        (4, "Пт", "Пятница"),
        (5, "Сб", "Суббота")
    ]

    private var currentSlots: [ScheduleSlot] {
        guard (0..<vm.weeklySchedule.count).contains(selectedDow) else { return [] }
        return vm.weeklySchedule[selectedDow]
    }

    private var selectedDayFullName: String {
        dayNames.first(where: { $0.0 == selectedDow })?.2 ?? "Расписание"
    }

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
            // Native iOS 26/27 segmented control with draggable Liquid Glass magnifying lens
            Picker("День недели", selection: $selectedDow) {
                ForEach(dayNames, id: \.0) { idx, shortName, _ in
                    Text(shortName).tag(idx)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .onChange(of: selectedDow) { _, _ in
                vm.haptics.trigger(.navigation)
            }

            TimelineView(.explicit(bellDates)) { context in
                let liveToday = computeLive(at: context.date)
                let nowMinutes = moscowMinutes(from: context.date)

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

                        if currentSlots.isEmpty {
                            ContentUnavailableView(
                                "Уроков нет",
                                systemImage: "calendar.badge.exclamationmark",
                                description: Text("На \(selectedDayFullName.lowercased()) расписание пустое")
                            )
                            .padding(.top, 44)
                        } else {
                            let isTodayTab = (CalendarDay.today.isoWeekday - 1) == selectedDow
                            let todayHwNorms = todayHomeworkSubjectSet()

                            ForEach(Array(currentSlots.enumerated()), id: \.offset) { idx, slot in
                                let effectiveEnd = max(slot.endMinutes, slot.startMinutes + 45)
                                let isLive = isTodayTab && slot.startMinutes <= nowMinutes && nowMinutes < effectiveEnd
                                let isPast = isTodayTab && nowMinutes >= effectiveEnd
                                let isLast = idx == currentSlots.count - 1
                                let nextBreakMinutes: Int? = {
                                    guard idx + 1 < currentSlots.count else { return nil }
                                    let gap = currentSlots[idx + 1].startMinutes - effectiveEnd
                                    return (5...60).contains(gap) ? gap : nil
                                }()

                                StructuredScheduleRow(
                                    slot: slot,
                                    isLive: isLive,
                                    isPast: isPast,
                                    isLast: isLast && nextBreakMinutes == nil,
                                    hasHomeworkToday: isTodayTab && todayHwNorms.contains(slot.normName),
                                    liveState: isLive ? liveToday : nil
                                )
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
                            let next = selectedDow + (dx < 0 ? 1 : -1)
                            guard (0...5).contains(next) else { return }
                            withAnimation(.spring(duration: 0.28, bounce: 0.15)) {
                                selectedDow = next
                            }
                        }
                )
                .refreshable {
                    await vm.refreshAll(forceNetwork: true)
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Уроки")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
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

    private func computeLive(at date: Date) -> LiveLessonState? {
        guard let snap = vm.latestSnapshot, !snap.todayLessons.isEmpty else { return nil }
        return SharedDiarySnapshotStore.computeLiveLesson(from: snap.todayLessons, now: date)
    }

    private var dayHeaderBar: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(selectedDayFullName)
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

    private func todayHomeworkSubjectSet() -> Set<String> {
        guard let sec = vm.diarySections.first(where: { $0.date == .today }) else { return [] }
        return Set(sec.items.filter { !$0.isPlaceholder }.map(\.normalizedSubject))
    }

    private func remainingSchoolDayText(nowMinutes: Int) -> String? {
        guard let lastSlot = vm.latestSnapshot?.todayLessons.max(by: { $0.startMinutes < $1.startMinutes }) else {
            return nil
        }
        let endMin = lastSlot.endMinutes > lastSlot.startMinutes ? lastSlot.endMinutes : (lastSlot.startMinutes + 45)
        let left = endMin - nowMinutes
        guard left > 0 else { return nil }
        let h = left / 60
        let m = left % 60
        if h > 0 && m > 0 { return "До конца дня: \(h) ч \(m) мин" }
        if h > 0 { return "До конца дня: \(h) ч" }
        return "До конца дня: \(m) мин"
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

                        if let dayLeft = remainingSchoolDayText(nowMinutes: nowMinutes) {
                            Text(dayLeft)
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
        let end = max(slot.endMinutes, slot.startMinutes + 45)
        return max(30, end - slot.startMinutes)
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
