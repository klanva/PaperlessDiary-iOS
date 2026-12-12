import Foundation
#if canImport(UIKit)
import UIKit
#endif

public enum HapticEventKind {
    case tap
    case navigation
    case toggle
    case confirm
    case warning
    case success
}

@MainActor
public final class HapticsManager {
    private let prefs: DiaryPreferences

    public init(prefs: DiaryPreferences) {
        self.prefs = prefs
    }

    public func trigger(_ event: HapticEventKind) {
        guard prefs.hapticsEnabled else { return }
#if canImport(UIKit)
        let intensity: CGFloat
        switch prefs.hapticsStrength {
        case 1: intensity = 0.45
        case 3: intensity = 1.0
        default: intensity = 0.72
        }

        switch event {
        case .navigation, .toggle:
            let sel = UISelectionFeedbackGenerator()
            sel.prepare()
            sel.selectionChanged()
        case .tap:
            let style: UIImpactFeedbackGenerator.FeedbackStyle =
                prefs.hapticsProfile == .gentle ? .soft : (prefs.hapticsProfile == .crisp ? .rigid : .light)
            let gen = UIImpactFeedbackGenerator(style: style)
            gen.prepare()
            gen.impactOccurred(intensity: intensity)
        case .confirm:
            let style: UIImpactFeedbackGenerator.FeedbackStyle =
                prefs.hapticsProfile == .gentle ? .medium : .heavy
            let gen = UIImpactFeedbackGenerator(style: style)
            gen.prepare()
            gen.impactOccurred(intensity: intensity)
        case .success:
            let gen = UINotificationFeedbackGenerator()
            gen.prepare()
            gen.notificationOccurred(.success)
        case .warning:
            let gen = UINotificationFeedbackGenerator()
            gen.prepare()
            gen.notificationOccurred(.warning)
        }
#endif
    }
}
