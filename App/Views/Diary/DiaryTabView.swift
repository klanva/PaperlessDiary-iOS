import SwiftUI
import DiaryCore

struct DiaryTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var showDatePickerSheet = false
    @State private var pickerDate: Date = CalendarDay.today.toDate()
    @State private var selectedLessonDetail: LessonDetailSheetContext?
    @Namespace private var dateRibbonNamespace
    @Namespace private var sheetMorphNamespace

    private var currentSection: HomeworkDaySection? {
        vm.diarySections.first(where: { $0.date == vm.selectedDiaryDate }) ?? vm.diarySections.first
    }

    private var selectedMonthTitle: String {
        let months = [
            "Январь", "Февраль", "Март", "Апрель", "Май", "Июнь",
            "Июль", "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь"
        ]
        let m = (1...12).contains(vm.selectedDiaryDate.month) ? months[vm.selectedDiaryDate.month - 1] : ""
        return "\(m) \(vm.selectedDiaryDate.year)"
    }

    var body: some View {
        if embedInNavigationStack {
            NavigationStack {
                diaryContent
            }
        } else {
            diaryContent
        }
    }

    private var diaryContent: some View {
        @Bindable var prefs = vm.preferences

        return ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                appleCalendarStrip
                dayTimelineList
            }
            .background(Color(.systemGroupedBackground))

            if vm.selectedDiaryDate != .today {
                Button {
                    vm.haptics.trigger(.navigation)
                    withAnimation(.spring(duration: 0.26)) {
                        vm.selectedDiaryDate = .today
                    }
                } label: {
                    Label("Сегодня", systemImage: "arrow.uturn.left")
                        .font(.footnote.weight(.semibold))
                }
                .adaptiveGlassButton(prominent: false)
                .buttonBorderShape(.capsule)
                .padding(.trailing, 16)
                .padding(.bottom, 16)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.24), value: vm.selectedDiaryDate == .today)
        .navigationTitle("Дневник")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Календарь", systemImage: "calendar") {
                    vm.haptics.trigger(.tap)
                    pickerDate = vm.selectedDiaryDate.toDate()
                    showDatePickerSheet = true
                }
                .adaptiveZoomTransitionSource("calendarSheet", in: sheetMorphNamespace)

                Menu {
                    Toggle("ДЗ к следующему уроку", isOn: $prefs.isTransferHwEnabled)
                    Toggle("Скрывать пустые уроки", isOn: $prefs.hideEmptySubjectsInDiary)

                    Divider()

                    Button {
                        vm.haptics.trigger(.tap)
                        Task { await vm.refreshAll(forceNetwork: true) }
                    } label: {
                        Label("Обновить", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Label("Параметры", systemImage: "ellipsis.circle")
                }
            }
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm, tab: .diary)
            }
        }
        .onChange(of: prefs.isTransferHwEnabled) { _, newValue in
            vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
            vm.rebuildHomeworkAndSchedule()
        }
        .onChange(of: prefs.hideEmptySubjectsInDiary) { _, newValue in
            vm.haptics.trigger(newValue ? .toggleOn : .toggleOff)
        }
        .sheet(isPresented: $showDatePickerSheet) {
            NavigationStack {
                VStack(spacing: 12) {
                    DatePicker(
                        "Выберите дату",
                        selection: $pickerDate,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .environment(\.locale, Locale(identifier: "ru_RU"))
                    .padding(.horizontal, 12)
                    .onChange(of: pickerDate) { _, chosen in
                        let day = CalendarDay(date: chosen)
                        vm.haptics.trigger(.navigation)
                        showDatePickerSheet = false
                        Task { await vm.jumpToDate(day) }
                    }
                    Spacer(minLength: 0)
                }
                .navigationTitle("Перейти к дате")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") { showDatePickerSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сегодня") {
                            vm.haptics.trigger(.navigation)
                            showDatePickerSheet = false
                            Task { await vm.jumpToDate(.today) }
                        }
                    }
                }
            }
            .adaptiveSheetChrome(detents: [.medium, .large])
            .adaptiveZoomSheetTransition(sourceID: "calendarSheet", in: sheetMorphNamespace)
        }
        .sheet(item: $selectedLessonDetail) { ctx in
            LessonDetailSheet(context: ctx, vm: vm)
                .adaptiveSheetChrome(detents: [.medium, .large])
                .adaptiveZoomSheetTransition(sourceID: ctx.id, in: sheetMorphNamespace)
        }
    }

    // MARK: - Apple Calendar / Fantastical Circular Date Strip

    private var appleCalendarStrip: some View {
        VStack(spacing: 6) {
            HStack {
                Button {
                    vm.haptics.trigger(.tap)
                    pickerDate = vm.selectedDiaryDate.toDate()
                    showDatePickerSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(selectedMonthTitle)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)

                Spacer()
                Text(vm.preferences.isTransferHwEnabled ? "К уроку" : "По выдаче")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)

            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    GlassControlGroup(spacing: 8) {
                        LazyHStack(spacing: 6) {
                            ForEach(Array(vm.diarySections.enumerated()), id: \.element.id) { idx, sec in
                                let isSelected = sec.date == vm.selectedDiaryDate
                                let isToday = sec.date == .today
                                let realCount = sec.items.filter { !$0.isPlaceholder }.count
                                let hasGrades = sec.items.contains { !$0.estimates.isEmpty }

                                Button {
                                    vm.haptics.trigger(.navigation)
                                    vm.dismissCopyToastImmediately()
                                    withAnimation(.spring(duration: 0.25)) {
                                        vm.selectedDiaryDate = sec.date
                                    }
                                } label: {
                                    VStack(spacing: 5) {
                                        Text(sec.date.ruWeekdayShort.uppercased())
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                                        ZStack {
                                            Text("\(sec.date.day)")
                                                .font(.system(size: 16, weight: isSelected || isToday ? .bold : .medium, design: .rounded))
                                                .foregroundStyle(isSelected ? .white : (isToday ? Color.accentColor : .primary))
                                        }
                                        .frame(width: 38, height: 38)
                                        .modifier(ConditionalGlassCapsuleSelection(
                                            isSelected: isSelected,
                                            id: "selectedCalendarDay",
                                            namespace: dateRibbonNamespace
                                        ))
                                        .overlay {
                                            if isToday && !isSelected {
                                                Circle()
                                                    .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5)
                                            }
                                        }

                                        HStack(spacing: 3) {
                                            Circle()
                                                .fill(realCount > 0 ? Color.accentColor.opacity(isSelected ? 0.9 : 0.5) : Color.clear)
                                                .frame(width: 5, height: 5)
                                            if hasGrades {
                                                Circle()
                                                    .fill(Color(red: 0.12, green: 0.65, blue: 0.34))
                                                    .frame(width: 5, height: 5)
                                            }
                                        }
                                        .frame(height: 5)
                                    }
                                    .frame(width: 46, height: 68)
                                }
                                .buttonStyle(.plain)
                                .id(sec.date.id)
                                .onAppear {
                                    if idx == 1 {
                                        Task { await vm.loadEarlierHomework() }
                                    } else if idx == vm.diarySections.count - 2 {
                                        Task { await vm.loadLaterHomework() }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                }
                .scrollIndicators(.hidden)
                .frame(height: 74)
                .onChange(of: vm.selectedDiaryDate) { _, target in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        proxy.scrollTo(target.id, anchor: .center)
                    }
                }
                .onAppear {
                    proxy.scrollTo(vm.selectedDiaryDate.id, anchor: .center)
                }
            }

            Divider()
                .opacity(0.45)
        }
        .padding(.top, 2)
    }

    // MARK: - Things 3 + Structured Timeline Feed

    private var dayTimelineList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if let sec = currentSection {
                    dayProgressSummaryHeader(for: sec)
                        .padding(.horizontal, 16)
                        .padding(.top, 6)

                    let visibleItems = vm.preferences.hideEmptySubjectsInDiary
                        ? sec.items.filter { !$0.isPlaceholder || !$0.estimates.isEmpty }
                        : sec.items

                    if visibleItems.isEmpty {
                        ContentUnavailableView(
                            sec.date.isoWeekday == 7 ? "Воскресенье" : "Уроков и ДЗ нет",
                            systemImage: "sparkles",
                            description: Text("На выбранный день заданий не найдено")
                        )
                        .padding(.top, 44)
                    } else {
                        let daySlots = slotsForDate(sec.date)
                        ForEach(Array(visibleItems.enumerated()), id: \.element.id) { idx, card in
                            let matchedSlot = matchSlot(for: card, in: daySlots)
                            let detailCtx = LessonDetailSheetContext(
                                card: card,
                                sectionDate: sec.date,
                                startTime: matchedSlot?.startTimeLabel,
                                endTime: matchedSlot?.endTimeLabel
                            )
                            TimelineHomeworkRow(
                                card: card,
                                sectionDate: sec.date,
                                startTime: matchedSlot?.startTimeLabel,
                                isLast: idx == visibleItems.count - 1,
                                vm: vm,
                                zoomSourceID: detailCtx.id,
                                zoomNamespace: sheetMorphNamespace,
                                onOpenDetail: {
                                    vm.haptics.trigger(.tap)
                                    selectedLessonDetail = detailCtx
                                }
                            )
                            .padding(.horizontal, 16)
                        }
                    }
                } else if vm.isLoadingDiary {
                    ProgressView("Загрузка расписания и ДЗ…")
                        .padding(.top, 60)
                } else {
                    ContentUnavailableView("Нет данных", systemImage: "tray")
                        .padding(.top, 50)
                }
            }
            .padding(.bottom, 76)
        }
        .adaptiveSoftScrollEdge(.vertical)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .local)
                .onChanged { _ in
                    vm.dismissCopyToastImmediately()
                }
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard value.startLocation.x > 24,
                          abs(dx) > 64,
                          abs(dx) > abs(dy) * 1.8 else { return }
                    stepDiaryDay(by: dx < 0 ? 1 : -1)
                }
        )
        .refreshable {
            await vm.refreshAll(forceNetwork: true)
        }
    }

    private func stepDiaryDay(by delta: Int) {
        guard let currentIdx = vm.diarySections.firstIndex(where: { $0.date == vm.selectedDiaryDate }) else {
            return
        }
        let targetIdx = currentIdx + delta
        guard vm.diarySections.indices.contains(targetIdx) else { return }
        vm.haptics.trigger(.navigation)
        withAnimation(.spring(duration: 0.28, bounce: 0.15)) {
            vm.selectedDiaryDate = vm.diarySections[targetIdx].date
        }
        if targetIdx <= 1 {
            Task { await vm.loadEarlierHomework() }
        } else if targetIdx >= vm.diarySections.count - 2 {
            Task { await vm.loadLaterHomework() }
        }
    }

    private func dayProgressSummaryHeader(for sec: HomeworkDaySection) -> some View {
        let realCards = sec.items.filter { !$0.isPlaceholder }
        let doneCards = realCards.filter { vm.isDiaryCardCompleted($0, on: sec.date) }.count
        let total = realCards.count
        let progress = total > 0 ? Double(doneCards) / Double(total) : 0

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sec.date.ruWeekdayName)
                    .font(.title3.bold())
                Text(sec.date.ruShortDateTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if total > 0 {
                Button {
                    vm.haptics.trigger(.navigation)
                    if vm.preferences.isTabVisible(.planner) {
                        vm.activeTab = .planner
                    } else {
                        vm.showPlannerModal = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .stroke(Color.accentColor.opacity(0.18), lineWidth: 3)
                            Circle()
                                .trim(from: 0, to: progress)
                                .stroke(doneCards == total ? Color.green : Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 22, height: 22)

                        Text("\(doneCards)/\(total) ДЗ")
                            .font(.footnote.monospacedDigit().weight(.semibold))
                            .contentTransition(.numericText())
                            .foregroundStyle(doneCards == total ? .green : .primary)
                    }
                }
                .adaptiveGlassButton(prominent: false)
                .buttonBorderShape(.capsule)
            }
        }
    }

    private func slotsForDate(_ date: CalendarDay) -> [ScheduleSlot] {
        let dow = max(0, min(6, date.isoWeekday - 1))
        guard (0..<vm.weeklySchedule.count).contains(dow) else { return [] }
        return vm.weeklySchedule[dow]
    }

    private func matchSlot(for card: HomeworkDayCard, in slots: [ScheduleSlot]) -> ScheduleSlot? {
        if card.order > 0 && card.order < 99,
           let byNum = slots.first(where: { $0.number == card.order }) {
            return byNum
        }
        return slots.first(where: { $0.normName == card.normalizedSubject })
    }
}

