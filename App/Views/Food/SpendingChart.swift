import SwiftUI
import Charts
import DiaryCore

/// Both the summary and the plot use the same 30 calendar days, including quiet days.
struct SpendingChart: View {
    let spending: FoodSpending
    let haptics: HapticsManager
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @State private var selection: Date?

    private var focus: FoodSpending.Day? {
        guard let selection else { return nil }
        return spending.day(on: CalendarDay(date: selection))
    }

    private func metric(_ title: String, _ amount: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text("\(formatDecimalRubles(amount)) ₽")
                .font(.system(.headline, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        let start = spending.window.lowerBound
        let end = spending.window.upperBound
        let day = focus
        let vertical = typeSize >= .xxLarge
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 14))
        let ticks = (vertical ? [1, 15, 28] : [1, 10, 19, 28]).map { start.addingDays($0).toDate() }

        VStack(alignment: .leading, spacing: 14) {
            layout {
                metric(day?.id.ruShortDateTitle ?? "За 30 дней", day?.amount ?? spending.total)
                if !vertical { Divider().frame(height: 32) }
                if let day, day.purchases == 0 {
                    Text("Без покупок").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    metric("Средний чек", day?.average ?? spending.average)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Chart {
                ForEach(spending.days) { item in
                    BarMark(
                        x: .value("Дата", item.id.toDate(), unit: .day, calendar: DiaryDates.moscowCalendar),
                        y: .value("Сумма", NSDecimalNumber(decimal: item.amount).doubleValue)
                    )
                    .foregroundStyle(Color.accentColor.gradient)
                    .opacity(day == nil || day?.id == item.id || differentiate ? 1 : 0.32)
                    .cornerRadius(3)
                    .accessibilityLabel(item.id.ruShortDateTitle)
                    .accessibilityValue("\(formatDecimalRubles(item.amount)) ₽")
                }
                if let day {
                    RuleMark(x: .value("Выбранный день", day.id.toDate()))
                        .foregroundStyle(Color.primary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1.25, dash: [3, 3]))
                        .accessibilityHidden(true)
                }
            }
            .environment(\.timeZone, DiaryDates.moscowCalendar.timeZone)
            .chartXScale(domain: start.toDate(hour: 0)...end.addingDays(1).toDate(hour: 0))
            .chartXSelection(value: $selection)
            .chartXAxis {
                AxisMarks(values: ticks) { value in
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(String(CalendarDay(date: date).ruShortString.prefix(5)))
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    AxisValueLabel {
                        if let rubles = value.as(Double.self) {
                            Text("\(Int(rubles.rounded())) ₽").font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .frame(height: typeSize.isAccessibilitySize ? 175 : 128)
            .accessibilityIdentifier("food.spending")
            .onChange(of: day?.id) { _, selected in
                if selected != nil { haptics.trigger(.sliderDetent) }
            }
        }
        .padding(.vertical, 6)
    }
}
