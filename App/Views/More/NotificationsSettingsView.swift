import SwiftUI
import DiaryCore
#if canImport(UIKit)
import UIKit
#endif

struct NotificationsSettingsView: View {
    let vm: AppViewModel
    @State private var sendingTest = false
    @State private var testSent = false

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
                                Text("Разрешите их в Настройках iPhone, чтобы получать оценки и СКУД.")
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
                        Text("Проходная (СКУД)")
                        Text("Вход и выход из школы с подсказкой урока и ДЗ")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: $prefs.notifyLowBalance) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Низкий баланс карты")
                        Text("Предупреждать, когда осталось меньше \(prefs.lowBalanceThresholdRub) ₽")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("События школы")
            } footer: {
                Text("Оценки, проходная и баланс проверяются через фоновое обновление iOS (обычно каждые 15–45 минут в учебные часы) без передачи ключей на сторонние серверы.")
            }

            Section {
                Toggle(isOn: $prefs.notifyHomeworkReminder) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Вечерний дайджест ДЗ")
                        Text("Приходит только если на следующий учебный день остались задания")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if prefs.notifyHomeworkReminder {
                    DatePicker("Время напоминания", selection: reminderDateBinding, displayedComponents: .hourAndMinute)
                        .environment(\.calendar, DiaryDates.moscowCalendar)
                        .environment(\.timeZone, DiaryDates.moscowTimeZone)
                }
            } header: {
                Text("Домашние задания")
            } footer: {
                Text("Срабатывает локально точно в выбранное время и автоматически отменяется, когда все задания выполнены.")
            }

            Section {
                Button {
                    vm.haptics.trigger(.tap)
                    sendingTest = true
                    testSent = false
                    Task {
                        let ok = await vm.notifications.sendTestNotification()
                        sendingTest = false
                        testSent = ok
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
            Task { await vm.syncEveningHomeworkReminder() }
        }
    }

    private func handleToggleChange(enabled: Bool) {
        vm.haptics.trigger(enabled ? .toggleOn : .toggleOff)
        Task {
            if enabled {
                _ = await vm.notifications.requestAuthorizationIfNeeded()
            }
            vm.notifications.scheduleNextBackgroundRefresh(enabled: vm.hasBackgroundAlertsEnabled)
        }
    }
}
