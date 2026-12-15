import SwiftUI
import DiaryCore

struct ScheduleTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var detail: LessonDetailSheetContext?
    @State private var showCalendar = false
    @Namespace private var lessons
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private var date: CalendarDay { vm.selectedDiaryDate }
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
            SchoolWeekPicker(vm: vm, selection: date, onCalendar: { showCalendar = true }, select: select)
            DiaryLoadStatus(vm: vm, day: date)

            let liveToday = date == vm.today ? vm.liveLesson : nil
            let nowMinutes = moscowMinutes(from: vm.bellTime)
            let currentSlots = self.currentSlots
            let liveIndex = currentSlots.firstIndex {
                $0.number == liveToday?.lesson?.number && $0.startMinutes == liveToday?.lesson?.startMinutes
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if currentSlots.isEmpty, vm.calendar?.days[date] != nil {
                            ContentUnavailableView {
                                Label("Уроков нет", systemImage: "calendar")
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
                                let isPast = isTodayTab && nowMinutes >= effectiveEnd
                                let isLast = idx == currentSlots.count - 1
                                let nextBreakMinutes: Int? = {
                                    guard idx + 1 < currentSlots.count else { return nil }
                                    let gap = currentSlots[idx + 1].startMinutes - effectiveEnd
                                    return (5...60).contains(gap) ? gap : nil
                                }()

                                lessonRow(slot, live: idx == liveIndex ? liveToday : nil, isPast: isPast, isLast: isLast)
                                    .id(idx)
                                    .padding(.horizontal, 16)
                                    .scrollTransition(.interactive, axis: .vertical) { content, phase in
                                        content
                                            .scaleEffect(reduced || phase.isIdentity ? 1.0 : 0.985)
                                            .opacity(reduced || phase.isIdentity ? 1.0 : 0.94)
                                    }

                                if let breakMins = nextBreakMinutes, breakMins >= 15 {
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
                .refreshable { await vm.refreshAll(forceNetwork: true) }
                .onAppear {
                    if let liveIndex, liveIndex > 2 { reader.scrollTo(liveIndex, anchor: .center) }
                }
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
        .sheet(isPresented: $showCalendar) {
            SchoolDateSheet(selection: date, bounds: vm.selectableDates, select: select)
        }
        .toolbar {
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm, tab: .schedule)
            }
        }
    }

    private func select(_ day: CalendarDay) {
        guard vm.selectableDates.contains(day) else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            vm.selectedDiaryDate = day
        }
        Task { await vm.ensureWeek(day) }
    }

    private func lessonRow(_ slot: ScheduleSlot, live: LiveLessonState?, isPast: Bool, isLast: Bool) -> some View {
        let card = vm.calendar?.days[date]?.items.first { $0.normalizedSubject == slot.normName && $0.order == slot.number }
            ?? HomeworkDayCard(subject: slot.subjectName, subjectId: slot.subjectId, tasks: [], order: slot.number, issuedDate: nil, isPlaceholder: true)
        let context = LessonDetailSheetContext(card: card, sectionDate: date, startTime: slot.startTimeLabel, endTime: slot.endTimeLabel)
        return StructuredScheduleRow(slot: slot, live: live, isPast: isPast, isLast: isLast,
                                     activityActive: vm.liveActivity.isActive, open: {
            vm.haptics.trigger(.tap)
            detail = context
        }, toggleActivity: {
            Task { await vm.toggleLiveLessonActivity() }
        })
        .adaptiveZoomTransitionSource(context.id, in: lessons)
    }

    private func moscowMinutes(from date: Date) -> Int {
        let comps = DiaryDates.moscowCalendar.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }
}

// MARK: - Structured Vertical Bell Timeline Row

private struct StructuredScheduleRow: View {
    let slot: ScheduleSlot
    let live: LiveLessonState?
    let isPast: Bool
    let isLast: Bool
    let activityActive: Bool
    let open: () -> Void
    let toggleActivity: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var statusColor: Color { live?.phase == .inProgress ? .green : .accentColor }

    var body: some View {
        let duration = slot.effectiveEnd - slot.startMinutes
        let number = slot.number > 0 ? "Урок \(slot.number)" : "Урок"
        let subtitle = duration == 45 ? number : "\(number) · \(duration) мин"
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 3) {
                Text(slot.startTimeLabel ?? "—")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isPast ? .secondary : .primary)
                if let end = slot.endTimeLabel, !end.isEmpty {
                    Text(end).font(.caption).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(minWidth: 48, alignment: .trailing)
            .padding(.top, 14)

            VStack(alignment: .leading, spacing: 10) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        if !typeSize.isAccessibilitySize {
                            SubjectIconBadge(subjectName: slot.subjectName, size: 34)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(slot.subjectName)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(isPast ? .secondary : .primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("schedule.lesson.\(slot.number)")
                if let live, let start = live.startDate, let end = live.endDate, start < end {
                    let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                                    : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Text(live.phase == .inProgress ? "До звонка" : "До начала")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(timerInterval: start...end, countsDown: true)
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("schedule.countdown")
                    }
                    Button(action: toggleActivity) {
                        Label(activityActive ? "Убрать с экрана" : "На экран блокировки",
                              systemImage: activityActive ? "stop.circle" : "iphone")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .adaptiveGlassButton()
                    .accessibilityLabel(activityActive ? "Убрать с экрана блокировки" : "Вывести на экран блокировки")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
            .overlay {
                if live != nil { RoundedRectangle(cornerRadius: 18).strokeBorder(statusColor.opacity(0.5), lineWidth: 1.5) }
            }
            .padding(.bottom, isLast ? 0 : 8)
        }
    }
}

// MARK: - Structured Automatic Break Indicator

private struct BreakTimelinePill: View {
    let minutes: Int

    var body: some View {
        Text("Перемена · \(minutes) мин")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 60)
            .padding(.bottom, 8)
    }
}
