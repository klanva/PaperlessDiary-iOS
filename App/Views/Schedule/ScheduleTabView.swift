import SwiftUI
import DiaryCore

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
            ScrollView(.horizontal) {
                GlassControlGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(dayNames, id: \.0) { idx, shortName, _ in
                            let selected = selectedDow == idx
                            let isToday = (CalendarDay.today.isoWeekday - 1) == idx
                            Button {
                                vm.haptics.trigger(.navigation)
                                withAnimation(.spring(duration: 0.24)) {
                                    selectedDow = idx
                                }
                            } label: {
                                Text(shortName)
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 48, height: 38)
                                    .foregroundStyle(selected ? .white : (isToday ? Color.accentColor : .primary))
                                    .background {
                                        if !selected {
                                            RoundedRectangle(cornerRadius: 12)
                                                .fill(Color(.secondarySystemGroupedBackground))
                                        }
                                    }
                                    .modifier(ConditionalGlassRoundedSelection(
                                        isSelected: selected,
                                        cornerRadius: 12,
                                        id: "selectedWeekday",
                                        namespace: weekdayNamespace
                                    ))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
            .scrollIndicators(.hidden)

            ScrollView {
                LazyVStack(spacing: 10) {
                    if let live = liveToday, live.phase != .finished {
                        liveActivityBanner(live)
                            .padding(.horizontal, 16)
                    }

                    if currentSlots.isEmpty {
                        ContentUnavailableView(
                            "Уроков нет",
                            systemImage: "calendar.badge.exclamationmark",
                            description: Text("На \(dayNames.first(where: { $0.0 == selectedDow })?.2.lowercased() ?? "выбранный день") расписание пустое")
                        )
                        .padding(.top, 50)
                    } else {
                        let isTodayTab = (CalendarDay.today.isoWeekday - 1) == selectedDow
                        let nowMinutes = currentMoscowMinutes()

                        ForEach(Array(currentSlots.enumerated()), id: \.offset) { _, slot in
                            let isLive = isTodayTab && slot.startMinutes <= nowMinutes && nowMinutes < max(slot.endMinutes, slot.startMinutes + 45)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 12) {
                                    Text("\(slot.number > 0 ? slot.number : 0)")
                                        .font(.headline.bold())
                                        .foregroundStyle(isLive ? .white : Color.accentColor)
                                        .frame(width: 34, height: 34)
                                        .background(
                                            Circle().fill(isLive ? Color.accentColor : Color.accentColor.opacity(0.14))
                                        )

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(slot.subjectName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        if let start = slot.startTimeLabel {
                                            let end = slot.endTimeLabel ?? ""
                                            Text(end.isEmpty ? start : "\(start) – \(end)")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(isLive ? Color.accentColor : .secondary)
                                        }
                                    }

                                    Spacer()

                                    if isLive,
                                       let live = liveToday,
                                       live.phase == .inProgress,
                                       let start = live.startDate,
                                       let end = live.endDate,
                                       end > start {
                                        Text(timerInterval: start...end, countsDown: true)
                                            .font(.caption.monospacedDigit().bold())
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
                                            .background(Color.accentColor, in: Capsule())
                                    }
                                }

                                if isLive,
                                   let live = liveToday,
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
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                            .padding(.horizontal, 16)
                        }
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .adaptiveSoftScrollEdge(.top)
            .refreshable {
                await vm.refreshAll(forceNetwork: true)
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Уроки")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
        .toolbar {
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Обновить", systemImage: "arrow.clockwise") {
                    vm.haptics.trigger(.tap)
                    Task { await vm.refreshAll(forceNetwork: true) }
                }
            }
        }
    }

    @ViewBuilder
    private func liveActivityBanner(_ live: LiveLessonState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: vm.liveActivity.isActive ? "timer.circle.fill" : "sparkles.rectangle.stack.fill")
                    .font(.title2)
                    .foregroundStyle(vm.liveActivity.isActive ? .green : Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: vm.liveActivity.isActive)

                VStack(alignment: .leading, spacing: 2) {
                    if let lesson = live.lesson {
                        Text(live.phase == .inProgress ? "Сейчас: \(lesson.subjectName)" : "Следующий: \(lesson.subjectName)")
                            .font(.subheadline.weight(.semibold))
                    }
                    if let start = live.startDate, let end = live.endDate, end > start {
                        HStack(spacing: 4) {
                            Text(live.phase == .inProgress ? "До звонка:" : "Начало через:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(timerInterval: start...end, countsDown: true)
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(live.phase == .inProgress ? .green : Color.accentColor)
                        }
                    }
                }
                Spacer()
            }

            Button {
                Task { await vm.toggleLiveLessonActivity() }
            } label: {
                Label(
                    vm.liveActivity.isActive ? "Остановить на экране блокировки" : "Вывести на экран блокировки",
                    systemImage: vm.liveActivity.isActive ? "stop.circle.fill" : "iphone.gen3.radiowaves.left.and.right"
                )
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
            .adaptiveGlassButton(prominent: true)
            .controlSize(.regular)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func currentMoscowMinutes() -> Int {
        let comps = DiaryDates.moscowCalendar.dateComponents([.hour, .minute], from: Date())
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }
}
