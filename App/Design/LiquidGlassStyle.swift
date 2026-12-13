import SwiftUI
import DiaryCore

private struct ProfileMorphNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

public extension EnvironmentValues {
    var profileMorphNamespace: Namespace.ID? {
        get { self[ProfileMorphNamespaceKey.self] }
        set { self[ProfileMorphNamespaceKey.self] = newValue }
    }
}

/// Centralized iOS 26+ Liquid Glass primitives strictly following Apple HIG 2026:
/// - Pure two-layer discipline (glass only on floating controls & navigation, never content cards).
/// - 100% synced with iOS system Liquid Glass appearance (Clear/Tinted), Reduce Transparency,
///   Increase Contrast, and Reduce Motion — zero duplicate in-app glass transparency settings.
/// - Interactive touch deformation (`.interactive()`) on all tappable glass controls.
public struct GlassControlGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: () -> Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
#else
        content()
#endif
    }
}

private struct FloatingGlassCapsuleModifier: ViewModifier {
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            let tinted = tint.map { Glass.regular.tint($0) } ?? Glass.regular
            let finalGlass = interactive ? tinted.interactive() : tinted
            content
                .glassEffect(finalGlass, in: .capsule)
                .overlay {
                    if contrast == .increased {
                        Capsule().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                    }
                }
        } else {
            fallback(content)
        }
#else
        fallback(content)
#endif
    }

    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        if let tint {
            content
                .background(tint.gradient, in: Capsule())
        } else if reduceTransparency {
            content.background(Color(.secondarySystemBackground), in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

/// Clear Liquid Glass reserved strictly for interactive controls floating over visually rich
/// dark/gradient surfaces (Apple HIG `Materials › Liquid Glass` variant rule, e.g. Apple Wallet card).
private struct FloatingGlassClearCapsuleModifier: ViewModifier {
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            let glass = interactive ? Glass.clear.interactive() : Glass.clear
            content.glassEffect(glass, in: .capsule)
        } else if reduceTransparency {
            content.background(Color(.darkGray), in: Capsule())
        } else {
            content.background(Color.white.opacity(0.22), in: Capsule())
        }
#else
        content
            .background(Color.white.opacity(0.22), in: Capsule())
#endif
    }
}

private struct FloatingGlassRoundedModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            let tinted = tint.map { Glass.regular.tint($0) } ?? Glass.regular
            let finalGlass = interactive ? tinted.interactive() : tinted
            content
                .glassEffect(finalGlass, in: .rect(cornerRadius: cornerRadius))
                .overlay {
                    if contrast == .increased {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                    }
                }
        } else {
            fallback(content)
        }
#else
        fallback(content)
#endif
    }

    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        if let tint {
            content
                .background(tint, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        }
    }
}

private struct AdaptiveGlassIDModifier<ID: Hashable & Sendable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceMotion, !reduceTransparency {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
#else
        content
#endif
    }
}

private struct AdaptiveGlassButtonModifier: ViewModifier {
    let prominent: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            if prominent {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        }
#else
        if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
#endif
    }
}

private struct AdaptiveSoftScrollEdgeModifier: ViewModifier {
    let edges: Edge.Set

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            content
        }
#else
        content
#endif
    }
}

private struct AdaptiveTabBarMinimizeModifier: ViewModifier {
    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
#else
        content
#endif
    }
}

