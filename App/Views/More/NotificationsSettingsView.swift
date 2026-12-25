import SwiftUI
import DiaryCore
#if canImport(UIKit)
import UIKit
#endif

struct NotificationsSettingsView: View {
    let vm: AppViewModel
    @State private var sendingLocalTest = false
    @State private var localTestSent = false
    @State private var localTestFailed = false

    @State private var sendingBarkTest = false
    @State private var barkTestSuccess = false
    @State private var barkTestError: String?
    @State private var showAdvancedBark = false
    @State private var showRelaySetup = false

    private var reminderDateBinding: Binding<Date> {
        Binding(
            get: {
                let mins = vm.preferences.homeworkReminderMinutes
                return vm.today.toDate(hour: mins / 60, minute: mins % 60)
            },
            set: { newDate in
                let comps = DiaryDates.moscowCalendar.dateComponents([.hour, .minute], from: newDate)
                let total = (comps.hour ?? 19) * 60 + (comps.minute ?? 30)
                vm.preferences.homeworkReminderMinutes = total
                vm.publishSystemSnapshot()
            }
        )
    }

    private var barkKeyBinding: Binding<String> {
        Binding(
            get: { vm.preferences.barkConfig.deviceKey },
            set: { newValue in
                let parsed = BarkConfiguration.parsePastedDestination(newValue)
                if let server = parsed.serverURL, !server.isEmpty {
                    vm.preferences.barkConfig.serverURL = server
                    vm.preferences.barkConfig.deviceKey = parsed.deviceKey
                } else {
                    vm.preferences.barkConfig.deviceKey = newValue
                }
                barkTestSuccess = false
                barkTestError = nil
            }
        )
    }

    private var needsLocalAuthorizationBanner: Bool {
        guard vm.notifications.authorizationLoaded && !vm.notifications.isAuthorized else { return false }
        if vm.preferences.barkConfig.isConfigured && !vm.preferences.notifyHomeworkReminder {
            return vm.preferences.barkConfig.deliveryMode == .barkAndLocal
        }
        return true
    }

