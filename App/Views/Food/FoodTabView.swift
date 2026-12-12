import SwiftUI
import DiaryCore

struct FoodTabView: View {
    let vm: AppViewModel
    var embedInNavigationStack: Bool = true

    @State private var showTransferSheet = false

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
            Section {
                if vm.foodAccounts.isEmpty {
                    if vm.isLoadingFood {
                        ProgressView("Загружаем счета…")
                    } else {
                        Text("Счета питания не найдены")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(vm.foodAccounts) { account in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(account.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                if !account.customerName.isEmpty {
                                    Text(account.customerName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text("\(formatMoney(account.balanceText)) ₽")
                                .font(.headline.bold())
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(Color.accentColor)
                        }
                        .padding(.vertical, 2)
                    }

                    if vm.foodAccounts.count >= 2 {
                        Button {
                            vm.haptics.trigger(.tap)
                            showTransferSheet = true
                        } label: {
                            Label("Перевод между счетами", systemImage: "arrow.left.arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .adaptiveGlassButton(prominent: true)
                        .controlSize(.regular)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    }
                }
            } header: {
                Text("Школьное питание")
            }

            Section("История покупок") {
                if vm.foodSales.isEmpty {
                    Text("Покупок за последние 60 дней нет")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(vm.foodSales) { sale in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(sale.productName)
                                    .font(.subheadline.weight(.medium))
                                HStack(spacing: 6) {
                                    Text(sale.dateCreation)
                                    if !sale.accountName.isEmpty {
                                        Text("· \(sale.accountName)")
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("-\(formatMoney(sale.sum)) ₽")
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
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
                        HStack {
                            Image(systemName: isExit ? "arrow.up.right.circle.fill" : "arrow.down.left.circle.fill")
                                .foregroundStyle(isExit ? .orange : .green)
                            Text(isExit ? "Выход" : "Вход")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(event.datetime)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .adaptiveSoftScrollEdge(.top)
        .navigationTitle("Питание")
        .navigationBarTitleDisplayMode(embedInNavigationStack ? .large : .inline)
        .toolbar {
            if embedInNavigationStack {
                StudentHeaderToolbar(vm: vm)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Обновить", systemImage: "arrow.clockwise") {
                    vm.haptics.trigger(.tap)
                    Task { await vm.refreshFoodNow() }
                }
            }
        }
        .refreshable {
            await vm.refreshFoodNow()
        }
        .sheet(isPresented: $showTransferSheet) {
            FoodTransferSheet(vm: vm)
                .adaptiveSheetChrome(detents: [.medium, .large])
        }
    }

    private func formatMoney(_ raw: String) -> String {
        let clean = raw.replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard let dec = Decimal(string: clean) else { return raw }
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.minimumFractionDigits = 2
        nf.maximumFractionDigits = 2
        nf.decimalSeparator = ","
        nf.groupingSeparator = " "
        return nf.string(from: NSDecimalNumber(decimal: dec)) ?? raw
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
        return max(0, (raw * 100).rounded() / 100)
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
                Section("Счёт списания") {
                    Picker("Откуда", selection: $fromId) {
                        ForEach(vm.foodAccounts) { acc in
                            Text("\(acc.displayTitle) (\(acc.balanceText) ₽)").tag(acc.id)
                        }
                    }
                }

                Section {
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
                }

                Section("Счёт зачисления") {
                    Picker("Куда", selection: $toId) {
                        ForEach(vm.foodAccounts) { acc in
                            Text("\(acc.displayTitle) (\(acc.balanceText) ₽)").tag(acc.id)
                        }
                    }
                }

                Section("Сумма перевода (₽)") {
                    TextField("0,00", text: $amountText)
                        .keyboardType(.decimalPad)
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

                        HStack(spacing: 8) {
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
                    .disabled(vm.isTransferring)
                }
            }
            .navigationTitle("Перевод между счетами")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
            .onAppear {
                if fromId.isEmpty, vm.foodAccounts.count >= 2 {
                    fromId = vm.foodAccounts[0].id
                    toId = vm.foodAccounts[1].id
                }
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
        guard fromId != toId, !fromId.isEmpty, !toId.isEmpty else {
            localError = "Выберите два разных счёта"
            return
        }
        let cleaned = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let rx = try? NSRegularExpression(pattern: "^[0-9]+(\\.[0-9]{1,2})?$"),
              rx.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)) != nil,
              let amount = Decimal(string: cleaned),
              amount > 0, amount <= Decimal(1_000_000) else {
            localError = "Укажите корректную сумму (до копеек, > 0)"
            return
        }
        if let avail = fromAccount?.numericBalance, amount > avail {
            localError = "Недостаточно средств на выбранном счёте"
            return
        }
        parsedAmount = amount
        vm.haptics.trigger(.confirm)
        showConfirm = true
    }
}
