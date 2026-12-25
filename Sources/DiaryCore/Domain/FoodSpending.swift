import Foundation

/// Calendar-day group of canteen purchases (newest-first) with daily spend total.
public struct FoodSaleDayGroup: Identifiable, Hashable, Sendable {
    public var id: CalendarDay { day }
    public let day: CalendarDay
    public let sales: [FoodSaleDTO]
    public let totalAmount: Decimal

    public init(day: CalendarDay, sales: [FoodSaleDTO], totalAmount: Decimal) {
        self.day = day
        self.sales = sales
        self.totalAmount = totalAmount
    }

    public func title(relativeTo today: CalendarDay = .today) -> String {
        FoodSpending.relativeDayLabel(for: day, today: today)
    }

    public var formattedTotal: String {
        FoodSpending.formatRubles(totalAmount)
    }

    public var formattedSignedTotal: String {
        totalAmount > 0 ? "−\(formattedTotal)" : formattedTotal
    }
}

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
                  let amount = sale.numericSum else { continue }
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

    /// Groups active (non-removed) food sales by calendar day, sorted newest-first both by day and within each day.
    public static func groupSalesByDay(_ sales: [FoodSaleDTO]) -> [FoodSaleDayGroup] {
        var buckets: [CalendarDay: [FoodSaleDTO]] = [:]
        for sale in sales where !sale.isRemoved {
            guard let day = DiaryDates.schoolDay(sale.dateCreation) else { continue }
            buckets[day, default: []].append(sale)
        }
        return buckets.keys.sorted(by: >).map { day in
            let sortedSales = (buckets[day] ?? []).sorted { lhs, rhs in
                let dl = DiaryDates.parseServerDateTime(lhs.dateCreation) ?? .distantPast
                let dr = DiaryDates.parseServerDateTime(rhs.dateCreation) ?? .distantPast
                if dl != dr { return dl > dr }
                return lhs.id > rhs.id
            }
            let sum = sortedSales.reduce(Decimal.zero) { acc, item in
                acc + (item.numericSum ?? .zero)
            }
            return FoodSaleDayGroup(day: day, sales: sortedSales, totalAmount: sum)
        }
    }

    public static func relativeDayLabel(for day: CalendarDay, today: CalendarDay = .today) -> String {
        if day == today { return "Сегодня" }
        if day == today.addingDays(-1) { return "Вчера" }
        if day == today.addingDays(1) { return "Завтра" }
        return day.ruShortDateTitle
    }

    public static func relativeEventTime(for rawDateTime: String, today: CalendarDay = .today) -> String? {
        guard let day = DiaryDates.schoolDay(rawDateTime) else { return nil }
        let time = rawDateTime.contains(":") ? DiaryDates.timeString(rawDateTime) : nil
        let prefix: String
        if day == today {
            prefix = "сегодня"
        } else if day == today.addingDays(-1) {
            prefix = "вчера"
        } else {
            prefix = day.ruShortDateTitle
        }
        if let time, !time.isEmpty {
            return "\(prefix) в \(time)"
        }
        return prefix
    }

    public static func formatRubles(_ value: Decimal) -> String {
        let num = NSDecimalNumber(decimal: value).doubleValue
        guard num.isFinite else { return "0 ₽" }
        let isWhole = abs(num.rounded() - num) < 0.005
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "ru_RU")
        nf.numberStyle = .decimal
        nf.usesGroupingSeparator = true
        nf.groupingSeparator = " "
        nf.decimalSeparator = ","
        nf.minimumFractionDigits = isWhole ? 0 : 2
        nf.maximumFractionDigits = isWhole ? 0 : 2
        let number = isWhole ? NSNumber(value: num.rounded()) : NSDecimalNumber(decimal: value)
        let formatted = nf.string(from: number) ?? (isWhole ? String(Int64(num.rounded())) : String(format: "%.2f", num).replacingOccurrences(of: ".", with: ","))
        return "\(formatted) ₽"
    }
}

extension FoodSaleDTO {
    public var isRemoved: Bool { ["1", "true", "t"].contains(removed.lowercased()) }

    public var numericSum: Decimal? {
        FoodTransfer.parseAmount(sum.filter { !$0.isWhitespace })
    }

    public var numericQuantity: Int {
        let cleaned = quantity
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        if let intVal = Int(cleaned), intVal > 0 {
            return intVal
        }
        if let dbl = Double(cleaned), dbl.isFinite, dbl >= 1 {
            return Int(dbl.rounded())
        }
        return 1
    }

    public var quantityBadgeText: String? {
        let qty = numericQuantity
        return qty > 1 ? "× \(qty)" : nil
    }

    public var formattedProductTitle: String {
        let cleanName = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleanName.isEmpty ? "Покупка" : cleanName
        if let badge = quantityBadgeText {
            return "\(base) \(badge)"
        }
        return base
    }

    public var clockTimeText: String? {
        dateCreation.contains(":") ? DiaryDates.timeString(dateCreation) : nil
    }
}
