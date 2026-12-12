import SwiftUI

/// Apple Welcome / Health-inspired onboarding & sign-in view featuring primary ESIA
/// Liquid Glass button with zoom morph transition into ESIAWebLoginView.
struct LoginView: View {
    let vm: AppViewModel

    @State private var email = ""
    @State private var password = ""
    @State private var isSubmitting = false
    @State private var esiaURL: URL?
    @State private var isLoadingESIA = false
    @State private var showManualToken = false
    @State private var manualToken = ""
    @Namespace private var loginMorphNamespace

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()

                // Subtle Apple-style ambient top radial wash
                RadialGradient(
                    colors: [
                        Color.accentColor.opacity(0.18),
                        Color.accentColor.opacity(0.04),
                        Color.clear
                    ],
                    center: .top,
                    startRadius: 12,
                    endRadius: 340
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)

                ScrollView {
                    VStack(spacing: 24) {
                        // Hero Emblem & Title
                        VStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Color.accentColor, Color.accentColor.opacity(0.75)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 82, height: 82)
                                    .shadow(color: Color.accentColor.opacity(0.28), radius: 16, y: 8)

                                Image(systemName: "book.pages.fill")
                                    .font(.system(size: 36, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .padding(.top, 28)

                            VStack(spacing: 4) {
                                Text("Петербургский Дневник")
                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                    .multilineTextAlignment(.center)

                                Text("Умное ДЗ, оценки и звонки в нативном стиле iOS")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                        }

                        // Compact Apple Welcome Highlights
                        VStack(alignment: .leading, spacing: 12) {
                            welcomeFeatureRow(
                                icon: "checklist",
                                color: .blue,
                                title: "Домашка на нужный урок",
                                subtitle: "Автоперенос заданий и отметка прямо с виджета"
                            )
                            welcomeFeatureRow(
                                icon: "chart.xyaxis.line",
                                color: Color(red: 0.12, green: 0.65, blue: 0.34),
                                title: "Графики и порог 4,60",
                                subtitle: "Интерактивная динамика, веса работ и симулятор"
                            )
                            welcomeFeatureRow(
                                icon: "timer",
                                color: .orange,
                                title: "Живой урок на экране блокировки",
                                subtitle: "Отсчёт до звонка, перемены и школьная карта питания"
                            )
                        }
                        .padding(16)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                        // Primary ESIA Liquid Glass Sign-In
                        VStack(spacing: 12) {
                            Button {
                                vm.haptics.trigger(.tap)
                                Task {
                                    isLoadingESIA = true
                                    vm.loginError = nil
                                    do {
                                        esiaURL = try await vm.fetchESIALoginURL()
                                    } catch {
                                        vm.haptics.trigger(.error)
                                        vm.loginError = error.localizedDescription
                                    }
                                    isLoadingESIA = false
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    if isLoadingESIA {
                                        ProgressView().tint(.white)
                                    } else {
                                        Image(systemName: "person.badge.shield.checkmark.fill")
                                        Text("Войти через Госуслуги (ЕСИА)")
                                            .fontWeight(.semibold)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                            }
                            .adaptiveGlassButton(prominent: true)
                            .controlSize(.large)
                            .adaptiveZoomTransitionSource("esiaSheet", in: loginMorphNamespace)
                            .disabled(isLoadingESIA || isSubmitting)

                            if let err = vm.loginError {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.red)
                                    Text(err)
                                        .font(.footnote)
                                        .foregroundStyle(.red)
                                    Spacer()
                                }
                                .padding(.horizontal, 4)
                            }
                        }

                        // Email / Password Card
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Или по почте и паролю")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)

                            VStack(spacing: 0) {
                                TextField("Электронная почта", text: $email)
                                    .keyboardType(.emailAddress)
                                    .textContentType(.username)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(.horizontal, 14)
                                    .frame(height: 46)

                                Divider()
                                    .padding(.leading, 14)

                                SecureField("Пароль", text: $password)
                                    .textContentType(.password)
                                    .padding(.horizontal, 14)
                                    .frame(height: 46)
                            }
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                            Button {
                                vm.haptics.trigger(.tap)
                                Task {
                                    isSubmitting = true
                                    await vm.signInWithEmail(email: email, password: password)
                                    isSubmitting = false
                                }
                            } label: {
                                HStack {
                                    if isSubmitting {
                                        ProgressView()
                                    } else {
                                        Text("Войти по почте")
                                            .fontWeight(.semibold)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                            }
                            .adaptiveGlassButton(prominent: false)
                            .controlSize(.large)
                            .disabled(isSubmitting || email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                        }

                        DisclosureGroup("Вход по ключу сессии", isExpanded: $showManualToken) {
                            VStack(spacing: 10) {
                                TextField("Ключ доступа (eyJ…)", text: $manualToken, axis: .vertical)
                                    .lineLimit(2...4)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.caption.monospaced())
                                    .padding(10)
                                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))

                                Button("Войти по ключу") {
                                    Task { await vm.completeManualTokenLogin(manualToken) }
                                }
                                .adaptiveGlassButton(prominent: false)
                                .frame(maxWidth: .infinity)
                            }
                            .padding(.top, 8)
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
                }
                .adaptiveSoftScrollEdge(.vertical)
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .sheet(item: $esiaURL) { url in
                ESIAWebLoginView(initialURL: url) { token, cookies in
                    Task {
                        await vm.completeWebLogin(jwtToken: token, cookies: cookies)
                    }
                }
                .adaptiveSheetChrome(detents: [.large])
                .adaptiveZoomSheetTransition(sourceID: "esiaSheet", in: loginMorphNamespace)
            }
        }
    }

    private func welcomeFeatureRow(icon: String, color: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