/// Applies Liquid Glass strictly to the active selected chip (Apple HIG Restraint + 60 FPS scrolling).
struct ConditionalGlassRoundedSelection: ViewModifier {
    let isSelected: Bool
    let cornerRadius: CGFloat
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if isSelected {
            content
                .floatingGlassRounded(cornerRadius: cornerRadius, tint: Color.accentColor)
                .adaptiveGlassID(id, in: namespace)
        } else {
            content
        }
    }
}

struct ConditionalGlassCapsuleSelection: ViewModifier {
    let isSelected: Bool
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if isSelected {
            content
                .floatingGlassCapsule(tint: Color.accentColor)
                .adaptiveGlassID(id, in: namespace)
        } else {
            content
        }
    }
}

private struct TimelineHomeworkRow: View {
    let card: HomeworkDayCard
    let sectionDate: CalendarDay
    let startTime: String?
    let isLast: Bool
    let vm: AppViewModel
    let zoomSourceID: String
    let zoomNamespace: Namespace.ID
    let onOpenDetail: () -> Void

    var body: some View {
        let isDone = vm.isDiaryCardCompleted(card, on: sectionDate)
        let vis = SubjectVisuals.visual(for: card.subject)

        HStack(alignment: .top, spacing: 10) {
            // Left Structured-style time & vertical rail column
            VStack(spacing: 4) {
                if let startTime, !startTime.isEmpty {
                    Text(startTime)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(card.isPlaceholder ? .tertiary : .secondary)
                } else if card.order > 0 && card.order < 99 {
                    Text("\(card.order) ур.")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                } else {
                    Text("•")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                Circle()
                    .fill(isDone ? Color.green : (card.isPlaceholder ? Color.secondary.opacity(0.3) : vis.color))
                    .frame(width: 8, height: 8)

                if !isLast {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.18))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 40)
            .padding(.top, 10)

            // Right clean Apple inset card (tappable -> zoom morph into LessonDetailSheet)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    SubjectIconBadge(subjectName: card.subject, size: 28)

                    Text(card.subject)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(card.isPlaceholder ? .secondary : .primary)
                        .lineLimit(2)

                    Spacer(minLength: 4)

                    if !card.estimates.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(Array(card.estimates.enumerated()), id: \.offset) { _, est in
                                let val = est.displayText
                                if !val.isEmpty {
                                    GradeBadgePill(valueText: val, highlight: vm.preferences.highlightMarks)
                                }
                            }
                        }
                    }

