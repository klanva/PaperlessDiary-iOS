import SwiftUI
import DiaryCore

private enum PlannerPeriodMode: String, CaseIterable, Identifiable {
    case day = "День"
    case week = "Неделя"
    var id: String { rawValue }
}

struct HomeworkPlannerView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true
    var isModal: Bool = false

    @Environment(\.dismiss) private var dismiss

    @State private var mode: PlannerPeriodMode = .day
    @State private var selectedDay: CalendarDay = .today
    @State private var initializedDay = false
    @Namespace private var plannerDayNamespace

    private var eduId: Int { vm.selectedStudent?.educationId ?? 0 }

    private var plannerDays: [PlannerDaySummary] {
        PlannerEngine.buildPlannerDays(
            sections: vm.diarySections,
            educationId: eduId,
            completedKeys: vm.preferences.completedKeys(for: eduId),
            behavior: vm.preferences.completedTaskBehavior
        )
    }

    private var activeDaySummary: PlannerDaySummary? {
        plannerDays.first(where: { $0.date == selectedDay })
    }

    var body: some View {
        if embedInNavigationStack {
            NavigationStack {
                plannerContent
            }
        } else {
            plannerContent
        }
    }

    private var plannerContent: some View {
        @Bindable var prefs = vm.preferences

        return VStack(spacing: 0) {
            Picker("Режим плана", selection: $mode) {
                ForEach(PlannerPeriodMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 6)

            if mode == .day {
                plannerDayRibbon
                dayDetailView
            } else {
                weekOverviewList
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("План ДЗ")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
        .toolbar {
            if isModal {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let summary = activeDaySummary, mode == .day, !summary.tasks.isEmpty {
                        Button {
                            withAnimation(.spring(duration: 0.25)) {
                                vm.setAllTasksCompleted(for: summary, completed: summary.remainingCount > 0, educationId: eduId)
                            }
                        } label: {
                            Label(
                                summary.remainingCount > 0 ? "Выполнить всё на день" : "Сбросить отметки дня",
                                systemImage: summary.remainingCount > 0 ? "checkmark.circle.badge.plus" : "arrow.uturn.backward"
                            )
                        }
                        Divider()
                    }
                    Picker("Выполненные задания", selection: $prefs.completedTaskBehavior) {
                        ForEach(CompletedTaskBehavior.allCases) { b in
                            Text(b.title).tag(b)
                        }
                    }
                } label: {
                    Label("Фильтр", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
            if embedInNavigationStack && !isModal {
                StudentHeaderToolbar(vm: vm, tab: .planner)
            }
        }
        .onAppear {
            if !initializedDay {
                initializedDay = true
                selectedDay = PlannerEngine.preparationDay(sections: vm.diarySections)
            }
        }
    }

    // Apple Calendar-style circular day strip
    private var plannerDayRibbon: some View {
        ScrollView(.horizontal) {
            GlassControlGroup(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(plannerDays) { day in
                        let isSelected = day.date == selectedDay
                        Button {
                            vm.haptics.trigger(.navigation)
                            withAnimation(.spring(duration: 0.24)) {
                                selectedDay = day.date
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Text(day.date.ruWeekdayShort.uppercased())
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                                ZStack {
                                    Text("\(day.date.day)")
                                        .font(.system(size: 16, weight: .bold, design: .rounded))
                                        .foregroundStyle(isSelected ? .white : .primary)
                                }
                                .frame(width: 38, height: 38)
                                .modifier(ConditionalGlassCapsuleSelection(
                                    isSelected: isSelected,
                                    id: "plannerSelectedDay",
                                    namespace: plannerDayNamespace
                                ))

                                Text(day.remainingCount == 0 ? "✓" : "\(day.remainingCount)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .contentTransition(.numericText())
                                    .foregroundStyle(day.remainingCount == 0 ? .green : Color.accentColor)
                            }
                            .frame(width: 48, height: 70)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var dayDetailView: some View {
        if let summary = activeDaySummary {
            List {
                Section {
                    appleRemindersHeroHeader(for: summary)
                }

                if summary.tasks.isEmpty {
                    Section {
                        ContentUnavailableView("Все задания выполнены!", systemImage: "checkmark.seal.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                } else {
                    Section("Задания на \(summary.date.ruShortDateTitle)") {
                        ForEach(summary.tasks) { item in
                            PlannerTaskRow(
                                item: item,
                                onToggle: {
                                    let wasLast = !item.isCompleted && summary.remainingCount == 1
                                    withAnimation(.spring(duration: 0.25)) {
                                        vm.togglePlannerTask(key: item.id, educationId: eduId)
                                    }
                                    if wasLast {
                                        vm.haptics.trigger(.gradeUpgrade)
                                    }
                                },
                                onCopy: {
                                    vm.copyHomeworkText("\(item.subject): \(item.displayText)")
                                },
                                onOpenFile: { file in
                                    Task { await vm.openAttachment(file) }
                                }
                            )
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    withAnimation(.spring(duration: 0.25)) {
                                        vm.togglePlannerTask(key: item.id, educationId: eduId)
                                    }
                                } label: {
                                    Label(item.isCompleted ? "Вернуть" : "Готово", systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark")
                                }
                                .tint(item.isCompleted ? .orange : .green)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    vm.copyHomeworkText("\(item.subject): \(item.displayText)")
                                } label: {
                                    Label("Копировать", systemImage: "doc.on.doc")
                                }
                                .tint(.accentColor)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .adaptiveSoftScrollEdge(.vertical)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24, coordinateSpace: .local)
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard value.startLocation.x > 24,
                              abs(dx) > 64,
                              abs(dx) > abs(dy) * 1.8 else { return }
                        stepPlannerDay(by: dx < 0 ? 1 : -1)
                    }
            )
        } else {
            ContentUnavailableView(
                "Заданий на этот день нет",
                systemImage: "checklist",
                description: Text("Выберите другой день в ленте выше или переключитесь на «Неделя»")
            )
            .frame(maxHeight: .infinity)
        }
    }

    private var weekOverviewList: some View {
        let upcoming = plannerDays.filter { $0.date >= CalendarDay.today.addingDays(-1) }
        return Group {
            if upcoming.isEmpty {
                ContentUnavailableView("Активных заданий нет", systemImage: "tray")
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(upcoming) { day in
                        Section {
                            ForEach(day.tasks) { item in
                                PlannerTaskRow(
                                    item: item,
                                    onToggle: {
                                        withAnimation(.spring(duration: 0.25)) {
                                            vm.togglePlannerTask(key: item.id, educationId: eduId)
                                        }
                                    },
                                    onCopy: {
                                        vm.copyHomeworkText("\(item.subject): \(item.displayText)")
                                    },
                                    onOpenFile: { file in
                                        Task { await vm.openAttachment(file) }
                                    }
                                )
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        withAnimation(.spring(duration: 0.25)) {
                                            vm.togglePlannerTask(key: item.id, educationId: eduId)
                                        }
                                    } label: {
                                        Label(item.isCompleted ? "Вернуть" : "Готово", systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark")
                                    }
                                    .tint(item.isCompleted ? .orange : .green)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button {
                                        vm.copyHomeworkText("\(item.subject): \(item.displayText)")
                                    } label: {
                                        Label("Копировать", systemImage: "doc.on.doc")
                                    }
                                    .tint(.accentColor)
                                }
                            }
                        } header: {
                            HStack {
                                Text("\(day.date.ruWeekdayName), \(day.date.ruShortDateTitle)")
                                Spacer()
                                Text("\(day.completedCount)/\(day.totalCount)")
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                                    .foregroundStyle(day.remainingCount == 0 ? .green : .secondary)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .adaptiveSoftScrollEdge(.vertical)
            }
        }
    }

    private func appleRemindersHeroHeader(for summary: PlannerDaySummary) -> some View {
        let fraction = summary.totalCount > 0 ? Double(summary.completedCount) / Double(summary.totalCount) : 1.0
        let ringColor: Color = summary.remainingCount == 0 ? .green : Color.accentColor

        return HStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(ringColor.opacity(0.16), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(ringColor.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(duration: 0.45), value: fraction)
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(summary.date.ruWeekdayName), \(summary.date.ruShortDateTitle)")
                    .font(.headline)
                Text(summary.remainingCount == 0 ? "Всё выполнено — можно отдыхать" : "Осталось \(summary.remainingCount) из \(summary.totalCount)")
                    .font(.subheadline)
                    .foregroundStyle(summary.remainingCount == 0 ? .green : .secondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    private func stepPlannerDay(by delta: Int) {
        guard let idx = plannerDays.firstIndex(where: { $0.date == selectedDay }) else { return }
        let target = idx + delta
        guard plannerDays.indices.contains(target) else { return }
        vm.haptics.trigger(.navigation)
        withAnimation(.spring(duration: 0.26, bounce: 0.15)) {
            selectedDay = plannerDays[target].date
        }
    }
}

private struct PlannerTaskRow: View {
    let item: PlannerTaskItem
    let onToggle: () -> Void
    let onCopy: () -> Void
    let onOpenFile: (AttachmentFileDTO) -> Void

    var body: some View {
        let urls = item.urls
        let vis = SubjectVisuals.visual(for: item.subject)

        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(item.isCompleted ? .green : vis.color)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: item.isCompleted)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: vis.symbol)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(vis.color)
                            Text(item.subject)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Text(item.displayText)
                            .font(.subheadline)
                            .strikethrough(item.isCompleted)
                            .foregroundStyle(item.isCompleted ? .secondary : .primary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)

            if !urls.isEmpty {
                FlowWrapStack(spacing: 6) {
                    ForEach(urls, id: \.absoluteString) { url in
                        Link(destination: url) {
                            Label(url.host ?? "Ссылка", systemImage: "link")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(vis.color.opacity(0.12), in: Capsule())
                                .foregroundStyle(vis.color)
                        }
                    }
                }
                .padding(.leading, 32)
            }

            if !item.files.isEmpty {
                FlowWrapStack(spacing: 6) {
                    ForEach(item.files) { file in
                        Button { onOpenFile(file) } label: {
                            Label(file.displayName, systemImage: "paperclip")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 32)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button(action: onToggle) {
                Label(item.isCompleted ? "Вернуть в работу" : "Отметить выполненным", systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark")
            }
            Button(action: onCopy) {
                Label("Копировать ДЗ", systemImage: "doc.on.doc")
            }
            ShareLink(item: "\(item.subject): \(item.displayText)") {
                Label("Поделиться", systemImage: "square.and.arrow.up")
            }
        }
    }
}