    var body: some View {
        @Bindable var prefs = vm.preferences
        let bark = prefs.barkConfig

        List {
            Section {
                Toggle(isOn: $prefs.barkConfig.isEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Доставка через Bark")
                        Text("Мгновенные пуши на спящий iPhone за 0 ₽")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("notifications.bark.toggle")

                if bark.isEnabled {
                    HStack(spacing: 8) {
                        TextField("Ключ или ссылка из Bark", text: barkKeyBinding)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .submitLabel(.done)
                            .accessibilityIdentifier("notifications.bark.key")

#if canImport(UIKit)
                        Button {
                            if let raw = UIPasteboard.general.string, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                if prefs.applyPastedBarkDestination(raw) {
                                    vm.haptics.trigger(.copySuccess)
                                    barkTestSuccess = false
                                    barkTestError = nil
                                }
                            }
                        } label: {
                            Image(systemName: "doc.on.clipboard")
                                .font(.body)
                                .foregroundStyle(Color.accentColor)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Вставить ключ из буфера")
#endif
                    }

                    if bark.isConfigured, let host = bark.normalizedServerURL?.host {
                        HStack(spacing: 8) {
                            Image(systemName: vm.notifications.lastBarkDeliveryError == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(vm.notifications.lastBarkDeliveryError == nil ? .green : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Канал Bark активен · \(host)")
                                    .font(.footnote.weight(.medium))
                                if let err = vm.notifications.lastBarkDeliveryError {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        Link(destination: BarkConfiguration.appStoreURL) {
                            Label("Открыть Bark в App Store", systemImage: "arrow.up.right.square")
                        }
                    }

                    Button {
                        vm.haptics.trigger(.tap)
                        sendingBarkTest = true
                        barkTestSuccess = false
                        barkTestError = nil
                        let configSnapshot = prefs.barkConfig
                        Task {
                            let result = await vm.notifications.sendTestBarkNotification(config: configSnapshot)
                            sendingBarkTest = false
                            switch result {
                            case .success:
                                barkTestSuccess = true
                                vm.haptics.trigger(.success)
                            case .failure(let err):
                                barkTestError = err.localizedDescription
                                vm.haptics.trigger(.warning)
                            }
                        }
                    } label: {
                        HStack {
                            Label("Проверить пуш через Bark", systemImage: "bolt.horizontal.circle.fill")
                            Spacer()
                            if sendingBarkTest {
                                ProgressView().controlSize(.small)
                            } else if barkTestSuccess {
                                Text("Отправлено")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                    .disabled(sendingBarkTest || !bark.isConfigured)
                    .accessibilityIdentifier("notifications.bark.test")

                    if let barkTestError {
                        Text(barkTestError)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }

                    DisclosureGroup("Сервер и параметры", isExpanded: $showAdvancedBark) {
                        LabeledContent("Сервер") {
                            TextField(BarkConfiguration.defaultServerURL, text: $prefs.barkConfig.serverURL)
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                        }

                        Picker("Приоритет", selection: $prefs.barkConfig.level) {
                            ForEach(BarkNotificationLevel.allCases) { level in
                                Text(level.title).tag(level)
                            }
                        }

                        Picker("Режим в приложении", selection: $prefs.barkConfig.deliveryMode) {
                            ForEach(BarkDeliveryMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }

                        LabeledContent("Группа") {
                            TextField(BarkConfiguration.defaultGroup, text: $prefs.barkConfig.group)
                                .multilineTextAlignment(.trailing)
                        }

                        LabeledContent("Иконка") {
                            TextField("URL PNG-иконки", text: $prefs.barkConfig.iconURL)
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                        }

                        LabeledContent("Звук") {
                            TextField("По умолчанию", text: $prefs.barkConfig.sound)
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        Link(destination: BarkConfiguration.appStoreURL) {
                            Label("Страница Bark в App Store", systemImage: "arrow.up.right.square")
                        }
                    }

                    DisclosureGroup("Сервер 24/7 (Linux)", isExpanded: $showRelaySetup) {
                        Text("Фоновый скрипт на вашем Linux-сервере отслеживает каждую новую, исправленную и убранную оценку, проходную и баланс и сразу шлёт отдельное уведомление в Bark даже на спящий iPhone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Button {
                            vm.copyBarkRelayInstallCommand()
                        } label: {
                            Label("Скопировать команду установки", systemImage: "terminal")
                        }

                        Button {
                            Task { await vm.copyBarkRelayEnv(includeSession: false) }
                        } label: {
                            Label("Скопировать .env (логин и пароль)", systemImage: "doc.on.doc")
                        }

                        if vm.isAuthenticated {
                            Button {
                                Task { await vm.copyBarkRelayEnv(includeSession: true) }
                            } label: {
                                Label("Скопировать .env с текущей сессией", systemImage: "key.fill")
                            }
                        }
                    }
                }
            } header: {
                Text("Мгновенные пуши (Bark)")
            } footer: {
                if bark.isEnabled {
                    Text("Каждая новая, исправленная или убранная оценка приходит отдельным уведомлением без объединения — с коэффициентом и сдвигом среднего. Нажатие сразу открывает нужный предмет и обновляет данные. \(bark.deliveryMode.summary)")
                } else {
                    Text("Подключите официальное приложение Bark из App Store (или свой bark-server), чтобы получать отдельное мгновенное уведомление по каждой новой, исправленной или убранной оценке с коэффициентом и сдвигом среднего.")
                }
            }

            if needsLocalAuthorizationBanner {
                Section {
                    if vm.notifications.isDenied {
                        HStack(spacing: 12) {
                            Image(systemName: "bell.slash.fill")
                                .font(.title3)
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Локальные уведомления отключены в iOS")
                                    .font(.subheadline.weight(.semibold))
                                Text("Нужны для вечернего напоминания о ДЗ и резервной доставки.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)

                        Button("Открыть Настройки iPhone") {
#if canImport(UIKit)
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
#endif
                        }
                    } else {
                        Button {
                            vm.haptics.trigger(.tap)
                            Task {
                                let granted = await vm.notifications.requestAuthorizationIfNeeded()
                                if granted {
                                    await vm.syncEveningHomeworkReminder()
                                    vm.scheduleNextSchoolRefresh()
                                }
                            }
                        } label: {
                            Label("Разрешить локальные уведомления", systemImage: "bell.badge.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }

            Section {
                Toggle(isOn: $prefs.notifyNewGrades) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Оценки")
                        Text("Каждая новая, исправленная и убранная оценка отдельным уведомлением с коэффициентом и изменением среднего")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $prefs.notifyGateway) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Проходная")
                        Text("Вход в школу и выход из неё")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("Низкий баланс карты", isOn: $prefs.notifyLowBalance)
                if prefs.notifyLowBalance {
                    Stepper(value: $prefs.lowBalanceThresholdRub, in: 50...1000, step: 50) {
                        Text("Меньше \(prefs.lowBalanceThresholdRub) ₽")
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .accessibilityIdentifier("notifications.balance")
                }
            } header: {
                Text("События школы")
            } footer: {
                if bark.isConfigured {
                    Text("Обнаруженные события отправляются через Bark. Чтобы уведомления приходили 24/7 без ожидания фоновых пробуждений iOS, запустите релей из блока «Сервер 24/7 (Linux)».")
                } else {
                    Text("Данные обновляются при открытии дневника и в фоне. Время фоновой проверки выбирает iOS, поэтому локальные уведомления могут приходить с задержкой.")
                }
            }

            Section {
                Toggle(isOn: $prefs.notifyHomeworkReminder) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Напомнить о ДЗ")
                        Text("Только если остались невыполненные задания")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if prefs.notifyHomeworkReminder {
                    DatePicker("Время (МСК)", selection: reminderDateBinding,
                               in: vm.today.toDate(hour: 12)...vm.today.toDate(hour: 23, minute: 30),
                               displayedComponents: .hourAndMinute)
                        .environment(\.calendar, DiaryDates.moscowCalendar)
                        .environment(\.timeZone, DiaryDates.moscowTimeZone)
                }
            } header: {
                Text("Домашние задания")
            } footer: {
                Text("Напоминание накануне учебного дня. Например, о заданиях на понедельник напомним в воскресенье.")
            }

            Section {
                Button {
                    vm.haptics.trigger(.tap)
                    sendingLocalTest = true
                    localTestSent = false
                    localTestFailed = false
                    Task {
                        let ok = await vm.notifications.sendTestNotification()
                        sendingLocalTest = false
                        localTestSent = ok
                        localTestFailed = !ok
                        if ok {
                            vm.haptics.trigger(.success)
                        } else {
                            vm.haptics.trigger(.warning)
                        }
                    }
                } label: {
                    HStack {
                        Label("Проверить локальное уведомление", systemImage: "paperplane.fill")
                        Spacer()
                        if sendingLocalTest {
                            ProgressView().controlSize(.small)
                        } else if localTestSent {
                            Text("Через 2 сек")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                }
                .disabled(sendingLocalTest)
                if localTestFailed {
                    Text("Не удалось отправить. Проверьте разрешение в настройках iPhone.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
        .listStyle(.insetGrouped)
        .adaptiveSoftScrollEdge(.vertical)
        .navigationTitle("Уведомления")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await vm.notifications.refreshAuthorizationStatus()
        }
        .onChange(of: prefs.barkConfig.isEnabled) { _, enabled in
            vm.haptics.trigger(enabled ? .toggleOn : .toggleOff)
            barkTestSuccess = false
            barkTestError = nil
        }
        .onChange(of: prefs.notifyNewGrades) { _, enabled in
            handleToggleChange(enabled: enabled)
        }
        .onChange(of: prefs.notifyGateway) { _, enabled in
            handleToggleChange(enabled: enabled)
        }
        .onChange(of: prefs.notifyLowBalance) { _, enabled in
            handleToggleChange(enabled: enabled)
        }
        .onChange(of: prefs.notifyHomeworkReminder) { _, enabled in
            vm.publishSystemSnapshot()
            handleToggleChange(enabled: enabled)
        }
    }

    private func handleToggleChange(enabled: Bool) {
        vm.haptics.trigger(enabled ? .toggleOn : .toggleOff)
        Task {
            if enabled && !vm.preferences.barkConfig.isConfigured {
                _ = await vm.notifications.requestAuthorizationIfNeeded()
            }
            await vm.syncEveningHomeworkReminder()
            vm.scheduleNextSchoolRefresh()
        }
    }
}
