import SwiftUI
import DiaryCore

struct ScheduleTabView: View {
    @ObservedObject var vm: AppViewModel
    @State private var selectedDow: Int = max(0, min(5, CalendarDay.today.isoWeekday - 1))

    private let dayNames = [
        (0, "Пн", "Понедельник"),
        (1, "Вт", "Вторник"),
        (2, "Ср", "Среда"),
        (3, "Чт", "Четверг"),
        (4, "Пт", "Пятница"),
        (5, "Сб", "Суббота")
    ]

    private var currentSlots: [ScheduleSlot] {
        guard (0..<vm.weeklySchedule.count).contains(selectedDow) else { return [] }
        return vm.weeklySchedule[selectedDow]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(dayNames, id: \.0) { idx, shortName, _ in
                            let selected = selectedDow == idx
                            let isToday = (CalendarDay.today.isoWeekday - 1) == idx
                            Button {
                                vm.haptics.trigger(.navigation)
                                selectedDow = idx
                            } label: {
                                Text(shortName)
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 48, height: 38)
                                    .foregroundStyle(selected ? .white : (isToday ? Color.accentColor : .primary))
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(selected ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }

                ScrollView {
                    LazyVStack(spacing: 10) {
                        if currentSlots.isEmpty {
                            ContentUnavailableView(
                                "Уроков нет",
                                systemImage: "calendar.badge.exclamationmark",
                                description: Text("На \(dayNames.first(where: { $0.0 == selectedDow })?.2.lowercased() ?? "выбранный день") расписание пустое")
                            )
                            .padding(.top, 50)
                        } else {
                            let isTodayTab = (CalendarDay.today.isoWeekday - 1) == selectedDow
                            let nowMinutes = currentMoscowMinutes()

                            ForEach(Array(currentSlots.enumerated()), id: \.offset) { _, slot in
                                let isLive = isTodayTab && slot.startMinutes <= nowMinutes && nowMinutes <= slot.endMinutes
                                HStack(spacing: 12) {
                                    Text("\(slot.number > 0 ? slot.number : 0)")
                                        .font(.headline.bold())
                                        .foregroundStyle(isLive ? .white : Color.accentColor)
                                        .frame(width: 34, height: 34)
                                        .background(
                                            Circle().fill(isLive ? Color.accentColor : Color.accentColor.opacity(0.14))
                                        )

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(slot.subjectName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        if let start = slot.startTimeLabel {
                                            let end = slot.endTimeLabel ?? ""
                                            Text(end.isEmpty ? start : "\(start) – \(end)")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(isLive ? Color.accentColor : .secondary)
                                        }
                                    }

                                    Spacer()

                                    if isLive {
                                        Text("Сейчас")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.accentColor, in: Capsule())
                                    }
                                }
                                .padding(13)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .padding(.horizontal, 14)
                            }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                }
                .refreshable {
                    await vm.refreshAll(forceNetwork: true)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Уроки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                StudentHeaderToolbar(vm: vm)
            }
        }
    }

    private func currentMoscowMinutes() -> Int {
        let comps = DiaryDates.moscowCalendar.dateComponents([.hour, .minute], from: Date())
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }
}
