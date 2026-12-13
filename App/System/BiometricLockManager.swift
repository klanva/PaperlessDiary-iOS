import Foundation
import Observation
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

@Observable
@MainActor
public final class BiometricLockManager {
    public var isLocked: Bool = false
    public var authError: String?
    private var inProgress = false

    public init() {}

    public var biometryDisplayName: String {
#if canImport(LocalAuthentication)
        let context = LAContext()
        var err: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Код-пароль"
        }
#else
        return "Биометрия"
#endif
    }

    public func lockIfEnabled(enabled: Bool) {
        if enabled {
            isLocked = true
            authError = nil
        } else {
            isLocked = false
        }
    }

    public func authenticate() async {
        guard !inProgress, isLocked else { return }
        inProgress = true
        defer { inProgress = false }
#if canImport(LocalAuthentication)
        let context = LAContext()
        context.localizedCancelTitle = "Отмена"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            authError = error?.localizedDescription ?? "Биометрия или код-пароль недоступны на устройстве"
            return
        }

        authError = nil
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Подтвердите личность для доступа к дневнику и оценкам"
            )
            if success {
                isLocked = false
            }
        } catch {
            authError = error.localizedDescription
        }
#else
        isLocked = false
#endif
    }
}
