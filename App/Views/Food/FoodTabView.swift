import SwiftUI
import Charts
import DiaryCore

private struct DailyFoodSpend: Identifiable {
    let id: String
    let label: String
    let amount: Double
}

/// Apple Wallet-inspired Food & School Turnstile view with rich cobalt pass card,
/// clear Liquid Glass transfer CTA, categorized purchases, and turnstile timeline.
struct FoodTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var showTransferSheet = false
    @Namespace private var sheetMorphNamespace

    private var totalBalance: Decimal {
        vm.foodAccounts.reduce(Decimal.zero) { acc, item in
            acc + (item.numericBalance ?? .zero)
        }
    }

    private var spendingChartData: [DailyFoodSpend] {
        var totalsByDay: [CalendarDay: Double] = [:]
        for sale in vm.foodSales {
            guard let day = CalendarDay.parse(sale.dateCreation),
                  let amount = parseSaleAmount(sale.sum),
                  amount > 0 else { continue }
            totalsByDay[day, default: 0] += amount
        }
        let sortedDays = totalsByDay.keys.sorted().suffix(7)
        return sortedDays.map { day in
            DailyFoodSpend(
                id: day.isoString,
                label: "\(day.day).\(String(format: "%02d", day.month))",
                amount: totalsByDay[day] ?? 0
            )
        }
    }

    private var spentLast30Days: Double {
        let cutoff = CalendarDay.today.addingDays(-30)
        return vm.foodSales.reduce(0.0) { acc, sale in
            guard let day = CalendarDay.parse(sale.dateCreation), day >= cutoff,
                  let amount = parseSaleAmount(sale.sum), amount > 0 else { return acc }
            return acc + amount
        }
    }

    private var averagePurchaseAmount: Double {
        let vals = vm.foodSales.compactMap { parseSaleAmount($0.sum) }.filter { $0 > 0 }
        guard !vals.isEmpty else { return 0 }
        return vals.reduce(0, +) / Double(vals.count)
    }

    var body: some View {
        if embedInNavigationStack {
            NavigationStack {
                foodContent
            }
        } else {
            foodContent
        }
    }

    private var foodContent: some View {
        List {
            // Apple Wallet Hero Pass Card
            Section {
                if vm.foodAccounts.isEmpty {
                    if vm.isLoadingFood {
                        HStack {
                            Spacer()
                            ProgressView("Загружаем школьную карту…")
                                .padding(.vertical, 28)
                            Spacer()
                        }
                    } else if let err = vm.foodError {
                        ContentUnavailableView {
                            Label("Не удалось загрузить питание", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(err)
                        } actions: {
                            Button("Повторить") {
                                vm.haptics.trigger(.tap)
                                Task { await vm.refreshFoodNow() }
                            }
                            .adaptiveGlassButton(prominent: true)
                        }
                        .padding(.vertical, 12)
                    } else {
                        ContentUnavailableView(
                            "Счета питания не найдены",
                            systemImage: "creditcard",
                            description: Text("Потяните вниз для обновления данных")
                        )
                        .padding(.vertical, 16)
                    }
                } else {
                    if vm.foodError != nil {
                        Label("Баланс не обновился. Потяните вниз, чтобы повторить.", systemImage: "wifi.exclamationmark")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    appleWalletPassCard
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if !vm.foodAccounts.isEmpty {
                Section("Кошельки") {
                    ForEach(vm.foodAccounts) { account in
                        let style = walletIconStyle(for: account.displayTitle)
                        HStack(spacing: 12) {
                            Image(systemName: style.symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(style.color.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                if !account.customerName.isEmpty {
                                    Text(account.customerName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 8)

                            Text("\(formatMoney(account.balanceText)) ₽")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(.primary)
                                .fixedSize()
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if !spendingChartData.isEmpty {
                Section("Активность трат") {
                    appleCardSpendingWidget
                }
            }

            Section("История покупок") {
                if vm.foodSales.isEmpty {
                    Text("Покупок за последние 60 дней нет")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(vm.foodSales) { sale in
                        let cat = mealCategoryStyle(for: sale.productName)
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: cat.symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(cat.color)
                                .frame(width: 34, height: 34)
                                .background(cat.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            VStack(alignment: .leading, spacing: 3) {
                                Text(sale.productName)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(2)

                                HStack(spacing: 5) {
                                    Text(sale.dateCreation)
                                    if !sale.accountName.isEmpty {
                                        Text("· \(sale.accountName)")
                                            .lineLimit(1)
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 8)

                            Text("−\(formatMoney(sale.sum)) ₽")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                                .fixedSize()
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section("Проходная (СКУД)") {
                if vm.gatewayEvents.isEmpty {
                    Text("Событий проходной пока нет")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(vm.gatewayEvents) { event in
                        let isExit = event.direction.lowercased().contains("out") || event.direction.lowercased().contains("выход")
                        HStack(spacing: 12) {
                            Image(systemName: isExit ? "arrow.up.right.circle.fill" : "arrow.down.left.circle.fill")
                                .font(.title3)
                                .foregroundStyle(isExit ? .orange : .green)

                            Text(isExit ? "Вышел из школы" : "Вошёл в школу")
                                .font(.subheadline.weight(.medium))

                            Spacer(minLength: 8)

                            Text(event.datetime)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 1)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .adaptiveSoftScrollEdge(.vertical)
        .navigationTitle("Питание")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Обновить", systemImage: "arrow.clockwise") {
                    vm.haptics.trigger(.tap)
                    Task { await vm.refreshFoodNow() }
                }
            }
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm, tab: .food)
            }
        }
        .refreshable {
            await vm.refreshFoodNow()
        }
        .sheet(isPresented: $showTransferSheet) {
            FoodTransferSheet(vm: vm)
                .adaptiveSheetChrome(detents: [.medium, .large])
                .adaptiveZoomSheetTransition(sourceID: "transferSheet", in: sheetMorphNamespace)
        }
    }

    // MARK: - Apple Wallet Pass Card

    private var appleWalletPassCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.10, green: 0.19, blue: 0.46),
                            Color(red: 0.16, green: 0.34, blue: 0.72),
                            Color(red: 0.08, green: 0.14, blue: 0.34)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Subtle Apple Card metallic sheen arc
            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 210, height: 210)
                .offset(x: 75, y: -85)
                .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "creditcard.fill")
                            .font(.caption.weight(.bold))
                        Text("ШКОЛЬНАЯ КАРТА")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .tracking(0.8)
                    }
                    .foregroundStyle(.white.opacity(0.82))

                    Spacer()

                    Image(systemName: "wave.3.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.65))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Общий баланс")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                    Text("\(formatDecimalMoney(totalBalance)) ₽")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(.white)
                }

                if vm.foodAccounts.count > 1 {
                    FlowWrapStack(spacing: 6) {
                        ForEach(vm.foodAccounts) { acc in
                            Text("\(acc.displayTitle) · \(formatMoney(acc.balanceText)) ₽")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.14), in: Capsule())
                        }
                    }
                }

                HStack(alignment: .bottom, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let student = vm.selectedStudent {
                            Text(student.shortName)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if !student.institutionName.isEmpty {
                                Text(student.institutionName)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.68))
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    if vm.foodAccounts.count >= 2 {
                        Button {
                            vm.haptics.trigger(.tap)
                            showTransferSheet = true
                        } label: {
                            Label("Перевести", systemImage: "arrow.left.arrow.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.plain)
                        .floatingGlassClearCapsule(interactive: true)
                        .disabled(vm.isLoadingFood || vm.foodError != nil || vm.isTransferring)
                        .layoutPriority(1)
                        .adaptiveZoomTransitionSource("transferSheet", in: sheetMorphNamespace)
                    }
                }
            }
            .padding(20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.32), Color.white.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
    }

    // MARK: - Apple Card-Style Spending Activity Chart

    private var appleCardSpendingWidget: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("За 30 дней")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(formatDecimalMoney(Decimal(spentLast30Days))) ₽")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }

                Divider()
                    .frame(height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Средний чек")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(formatDecimalMoney(Decimal(averagePurchaseAmount))) ₽")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }

            Chart(spendingChartData) { item in
                BarMark(
                    x: .value("День", item.label),
                    y: .value("Сумма", item.amount)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(6)
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.secondary.opacity(0.2))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text("\(Int(v.rounded())) ₽")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let lbl = value.as(String.self) {
                            Text(lbl)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(height: 112)
        }
        .padding(.vertical, 6)
    }

    private func parseSaleAmount(_ raw: String) -> Double? {
        let clean = raw.replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        return Double(clean)
    }

    // MARK: - Formatting & Smart Category Icons

    private func walletIconStyle(for title: String) -> (symbol: String, color: Color) {
        let low = title.lowercased()
        if low.contains("горяч") || low.contains("основ") {
            return ("fork.knife", .orange)
        }
        if low.contains("буфет") || low.contains("доп") {
            return ("cup.and.saucer.fill", .teal)
        }
        return ("wallet.bifold.fill", .indigo)
    }

    private func mealCategoryStyle(for name: String) -> (symbol: String, color: Color) {
        let low = name.lowercased()
        if low.contains("чай") || low.contains("кофе") || low.contains("сок") || low.contains("вода") || low.contains("компот") || low.contains("напит") || low.contains("какао") || low.contains("морс") {
            return ("cup.and.saucer.fill", .teal)
        }
        if low.contains("суп") || low.contains("борщ") || low.contains("обед") || low.contains("завтрак") || low.contains("горяч") || low.contains("котлет") || low.contains("плов") || low.contains("макарон") || low.contains("каша") || low.contains("гуляш") {
            return ("fork.knife", .orange)
        }
        if low.contains("бул") || low.contains("пирож") || low.contains("пицц") || low.contains("ватруш") || low.contains("круас") || low.contains("выпеч") || low.contains("сосиск") || low.contains("сэндвич") || low.contains("слойк") {
            return ("takeoutbag.and.cup.and.straw.fill", .amberOrOrange)
        }
        if low.contains("салат") || low.contains("яблок") || low.contains("фрукт") || low.contains("овощ") {
            return ("leaf.fill", .green)
        }
        return ("bag.fill", .indigo)
    }

    private func formatDecimalMoney(_ dec: Decimal) -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.minimumFractionDigits = 2
        nf.maximumFractionDigits = 2
        nf.decimalSeparator = ","
        nf.groupingSeparator = " "
        return nf.string(from: NSDecimalNumber(decimal: dec)) ?? "0,00"
    }

    private func formatMoney(_ raw: String) -> String {
        let clean = raw.replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard let dec = Decimal(string: clean) else { return raw }
        return formatDecimalMoney(dec)
    }
}

private extension Color {
    static var amberOrOrange: Color {
        Color(red: 0.90, green: 0.56, blue: 0.14)
    }
}

private struct FoodTransferSheet: View {
    let vm: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var fromId: String = ""
    @State private var toId: String = ""
    @State private var amountText: String = ""
    @State private var sliderValue: Double = 0
    @State private var localError: String?
    @State private var showConfirm = false
    @State private var parsedAmount: Decimal?

    private var fromAccount: FoodAccountDTO? { vm.foodAccounts.first(where: { $0.id == fromId }) }
    private var toAccount: FoodAccountDTO? { vm.foodAccounts.first(where: { $0.id == toId }) }

    private var maxBalanceDouble: Double {
        guard let avail = fromAccount?.numericBalance else { return 0 }
        let raw = NSDecimalNumber(decimal: avail).doubleValue
        return raw.isFinite ? min(1_000_000, max(0, (raw * 100).rounded() / 100)) : 0
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { min(maxBalanceDouble, max(0, sliderValue)) },
            set: { newVal in
                let clamped = min(maxBalanceDouble, max(0, newVal))
                sliderValue = clamped
                let roundedWhole = Int(clamped.rounded())
                if clamped >= maxBalanceDouble - 0.5 {
                    amountText = formatInputAmount(maxBalanceDouble)
                } else {
                    amountText = "\(roundedWhole)"
                }
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Между счетами") {
                    Picker("Откуда", selection: $fromId) {
                        ForEach(vm.foodAccounts) { acc in
                            Text("\(acc.displayTitle) (\(acc.balanceText) ₽)").tag(acc.id)
                        }
                    }
                    Button {
                        vm.haptics.trigger(.tap)
                        let oldFrom = fromId
                        fromId = toId
                        toId = oldFrom
                        sliderValue = 0
                        amountText = ""
                    } label: {
                        Label("Поменять счета местами", systemImage: "arrow.up.arrow.down")
                    }
                    Picker("Куда", selection: $toId) {
                        ForEach(vm.foodAccounts.filter { $0.id != fromId }) { acc in
                            Text("\(acc.displayTitle) (\(acc.balanceText) ₽)").tag(acc.id)
                        }
                    }
                }

                Section("Сумма перевода (₽)") {
                    TextField("0,00", text: $amountText)
                        .keyboardType(.decimalPad)
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .accessibilityLabel("Сумма в рублях")
                        .onChange(of: amountText) { _, txt in
                            let clean = txt.trimmingCharacters(in: .whitespacesAndNewlines)
                                .replacingOccurrences(of: ",", with: ".")
                            if let parsed = Double(clean), parsed >= 0 {
                                sliderValue = min(maxBalanceDouble, parsed)
                            } else if clean.isEmpty {
                                sliderValue = 0
                            }
                        }

                    if maxBalanceDouble >= 10 {
                        let ticks: [Double] = [
                            0,
                            (maxBalanceDouble * 0.25).rounded(),
                            (maxBalanceDouble * 0.5).rounded(),
                            (maxBalanceDouble * 0.75).rounded(),
                            maxBalanceDouble
                        ]
                        AdaptiveTickSlider(
                            title: "Сумма",
                            value: sliderBinding,
                            in: 0...maxBalanceDouble,
                            step: 10,
                            ticks: ticks,
                            minIcon: "rublesign.circle",
                            maxIcon: "banknote",
                            onTickChange: {
                                vm.haptics.trigger(.sliderDetent)
                            }
                        )

                        FlowWrapStack(spacing: 8) {
                            ForEach([50.0, 100.0, 200.0].filter { $0 <= maxBalanceDouble }, id: \.self) { preset in
                                Button("\(Int(preset)) ₽") {
                                    vm.haptics.trigger(.tap)
                                    sliderValue = preset
                                    amountText = "\(Int(preset))"
                                }
                                .font(.caption.weight(.semibold))
                                .adaptiveGlassButton(prominent: false)
                            }
                            Button("Всё") {
                                vm.haptics.trigger(.confirm)
                                sliderValue = maxBalanceDouble
                                amountText = formatInputAmount(maxBalanceDouble)
                            }
                            .font(.caption.weight(.semibold))
                            .adaptiveGlassButton(prominent: false)
                        }
                    }

                    if let fromAcc = fromAccount {
                        Text("Доступно: \(fromAcc.balanceText) ₽")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let err = localError {
                    Section {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        validateAndConfirm()
                    } label: {
                        HStack {
                            Spacer()
                            if vm.isTransferring {
                                ProgressView()
                            } else {
                                Text("Перевести")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .adaptiveGlassButton(prominent: true)
                    .disabled(vm.isTransferring || vm.isLoadingFood || amountText.isEmpty || vm.foodError != nil)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .disabled(vm.isTransferring)
            .interactiveDismissDisabled(vm.isTransferring)
            .navigationTitle("Перевод")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }.disabled(vm.isTransferring)
                }
            }
            .onAppear {
                if fromId.isEmpty, vm.foodAccounts.count >= 2 {
                    fromId = vm.foodAccounts[0].id
                    toId = vm.foodAccounts[1].id
                }
            }
            .onChange(of: fromId) { previous, new in
                if new == toId { toId = previous }
                amountText = ""
                sliderValue = 0
                localError = nil
            }
            .alert("Подтвердить перевод?", isPresented: $showConfirm) {
                Button("Отмена", role: .cancel) {}
                Button("Перевести") {
                    guard let amount = parsedAmount else { return }
                    Task {
                        do {
                            try await vm.transferFoodMoney(fromId: fromId, toId: toId, amount: amount)
                            dismiss()
                        } catch {
                            localError = error.localizedDescription
                        }
                    }
                }
            } message: {
                let fromName = fromAccount?.displayTitle ?? fromId
                let toName = toAccount?.displayTitle ?? toId
                Text("Со счёта: \(fromName)\nНа счёт: \(toName)\nСумма: \(amountText) ₽")
            }
        }
    }

    private func formatInputAmount(_ val: Double) -> String {
        if abs(val.rounded() - val) < 0.005 {
            return "\(Int(val.rounded()))"
        }
        return String(format: "%.2f", val).replacingOccurrences(of: ".", with: ",")
    }

    private func validateAndConfirm() {
        localError = nil
        guard let amount = FoodTransfer.parseAmount(amountText) else {
            localError = "Введите сумму от 0,01 ₽ до 1 000 000 ₽ с точностью до копеек."
            return
        }
        do {
            try FoodTransfer.validate(from: fromId, to: toId, amount: amount, accounts: vm.foodAccounts)
        } catch {
            localError = error.localizedDescription
            return
        }
        parsedAmount = amount
        vm.haptics.trigger(.confirm)
        showConfirm = true
    }
}