                    // 1-tap Things 3 inline completion checkbox
                    if !card.isPlaceholder {
                        Button {
                            withAnimation(.spring(duration: 0.25)) {
                                vm.toggleDiaryCardCompleted(card, on: sectionDate)
                            }
                        } label: {
                            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isDone ? .green : Color.secondary.opacity(0.45))
                                .contentTransition(.symbolEffect(.replace))
                                .symbolEffect(.bounce, value: isDone)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isDone ? "Снять отметку выполнения" : "Отметить ДЗ выполненным")
                    }
                }

                if let topic = card.lessonTopic, !topic.isEmpty {
                    Text(topic)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if card.isPlaceholder {
                    Text("Задания нет")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(card.tasks.enumerated()), id: \.offset) { _, task in
                            let raw = HomeworkTextFormatter.fixGluedURLs(
                                task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            )
                            let hasText = !raw.isEmpty && raw != HomeworkTransferEngine.noDataText
                            let urls = hasText ? HomeworkTextFormatter.extractURLs(from: raw) : []

                            if hasText {
                                Text(HomeworkTextFormatter.displayText(from: raw))
                                    .font(.subheadline)
                                    .strikethrough(isDone)
                                    .foregroundStyle(isDone ? .secondary : .primary)
                                    .textSelection(.enabled)
                            }

                            if !urls.isEmpty {
                                FlowWrapStack(spacing: 6) {
                                    ForEach(urls, id: \.absoluteString) { url in
                                        Link(destination: url) {
                                            Label(url.host ?? "Ссылка", systemImage: "link")
                                                .font(.caption.weight(.medium))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                                        }
                                    }
                                }
                            }

                            if let files = task.files, !files.isEmpty {
                                FlowWrapStack(spacing: 6) {
                                    ForEach(files) { file in
                                        Button {
                                            Task { await vm.openAttachment(file) }
                                        } label: {
                                            Label(file.displayName, systemImage: "paperclip")
                                                .font(.caption.weight(.medium))
                                                .lineLimit(1)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(Color(.tertiarySystemFill), in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        if let issued = card.issuedDate, vm.preferences.isTransferHwEnabled, issued != sectionDate {
                            Text("Задано \(issued.ruShortDateTitle)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onTapGesture(perform: onOpenDetail)
            .adaptiveZoomTransitionSource(zoomSourceID, in: zoomNamespace)
            .contextMenu {
                if !card.isPlaceholder {
                    let copyable = HomeworkTextFormatter.copyableText(for: card)
                    Button {
                        withAnimation(.spring(duration: 0.24)) {
                            vm.toggleDiaryCardCompleted(card, on: sectionDate)
                        }
                    } label: {
                        Label(isDone ? "Вернуть в план" : "Отметить выполненным", systemImage: isDone ? "arrow.uturn.backward" : "checkmark.circle")
                    }

                    Button {
                        vm.copyHomeworkText(copyable)
                    } label: {
                        Label("Копировать ДЗ", systemImage: "doc.on.doc")
                    }

                    ShareLink(item: copyable) {
                        Label("Поделиться ДЗ", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }
}

struct GradeBadgePill: View {
    let valueText: String
    let highlight: Bool

    private var pillColor: Color {
        guard highlight else { return .accentColor }
        switch valueText.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "5": return Color(red: 0.12, green: 0.65, blue: 0.34)
        case "4": return Color(red: 0.18, green: 0.48, blue: 0.88)
        case "3": return Color(red: 0.88, green: 0.56, blue: 0.12)
        case "2", "1": return Color(red: 0.84, green: 0.24, blue: 0.22)
        default: return .secondary
        }
    }

    var body: some View {
        Text(valueText)
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundStyle(pillColor)
            .frame(minWidth: 25, minHeight: 25)
            .padding(.horizontal, 5)
            .background(pillColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Compact wrapping container for links and attachment pills on narrow 5.4" screens.
struct FlowWrapStack<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 6, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        FlowLayout(spacing: spacing) {
            content()
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(ProposedViewSize(width: maxW, height: nil))
            if x + sz.width > maxW && x > 0 {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x + sz.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
