import SwiftUI
import DiaryCore

/// Apple Wallet-inspired Food & School Turnstile view with rich cobalt pass card,
/// clear Liquid Glass transfer CTA, categorized purchases, and turnstile timeline.
struct FoodTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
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
                            if !vm.isSyncHubActive {
                                Button("Настроить сервер (для VPN)") {
                                    vm.haptics.trigger(.tap)
                                    vm.openSyncHubSettings()
                                }
                                .adaptiveGlassButton()
                            }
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
                    appleWalletPassCard
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if !vm.foodAccounts.isEmpty && !vm.hasCurrentBalance && !vm.isLoadingFood {
                Section {
                    Label("Баланс не обновился. Потяните вниз, чтобы повторить.", systemImage: "wifi.exclamationmark")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
                Section("Расходы") {
                    appleCardSpendingWidget
                }
            }

            let saleGroups = FoodSpending.groupSalesByDay(vm.foodSales)
            if saleGroups.isEmpty {
                Section("История покупок") {
                    if vm.salesUnavailable {
                        Label("История покупок не обновилась", systemImage: "wifi.exclamationmark")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if vm.isLoadingFood {
                        ProgressView("Загружаем покупки…")
                    } else {
                        Text("Покупок за последние 60 дней нет")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                if vm.salesUnavailable {
                    Section {
                        Label("История покупок не обновилась", systemImage: "wifi.exclamationmark")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                ForEach(saleGroups) { group in
                    Section {
                        ForEach(group.sales) { sale in
                            let cat = mealCategoryStyle(for: sale.productName)
                            let metaParts = [sale.clockTimeText, sale.accountName.trimmingCharacters(in: .whitespacesAndNewlines)]
                                .compactMap { $0 }
                                .filter { !$0.isEmpty }
                            let layout = typeSize >= .xxLarge
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                : AnyLayout(HStackLayout(spacing: 12))
                            layout {
                                if typeSize < .xxLarge {
                                    Image(systemName: cat.symbol)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(cat.color)
                                        .frame(width: 34, height: 34)
                                        .background(cat.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .accessibilityHidden(true)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(sale.formattedProductTitle)
                                        .font(.subheadline.weight(.medium))
                                    if !metaParts.isEmpty {
                                        Text(metaParts.joined(separator: " · "))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Text("−\(formatMoney(sale.sum)) ₽")
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                    .monospacedDigit()
                                    .fixedSize(horizontal: false, vertical: true)
                                    .layoutPriority(1)
                            }
                            .accessibilityElement(children: .combine)
                            .padding(.vertical, 3)
                        }
                    } header: {
                        HStack {
                            Text(group.title(relativeTo: vm.today))
                            Spacer()
                            Text(group.formattedSignedTotal)
                                .monospacedDigit()
                        }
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
                        .font(.system(.caption2, design: .rounded, weight: .bold))
                        .tracking(0.8)
                }
                .foregroundStyle(.white.opacity(0.82))

                Spacer()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Общий баланс")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.90))
                Text(vm.foodAccounts.allSatisfy { $0.numericBalance != nil } ? "\(formatDecimalMoney(totalBalance)) ₽" : "—")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.58)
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

            let layout = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(alignment: .bottom, spacing: 10))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    if let student = vm.selectedStudent {
                        Text(student.shortName)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(typeSize >= .xxLarge ? nil : 2)
                        if !student.institutionName.isEmpty {
                            Text(student.institutionName)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(typeSize >= .xxLarge ? nil : 2)
                        }
                    }
                }

                if typeSize < .xxLarge { Spacer(minLength: 8) }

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
                            .frame(minHeight: 46)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .floatingGlassClearCapsule(interactive: true)
                    .opacity(vm.canTransfer ? 1.0 : 0.45)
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
                if reduceTransparency || contrast == .increased {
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
                            Color(red: 0.09, green: 0.18, blue: 0.45), Color(red: 0.14, green: 0.32, blue: 0.72), Color(red: 0.14, green: 0.36, blue: 0.75),
                            Color(red: 0.12, green: 0.25, blue: 0.58), Color(red: 0.17, green: 0.38, blue: 0.78), Color(red: 0.13, green: 0.26, blue: 0.62),
                            Color(red: 0.07, green: 0.12, blue: 0.32), Color(red: 0.09, green: 0.17, blue: 0.44), Color(red: 0.12, green: 0.14, blue: 0.42)
                        ]
                    )
                }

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

    private var appleCardSpendingWidget: some View {
        SpendingChart(spending: vm.foodSpending, haptics: vm.haptics)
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

func formatDecimalRubles(_ dec: Decimal) -> String {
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
    @Environment(\.dynamicTypeSize) private var typeSize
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

    private var validTransferAmount: Decimal? {
        guard amountError == nil, let parsed = FoodTransfer.parseAmount(amountText), parsed > 0 else { return nil }
        return parsed
    }

    private var fromIdBinding: Binding<String> {
        Binding(
            get: { fromId },
            set: { next in
                let prev = fromId
                fromId = next
                if toId == next {
                    toId = vm.foodAccounts.first(where: { $0.id == prev && $0.id != next })?.id
                        ?? vm.foodAccounts.first(where: { $0.id != next })?.id
                        ?? ""
                }
                amountText = ""
                localError = nil
            }
        )
    }

    private var toIdBinding: Binding<String> {
        Binding(
            get: { toId },
            set: { next in
                let prev = toId
                toId = next
                if fromId == next {
                    fromId = vm.foodAccounts.first(where: { $0.id == prev && $0.id != next })?.id
                        ?? vm.foodAccounts.first(where: { $0.id != next })?.id
                        ?? ""
                    amountText = ""
                }
                localError = nil
            }
        )
    }

    private var fromAccount: FoodAccountDTO? { vm.foodAccounts.first(where: { $0.id == fromId }) }
    private var toAccount: FoodAccountDTO? { vm.foodAccounts.first(where: { $0.id == toId }) }

    private var maxBalanceDouble: Double {
        guard let avail = fromAccount?.numericBalance else { return 0 }
        let raw = NSDecimalNumber(decimal: avail).doubleValue
        return raw.isFinite ? min(1_000_000, max(0, (raw * 100).rounded() / 100)) : 0
    }

    /// Text is the only draft. Presets, keyboard and slider all edit the same amount.
    private var sliderBinding: Binding<Double> {
        Binding(
            get: {
                let amount = FoodTransfer.parseAmount(amountText) ?? 0
                return min(maxBalanceDouble, NSDecimalNumber(decimal: amount).doubleValue)
            },
            set: { value in
                if value <= 0 {
                    amountText = ""
                } else if value >= maxBalanceDouble, let balance = fromAccount?.numericBalance {
                    amountText = FoodTransfer.inputText(min(balance, 1_000_000))
                } else {
                    amountText = "\(Int(value.rounded()))"
                }
            }
        )
    }

    private func swapAccounts() {
        vm.haptics.trigger(.tap)
        editingAmount = false
        let oldFrom = fromId
        fromId = toId
        toId = oldFrom
        amountText = ""
    }

    private var quickAmounts: some View {
        let balance = fromAccount?.numericBalance
        let amounts = FoodTransfer.quickAmounts(available: balance)
        return FlowWrapStack(spacing: 8) {
            ForEach(amounts, id: \.self) { amount in
                let full = amount == balance
                let value = FoodTransfer.inputText(amount)
                Button {
                    vm.haptics.trigger(full ? .confirm : .tap)
                    editingAmount = false
                    amountText = value
                } label: {
                    Text(full ? "Всё" : "\(value) ₽")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 26, minHeight: 36)
                }
                .adaptiveGlassButton()
                .accessibilityHint(full ? "Вся доступная сумма, \(value) ₽" : "Ввести сумму")
            }
        }
    }

    @ViewBuilder private func accountPair(_ source: FoodAccountDTO, _ destination: FoodAccountDTO) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(source.displayTitle) → \(destination.displayTitle)").font(.headline)
                    Text("\(formatRubles(source.balanceText)) ₽ → \(formatRubles(destination.balanceText)) ₽")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }.fixedSize()
                VStack(alignment: .leading, spacing: 10) {
                    accountLine("Откуда", source)
                    accountLine("Куда", destination)
                }.fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: swapAccounts) {
                if typeSize.isAccessibilitySize {
                    Label("Поменять счета", systemImage: "arrow.up.arrow.down")
                        .font(.subheadline.weight(.semibold))
                } else {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
            }
            .adaptiveGlassButton()
            .accessibilityLabel("Поменять счета местами")
        }
        .padding(.vertical, 2)
    }

    private func accountLine(_ title: String, _ account: FoodAccountDTO) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(account.displayTitle).font(.headline)
            Text("\(formatRubles(account.balanceText)) ₽")
                .monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Счета") {
                    if vm.foodAccounts.count == 2, let fromAcc = fromAccount, let toAcc = toAccount {
                        accountPair(fromAcc, toAcc)
                    } else {
                        Picker("Откуда", selection: fromIdBinding) {
                            ForEach(vm.foodAccounts) { acc in
                                Text("\(acc.displayTitle) (\(formatRubles(acc.balanceText)) ₽)").tag(acc.id)
                            }
                        }
                        Button(action: swapAccounts) {
                            Label("Поменять счета местами", systemImage: "arrow.up.arrow.down")
                        }
                        Picker("Куда", selection: toIdBinding) {
                            ForEach(vm.foodAccounts) { acc in
                                Text("\(acc.displayTitle) (\(formatRubles(acc.balanceText)) ₽)").tag(acc.id)
                            }
                        }
                    }

                    if let amount = validTransferAmount,
                       let source = fromAccount, let destination = toAccount,
                       let srcBal = source.numericBalance, let dstBal = destination.numericBalance {
                        let sourceAfter = max(Decimal.zero, srcBal - amount)
                        let destAfter = dstBal + amount
                        let previewLayout = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                            : AnyLayout(HStackLayout(spacing: 8))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("После перевода")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            previewLayout {
                                Text("\(source.displayTitle): \(formatDecimalRubles(sourceAfter)) ₽")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if !typeSize.isAccessibilitySize {
                                    Spacer(minLength: 4)
                                }
                                Text("\(destination.displayTitle): \(formatDecimalRubles(destAfter)) ₽")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(GradeColorPalette.color(forGrade: 5))
                            }
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                    }
                }

                Section("Сумма, ₽") {
                    TextField("0,00", text: $amountText)
                        .keyboardType(.decimalPad)
                        .focused($editingAmount)
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .accessibilityLabel("Сумма в рублях")
                        .onChange(of: amountText) { _, _ in
                            localError = nil
                            needsAgreement = false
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
                        .accessibilityValue(amountText.isEmpty ? "Не указана" : "\(amountText) ₽")
                    }
                    if maxBalanceDouble > 0 { quickAmounts }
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
                            } else if let valid = validTransferAmount {
                                Text("Перевести \(FoodTransfer.inputText(valid)) ₽")
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                            } else {
                                Text("Проверить перевод")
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
                    let firstHasFunds = (vm.foodAccounts[0].numericBalance ?? .zero) > .zero
                    if firstHasFunds {
                        fromId = vm.foodAccounts[0].id
                        toId = vm.foodAccounts[1].id
                    } else if let funded = vm.foodAccounts.first(where: { ($0.numericBalance ?? .zero) > .zero }),
                              let other = vm.foodAccounts.first(where: { $0.id != funded.id }) {
                        fromId = funded.id
                        toId = other.id
                    } else {
                        fromId = vm.foodAccounts[0].id
                        toId = vm.foodAccounts[1].id
                    }
                }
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
                let amount = FoodTransfer.inputText(details.amount)
                Text("\(source) → \(destination) · \(amount) ₽\n\nПосле перевода\n\(source) — \(formatDecimalRubles(details.sourceAfter)) ₽\n\(destination) — \(formatDecimalRubles(details.destinationAfter)) ₽")
            }
        }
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
    FoodSpending.relativeEventTime(for: event.datetime, today: today) ?? event.datetime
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