private struct ZoomSheetModifier<ID: Hashable>: ViewModifier {
    let sourceID: ID
    let namespace: Namespace.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let namespace, !reduceMotion {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

public extension View {
    func floatingGlassCapsule(tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(FloatingGlassCapsuleModifier(tint: tint, interactive: interactive))
    }

    func floatingGlassClearCapsule(interactive: Bool = true) -> some View {
        modifier(FloatingGlassClearCapsuleModifier(interactive: interactive))
    }

    func floatingGlassRounded(cornerRadius: CGFloat = 14, tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(FloatingGlassRoundedModifier(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }

    func adaptiveGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        modifier(AdaptiveGlassIDModifier(id: id, namespace: namespace))
    }

    func adaptiveGlassButton(prominent: Bool = false) -> some View {
        modifier(AdaptiveGlassButtonModifier(prominent: prominent))
    }

    func adaptiveSoftScrollEdge(_ edges: Edge.Set = .vertical) -> some View {
        modifier(AdaptiveSoftScrollEdgeModifier(edges: edges))
    }

    func adaptiveTabBarMinimize() -> some View {
        modifier(AdaptiveTabBarMinimizeModifier())
    }

    @ViewBuilder
    func adaptiveLessonBottomAccessory<Accessory: View>(
        isEnabled: Bool,
        @ViewBuilder accessory: @escaping () -> Accessory
    ) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.1, *) {
            self.tabViewBottomAccessory(isEnabled: isEnabled, content: accessory)
        } else if #available(iOS 26.0, *) {
            if isEnabled {
                self.tabViewBottomAccessory(content: accessory)
            } else {
                self
            }
        } else {
            self
        }
#else
        self
#endif
    }

    @ViewBuilder
    func adaptiveSheetChrome(detents: Set<PresentationDetent> = [.large]) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            // Native iOS 26/27 floating concentric Liquid Glass sheet (no forced cornerRadius override)
            self
                .presentationDetents(detents)
                .presentationDragIndicator(.visible)
        } else {
            self
                .presentationDetents(detents)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
#else
        self
            .presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
#endif
    }

    @ViewBuilder
    func adaptiveZoomTransitionSource<ID: Hashable>(_ id: ID, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            self.matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func adaptiveZoomSheetTransition<ID: Hashable>(sourceID: ID, in namespace: Namespace.ID?) -> some View {
        modifier(ZoomSheetModifier(sourceID: sourceID, namespace: namespace))
    }
}

/// Native iOS 26 Liquid Glass slider with magnetic tick marks and live magnifying glass thumb.
public struct AdaptiveTickSlider: View {
    public let title: String
    @Binding public var value: Double
    public let range: ClosedRange<Double>
    public let step: Double
    public let ticks: [Double]
    public let minIcon: String?
    public let maxIcon: String?
    public let onTickChange: (() -> Void)?

    public init(
        title: String,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double,
        ticks: [Double],
        minIcon: String? = nil,
        maxIcon: String? = nil,
        onTickChange: (() -> Void)? = nil
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
        self.ticks = ticks
        self.minIcon = minIcon
        self.maxIcon = maxIcon
        self.onTickChange = onTickChange
    }

    private var steppedBinding: Binding<Double> {
        Binding(
            get: { min(range.upperBound, max(range.lowerBound, value)) },
            set: { raw in
                let clamped = min(range.upperBound, max(range.lowerBound, raw))
                if step > 0 {
                    let rawSnapped = clamped == range.upperBound ? clamped : range.lowerBound + ((clamped - range.lowerBound) / step).rounded() * step
                    let precision = step < 1.0 ? 100.0 : 1.0
                    let clean = (rawSnapped * precision).rounded() / precision
                    let tick = min(range.upperBound, max(range.lowerBound, clean))
                    if abs(value - tick) > step * 1e-6 { value = tick }
                } else {
                    value = clamped
                }
            }
        )
    }

    public var body: some View {
        sliderControl
            .onChange(of: value) { _, _ in
                onTickChange?()
            }
    }

