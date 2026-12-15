import SwiftUI
import Charts
import DiaryCore

/// Apple Wallet-inspired Food & School Turnstile view with rich cobalt pass card,
/// clear Liquid Glass transfer CTA, categorized purchases, and turnstile timeline.
struct FoodTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var showTransferSheet = false
    @Namespace private var sheetMorphNamespace

    private var totalBalance: Decimal {
        vm.foodAccounts.reduce(Decimal.zero) { acc, item in
            acc + (item.numericBalance ?? .zero)
        }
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
                    if !vm.hasCurrentBalance && !vm.isLoadingFood {
                        Label("Баланс не обновился. Потяните вниз, чтобы повторить.", systemImage: "wifi.exclamationmark")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    appleWalletPassCard
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                Button {
                    vm.haptics.trigger(.tap)
                    vm.showGatewayHistory = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "door.left.hand.open").foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Проходная").font(.body.weight(.medium))
                            if vm.gatewayUnavailable {
                                Text("Не удалось обновить").font(.subheadline).foregroundStyle(.secondary)
                            } else if let event = vm.gatewayEvents.first {
                                Text(gatewayLabel(event) + " · " + gatewayTime(event, today: vm.today))
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("food.gateway")
            }

            if !vm.foodSpending.days.isEmpty {
                Section("Активность трат") {
                    appleCardSpendingWidget
                }
            }

            Section("История покупок") {
                if vm.salesUnavailable {
                    Label("История покупок не обновилась", systemImage: "wifi.exclamationmark")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if vm.foodSales.isEmpty && vm.isLoadingFood {
                    ProgressView("Загружаем покупки…")
                } else if vm.foodSales.isEmpty {
                    Text("Покупок за последние 60 дней нет")
                        .foregroundStyle(.secondary)
                }
                if !vm.foodSales.isEmpty {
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

        }
        .listStyle(.insetGrouped)
        .adaptiveSoftScrollEdge(.vertical)
        .navigationTitle("Питание")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
        .toolbar {
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm, tab: .food)
            }
        }
        .refreshable {
            await vm.refreshFoodNow()
        }
        .sheet(isPresented: $showTransferSheet) {
            FoodTransferSheet(vm: vm)
                .adaptiveSheetChrome(detents: [.large])
                .adaptiveZoomSheetTransition(sourceID: "transferSheet", in: sheetMorphNamespace)
        }
    }

    // MARK: - Apple Wallet Pass Card

    private var appleWalletPassCard: some View {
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
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Общий баланс")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
                Text(vm.foodAccounts.allSatisfy { $0.numericBalance != nil } ? "\(formatDecimalMoney(totalBalance)) ₽" : "—")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.white)
            }

            if vm.foodAccounts.count > 1 {
                FlowWrapStack(spacing: 6) {
                    ForEach(vm.foodAccounts) { acc in
                        Text(acc.numericBalance == nil ? "\(acc.displayTitle) · —" : "\(acc.displayTitle) · \(formatMoney(acc.balanceText)) ₽")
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
                    .disabled(!vm.canTransfer)
                    .layoutPriority(1)
                    .adaptiveZoomTransitionSource("transferSheet", in: sheetMorphNamespace)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .topTrailing) {
                if reduceTransparency {
                    LinearGradient(
                        colors: [
                            Color(red: 0.10, green: 0.19, blue: 0.46),
                            Color(red: 0.16, green: 0.34, blue: 0.72),
                            Color(red: 0.08, green: 0.14, blue: 0.34)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                } else {
                    MeshGradient(
                        width: 3,
                        height: 3,
                        points: [
                            [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                            [0.0, 0.5], [0.58, 0.42], [1.0, 0.5],
                            [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]
                        ],
                        colors: [
                            Color(red: 0.09, green: 0.18, blue: 0.45), Color(red: 0.14, green: 0.32, blue: 0.72), Color(red: 0.20, green: 0.46, blue: 0.86),
                            Color(red: 0.12, green: 0.25, blue: 0.58), Color(red: 0.17, green: 0.38, blue: 0.78), Color(red: 0.13, green: 0.26, blue: 0.62),
                            Color(red: 0.07, green: 0.12, blue: 0.32), Color(red: 0.09, green: 0.17, blue: 0.44), Color(red: 0.12, green: 0.14, blue: 0.42)
                        ]
                    )
                }

                // Subtle Apple Card metallic sheen arc
                Circle()
                    .fill(Color.white.opacity(0.09))
                    .frame(width: 210, height: 210)
                    .offset(x: 75, y: -85)
                    .allowsHitTesting(false)
            }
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
                    Text("\(formatDecimalMoney(vm.foodSpending.total)) ₽")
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
                    Text("\(formatDecimalMoney(vm.foodSpending.average)) ₽")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }

            Chart(vm.foodSpending.days) { item in
                BarMark(
                    x: .value("День", String(item.id.ruShortString.prefix(5))),
                    y: .value("Сумма", NSDecimalNumber(decimal: item.amount).doubleValue)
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

    // MARK: - Formatting & Smart Category Icons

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
        formatDecimalRubles(dec)
    }

    private func formatMoney(_ raw: String) -> String {
        formatRubles(raw)
    }
}

private let sharedRublesFormatter: NumberFormatter = {
    let nf = NumberFormatter()
    nf.numberStyle = .decimal
    nf.minimumFractionDigits = 2
    nf.maximumFractionDigits = 2
    nf.decimalSeparator = ","
    nf.groupingSeparator = " "
    return nf
}()

private func formatDecimalRubles(_ dec: Decimal) -> String {
    sharedRublesFormatter.string(from: NSDecimalNumber(decimal: dec)) ?? "0,00"
}

private func formatRubles(_ raw: String) -> String {
    let clean = raw.replacingOccurrences(of: "\u{00A0}", with: "")
        .replacingOccurrences(of: " ", with: "")
        .replacingOccurrences(of: ",", with: ".")
    guard let dec = Decimal(string: clean) else { return raw }
    return formatDecimalRubles(dec)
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
    @State private var review: FoodTransferReview?
    @State private var needsAgreement = false
    @FocusState private var editingAmount: Bool

    private var amountError: String? {
        guard !amountText.isEmpty else { return nil }
        guard let amount = FoodTransfer.parseAmount(amountText) else { return "Введите сумму от 0,01 до 1 000 000 ₽ с точностью до копеек." }
        guard let available = fromAccount?.numericBalance else { return "Обновите баланс." }
        return amount > available ? "На счёте недостаточно средств." : nil
    }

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
                Section("Направление перевода") {
                    if vm.foodAccounts.count == 2, let fromAcc = fromAccount, let toAcc = toAccount {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(fromAcc.displayTitle)
                                        .font(.headline)
                                    Image(systemName: "arrow.right")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.secondary)
                                    Text(toAcc.displayTitle)
                                        .font(.headline)
                                }
                                Text("\(formatRubles(fromAcc.balanceText)) ₽ → \(formatRubles(toAcc.balanceText)) ₽")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 8)

                            Button {
                                vm.haptics.trigger(.tap)
                                let oldFrom = fromId
                                fromId = toId
                                toId = oldFrom
                                sliderValue = 0
                                amountText = ""
                            } label: {
                                Label("Поменять", systemImage: "arrow.left.arrow.right")
                                    .labelStyle(.iconOnly)
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 36, height: 36)
                            }
                            .adaptiveGlassButton(prominent: false)
                            .accessibilityLabel("Поменять счета местами")
                        }
                        .padding(.vertical, 2)
                    } else {
                        Picker("Откуда", selection: $fromId) {
                            ForEach(vm.foodAccounts) { acc in
                                Text("\(acc.displayTitle) (\(formatRubles(acc.balanceText)) ₽)").tag(acc.id)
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
                                Text("\(acc.displayTitle) (\(formatRubles(acc.balanceText)) ₽)").tag(acc.id)
                            }
                        }
                    }
                }

                Section("Сумма перевода (₽)") {
                    TextField("0,00", text: $amountText)
                        .keyboardType(.decimalPad)
                        .focused($editingAmount)
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .accessibilityLabel("Сумма в рублях")
                        .onChange(of: amountText) { _, txt in
                            localError = nil
                            needsAgreement = false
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
                        Text("Доступно: \(formatRubles(fromAcc.balanceText)) ₽")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let err = localError ?? amountError {
                    Section {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(.red)
                        if needsAgreement {
                            Link("Открыть школьный портал", destination: DiaryAPIClient.rootBaseURL)
                        }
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
                        .frame(minHeight: 32)
                    }
                    .adaptiveGlassButton(prominent: true)
                    .controlSize(.large)
                    .disabled(!vm.canTransfer || amountText.isEmpty || amountError != nil)
                    .accessibilityIdentifier("transfer.review")
                    .listRowBackground(Color.clear)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .disabled(vm.isTransferring)
            .interactiveDismissDisabled(vm.isTransferring)
            .navigationTitle("Перевод")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Готово") { editingAmount = false }
                }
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
            .onChange(of: toId) { previous, new in
                if new == fromId && !previous.isEmpty { fromId = previous }
                localError = nil
            }
            .onChange(of: fromId) { previous, new in
                if new == toId && !previous.isEmpty { toId = previous }
                amountText = ""
                sliderValue = 0
                localError = nil
            }
            .alert("Подтвердить перевод?", isPresented: $showConfirm, presenting: review) { details in
                Button("Отмена", role: .cancel) {}
                Button("Перевести") {
                    Task {
                        do {
                            try await vm.transferFoodMoney(details)
                            dismiss()
                        } catch {
                            needsAgreement = (error as? FoodTransferIssue) == .needsAgreement
                            localError = error.localizedDescription
                            vm.haptics.trigger(.warning)
                        }
                    }
                }
            } message: { details in
                let source = details.source.displayTitle
                let destination = details.destination.displayTitle
                let amount = formatInputAmount(NSDecimalNumber(decimal: details.amount).doubleValue)
                Text("\(source) → \(destination) · \(amount) ₽\n\nПосле перевода\n\(source) — \(formatDecimalRubles(details.sourceAfter)) ₽\n\(destination) — \(formatDecimalRubles(details.destinationAfter)) ₽")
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
        editingAmount = false
        localError = nil
        needsAgreement = false
        guard let amount = FoodTransfer.parseAmount(amountText), let id = vm.selectedStudent?.educationId else { return }
        do {
            review = try FoodTransferReview(educationId: id, from: fromId, to: toId, amount: amount, accounts: vm.foodAccounts)
        } catch {
            localError = error.localizedDescription
            return
        }
        vm.haptics.trigger(.confirm)
        showConfirm = true
    }
}

private func gatewayLabel(_ event: GatewayItemDTO) -> String {
    guard let exit = DiaryNotificationEngine.exitStatus(event.direction) else { return "Событие проходной" }
    return exit ? "Выход из школы" : "Вход в школу"
}

private func gatewayTime(_ event: GatewayItemDTO, today: CalendarDay) -> String {
    guard let day = DiaryNotificationEngine.parseGatewayDay(event.datetime),
          let time = DiaryNotificationEngine.extractClockTime(event.datetime) else { return event.datetime }
    return day == today ? "сегодня в \(time)" : "\(day.ruShortDateTitle), \(time)"
}

struct GatewayHistoryView: View {
    let vm: AppViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if vm.gatewayUnavailable {
                    Label("Проходная не обновилась. Потяните вниз, чтобы повторить.", systemImage: "wifi.exclamationmark")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if vm.gatewayEvents.isEmpty && !vm.gatewayUnavailable {
                    if vm.isLoadingFood { ProgressView("Обновляем события…") }
                    else { ContentUnavailableView("Событий пока нет", systemImage: "door.left.hand.open") }
                }
                ForEach(vm.gatewayEvents) { event in
                    let exit = DiaryNotificationEngine.exitStatus(event.direction)
                    HStack(spacing: 14) {
                        Image(systemName: exit == nil ? "clock" : (exit == true ? "arrow.up.right.circle" : "arrow.down.left.circle"))
                            .font(.title2)
                            .foregroundStyle(exit == nil ? Color.secondary : (exit == true ? Color.orange : Color.green))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(gatewayLabel(event)).font(.body.weight(.medium))
                            Text(gatewayTime(event, today: vm.today))
                                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .accessibilityElement(children: .combine)
                }
            }
            .navigationTitle("Проходная")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await vm.refreshFoodNow() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
    }
}
