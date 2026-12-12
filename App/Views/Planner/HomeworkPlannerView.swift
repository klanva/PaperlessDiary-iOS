import SwiftUI
import DiaryCore

private enum PlannerPeriodMode: String, CaseIterable, Identifiable {
    case day = "День"
    case week = "Неделя"
    var id: String { rawValue }
}

struct HomeworkPlannerView: View {
    let vm: AppViewModel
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
        @Bindable var prefs = vm.preferences

        VStack(spacing: 0) {
            Picker("Режим плана", selection: $mode) {
                ForEach(PlannerPeriodMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if mode == .day {
                plannerDayRibbon
                dayDetailView
            } else {
                weekOverviewList
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("План ДЗ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") { dismiss() }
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
        }
        .onAppear {
            if !initializedDay {
                initializedDay = true
                selectedDay = PlannerEngine.preparationDay(sections: vm.diarySections)
            }
        }
    }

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
                            VStack(spacing: 3) {
                                Text(day.date.ruWeekdayShort)
                                    .font(.caption)
                                    .foregroundStyle(isSelected ? .white.opacity(0.92) : .secondary)
                                Text("\(day.date.day)")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(isSelected ? .white : .primary)
                                Text(day.remainingCount == 0 ? "✓" : "\(day.remainingCount)")
                                    .font(.caption2.bold())
                                    .contentTransition(.numericText())
                                    .foregroundStyle(isSelected ? .white : (day.remainingCount == 0 ? .green : Color.accentColor))
                            }
                            .frame(width: 48, height: 56)
                            .background {
                                if !isSelected {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(Color(.secondarySystemGroupedBackground))
                                }
                            }
                            .modifier(ConditionalGlassRoundedSelection(
                                isSelected: isSelected,
                                cornerRadius: 12,
                                id: "plannerSelectedDay",
                                namespace: plannerDayNamespace
                            ))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var dayDetailView: some View {
        if let summary = activeDaySummary {
            List {
                Section {
                    progressHeader(for: summary)
                }

                if summary.tasks.isEmpty {
                    Section {
                        ContentUnavailableView("Все задания выполнены!", systemImage: "checkmark.seal.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                } else {
                    Section("Задания на день") {
                        ForEach(summary.tasks) { item in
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
                    }
                }
            }
            .listStyle(.insetGrouped)
            .adaptiveSoftScrollEdge(.top)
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
                .adaptiveSoftScrollEdge(.top)
            }
        }
    }

    private func progressHeader(for summary: PlannerDaySummary) -> some View {
        let fraction = summary.totalCount > 0 ? Double(summary.completedCount) / Double(summary.totalCount) : 1.0
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(summary.date.ruWeekdayName), \(summary.date.ruShortDateTitle)")
                        .font(.headline)
                    Text("Осталось \(summary.remainingCount) из \(summary.totalCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Spacer()
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.title3.bold())
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(summary.remainingCount == 0 ? .green : Color.accentColor)
            }
            ProgressView(value: fraction)
                .tint(summary.remainingCount == 0 ? .green : Color.accentColor)
        }
        .padding(.vertical, 4)
    }
}

private struct PlannerTaskRow: View {
    let item: PlannerTaskItem
    let onToggle: () -> Void
    let onCopy: () -> Void
    let onOpenFile: (AttachmentFileDTO) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(item.isCompleted ? .green : Color.accentColor)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: item.isCompleted)
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.subject)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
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
                .padding(.leading, 30)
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