    @ViewBuilder
    private var sliderControl: some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let minIcon, let maxIcon, ticksMatchSteps {
                // A uniform scale lets iOS handle detents and VoiceOver increments directly.
                Slider(value: $value, in: range, step: step) {
                    Text(title)
                } minimumValueLabel: {
                    Image(systemName: minIcon).foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Image(systemName: maxIcon).foregroundStyle(.secondary)
                } tick: { mark in
                    SliderTick(mark)
                }
            } else if let minIcon, let maxIcon {
                Slider(value: steppedBinding, in: range) {
                    Text(title)
                } minimumValueLabel: {
                    Image(systemName: minIcon)
                        .foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Image(systemName: maxIcon)
                        .foregroundStyle(.secondary)
                } ticks: {
                    SliderTickContentForEach(ticks, id: \.self) { tick in
                        SliderTick(tick)
                    }
                }
            } else {
                Slider(value: steppedBinding, in: range) {
                    Text(title)
                } ticks: {
                    SliderTickContentForEach(ticks, id: \.self) { tick in
                        SliderTick(tick)
                    }
                }
            }
        } else {
            legacySlider
        }
#else
        legacySlider
#endif
    }

    private var ticksMatchSteps: Bool {
        guard step > 0, ticks.first == range.lowerBound, ticks.last == range.upperBound else { return false }
        return ticks.enumerated().allSatisfy { index, mark in
            abs(range.lowerBound + Double(index) * step - mark) < step * 1e-6
        }
    }

    @ViewBuilder
    private var legacySlider: some View {
        if let minIcon, let maxIcon {
            Slider(value: $value, in: range, step: step) {
                Text(title)
            } minimumValueLabel: {
                Image(systemName: minIcon)
                    .foregroundStyle(.secondary)
            } maximumValueLabel: {
                Image(systemName: maxIcon)
                    .foregroundStyle(.secondary)
            }
        } else {
            Slider(value: $value, in: range, step: step) {
                Text(title)
            }
        }
    }
}

/// Persistent floating lesson status bar seated cleanly above/inline with the Liquid Glass TabView on iOS 26+.
public struct LiveLessonAccessoryView: View {
    public let live: LiveLessonState
    public let onTap: () -> Void

    public init(live: LiveLessonState, onTap: @escaping () -> Void) {
        self.live = live
        self.onTap = onTap
    }

    public var body: some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            LiveLessonAccessoryPlacementBridge(live: live, onTap: onTap)
        } else {
            LiveLessonAccessoryContent(live: live, isInlinePlacement: false, onTap: onTap)
        }
#else
        LiveLessonAccessoryContent(live: live, isInlinePlacement: false, onTap: onTap)
#endif
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
private struct LiveLessonAccessoryPlacementBridge: View {
    let live: LiveLessonState
    let onTap: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        LiveLessonAccessoryContent(
            live: live,
            isInlinePlacement: placement == .inline,
            onTap: onTap
        )
    }
}
#endif

private struct LiveLessonAccessoryContent: View {
    let live: LiveLessonState
    let isInlinePlacement: Bool
    let onTap: () -> Void

    var body: some View {
        if let lesson = live.lesson, let start = live.startDate, let end = live.endDate {
            Button(action: onTap) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(live.phase == .inProgress ? Color.green : Color.accentColor)
                        .frame(width: 8, height: 8)

                    if isInlinePlacement {
                        Text(lesson.subjectName)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if end > start {
                            Text(timerInterval: start...end, countsDown: true)
                                .frame(width: 62, alignment: .trailing)
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(live.phase == .inProgress
                                 ? "Идёт \(lesson.number) урок · \(lesson.subjectName)"
                                 : "Скоро \(lesson.number) урок · \(lesson.subjectName)")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(.primary)

                            if let next = live.nextLesson, live.phase == .inProgress {
                                Text("Дальше: \(next.subjectName) (\(next.startTimeLabel))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else {
                                Text("\(lesson.startTimeLabel) – \(lesson.endTimeLabel)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer(minLength: 6)

                        if end > start {
                            Text(timerInterval: start...end, countsDown: true)
                                .font(.subheadline.monospacedDigit().weight(.bold))
                                .frame(width: 78, alignment: .trailing)
                                .foregroundStyle(live.phase == .inProgress ? Color.green : Color.accentColor)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lesson.accessory")
        }
    }
}
