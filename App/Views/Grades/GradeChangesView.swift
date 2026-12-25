import SwiftUI
import DiaryCore

private enum GradeChangeFilter: String, CaseIterable, Identifiable {
    case all = "Все"
    case added = "Новые"
    case corrected = "Изменены"
    case removed = "Убраны"

    var id: String { rawValue }

    func matches(_ event: GradeChangeEvent) -> Bool {
        switch self {
        case .all: return true
        case .added: return event.kind == .added
        case .corrected: return event.kind == .corrected
        case .removed: return event.kind == .removed
        }
    }
}

/// Chronological iOS 26 report explaining every grade addition, edit, and removal with weight & average delta.
struct GradeChangesView: View {
    let vm: AppViewModel
    var initialSubjectFilter: String? = nil
    var onSelectEvent: ((GradeChangeEvent) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var selectedFilter: GradeChangeFilter = .all
    @State private var showClearConfirmation = false

    private var thresholds: GradeThresholds { vm.preferences.gradeThresholds }

    private var baseEvents: [GradeChangeEvent] {
        if let subject = initialSubjectFilter, !subject.isEmpty {
            return vm.gradeChanges(forSubject: subject, periodKey: vm.currentPeriodKey)
        }
        return vm.gradeChangeJournal.events
    }

    private var filteredEvents: [GradeChangeEvent] {
        baseEvents.filter { selectedFilter.matches($0) }
    }

    private struct DayGroup: Identifiable {
        let day: CalendarDay
        let events: [GradeChangeEvent]
        var id: CalendarDay { day }
    }

    private var groupedByDay: [DayGroup] {
        var buckets: [CalendarDay: [GradeChangeEvent]] = [:]
        for event in filteredEvents {
            let day = CalendarDay(date: event.timestamp, calendar: DiaryDates.moscowCalendar)
            buckets[day, default: []].append(event)
        }
        return buckets.keys.sorted(by: >).map { day in
            DayGroup(day: day, events: buckets[day] ?? [])
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !baseEvents.isEmpty {
                    filterStrip
                }
                contentList
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(initialSubjectFilter ?? "Изменения оценок")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if initialSubjectFilter == nil && !vm.gradeChangeJournal.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Очистить", role: .destructive) {
                            vm.haptics.trigger(.warning)
                            showClearConfirmation = true
                        }
                        .accessibilityIdentifier("gradeChanges.clear")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
            .alert("Очистить историю изменений?", isPresented: $showClearConfirmation) {
                Button("Очистить", role: .destructive) {
                    vm.clearGradeChangeJournal()
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Записи о прошлых новых, исправленных и убранных оценках будут удалены с этого устройства.")
            }
        }
    }

    private var filterStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(GradeChangeFilter.allCases) { filter in
                    let count = baseEvents.filter { filter.matches($0) }.count
                    let active = selectedFilter == filter
                    Button {
                        guard selectedFilter != filter else { return }
                        vm.haptics.trigger(.navigation)
                        selectedFilter = filter
                    } label: {
                        HStack(spacing: 5) {
                            Text(filter.rawValue)
                                .font(.subheadline.weight(active ? .semibold : .medium))
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                            }
                        }
                        .foregroundStyle(active ? Color.accentColor : Color.primary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            active ? Color.accentColor.opacity(0.14) : Color(.secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("gradeChanges.filter.\(filter.rawValue)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var contentList: some View {
        if baseEvents.isEmpty {
            ContentUnavailableView(
                "Изменений пока нет",
                systemImage: "clock.arrow.circlepath",
                description: Text("Здесь появятся новые, исправленные и убранные оценки с коэффициентом работы и изменением среднего балла.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredEvents.isEmpty {
            ContentUnavailableView(
                "Нет записей в категории",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text("Попробуйте выбрать другой фильтр выше.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(groupedByDay) { group in
                    Section(daySectionTitle(group.day)) {
                        ForEach(group.events) { event in
                            if let onSelectEvent {
                                Button {
                                    vm.haptics.trigger(.tap)
                                    dismiss()
                                    onSelectEvent(event)
                                } label: {
                                    GradeChangeEventRow(
                                        event: event,
                                        thresholds: thresholds,
                                        highlightMarks: vm.preferences.highlightMarks,
                                        showSubject: initialSubjectFilter == nil,
                                        showDateInTimestamp: false,
                                        referenceToday: vm.today
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            } else {
                                GradeChangeEventRow(
                                    event: event,
                                    thresholds: thresholds,
                                    highlightMarks: vm.preferences.highlightMarks,
                                    showSubject: initialSubjectFilter == nil,
                                    showDateInTimestamp: false,
                                    referenceToday: vm.today
                                )
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(14)
            .adaptiveSoftScrollEdge(.vertical)
        }
    }

    private func daySectionTitle(_ day: CalendarDay) -> String {
        if day == vm.today { return "Сегодня" }
        if day == vm.today.addingDays(-1) { return "Вчера" }
        return "\(day.ruWeekdayName), \(day.ruShortDateTitle)"
    }
}

/// Clean, uncluttered row detailing a single added, corrected, or removed grade and its exact weighted average shift.
struct GradeChangeEventRow: View {
    let event: GradeChangeEvent
    let thresholds: GradeThresholds
    let highlightMarks: Bool
    var showSubject: Bool = true
    var showDateInTimestamp: Bool = true
    var referenceToday: CalendarDay = .today

    @Environment(\.dynamicTypeSize) private var typeSize

    private var kindBadgeText: String {
        switch event.kind {
        case .added: return "Новая"
        case .corrected: return "Изменена"
        case .removed: return "Убрали"
        }
    }

    private var kindColor: Color {
        switch event.kind {
        case .added: return GradeColorPalette.color(forGrade: 5)
        case .corrected: return .accentColor
        case .removed: return .red
        }
    }

    private var markHeadlineText: String {
        switch event.kind {
        case .added:
            return event.markValue
        case .corrected:
            if let prev = event.previousMarkValue, !prev.isEmpty {
                return "\(prev) → \(event.markValue)"
            }
            return event.markValue
        case .removed:
            return "Убрали «\(event.markValue)»"
        }
    }

    private var markPillColor: Color {
        switch event.kind {
        case .added:
            if highlightMarks, let numeric = Int(event.markValue) {
                return GradeColorPalette.color(forGrade: numeric)
            }
            return .accentColor
        case .corrected:
            if highlightMarks, let numeric = Int(event.markValue) {
                return GradeColorPalette.color(forGrade: numeric)
            }
            return .accentColor
        case .removed:
            return .red
        }
    }

    private var averageDeltaText: String? {
        event.averageDeltaLabel(thresholds: thresholds) ?? event.averageDeltaText
    }

    private var deltaColor: Color {
        guard let diff = event.averageDifference else { return .secondary }
        if diff > 0.004 { return GradeColorPalette.color(forGrade: 5) }
        if diff < -0.004 { return .red }
        return .secondary
    }

    private var thresholdBadge: (text: String, color: Color, icon: String)? {
        switch (event.roundedBefore, event.roundedAfter) {
        case (let before?, let after?):
            if after > before {
                return ("вышел на «\(after)»", GradeColorPalette.color(forGrade: 5), "arrow.up.right")
            }
            if after < before {
                return ("снизился до «\(after)»", .red, "arrow.down.right")
            }
            return nil
        case (nil, let after?):
            return ("прогноз «\(after)»", GradeColorPalette.color(forGrade: after), "sparkles")
        case (let before?, nil):
            return ("оценок нет (было «\(before)»)", .orange, "minus.circle")
        case (nil, nil):
            return nil
        }
    }

    private var timestampLabel: String {
        let time = Self.timeFormatter.string(from: event.timestamp)
        guard showDateInTimestamp else { return time }
        let eventDay = CalendarDay(date: event.timestamp, calendar: DiaryDates.moscowCalendar)
        if eventDay == referenceToday {
            return time
        }
        if eventDay == referenceToday.addingDays(-1) {
            return "вчера, \(time)"
        }
        return "\(eventDay.ruShortDateTitle), \(time)"
    }

    private var lessonDateSuffix: String? {
        guard let raw = event.lessonDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let parsed = CalendarDay.parse(raw) {
            return "урок \(parsed.ruShortDateTitle)"
        }
        return "урок \(raw)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            headerRow
            workAndMarkRow
            if averageDeltaText != nil || thresholdBadge != nil {
                impactRow
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private var headerRow: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return layout {
            HStack(spacing: 7) {
                if showSubject {
                    if !typeSize.isAccessibilitySize {
                        SubjectIconBadge(subjectName: event.subjectName, size: 24)
                            .accessibilityHidden(true)
                    }
                    Text(event.subjectName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }

                Text(kindBadgeText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(kindColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(kindColor.opacity(0.13), in: Capsule())
                    .fixedSize()
            }

            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 4)
            }

            Text(timestampLabel)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var workAndMarkRow: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(event.workTypeLabel) · \(event.coefficientLabel)")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if let lessonDateSuffix {
                    Text(lessonDateSuffix)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(markHeadlineText)
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(markPillColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(markPillColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .fixedSize()
        }
    }

    private var impactRow: some View {
        FlowWrapStack(spacing: 6) {
            if let deltaText = averageDeltaText {
                HStack(spacing: 5) {
                    Text(deltaText)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)

                    if let diffText = event.averageDifferenceText {
                        Text(diffText)
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(deltaColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(deltaColor.opacity(0.12), in: Capsule())
                    }
                }
            }

            if let badge = thresholdBadge {
                Label(badge.text, systemImage: badge.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(badge.color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(badge.color.opacity(0.12), in: Capsule())
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = DiaryDates.moscowCalendar
        df.timeZone = DiaryDates.moscowTimeZone
        df.locale = Locale(identifier: "ru_RU")
        df.dateFormat = "HH:mm"
        return df
    }()
}
