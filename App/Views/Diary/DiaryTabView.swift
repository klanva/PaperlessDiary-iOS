import SwiftUI
import DiaryCore

private enum DiarySubMode: String, CaseIterable, Identifiable {
    case byDays = "По дням"
    case bySubjects = "По предметам"
    var id: String { rawValue }
}

struct DiaryTabView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var prefs: DiaryPreferences

    @State private var subMode: DiarySubMode = .byDays
    @State private var showDatePickerSheet = false
    @State private var pickerDate: Date = CalendarDay.today.toDate()
    @Namespace private var dateRibbonNamespace

    init(vm: AppViewModel) {
        self.vm = vm
        self._prefs = ObservedObject(wrappedValue: vm.preferences)
    }

    private var currentSection: HomeworkDaySection? {
        vm.diarySections.first(where: { $0.date == vm.selectedDiaryDate }) ?? vm.diarySections.first
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Picker("Режим дневника", selection: $subMode) {
                        ForEach(DiarySubMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14)

                    if subMode == .byDays {
                        dateRibbon
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 8)

                if subMode == .byDays {
                    dayContentList
                } else {
                    SubjectHistoryView(vm: vm)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Дневник")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                StudentHeaderToolbar(vm: vm)
                if subMode == .byDays && vm.selectedDiaryDate != .today {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Сегодня") {
                            vm.haptics.trigger(.navigation)
                            withAnimation(.spring(duration: 0.25)) {
                                vm.selectedDiaryDate = .today
                            }
                        }
                    }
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
                                .frame(width: 34, height: 50)
                                .floatingGlassRounded(cornerRadius: 12)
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
                                .floatingGlassRounded(
                                    cornerRadius: 12,
                                    tint: isSelected ? Color.accentColor : nil
                                )
                                .adaptiveGlassID(isSelected ? "selectedDatePill" : sec.date.id, in: dateRibbonNamespace)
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
                                .frame(width: 34, height: 50)
                                .floatingGlassRounded(cornerRadius: 12)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Следующие дни")
                    }
                    .padding(.horizontal, 14)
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
                        Text(prefs.isTransferHwEnabled ? "К уроку" : "По дате выдачи")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(.secondarySystemFill), in: Capsule())
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 4)

                    let visibleItems = prefs.hideEmptySubjectsInDiary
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
                            HomeworkLessonCardView(card: card, vm: vm)
                                .padding(.horizontal, 14)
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
            .padding(.bottom, 28)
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

private struct HomeworkLessonCardView: View {
    let card: HomeworkDayCard
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                if card.order > 0 && card.order < 99 {
                    Text("\(card.order)")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }

                Text(card.subject)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(card.isPlaceholder ? .secondary : .primary)
                    .lineLimit(2)

                Spacer(minLength: 4)

                if !card.estimates.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(Array(card.estimates.enumerated()), id: \.offset) { _, est in
                            let val = est.estimateValueCode ?? est.estimateValueName ?? ""
                            if !val.isEmpty {
                                GradeBadgePill(valueText: val, highlight: vm.preferences.highlightMarks)
                            }
                        }
                    }
                }

                if let issued = card.issuedDate, vm.preferences.isTransferHwEnabled, issued != vm.selectedDiaryDate {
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
                                .foregroundStyle(.primary)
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
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            if !card.isPlaceholder {
                let copyable = HomeworkTextFormatter.copyableText(for: card)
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
        .onLongPressGesture(minimumDuration: 0.45) {
            guard !card.isPlaceholder else { return }
            vm.copyHomeworkText(HomeworkTextFormatter.copyableText(for: card))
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
