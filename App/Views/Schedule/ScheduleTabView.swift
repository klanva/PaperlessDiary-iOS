import SwiftUI
import DiaryCore

struct ScheduleTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var detail: LessonDetailSheetContext?
    @State private var showCalendar = false
    @State private var pickerDate = Date()
    @Namespace private var lessons
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private var date: CalendarDay { vm.scheduleDay ?? vm.today }
    private var currentSlots: [ScheduleSlot] { vm.slots(on: date) }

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
            SchoolWeekPicker(vm: vm, selection: date, onCalendar: {
                pickerDate = date.toDate()
                showCalendar = true
            }, select: select)
            DiaryLoadStatus(vm: vm, day: date)

            let liveToday = date == vm.today ? vm.liveLesson : nil
            let nowMinutes = moscowMinutes(from: vm.bellTime)
            let currentSlots = self.currentSlots
            ScrollView {
                    LazyVStack(spacing: 0) {
                        if let live = liveToday, live.phase != .finished {
                            flightyLiveHeroCard(live)
                                .padding(.horizontal, 16)
                                .padding(.top, 6)
                                .padding(.bottom, 14)
                        }

                        dayHeaderBar
                            .padding(.horizontal, 18)
                            .padding(.top, (liveToday != nil && liveToday?.phase != .finished) ? 2 : 8)
                            .padding(.bottom, 10)

                        if currentSlots.isEmpty, vm.calendar?.days[date] != nil {
                            ContentUnavailableView {
                                Label("Уроков нет", systemImage: "calendar")
                            } description: {
                                Text("На \(date.ruShortDateTitle) расписание пустое")
                            } actions: {
                                if let next = vm.nextSchoolDay(after: date) {
                                    Button("К \(next.ruShortDateTitle)") { select(next) }.adaptiveGlassButton()
                                }
                            }
                            .padding(.top, 44)
                        } else {
                            let isTodayTab = date == vm.today
                            let reduced = reduceMotion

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

                                lessonRow(slot, isLive: isLive, isPast: isPast, isLast: isLast)
                                    .padding(.horizontal, 16)
                                    .scrollTransition(.interactive, axis: .vertical) { content, phase in
                                        content
                                            .scaleEffect(reduced || phase.isIdentity ? 1.0 : 0.985)
                                            .opacity(reduced || phase.isIdentity ? 1.0 : 0.94)
                                    }

                                if let breakMins = nextBreakMinutes {
                                    BreakTimelinePill(minutes: breakMins)
                                        .padding(.horizontal, 16)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 32)
                }
                .id(date)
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
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Уроки")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $detail) { target in
            LessonDetailSheet(context: target, vm: vm)
                .adaptiveSheetChrome(detents: target.detents(for: typeSize))
                .adaptiveZoomSheetTransition(sourceID: target.id, in: lessons)
        }
        .sheet(isPresented: $showCalendar) { calendarSheet }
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

    private var calendarSheet: some View {
        let bounds = vm.selectableDates
        return NavigationStack {
            ScrollView {
                DatePicker("Выберите дату", selection: $pickerDate,
                           in: bounds.lowerBound.toDate(hour: 0)...bounds.upperBound.toDate(hour: 23, minute: 59),
                           displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.calendar, DiaryDates.moscowCalendar)
                    .environment(\.timeZone, DiaryDates.moscowTimeZone)
                    .padding(.horizontal)
            }
            .navigationTitle("Календарь")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { showCalendar = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        showCalendar = false
                        select(CalendarDay(date: pickerDate))
                    }
                }
            }
        }
        .adaptiveSheetChrome(detents: [.height(456), .large])
    }

    private func select(_ day: CalendarDay) {
        guard vm.selectableDates.contains(day) else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            vm.scheduleDay = day
        }
        Task { await vm.ensureWeek(day) }
    }

    private func lessonRow(_ slot: ScheduleSlot, isLive: Bool, isPast: Bool, isLast: Bool) -> some View {
        let card = vm.calendar?.days[date]?.items.first { $0.normalizedSubject == slot.normName && $0.order == slot.number }
            ?? HomeworkDayCard(subject: slot.subjectName, subjectId: slot.subjectId, tasks: [], order: slot.number, issuedDate: nil, isPlaceholder: true)
        let context = LessonDetailSheetContext(card: card, sectionDate: date, startTime: slot.startTimeLabel, endTime: slot.endTimeLabel)
        return Button {
            vm.haptics.trigger(.tap)
            detail = context
        } label: {
            StructuredScheduleRow(slot: slot, isLive: isLive, isPast: isPast, isLast: isLast,
                                   hasHomeworkToday: !card.isPlaceholder)
        }
        .buttonStyle(.plain)
        .adaptiveZoomTransitionSource(context.id, in: lessons)
    }

    private var dayHeaderBar: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(date.ruWeekdayName), \(date.ruShortDateTitle)")
                .font(.title3.bold())
            if !currentSlots.isEmpty {
                let firstStart = currentSlots.first?.startTimeLabel ?? ""
                let lastEnd = currentSlots.last?.endTimeLabel ?? ""
                let span = (!firstStart.isEmpty && !lastEnd.isEmpty) ? " · \(firstStart)–\(lastEnd)" : ""
                Text("Уроков: \(currentSlots.count)\(span)")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                    Text(isRunning ? "СЕЙЧАС · УРОК \(lesson.number)" : "ДАЛЕЕ · УРОК \(lesson.number)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(statusColor)
                }

                Spacer()

                if let start = live.startDate, let end = live.endDate, end > start {
                    Text(timerInterval: start...end, countsDown: true)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 100, alignment: .trailing)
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

                        Text("\(lesson.startTimeLabel)–\(lesson.endTimeLabel)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        if let next = live.nextLesson {
                            Text("Затем \(next.subjectName) в \(next.startTimeLabel)")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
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

    private var durationMinutes: Int {
        slot.effectiveEnd - slot.startMinutes
    }

    var body: some View {
        let vis = SubjectVisuals.visual(for: slot.subjectName)

        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(slot.startTimeLabel ?? "\(slot.number) ур.")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isLive ? Color.green : (isPast ? Color(.tertiaryLabel) : Color.primary))

                if let endLabel = slot.endTimeLabel, !endLabel.isEmpty {
                    Text(endLabel)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 42, alignment: .trailing)
            .padding(.top, 14)

            Circle()
                .fill(isLive ? Color.green : (isPast ? Color.secondary.opacity(0.32) : vis.color))
                .frame(width: isLive ? 9 : 7.5, height: isLive ? 9 : 7.5)
                .frame(width: 10)
                .padding(.top, 23)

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
                            let lessonLabel = slot.number > 0 ? "Урок \(slot.number)" : "Урок"
                            Text(durationMinutes == 45 ? lessonLabel : "\(lessonLabel) · \(durationMinutes) мин")
                                .font(.caption)
                                .foregroundStyle(.secondary)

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

                    if isLive {
                        Text("Сейчас")
                            .font(.caption2.bold())
                            .foregroundStyle(.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.12), in: Capsule())
                    }
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                if isLive {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.green.opacity(0.35), lineWidth: 1)
                }
            }
            .padding(.bottom, 6)
        }
        .background(alignment: .leading) {
            if !isLast {
                Rectangle()
                    .fill(Color.secondary.opacity(0.16))
                    .frame(width: 1.5)
                    .padding(.top, 31)
                    .padding(.leading, 56.25)
            }
        }
    }
}

// MARK: - Structured Automatic Break Indicator

private struct BreakTimelinePill: View {
    let minutes: Int

    private var isLongBreak: Bool { minutes >= 15 }

    var body: some View {
        HStack(spacing: 10) {
            Color.clear
                .frame(width: 42, height: 1)

            Rectangle()
                .fill(Color.secondary.opacity(0.16))
                .frame(width: 1.5, height: isLongBreak ? 26 : 16)
                .frame(width: 10)

            if isLongBreak {
                HStack(spacing: 5) {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)

                    Text("Большая перемена · \(minutes) мин")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Color.orange.opacity(0.10), in: Capsule())
            } else {
                Text("\(minutes) мин")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            Spacer()
        }
        .padding(.bottom, isLongBreak ? 6 : 4)
    }
}
