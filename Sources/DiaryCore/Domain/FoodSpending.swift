import Foundation

/// A single 30-day window feeds both the totals and the chart. Money stays in decimal up to rendering.
public struct FoodSpending: Sendable {
    public struct Day: Identifiable, Sendable {
        public let id: CalendarDay
        public let amount: Decimal
        public let purchases: Int
        public var average: Decimal { purchases > 0 ? amount / Decimal(purchases) : 0 }
    }

    public let total: Decimal
    public let average: Decimal
    public let days: [Day]
    public let window: ClosedRange<CalendarDay>

    /// Selection includes days without purchases, so gaps consume their real width.
    public func day(on date: CalendarDay) -> Day? {
        guard window.contains(date) else { return nil }
        return days.first { $0.id == date } ?? Day(id: date, amount: 0, purchases: 0)
    }

    public init(sales: [FoodSaleDTO], today: CalendarDay) {
        window = today.addingDays(-29)...today
        var purchases: [CalendarDay: Int] = [:]
        var byDay: [CalendarDay: Decimal] = [:]
        var count = 0
        var sum: Decimal = 0
        for sale in sales where !sale.isRemoved {
            guard let day = DiaryDates.schoolDay(sale.dateCreation), window.contains(day),
                  let amount = FoodTransfer.parseAmount(sale.sum.filter { !$0.isWhitespace }) else { continue }
            byDay[day, default: 0] += amount
            purchases[day, default: 0] += 1
            sum += amount
            count += 1
        }
        total = sum
        average = count == 0 ? 0 : sum / Decimal(count)
        days = byDay.keys.sorted().map {
            Day(id: $0, amount: byDay[$0] ?? 0, purchases: purchases[$0] ?? 0)
        }
    }
}

extension FoodSaleDTO {
    public var isRemoved: Bool { ["1", "true", "t"].contains(removed.lowercased()) }
}
