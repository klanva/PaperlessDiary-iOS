import SwiftUI

struct LoginView: View {
    @ObservedObject var vm: AppViewModel

    @State private var email = ""
    @State private var password = ""
    @State private var isSubmitting = false
    @State private var esiaURL: URL?
    @State private var isLoadingESIA = false
    @State private var showManualToken = false
    @State private var manualToken = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 22)
                                .fill(Color.accentColor.gradient)
                                .frame(width: 76, height: 76)
                            Image(systemName: "book.pages.fill")
                                .font(.system(size: 34, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.top, 18)

                        Text("Петербургский Дневник")
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)

                        Text("dnevnik2.petersburgedu.ru")
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 12) {
                        TextField("Электронная почта", text: $email)
                            .keyboardType(.emailAddress)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

                        SecureField("Пароль", text: $password)
                            .textContentType(.password)
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

                        if let err = vm.loginError {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                                Text(err)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                Spacer()
                            }
                            .padding(.top, 2)
                        }

                        Button {
                            Task {
                                isSubmitting = true
                                await vm.signInWithEmail(email: email, password: password)
                                isSubmitting = false
                            }
                        } label: {
                            HStack {
                                if isSubmitting {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Войти")
                                        .fontWeight(.semibold)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                        }
                        .adaptiveGlassButton(prominent: true)
                        .controlSize(.large)
                        .disabled(isSubmitting || email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                    }

                    VStack(spacing: 10) {
                        HStack {
                            Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
                            Text("или")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
                        }

                        Button {
                            Task {
                                isLoadingESIA = true
                                vm.loginError = nil
                                do {
                                    esiaURL = try await vm.fetchESIALoginURL()
                                } catch {
                                    vm.loginError = error.localizedDescription
                                }
                                isLoadingESIA = false
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if isLoadingESIA {
                                    ProgressView()
                                } else {
                                    Image(systemName: "person.badge.shield.checkmark.fill")
                                    Text("Войти через Госуслуги (ЕСИА)")
                                        .fontWeight(.medium)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                        }
                        .adaptiveGlassButton(prominent: false)
                        .controlSize(.large)
                    }

                    DisclosureGroup("Вход по ключу сессии (для отладки)", isExpanded: $showManualToken) {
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
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(Color(.systemGroupedBackground))
            .toolbarVisibility(.hidden, for: .navigationBar)
            .sheet(item: $esiaURL) { url in
                ESIAWebLoginView(initialURL: url) { token, cookies in
                    Task {
                        await vm.completeWebLogin(jwtToken: token, cookies: cookies)
                    }
                }
                .adaptiveSheetChrome(detents: [.large])
            }
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
