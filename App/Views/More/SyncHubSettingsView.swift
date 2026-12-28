import SwiftUI
import DiaryCore
#if canImport(UIKit)
import UIKit
#endif

/// Native iOS 26 settings screen for connecting a personal PaperlessDiary Sync Hub v3 server.
struct SyncHubSettingsView: View {
    let vm: AppViewModel

    @State private var setupLinkInput = ""
    @State private var checkingHealth = false
    @State private var syncingNow = false
    @State private var statusBanner: (text: String, isError: Bool)?
    @State private var showResetTokenAlert = false

    private var urlBinding: Binding<String> {
        Binding(
            get: { vm.preferences.syncHub.baseURLString },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.contains("#token=") || trimmed.contains("?token=") {
                    if vm.applySyncHubSetupLink(trimmed) {
                        statusBanner = ("Ссылка и токен сохранены в Связке ключей", false)
                        vm.haptics.trigger(.copySuccess)
                        return
                    }
                }
                vm.preferences.syncHub.baseURLString = newValue
                vm.reconfigureSyncHubProxy()
                statusBanner = nil
            }
        )
    }

    var body: some View {
        @Bindable var prefs = vm.preferences
        let config = prefs.syncHub
        let configured = vm.isSyncHubActive

        List {
            Section {
                Toggle(isOn: $prefs.syncHub.isEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ускорение через свой сервер")
                        Text("Мгновенная загрузка снимка дневника")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("synchub.toggle")

                if config.isEnabled {
                    Picker("Режим подключения", selection: $prefs.syncHub.transportMode) {
                        ForEach(SyncHubTransportMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .accessibilityIdentifier("synchub.transportMode")

                    if config.transportMode != .directOnly {
                        Toggle(isOn: $prefs.syncHub.proxyInteractiveRequests) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Проксировать запросы (работа под VPN)")
                                Text("История уроков, вложения и переводы идут через ваш сервер")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("synchub.proxy.toggle")
                    }
                }
            } footer: {
                if config.isEnabled {
                    Text("«Авто» использует сервер под VPN и пропускает его за 0 мс, если без VPN он недоступен. «Только через сервер» принудительно направляет все запросы через сервер при включённом VPN.")
                }
            }

            Section {
                HStack(spacing: 8) {
                    TextField("https://сервер#token=…", text: $setupLinkInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .onSubmit { applySetupInput() }
                        .accessibilityIdentifier("synchub.setupLink")

#if canImport(UIKit)
                    Button {
                        if let pasted = UIPasteboard.general.string,
                           !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            setupLinkInput = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                            applySetupInput()
                        }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                            .font(.body)
                            .foregroundStyle(Color.accentColor)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Вставить ссылку подключения из буфера")
#endif
                }

                if !setupLinkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        applySetupInput()
                    } label: {
                        Label("Применить ссылку подключения", systemImage: "checkmark.circle")
                            .font(.subheadline.weight(.semibold))
                    }
                }

                LabeledContent("Адрес сервера") {
                    TextField("https://example.com", text: urlBinding)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .accessibilityIdentifier("synchub.baseURL")
                }

                if vm.hasSyncHubToken {
                    HStack(spacing: 8) {
                        Image(systemName: "key.fill")
                            .foregroundStyle(.green)
                        Text("Токен сохранён в Связке ключей")
                            .font(.subheadline)
                        Spacer()
                        Button("Сбросить токен", role: .destructive) {
                            vm.haptics.trigger(.warning)
                            showResetTokenAlert = true
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("synchub.resetToken")
                    }
                } else {
                    Label("Токен не задан — вставьте ссылку с #token=…", systemImage: "key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Подключение")
            } footer: {
                Text("Токен доступа хранится только в зашифрованной Связке ключей iPhone и не передаётся третьим лицам.")
            }

            Section {
                statusSummaryRow

                Button {
                    vm.haptics.trigger(.tap)
                    checkingHealth = true
                    statusBanner = nil
                    Task {
                        let result = await vm.checkSyncHubHealth()
                        checkingHealth = false
                        switch result {
                        case .success(let info):
                            vm.haptics.trigger(.success)
                            statusBanner = ("Сервер ответил за \(info.latencyMs) мс", false)
                        case .failure(let err):
                            vm.haptics.trigger(.warning)
                            statusBanner = (err.localizedDescription, true)
                        }
                    }
                } label: {
                    HStack {
                        Label("Проверить сервер", systemImage: "bolt.shield")
                        Spacer()
                        if checkingHealth {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(checkingHealth || syncingNow || !configured)
                .accessibilityIdentifier("synchub.checkHealth")

                Button {
                    vm.haptics.trigger(.tap)
                    syncingNow = true
                    statusBanner = nil
                    Task {
                        let result = await vm.syncNowViaSyncHub()
                        syncingNow = false
                        switch result {
                        case .success(let ms):
                            vm.haptics.trigger(.success)
                            statusBanner = ("Данные обновлены за \(ms) мс", false)
                        case .failure(let err):
                            vm.haptics.trigger(.warning)
                            statusBanner = (err.localizedDescription, true)
                        }
                    }
                } label: {
                    HStack {
                        Label("Синхронизировать сейчас", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if syncingNow {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(syncingNow || checkingHealth || !configured)
                .accessibilityIdentifier("synchub.syncNow")

                if let banner = statusBanner {
                    Text(banner.text)
                        .font(.footnote)
                        .foregroundStyle(banner.isError ? .orange : .green)
                } else if let err = vm.lastSyncHubError, configured {
                    Text(err)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Состояние")
            } footer: {
                Text("Собственный сервер даёт мгновенную загрузку снимка, стабильную работу при включённом VPN и круглосуточный журнал всех новых, исправленных и удалённых оценок.")
            }
        }
        .listStyle(.insetGrouped)
        .adaptiveSoftScrollEdge(.vertical)
        .navigationTitle("Сервер синхронизации")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: prefs.syncHub.isEnabled) { _, enabled in
            vm.haptics.trigger(enabled ? .toggleOn : .toggleOff)
            vm.reconfigureSyncHubProxy()
        }
        .onChange(of: prefs.syncHub.proxyInteractiveRequests) { _, enabled in
            vm.haptics.trigger(enabled ? .toggleOn : .toggleOff)
            vm.reconfigureSyncHubProxy()
        }
        .onChange(of: prefs.syncHub.transportMode) { _, _ in
            vm.haptics.trigger(.navigation)
            vm.reconfigureSyncHubProxy()
        }
        .alert("Сбросить токен доступа?", isPresented: $showResetTokenAlert) {
            Button("Сбросить", role: .destructive) {
                vm.clearSyncHubToken()
                statusBanner = ("Токен удалён из Связки ключей", false)
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Приложение переключится на прямое соединение со школьным порталом до ввода новой ссылки.")
        }
    }

    private var statusSummaryRow: some View {
        let configured = vm.isSyncHubActive
        let health = vm.lastSyncHubHealth
        let latencyText = vm.lastSyncHubLatencyMs.map { "\($0) мс" }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: configured ? (vm.lastSyncHubError == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill") : "server.rack")
                    .foregroundStyle(configured ? (vm.lastSyncHubError == nil ? .green : .orange) : .secondary)
                if configured {
                    Text(latencyText.map { "Подключён · \($0)" } ?? "Подключён")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                } else {
                    Text("Не подключён")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let version = health?.version, !version.isEmpty {
                    Text("v\(version)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let health {
                FlowWrapStack(spacing: 10) {
                    if let pollDate = health.lastPollDate {
                        metricTag(icon: "clock", text: "Опрос \(Self.timeFormatter.string(from: pollDate))")
                    }
                    metricTag(icon: "chart.bar", text: "Оценок: \(health.marksCount)")
                    metricTag(icon: "clock.arrow.circlepath", text: "Изменений 24/7: \(health.changesCount)")
                    if let certExp = health.certExpirationDate {
                        metricTag(icon: "lock.shield", text: "TLS до \(Self.shortDateFormatter.string(from: certExp))")
                    }
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func metricTag(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    private func applySetupInput() {
        let raw = setupLinkInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if vm.applySyncHubSetupLink(raw) {
            setupLinkInput = ""
            vm.haptics.trigger(.success)
            statusBanner = (
                vm.hasSyncHubToken
                    ? "Адрес и токен сохранены в Связке ключей"
                    : "Адрес сервера сохранён",
                false
            )
        } else {
            vm.haptics.trigger(.warning)
            statusBanner = ("Не удалось распознать ссылку. Формат: https://адрес#token=…", true)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = DiaryDates.moscowCalendar
        df.timeZone = DiaryDates.moscowTimeZone
        df.locale = Locale(identifier: "ru_RU")
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = DiaryDates.moscowCalendar
        df.timeZone = DiaryDates.moscowTimeZone
        df.locale = Locale(identifier: "ru_RU")
        df.dateFormat = "d MMM"
        return df
    }()
}
