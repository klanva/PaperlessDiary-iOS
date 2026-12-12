import Foundation
#if canImport(CoreHaptics)
import CoreHaptics
#endif
#if canImport(UIKit)
import UIKit
#endif

public enum HapticEventKind: Sendable {
    case tap
    case navigation
    case toggle
    case toggleOn
    case toggleOff
    case taskComplete
    case gradeUpgrade
    case copySuccess
    case confirm
    case refreshSnap
    case warning
    case success
    case error
}

@MainActor
public final class HapticsManager {
    private let prefs: DiaryPreferences

#if canImport(CoreHaptics)
    private var engine: CHHapticEngine?
    private var engineNeedsStart = true
    private var foregroundObserver: NSObjectProtocol?
#endif

    public init(prefs: DiaryPreferences) {
        self.prefs = prefs
#if canImport(CoreHaptics) && canImport(UIKit)
        setupEngineIfSupported()
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.prepareForForeground()
            }
        }
#endif
    }

    deinit {
#if canImport(CoreHaptics)
        if let observer = foregroundObserver {
            NotificationCenter.default.removeObserver(observer)
        }
#endif
    }

    public func trigger(_ event: HapticEventKind) {
        guard prefs.hapticsEnabled else { return }

#if canImport(CoreHaptics)
        if prefs.hapticsProfile != .system,
           CHHapticEngine.capabilitiesForHardware().supportsHaptics,
           playCoreHaptic(event) {
            return
        }
#endif

        playUIKitFallback(event)
    }

    // MARK: - CoreHaptics (Taptic Engine Waveforms)

#if canImport(CoreHaptics)
    private func setupEngineIfSupported() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let created = try CHHapticEngine()
            created.isAutoShutdownEnabled = true
            created.stoppedHandler = { [weak self] _ in
                Task { @MainActor in
                    self?.engineNeedsStart = true
                }
            }
            created.resetHandler = { [weak self] in
                Task { @MainActor in
                    self?.engineNeedsStart = true
                }
            }
            self.engine = created
            self.engineNeedsStart = true
        } catch {
            self.engine = nil
        }
    }

    private func prepareForForeground() {
        engineNeedsStart = true
        guard prefs.hapticsEnabled, prefs.hapticsProfile != .system else { return }
        ensureEngineStarted()
    }

    @discardableResult
    private func ensureEngineStarted() -> CHHapticEngine? {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return nil }
        if engine == nil {
            setupEngineIfSupported()
        }
        guard let engine else { return nil }
        if engineNeedsStart {
            do {
                try engine.start()
                engineNeedsStart = false
            } catch {
                return nil
            }
        }
        return engine
    }

    private func playCoreHaptic(_ event: HapticEventKind) -> Bool {
        guard let activeEngine = ensureEngineStarted() else { return false }
        let events = buildEvents(for: event)
        guard !events.isEmpty else { return false }
        do {
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try activeEngine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            engineNeedsStart = true
            return false
        }
    }

    private func buildEvents(for event: HapticEventKind) -> [CHHapticEvent] {
        let strengthScale: Float
        switch prefs.hapticsStrength {
        case 1: strengthScale = 0.55
        case 3: strengthScale = 1.0
        default: strengthScale = 0.80
        }

        let sharpnessBias: Float = prefs.hapticsProfile == .crisp ? 0.18 : -0.22

        func clamp(_ value: Float) -> Float {
            min(1.0, max(0.05, value))
        }

        func transient(at time: TimeInterval, intensity: Float, sharpness: Float) -> CHHapticEvent {
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: clamp(intensity * strengthScale)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: clamp(sharpness + sharpnessBias))
                ],
                relativeTime: time
            )
        }

        func continuous(at time: TimeInterval, duration: TimeInterval, intensity: Float, sharpness: Float) -> CHHapticEvent {
            CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: clamp(intensity * strengthScale)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: clamp(sharpness + sharpnessBias))
                ],
                relativeTime: time,
                duration: duration
            )
        }

        switch event {
        case .tap:
            return [transient(at: 0.0, intensity: 0.55, sharpness: 0.65)]

        case .navigation:
            return [transient(at: 0.0, intensity: 0.42, sharpness: 0.72)]

        case .toggle, .toggleOn:
            return [
                transient(at: 0.0, intensity: 0.50, sharpness: 0.55),
                transient(at: 0.045, intensity: 0.78, sharpness: 0.80)
            ]

        case .toggleOff:
            return [
                transient(at: 0.0, intensity: 0.62, sharpness: 0.55),
                transient(at: 0.045, intensity: 0.35, sharpness: 0.30)
            ]

        case .taskComplete:
            return [
                transient(at: 0.0, intensity: 0.65, sharpness: 0.65),
                transient(at: 0.06, intensity: 0.92, sharpness: 0.88),
                continuous(at: 0.06, duration: 0.07, intensity: 0.28, sharpness: 0.35)
            ]

        case .gradeUpgrade:
            return [
                transient(at: 0.0, intensity: 0.55, sharpness: 0.55),
                transient(at: 0.065, intensity: 0.75, sharpness: 0.75),
                transient(at: 0.135, intensity: 0.95, sharpness: 0.92)
            ]

        case .copySuccess:
            return [
                transient(at: 0.0, intensity: 0.60, sharpness: 0.80),
                transient(at: 0.04, intensity: 0.72, sharpness: 0.85)
            ]

        case .confirm:
            return [
                transient(at: 0.0, intensity: 0.90, sharpness: 0.35),
                continuous(at: 0.0, duration: 0.09, intensity: 0.45, sharpness: 0.25)
            ]

        case .refreshSnap:
            return [transient(at: 0.0, intensity: 0.58, sharpness: 0.78)]

        case .success:
            return [
                transient(at: 0.0, intensity: 0.65, sharpness: 0.55),
                transient(at: 0.085, intensity: 0.90, sharpness: 0.82)
            ]

        case .warning:
            return [
                transient(at: 0.0, intensity: 0.82, sharpness: 0.45),
                transient(at: 0.11, intensity: 0.78, sharpness: 0.40)
            ]

        case .error:
            return [
                transient(at: 0.0, intensity: 0.90, sharpness: 0.35),
                transient(at: 0.08, intensity: 0.85, sharpness: 0.30),
                transient(at: 0.17, intensity: 0.70, sharpness: 0.25)
            ]
        }
    }
