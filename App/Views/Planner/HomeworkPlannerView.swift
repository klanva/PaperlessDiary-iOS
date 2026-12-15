import SwiftUI
import DiaryCore

/// A week is a list of school dates, including days without homework.
struct DiaryWeekOverviewView: View {
    let vm: AppViewModel
    let referenceDay: CalendarDay
    let onSelectDay: (CalendarDay) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let dates = referenceDay.week.filter {
            vm.selectableDates.contains($0) && vm.calendar?.days[$0]?.items.isEmpty == false
        }
        let summaries = dates.compactMap { vm.plan(on: $0) }
        let total = summaries.reduce(0) { $0 + $1.totalCount }
        let completed = summaries.reduce(0) { $0 + $1.completedCount }

        List {
            if dates.isEmpty {
                if vm.calendar?.days[referenceDay] != nil {
                    ContentUnavailableView {
                        Label("На неделе нет уроков", systemImage: "calendar")
                    } actions: {
                        if let next = vm.nextSchoolDay(after: referenceDay.weekStart.addingDays(6)) {
                            Button("К \(next.ruShortDateTitle)") { onSelectDay(next) }
                                .adaptiveGlassButton()
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                if total > 0 {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(completed == total ? "Все задания выполнены" : "Выполнено \(completed) из \(total)")
                            .font(.headline)
                            .contentTransition(.numericText())
                        ProgressView(value: Double(completed), total: Double(total))
                            .tint(completed == total ? .green : .accentColor)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("week.progress")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 14, trailing: 4))
                    .listRowSeparator(.hidden)
                }

                Section {
                    ForEach(dates, id: \.self) { date in
                        dayRow(date, summary: summaries.first { $0.date == date })
                    }
                }
            }
        }
        .id(referenceDay.weekStart)
        .listStyle(.insetGrouped)
        .listSectionSpacing(4)
        .contentMargins(.top, 4, for: .scrollContent)
        .adaptiveSoftScrollEdge()
        .refreshable { await vm.refreshAll() }
    }

    private func dayRow(_ day: CalendarDay, summary: PlannerDaySummary?) -> some View {
        let remaining = summary?.remainingCount ?? 0
        let date = "\(day == vm.today ? "Сегодня" : day.ruWeekdayName),\u{00A0}\(day.day)"
        let shortDate = "\(day.ruWeekdayShort),\u{00A0}\(day.day)"
        let status = summary == nil ? "Без ДЗ" : (remaining == 0 ? "Готово" : "Осталось \(remaining)")
        var seen = Set<String>()
        let subjects = (summary?.tasks ?? []).filter { !$0.isCompleted && seen.insert($0.subject).inserted }.map(\.subject)
        return Button {
            onSelectDay(day)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    let complete = summary != nil && remaining == 0
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(date).font(.body.weight(.semibold))
                            dayStatus(status, complete: complete)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            ViewThatFits(in: .horizontal) {
                                Text(date).fixedSize()
                                Text(shortDate)
                            }
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            dayStatus(status, complete: complete).fixedSize()
                        }
                    }
                    if !subjects.isEmpty {
                        subjectPreview(subjects)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .multilineTextAlignment(.leading)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.ruWeekdayName), \(day.ruShortDateTitle)")
        .accessibilityValue(([status] + subjects).joined(separator: ", "))
        .accessibilityHint("Открыть день")
        .accessibilityIdentifier("week.day.\(day.isoWeekday)")
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 14))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if let summary {
                Button(remaining == 0 ? "Вернуть" : "Всё готово",
                       systemImage: remaining == 0 ? "arrow.uturn.backward" : "checkmark") {
                    guard let id = vm.selectedStudent?.educationId else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        vm.setAllTasksCompleted(for: summary, completed: remaining > 0, educationId: id)
                    }
                }.tint(remaining == 0 ? .orange : .green)
            }
        }
    }

    @ViewBuilder private func dayStatus(_ title: String, complete: Bool) -> some View {
        if complete {
            Label(title, systemImage: "checkmark").font(.subheadline.weight(.medium))
        } else {
            Text(title).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    /// Show whole names when possible. Keep the final count together even in narrow rows.
    @ViewBuilder private func subjectPreview(_ subjects: [String]) -> some View {
        let all = subjects.joined(separator: ", ")
        if typeSize.isAccessibilitySize {
            Text(all).fixedSize(horizontal: false, vertical: true)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(all).fixedSize()
                if subjects.count > 2 {
                    Text(subjects.prefix(2).joined(separator: ", ") + " и\u{00A0}ещё\u{00A0}\(subjects.count - 2)").fixedSize()
                }
                if subjects.count > 1 {
                    Text("\(subjects[0]) и\u{00A0}ещё\u{00A0}\(subjects.count - 1)").lineLimit(2)
                } else {
                    Text(all).lineLimit(2)
                }
            }
        }
    }
}
