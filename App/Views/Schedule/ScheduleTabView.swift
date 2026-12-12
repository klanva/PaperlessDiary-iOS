import SwiftUI
import DiaryCore

/// Flighty + Structured-inspired Bell Schedule with Live Hero Status card,
/// circular Apple Calendar weekday strip, swipe navigation, vertical timeline,
/// and automatic break pills between lessons.
struct ScheduleTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var selectedDow: Int = max(0, min(5, CalendarDay.today.isoWeekday - 1))
    @Namespace private var weekdayNamespace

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

    private var liveToday: LiveLessonState? {
        guard let snap = vm.latestSnapshot, !snap.todayLessons.isEmpty else { return nil }
        return SharedDiarySnapshotStore.computeLiveLesson(from: snap.todayLessons)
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
            circularWeekdayStrip

            ScrollView {
                LazyVStack(spacing: 0) {
                    if let live = liveToday, live.phase != .finished {
                        flightyLiveHeroCard(live)
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                            .padding(.bottom, 14)
                    }

                    dayHeaderBar
                        .padding(.horizontal, 18)
                        .padding(.top, (liveToday != nil && liveToday?.phase != .finished) ? 2 : 10)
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
                        let nowMinutes = currentMoscowMinutes()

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
                        vm.haptics.trigger(.navigation)
                        withAnimation(.spring(duration: 0.28, bounce: 0.15)) {
                            selectedDow = next
                        }
                    }
            )
            .refreshable {
                await vm.refreshAll(forceNetwork: true)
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
                StudentHeaderToolbar(vm: vm)
            }
        }
    }

    // MARK: - Apple Calendar Circular Weekday Strip

    private var circularWeekdayStrip: some View {
        VStack(spacing: 0) {
            GlassControlGroup(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(dayNames, id: \.0) { idx, shortName, _ in
                        let selected = selectedDow == idx
                        let isToday = (CalendarDay.today.isoWeekday - 1) == idx
                        let count = (0..<vm.weeklySchedule.count).contains(idx) ? vm.weeklySchedule[idx].count : 0

                        Button {
                            vm.haptics.trigger(.navigation)
                            withAnimation(.spring(duration: 0.26, bounce: 0.16)) {
                                selectedDow = idx
                            }
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Text(shortName)
                                        .font(.system(size: 14, weight: selected || isToday ? .bold : .medium, design: .rounded))
                                        .foregroundStyle(selected ? .white : (isToday ? Color.accentColor : .primary))
                                }
                                .frame(width: 40, height: 40)
                                .modifier(ConditionalGlassCapsuleSelection(
                                    isSelected: selected,
                                    id: "selectedScheduleWeekday",
                                    namespace: weekdayNamespace
                                ))
                                .overlay {
                                    if isToday && !selected {
                                        Circle()
                                            .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5)
                                    }
                                }

                                Circle()
                                    .fill(count > 0 ? Color.accentColor.opacity(selected ? 0.9 : 0.35) : Color.clear)
                                    .frame(width: 4, height: 4)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }

            Divider()
                .opacity(0.45)
        }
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

    // MARK: - Flighty-Style Live Status Hero Card

    private func flightyLiveHeroCard(_ live: LiveLessonState) -> some View {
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
                VStack(alignment: .leading, spacing: 3) {
                    Text(lesson.subjectName)
                        .font(.title3.bold())
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    HStack(spacing: 8) {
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

    private func currentMoscowMinutes() -> Int {
        let comps = DiaryDates.moscowCalendar.dateComponents([.hour, .minute], from: Date())
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }
}

// MARK: - Structured Vertical Bell Timeline Row

private struct StructuredScheduleRow: View {
    let slot: ScheduleSlot
    let isLive: Bool
    let isPast: Bool
    let isLast: Bool
    let liveState: LiveLessonState?

    private var durationMinutes: Int {
        let end = max(slot.endMinutes, slot.startMinutes + 45)
        return max(30, end - slot.startMinutes)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Left time & rail column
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
                    .fill(isLive ? Color.green : (isPast ? Color.secondary.opacity(0.32) : Color.accentColor))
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

            // Right clean inset lesson card
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    Text("\(slot.number > 0 ? slot.number : 0)")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(isLive ? .white : (isPast ? .secondary : Color.accentColor))
                        .frame(width: 28, height: 28)
                        .background(
                            Circle().fill(isLive ? Color.green : (isPast ? Color(.tertiarySystemFill) : Color.accentColor.opacity(0.14)))
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(slot.subjectName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isPast ? .secondary : .primary)
                            .lineLimit(2)

                        Text("\(durationMinutes) мин")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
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
