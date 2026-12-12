import SwiftUI
import DiaryCore

private enum PlannerPeriodMode: String, CaseIterable, Identifiable {
    case day = "День"
    case week = "Неделя"
    var id: String { rawValue }
}

struct HomeworkPlannerView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var prefs: DiaryPreferences
    @Environment(\.dismiss) private var dismiss

    @State private var mode: PlannerPeriodMode = .day
    @State private var selectedDay: CalendarDay = .today
    @State private var initializedDay = false
    @Namespace private var plannerDayNamespace

    init(vm: AppViewModel) {
        self.vm = vm
        self._prefs = ObservedObject(wrappedValue: vm.preferences)
    }

    private var eduId: Int { vm.selectedStudent?.educationId ?? 0 }

    private var plannerDays: [PlannerDaySummary] {
        PlannerEngine.buildPlannerDays(
            sections: vm.diarySections,
            educationId: eduId,
            completedKeys: prefs.completedKeys(for: eduId),
            behavior: prefs.completedTaskBehavior
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Режим плана", selection: $mode) {
                ForEach(PlannerPeriodMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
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
            ToolbarItem(placement: .topBarLeading) {
                Button("Готово") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Выполненные задания", selection: $prefs.completedTaskBehavior) {
                        ForEach(CompletedTaskBehavior.allCases) { b in
                            Text(b.title).tag(b)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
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
        ScrollView(.horizontal, showsIndicators: false) {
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
                                    .font(.caption2)
                                    .foregroundStyle(isSelected ? .white.opacity(0.92) : .secondary)
                                Text("\(day.date.day)")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(isSelected ? .white : .primary)
                                Text(day.remainingCount == 0 ? "✓" : "\(day.remainingCount)")
                                    .font(.caption2.bold())
                                    .foregroundStyle(isSelected ? .white : (day.remainingCount == 0 ? .green : Color.accentColor))
                            }
                            .frame(width: 48, height: 56)
                            .floatingGlassRounded(
                                cornerRadius: 12,
                                tint: isSelected ? Color.accentColor : nil
                            )
                            .adaptiveGlassID(isSelected ? "plannerSelectedDay" : day.id, in: plannerDayNamespace)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder
    private var dayDetailView: some View {
        if let summary = plannerDays.first(where: { $0.date == selectedDay }) {
            ScrollView {
                VStack(spacing: 10) {
                    progressHeader(for: summary)
                        .padding(.horizontal, 14)

                    if summary.tasks.isEmpty {
                        ContentUnavailableView("Все задания выполнены!", systemImage: "checkmark.seal.fill")
                            .padding(.top, 36)
                    } else {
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
                            .padding(.horizontal, 14)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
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
        ScrollView {
            LazyVStack(spacing: 12) {
                let upcoming = plannerDays.filter { $0.date >= CalendarDay.today.addingDays(-1) }
                if upcoming.isEmpty {
                    ContentUnavailableView("Активных заданий нет", systemImage: "tray")
                        .padding(.top, 50)
                } else {
                    ForEach(upcoming) { day in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("\(day.date.ruWeekdayName), \(day.date.ruShortDateTitle)")
                                    .font(.headline)
                                Spacer()
                                Text("\(day.completedCount)/\(day.totalCount)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(day.remainingCount == 0 ? .green : .secondary)
                            }
                            .padding(.horizontal, 14)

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
                                .padding(.horizontal, 14)
                            }
                        }
                        .padding(.top, 6)
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .adaptiveSoftScrollEdge(.top)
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
                }
                Spacer()
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.title3.bold())
                    .foregroundStyle(summary.remainingCount == 0 ? .green : Color.accentColor)
            }
            ProgressView(value: fraction)
                .tint(summary.remainingCount == 0 ? .green : Color.accentColor)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
