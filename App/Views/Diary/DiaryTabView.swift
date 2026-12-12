import SwiftUI
import DiaryCore

private enum DiarySubMode: String, CaseIterable, Identifiable {
    case byDays = "По дням"
    case bySubjects = "По предметам"
    var id: String { rawValue }
}

struct DiaryTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var subMode: DiarySubMode = .byDays
    @State private var showDatePickerSheet = false
    @State private var pickerDate: Date = CalendarDay.today.toDate()
    @Namespace private var dateRibbonNamespace

    private var currentSection: HomeworkDaySection? {
        vm.diarySections.first(where: { $0.date == vm.selectedDiaryDate }) ?? vm.diarySections.first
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
                VStack(spacing: 8) {
                    Picker("Режим дневника", selection: $subMode) {
                        ForEach(DiarySubMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    if subMode == .byDays {
                        dateRibbon
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 6)

                if subMode == .byDays {
                    dayContentList
                } else {
                    SubjectHistoryView(vm: vm)
                }
            }
            .background(Color(.systemGroupedBackground))

            if subMode == .byDays && vm.selectedDiaryDate != .today {
                Button {
                    vm.haptics.trigger(.navigation)
                    withAnimation(.spring(duration: 0.25)) {
                        vm.selectedDiaryDate = .today
                    }
                } label: {
                    Label("Сегодня", systemImage: "arrow.uturn.left")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                }
                .floatingGlassCapsule(tint: nil, interactive: true)
                .padding(.trailing, 16)
                .padding(.bottom, 16)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.24), value: vm.selectedDiaryDate == .today)
        .navigationTitle("Дневник")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
        .toolbar {
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm)
            }
            if subMode == .byDays {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Календарь", systemImage: "calendar") {
                        vm.haptics.trigger(.tap)
                        pickerDate = vm.selectedDiaryDate.toDate()
                        showDatePickerSheet = true
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        vm.haptics.trigger(.tap)
                        vm.showPlannerModal = true
                    } label: {
                        Label("План ДЗ", systemImage: "checklist")
                    }

                    Button {
                        vm.haptics.trigger(.tap)
                        Task { await vm.refreshAll(forceNetwork: true) }
                    } label: {
                        Label("Обновить данные", systemImage: "arrow.clockwise")
                    }

                    Divider()

                    Toggle("ДЗ на следующий урок", isOn: $prefs.isTransferHwEnabled)
                    Toggle("Скрывать «Нет данных»", isOn: $prefs.hideEmptySubjectsInDiary)
                } label: {
                    Label("Действия", systemImage: "ellipsis.circle")
                }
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
        }
    }

    private var dateRibbon: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                GlassControlGroup(spacing: 8) {
                    HStack(spacing: 6) {
                        Button {
                            vm.haptics.trigger(.tap)
                            Task { await vm.loadEarlierHomework() }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 34, height: 50)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Предыдущие дни")

                        ForEach(vm.diarySections) { sec in
                            let isSelected = sec.date == vm.selectedDiaryDate
                            let realCount = sec.items.filter { !$0.isPlaceholder }.count
                            let isToday = sec.date == .today

                            Button {
                                vm.haptics.trigger(.navigation)
                                vm.dismissCopyToastImmediately()
                                withAnimation(.spring(duration: 0.24)) {
                                    vm.selectedDiaryDate = sec.date
                                }
                            } label: {
                                VStack(spacing: 3) {
                                    Text(sec.date.ruWeekdayShort)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(isSelected ? .white.opacity(0.92) : .secondary)
                                    Text("\(sec.date.day)")
                                        .font(.subheadline.bold())
                                        .foregroundStyle(isSelected ? .white : (isToday ? Color.accentColor : .primary))
                                    Circle()
                                        .fill(realCount > 0 ? (isSelected ? Color.white : Color.accentColor) : Color.clear)
                                        .frame(width: 5, height: 5)
                                }
                                .frame(width: 44, height: 54)
                                .background {
                                    if !isSelected {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(Color(.secondarySystemGroupedBackground))
                                    }
                                }
                                .modifier(ConditionalGlassRoundedSelection(
                                    isSelected: isSelected,
                                    cornerRadius: 12,
                                    id: "selectedDatePill",
                                    namespace: dateRibbonNamespace
                                ))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12)
                                        .strokeBorder(isToday && !isSelected ? Color.accentColor.opacity(0.55) : .clear, lineWidth: 1.2)
                                }
                            }
                            .buttonStyle(.plain)
                            .id(sec.date.id)
                        }

                        Button {
                            vm.haptics.trigger(.tap)
                            Task { await vm.loadLaterHomework() }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 34, height: 50)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Следующие дни")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: vm.selectedDiaryDate) { _, target in
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(target.id, anchor: .center)
                }
            }
            .onAppear {
                proxy.scrollTo(vm.selectedDiaryDate.id, anchor: .center)
            }
        }
    }

    private var dayContentList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if let sec = currentSection {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(sec.date.ruWeekdayName), \(sec.date.ruShortDateTitle)")
                            .font(.headline)
                        Spacer()
                        Text(vm.preferences.isTransferHwEnabled ? "К уроку" : "По выдаче")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(.secondarySystemFill), in: Capsule())
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)

                    let visibleItems = vm.preferences.hideEmptySubjectsInDiary
                        ? sec.items.filter { !$0.isPlaceholder || !$0.estimates.isEmpty }
                        : sec.items

                    if visibleItems.isEmpty {
                        ContentUnavailableView(
                            sec.date.isoWeekday == 7 ? "Воскресенье" : "Уроков и ДЗ нет",
                            systemImage: "sparkles",
                            description: Text("На выбранный день заданий не найдено")
                        )
                        .padding(.top, 40)
                    } else {
                        ForEach(visibleItems) { card in
                            HomeworkLessonCardView(card: card, sectionDate: sec.date, vm: vm)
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
            .padding(.bottom, 64)
        }
        .adaptiveSoftScrollEdge(.top)
        .simultaneousGesture(
            DragGesture(minimumDistance: 6).onChanged { _ in
                vm.dismissCopyToastImmediately()
            }
        )
        .refreshable {
            await vm.refreshAll(forceNetwork: true)
        }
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

private struct HomeworkLessonCardView: View {
    let card: HomeworkDayCard
    let sectionDate: CalendarDay
    let vm: AppViewModel

    var body: some View {
        let isDone = vm.isDiaryCardCompleted(card, on: sectionDate)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                if card.order > 0 && card.order < 99 {
                    Text("\(card.order)")
                        .font(.caption.bold())
                        .foregroundStyle(isDone ? .green : .secondary)
                        .frame(width: 22, height: 22)
                        .background(isDone ? Color.green.opacity(0.14) : Color(.tertiarySystemFill), in: Circle())
                }

                Text(card.subject)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(card.isPlaceholder ? .secondary : .primary)
                    .lineLimit(2)

                if isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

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

                if let issued = card.issuedDate, vm.preferences.isTransferHwEnabled, issued != sectionDate {
                    Text("от \(issued.day).\(String(format: "%02d", issued.month))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if let topic = card.lessonTopic, !topic.isEmpty {
                Text(topic)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if card.isPlaceholder {
                Text("Нет данных")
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
                                        Label(url.host ?? "Открыть ссылку", systemImage: "link")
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
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            if !card.isPlaceholder {
                let copyable = HomeworkTextFormatter.copyableText(for: card)
                Button {
                    withAnimation(.spring(duration: 0.24)) {
                        vm.toggleDiaryCardCompleted(card, on: sectionDate)
                    }
                } label: {
                    Label(isDone ? "Вернуть в план ДЗ" : "Отметить выполненным", systemImage: isDone ? "arrow.uturn.backward" : "checkmark.circle")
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
            .font(.caption.bold())
            .foregroundStyle(pillColor)
            .frame(minWidth: 24, minHeight: 24)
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
