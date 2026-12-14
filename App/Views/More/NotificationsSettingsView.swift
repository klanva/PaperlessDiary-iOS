import SwiftUI
import DiaryCore
#if canImport(UIKit)
import UIKit
#endif

struct NotificationsSettingsView: View {
    let vm: AppViewModel
    @State private var sendingTest = false
    @State private var testSent = false
    @State private var testFailed = false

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
                Task { await vm.syncEveningHomeworkReminder() }
            }
        )
    }

    var body: some View {
        @Bindable var prefs = vm.preferences

        List {
            if vm.notifications.authorizationLoaded && !vm.notifications.isAuthorized {
                Section {
                    if vm.notifications.isDenied {
                        HStack(spacing: 12) {
                            Image(systemName: "bell.slash.fill")
                                .font(.title3)
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Уведомления отключены в iOS")
                                    .font(.subheadline.weight(.semibold))
                                Text("Разрешите их в Настройках iPhone, чтобы получать новости из школы.")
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
                                    vm.notifications.scheduleNextBackgroundRefresh(enabled: vm.hasBackgroundAlertsEnabled)
                                }
                            }
                        } label: {
                            Label("Разрешить уведомления", systemImage: "bell.badge.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }

            Section {
                Toggle(isOn: $prefs.notifyNewGrades) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Новые оценки")
                        Text("Оценка, вес и влияние на средний балл")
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
                Text("Данные обновляются при открытии дневника и в фоне. Время фоновой проверки выбирает iOS, поэтому уведомления могут приходить с задержкой.")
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
                    sendingTest = true
                    testSent = false
                    testFailed = false
                    Task {
                        let ok = await vm.notifications.sendTestNotification()
                        sendingTest = false
                        testSent = ok
                        testFailed = !ok
                        if ok {
                            vm.haptics.trigger(.success)
                        } else {
                            vm.haptics.trigger(.warning)
                        }
                    }
                } label: {
                    HStack {
                        Label("Проверить уведомление", systemImage: "paperplane.fill")
                        Spacer()
                        if sendingTest {
                            ProgressView().controlSize(.small)
                        } else if testSent {
                            Text("Через 2 сек")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                }
                .disabled(sendingTest)
                if testFailed { Text("Не удалось отправить. Проверьте разрешение в настройках iPhone.").font(.footnote) }
            }
        }
        .listStyle(.insetGrouped)
        .adaptiveSoftScrollEdge(.vertical)
        .navigationTitle("Уведомления")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await vm.notifications.refreshAuthorizationStatus()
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
            handleToggleChange(enabled: enabled)
        }
    }

    private func handleToggleChange(enabled: Bool) {
        vm.haptics.trigger(enabled ? .toggleOn : .toggleOff)
        Task {
            if enabled {
                _ = await vm.notifications.requestAuthorizationIfNeeded()
            }
            await vm.syncEveningHomeworkReminder()
            vm.notifications.scheduleNextBackgroundRefresh(enabled: vm.hasBackgroundAlertsEnabled)
        }
    }
}
