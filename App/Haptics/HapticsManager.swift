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
    case sliderDetent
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
    private let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private var engine: CHHapticEngine?
    private var engineNeedsStart = true
    private var detentPlayer: (profile: HapticsProfile, intensity: Double, player: CHHapticPatternPlayer)?
    private var foregroundObserver: NSObjectProtocol?
#endif
#if canImport(UIKit)
    private let selectionGen = UISelectionFeedbackGenerator()
    private let notificationGen = UINotificationFeedbackGenerator()
    private let lightImpactGen = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpactGen = UIImpactFeedbackGenerator(style: .medium)
    private let heavyImpactGen = UIImpactFeedbackGenerator(style: .heavy)
    private let softImpactGen = UIImpactFeedbackGenerator(style: .soft)
    private let rigidImpactGen = UIImpactFeedbackGenerator(style: .rigid)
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
        if supportsHaptics, prefs.hapticsProfile != .system, playCoreHaptic(event) {
            return
        }
#endif

        playUIKitFallback(event)
    }

    // MARK: - CoreHaptics (Taptic Engine Waveforms)

#if canImport(CoreHaptics)
    private func setupEngineIfSupported() {
        guard supportsHaptics else { return }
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
                    self?.detentPlayer = nil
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
        guard supportsHaptics else { return nil }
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
        do {
            // The same transient can play at each tick without allocating a player per drag update.
            if event == .sliderDetent, let cached = detentPlayer,
               cached.profile == prefs.hapticsProfile, cached.intensity == prefs.hapticsIntensity {
                try cached.player.start(atTime: CHHapticTimeImmediate)
                return true
            }
            let events = buildEvents(for: event)
            guard !events.isEmpty else { return false }
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try activeEngine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            if event == .sliderDetent {
                detentPlayer = (prefs.hapticsProfile, prefs.hapticsIntensity, player)
            }
            return true
        } catch {
            detentPlayer = nil
            engineNeedsStart = true
            return false
        }
    }

    private func buildEvents(for event: HapticEventKind) -> [CHHapticEvent] {
        let strengthScale = Float(min(1.0, max(0.30, prefs.hapticsIntensity)))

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

        case .sliderDetent:
            return [transient(at: 0.0, intensity: 0.36, sharpness: 0.85)]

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
        let intensity = CGFloat(min(1.0, max(0.30, prefs.hapticsIntensity)))

        let impactGen: UIImpactFeedbackGenerator =
            prefs.hapticsProfile == .gentle ? softImpactGen : (prefs.hapticsProfile == .crisp ? rigidImpactGen : lightImpactGen)

        switch event {
        case .navigation, .sliderDetent, .toggle, .toggleOn, .toggleOff, .refreshSnap:
            selectionGen.selectionChanged()
            selectionGen.prepare()
        case .tap, .copySuccess:
            impactGen.impactOccurred(intensity: intensity)
            impactGen.prepare()
        case .confirm:
            let confirmGen = prefs.hapticsProfile == .gentle ? mediumImpactGen : heavyImpactGen
            confirmGen.impactOccurred(intensity: intensity)
            confirmGen.prepare()
        case .taskComplete, .gradeUpgrade, .success:
            notificationGen.notificationOccurred(.success)
            notificationGen.prepare()
        case .warning:
            notificationGen.notificationOccurred(.warning)
            notificationGen.prepare()
        case .error:
            notificationGen.notificationOccurred(.error)
            notificationGen.prepare()
        }
#endif
    }
}
