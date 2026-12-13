import Foundation

/// A single 30-day window feeds both the totals and the chart. Money stays in decimal up to rendering.
public struct FoodSpending: Sendable {
    public struct Day: Identifiable, Sendable {
        public let id: CalendarDay
        public let amount: Decimal
    }

    public let total: Decimal
    public let average: Decimal
    public let days: [Day]

    public init(sales: [FoodSaleDTO], today: CalendarDay) {
        let window = today.addingDays(-29)...today
        var byDay: [CalendarDay: Decimal] = [:]
        var count = 0
        var sum: Decimal = 0
        for sale in sales where !sale.isRemoved {
            guard let day = CalendarDay.parse(sale.dateCreation), window.contains(day),
                  let amount = FoodTransfer.parseAmount(sale.sum.filter { !$0.isWhitespace }) else { continue }
            byDay[day, default: 0] += amount
            sum += amount
            count += 1
        }
        total = sum
        average = count == 0 ? 0 : sum / Decimal(count)
        days = byDay.keys.sorted().suffix(7).map { Day(id: $0, amount: byDay[$0] ?? 0) }
    }
}

extension FoodSaleDTO {
    public var isRemoved: Bool { ["1", "true", "t"].contains(removed.lowercased()) }
}
