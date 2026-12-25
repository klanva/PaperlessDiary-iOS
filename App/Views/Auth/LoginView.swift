import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct LoginView: View {
    let vm: AppViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var showSignIn = false
    @Namespace private var morph
    @ScaledMetric private var emblem: CGFloat = 76

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 32) {
                    VStack(spacing: 12) {
                        Image(systemName: "book.pages.fill")
                            .font(.system(size: min(emblem, 100), weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.accentColor.gradient)
                            .accessibilityHidden(true)
                        Text("Петербургский дневник")
                            .font(.largeTitle.bold()).fontDesign(.rounded)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 34)

                    VStack(alignment: .leading, spacing: 22) {
                        feature("checklist", .accentColor, "Задания по дням", "Смотрите задания на неделю и отмечайте готовые прямо в виджете.")
                        feature("chart.xyaxis.line", .green, "Прогноз оценок", "Узнайте, сколько пятёрок нужно до цели с учётом веса работ.")
                        feature("bell.badge", .orange, "До звонка", "Время до конца урока видно на экране блокировки.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let error = vm.loginError {
                        Label(error, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 28).padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .adaptiveSoftScrollEdge()
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button {
                        vm.haptics.trigger(.tap)
                        showSignIn = true
                    } label: {
                        Text("Войти через Госуслуги").font(.headline).frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .controlSize(.large)
                    .adaptiveGlassButton(prominent: true)
                    .adaptiveZoomTransitionSource("esia", in: morph)
                    Link("Помощь с доступом", destination: URL(string: "https://petersburgedu.ru/help")!)
                        .font(.subheadline).frame(minHeight: 44)
                }
                .frame(maxWidth: 480).padding(.horizontal, 22).padding(.top, 12)
            }
            .background {
                welcomeAmbientBackground
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSignIn) {
                ESIASignInSheet(vm: vm)
                    .adaptiveZoomSheetTransition(sourceID: "esia", in: morph)
            }
            .onAppear {
#if targetEnvironment(simulator)
                showSignIn = ProcessInfo.processInfo.environment["DIARY_PREVIEW"] == "esia"
#endif
            }
        }
    }

    @ViewBuilder
    private var welcomeAmbientBackground: some View {
        let base = Color(.systemBackground)
        if reduceTransparency {
            base
        } else {
            let dark = colorScheme == .dark
            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                    [0.0, 0.42], [0.5, 0.36], [1.0, 0.42],
                    [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]
                ],
                colors: dark
                    ? [
                        Color(red: 0.05, green: 0.11, blue: 0.22), Color(red: 0.07, green: 0.16, blue: 0.30), Color(red: 0.09, green: 0.09, blue: 0.22),
                        base, Color(red: 0.04, green: 0.08, blue: 0.15), base,
                        base, base, base
                    ]
                    : [
                        Color(red: 0.90, green: 0.95, blue: 1.00), Color(red: 0.84, green: 0.92, blue: 1.00), Color(red: 0.93, green: 0.92, blue: 1.00),
                        base, Color(red: 0.94, green: 0.97, blue: 1.00), base,
                        base, base, base
                    ]
            )
        }
    }

    private func feature(_ symbol: String, _ color: Color, _ title: String, _ subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol).font(.title2.weight(.medium)).foregroundStyle(color)
                .frame(width: 32, height: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Only the identity provider's confirmation step needs web content.
private struct ESIASignInSheet: View {
    let vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var loading = false
    @State private var provider: URL?
    @State private var failed = false
    @State private var failureDetail: String?
    @State private var connecting = false
    @State private var detent = PresentationDetent.medium
    @State private var showEmailLogin = false
    @State private var showTokenLogin = false
    @State private var cookiesCleared = false

    var body: some View {
        Group {
            if let provider {
                ESIAWebLoginView(
                    initialURL: provider,
                    onCancel: {
                        self.provider = nil
                        detent = size.isAccessibilitySize ? .large : .medium
                    },
                    onTokenCaptured: { token, cookies in
                        self.provider = nil
                        connecting = true
                        Task {
                            let ok = await vm.completeWebLogin(jwtToken: token, cookies: cookies)
                            connecting = false
                            if ok {
                                dismiss()
                            } else {
                                failed = true
                                failureDetail = vm.loginError
                                detent = size.isAccessibilitySize ? .large : .medium
                            }
                        }
                    }
                )
            } else {
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 14) {
                            Image(systemName: failed ? "wifi.exclamationmark" : "person.badge.shield.checkmark.fill")
                                .font(.system(size: 48)).foregroundStyle(Color.accentColor.gradient)
                                .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
                            Text(connecting ? "Проверяем сессию…" : (failed ? "Не удалось подключиться" : "Вход через ЕСИА")).font(.title2.bold())
                            Text(connecting
                                 ? "Загружаем профиль ученика и сохраняем ключ в Связке ключей iPhone."
                                 : (failed
                                    ? (failureDetail ?? "Проверьте подключение к интернету и попробуйте снова.")
                                    : "Подтвердите вход на Госуслугах. После этого дневник откроется автоматически."))
                                .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            if cookiesCleared {
                                Label("Данные браузера очищены", systemImage: "checkmark.circle.fill")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.green)
                            }
                        }
                        .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .safeAreaInset(edge: .bottom) {
                        Button {
                            vm.haptics.trigger(.tap)
                            failed = false
                            failureDetail = nil
                            loading = true
                        } label: {
                            HStack(spacing: 8) {
                                if loading || connecting { ProgressView().tint(.white) }
                                Text(connecting ? "Проверка…" : (loading ? "Подключение…" : (failed ? "Повторить" : "Продолжить")))
                            }.font(.headline).frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .controlSize(.large).adaptiveGlassButton(prominent: true)
                        .disabled(loading || connecting).padding(.horizontal, 22).padding(.vertical, 12)
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Отмена") { dismiss() }
                                .disabled(connecting)
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                Button("По почте и паролю", systemImage: "envelope") {
                                    detent = .large
                                    showEmailLogin = true
                                }
                                Button("По ключу доступа", systemImage: "key") {
                                    detent = .large
                                    showTokenLogin = true
                                }
                                Divider()
                                Button("Сбросить сессию браузера", systemImage: "arrow.counterclockwise") {
                                    vm.haptics.trigger(.tap)
                                    Task {
                                        await ESIAWebLoginView.clearBrowserSessionData()
                                        cookiesCleared = true
                                    }
                                }
                            } label: {
                                Label("Другие способы входа", systemImage: "ellipsis")
                            }
                            .disabled(connecting)
                        }
                    }
                    .navigationDestination(isPresented: $showEmailLogin) {
                        NativeEmailLoginView(vm: vm) { dismiss() }
                    }
                    .navigationDestination(isPresented: $showTokenLogin) {
                        NativeManualTokenView(vm: vm) { dismiss() }
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .presentationDetents(provider != nil || showEmailLogin || showTokenLogin || size.isAccessibilitySize ? [.large] : [.medium, .large], selection: $detent)
        .onAppear { if size.isAccessibilitySize { detent = .large } }
        .interactiveDismissDisabled(connecting)
        .task(id: loading) {
            guard loading else { return }
            defer { loading = false }
            do {
                let destination = try await vm.fetchESIALoginURL()
                try Task.checkCancellation()
                guard destination.scheme == "https", destination.host != nil else { throw URLError(.badURL) }
                detent = .large
                provider = destination
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
                failureDetail = nil
                vm.haptics.trigger(.error)
            }
        }
    }
}

private struct NativeEmailLoginView: View {
    let vm: AppViewModel
    let onSuccess: () -> Void
    @State private var email = ""
    @State private var password = ""
    @State private var submitting = false
    @FocusState private var focused: Field?
    private enum Field { case email, password }

    var body: some View {
        Form {
            Section("Учётная запись портала") {
                TextField("Электронная почта", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { focused = .password }
                SecureField("Пароль", text: $password)
                    .textContentType(.password)
                    .focused($focused, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { submit() }
            }
            if let error = vm.loginError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.red)
                }
            }
            Section {
                Button { submit() } label: {
                    HStack(spacing: 8) {
                        if submitting { ProgressView().tint(.white) }
                        Text(submitting ? "Входим…" : "Войти")
                    }.font(.headline).frame(maxWidth: .infinity, minHeight: 32)
                }
                .controlSize(.large).adaptiveGlassButton(prominent: true)
                .disabled(submitting || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                .listRowBackground(Color.clear)
            } footer: {
                Text("Поддерживается автозаполнение из «Паролей» iPhone и Face ID.")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Почта и пароль")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.loginError = nil }
        .onChange(of: email) { _, _ in vm.loginError = nil }
        .onChange(of: password) { _, _ in vm.loginError = nil }
    }

    private func submit() {
        guard !submitting else { return }
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !password.isEmpty else { return }
        vm.haptics.trigger(.tap)
        submitting = true
        Task {
            let ok = await vm.signInWithEmail(email: trimmed, password: password)
            submitting = false
            if ok { onSuccess() }
        }
    }
}

private struct NativeManualTokenView: View {
    let vm: AppViewModel
    let onSuccess: () -> Void
    @State private var token = ""
    @State private var submitting = false

    var body: some View {
        Form {
            Section("Ключ X-JWT-Token") {
                TextField("eyJ…", text: $token, axis: .vertical)
                    .lineLimit(3...6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.footnote.monospaced())
#if canImport(UIKit)
                Button("Вставить из буфера обмена", systemImage: "doc.on.clipboard") {
                    if let pasted = UIPasteboard.general.string {
                        vm.haptics.trigger(.tap)
                        token = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
#endif
            }
            if let error = vm.loginError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.red)
                }
            }
            Section {
                Button {
                    guard !submitting else { return }
                    vm.haptics.trigger(.tap)
                    submitting = true
                    Task {
                        let ok = await vm.completeManualTokenLogin(token)
                        submitting = false
                        if ok { onSuccess() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if submitting { ProgressView().tint(.white) }
                        Text(submitting ? "Проверяем…" : "Подключить")
                    }.font(.headline).frame(maxWidth: .infinity, minHeight: 32)
                }
                .controlSize(.large).adaptiveGlassButton(prominent: true)
                .disabled(submitting || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .listRowBackground(Color.clear)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Ключ доступа")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.loginError = nil }
        .onChange(of: token) { _, _ in vm.loginError = nil }
    }
}