#endif

    // MARK: - UIFeedbackGenerator Fallback

    private func playUIKitFallback(_ event: HapticEventKind) {
#if canImport(UIKit)
        let intensity: CGFloat
        switch prefs.hapticsStrength {
        case 1: intensity = 0.48
        case 3: intensity = 1.0
        default: intensity = 0.75
        }

        let impactStyle: UIImpactFeedbackGenerator.FeedbackStyle =
            prefs.hapticsProfile == .gentle ? .soft : (prefs.hapticsProfile == .crisp ? .rigid : .light)

        switch event {
        case .navigation, .toggle, .toggleOn, .toggleOff, .refreshSnap:
            let sel = UISelectionFeedbackGenerator()
            sel.prepare()
            sel.selectionChanged()
        case .tap, .copySuccess:
            let gen = UIImpactFeedbackGenerator(style: impactStyle)
            gen.prepare()
            gen.impactOccurred(intensity: intensity)
        case .confirm:
            let gen = UIImpactFeedbackGenerator(style: prefs.hapticsProfile == .gentle ? .medium : .heavy)
            gen.prepare()
            gen.impactOccurred(intensity: intensity)
        case .taskComplete, .gradeUpgrade, .success:
            let gen = UINotificationFeedbackGenerator()
            gen.prepare()
            gen.notificationOccurred(.success)
        case .warning:
            let gen = UINotificationFeedbackGenerator()
            gen.prepare()
            gen.notificationOccurred(.warning)
        case .error:
            let gen = UINotificationFeedbackGenerator()
            gen.prepare()
            gen.notificationOccurred(.error)
        }
#endif
    }
}
