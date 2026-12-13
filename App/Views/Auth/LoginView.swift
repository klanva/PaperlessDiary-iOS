import SwiftUI

struct LoginView: View {
    let vm: AppViewModel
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
                        feature("checklist", .blue, "Задания по дням", "Соберите план на неделю и отмечайте готовое с виджета.")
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
                Color(.systemBackground).ignoresSafeArea()
                RadialGradient(colors: [Color.accentColor.opacity(0.12), .clear], center: .top, startRadius: 10, endRadius: 320)
                    .ignoresSafeArea().allowsHitTesting(false)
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
    @State private var connecting = false
    @State private var detent = PresentationDetent.medium

    var body: some View {
        Group {
            if let provider {
                ESIAWebLoginView(initialURL: provider) { token, cookies in
                    connecting = true
                    Task { await vm.completeWebLogin(jwtToken: token, cookies: cookies) }
                }
            } else {
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 14) {
                            Image(systemName: failed ? "wifi.exclamationmark" : "person.badge.shield.checkmark.fill")
                                .font(.system(size: 48)).foregroundStyle(Color.accentColor.gradient)
                                .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
                            Text(failed ? "Не удалось подключиться" : "Вход через ЕСИА").font(.title2.bold())
                            Text(failed ? "Проверьте подключение к интернету и попробуйте снова." : "Подтвердите вход на Госуслугах. После этого дневник откроется автоматически.")
                                .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .safeAreaInset(edge: .bottom) {
                        Button {
                            vm.haptics.trigger(.tap)
                            loading = true
                        } label: {
                            HStack {
                                if loading { ProgressView().tint(.white) }
                                Text(loading ? "Подключение…" : (failed ? "Повторить" : "Продолжить"))
                            }.font(.headline).frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .controlSize(.large).adaptiveGlassButton(prominent: true)
                        .disabled(loading).padding(.horizontal, 22).padding(.vertical, 12)
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .presentationDetents(provider != nil || size.isAccessibilitySize ? [.large] : [.medium, .large], selection: $detent)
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
                vm.haptics.trigger(.error)
            }
        }
    }
}
